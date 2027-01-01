--[[
    Water Mini-Game Auto Farm - place 139630962641651
    Remote: ReplicatedStorage.PourShared.Remotes.Action (RemoteEvent)

    State-driven auto player built from the dumped PourClient scripts and the
    remote spy capture. It reads the live PourDuel model attributes and fires
    the real protocol per round:

      Action:FireServer("vote", mode)
      Action:FireServer("start", Round, TurnNo)
      Action:FireServer("stop", Round, TurnNo, heldSeconds)
      Action:FireServer("mini", Round, st.n, pick)
      Action:FireServer("slap", Round, pressAt)

    Supported modes/minis:
      pour, sink (simulated safe hold duration)
      pump, line, color, splash, balloon, plug, penguin, cups, roulette

    Auto Slap:
      pressAt = aim + target / 0.92 (PourShared.Config.Slap.speed0), sent as the
      slap argument so the server cursor(pressAt - aim) equals target exactly.
      Default target 0.990 = ULTRA zone (0.975..1.000), 37 dmg. Slider 0.976..1.000.

    GUI: kirty65/gui-library (raw + jsDelivr fallback), RightShift toggles.

    Requirements:
      - sit at a PourDuel table seat (seat part Owner == LocalPlayer.UserId)
      - be in a round; Remote spy / Auto Maker are NOT needed for this script
]]

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local LocalPlayer = Players.LocalPlayer

local ENV = (type(getgenv) == "function" and select(2, pcall(getgenv))) or _G
if type(ENV) ~= "table" then
    ENV = _G
end

if type(ENV.WaterMiniAutoFarm) == "table" and type(ENV.WaterMiniAutoFarm.destroy) == "function" then
    pcall(ENV.WaterMiniAutoFarm.destroy)
end

local API = { destroyed = false, enabled = true }

-- Protocol constants mirrored from the game's dumped PourShared config.
local STEP = 1 / 240
local POUR = {
    step = STEP,
    tiltUp = 4.2,
    tiltDown = 24,
    startAt = 0.03,
    curve = 1.4,
    maxFlow = 0.36,
    follow = 50,
    maxHold = 6,
}
local MOD_TURBO_FLOW = 1.8
local DUEL_MIN_HOLD = 0.1
local SINK_DIP = 0.24
local PUMP = {
    lead = 0.9,
    pMul = 0.96,
    pMin = 0.46,
    perfect = 0.24,
    good = 0.58,
    narrow = 0.965,
    perfectMin = 0.12,
    goodMin = 0.34,
    safety = 60,
}
local LINE_MAX_HOLD = 8.0
local LINE_VOL_DELAY = 0.1

-- Hot Balloon: fullOf() in the game client is
-- (air + max(0, now - at) * rate) / limitMax, and the round bursts at 1.0.
-- Passing is only safe after minHold; the server accepts the elapsed ms we send.
local BALLOON = {
    limitMax = 11,
    minHold = 0.25,
    holdTarget = 1.9,
    safety = 0.35,
    fireLead = 0.02,
}

-- Slap: cursor(t) = t * speed0 on the first forward segment (PourShared.Config.Slap).
-- ULTRA zone = cursor <= 1.0 (dmg 37). Sending the planned pressAt as the remote
-- argument makes the server compute cursor(pressAt - aim) = slapTarget exactly.
local SLAP = {
    speed0 = 0.92,
    minTarget = 0.976,
    maxTarget = 1.0,
    defaultTarget = 0.99,
    -- Start firing this many seconds before pressAt so one main-loop tick (~12ms)
    -- or a frame hitch never lands past the ULTRA window; the argument is still
    -- pressAt itself, so the cursor value is unaffected by when the frame leaves.
    fireLead = 0.015,
    zones = {
        { id = "weak", name = "WEAK", to = 0.30, dmg = 17 },
        { id = "good", name = "GOOD", to = 0.54, dmg = 20 },
        { id = "great", name = "GREAT", to = 0.72, dmg = 24 },
        { id = "strong", name = "STRONG", to = 0.86, dmg = 28 },
        { id = "mega", name = "MEGA", to = 0.975, dmg = 31 },
        { id = "ultra", name = "ULTRA", to = 1.0, dmg = 37 },
    },
}

local function clamp(v, lo, hi)
    if v < lo then
        return lo
    end
    if v > hi then
        return hi
    end
    return v
end

local function pack(...)
    return { n = select("#", ...), ... }
end

-- ---------------------------------------------------------------- decoding

local decodeCache = {}

local function decode(raw)
    if type(raw) ~= "string" or raw == "" then
        return nil
    end
    local cached = decodeCache[raw]
    if cached ~= nil then
        if cached == false then
            return nil
        end
        return cached
    end
    local ok, res = pcall(function()
        return HttpService:JSONDecode(raw)
    end)
    if ok and type(res) == "table" then
        decodeCache[raw] = res
        if #decodeCache > 64 then
            decodeCache = {}
        end
        return res
    end
    decodeCache[raw] = false
    return nil
end

-- ---------------------------------------------------------------- glass math

local function smooth01(x)
    x = clamp(x, 0, 1)
    return x * x * (3 - x * 2)
end

-- id -> flow, floor, brim, innerR(y)
local GLASS_DEFS = {
    tumbler = {
        flow = 1,
        floor = 0.08,
        brim = 1,
        inner = function(y)
            return 0.295 + 0.03 * (y - 0.08) / 0.92
        end,
    },
    flute = {
        flow = 1,
        floor = 0.5,
        brim = 1.38,
        inner = function(y)
            local q = (y - 0.5) / 0.88
            return math.sin(math.min(q * 1.55, 1) * math.pi / 2) * 0.142 + 0.018 - 0.012 * q
        end,
    },
    martini = {
        flow = 0.95,
        floor = 0.56,
        brim = 1.04,
        inner = function(y)
            return 0.004 + 0.446 * (y - 0.56) / 0.48
        end,
    },
    hourglass = {
        flow = 1,
        floor = 0.07,
        brim = 1.12,
        inner = function(y)
            local d = 2 * (y - 0.07) / 1.05 - 1
            return 0.12 + 0.17 * d * d
        end,
    },
    flask = {
        flow = 0.85,
        floor = 0.06,
        brim = 1.12,
        inner = function(y)
            if y < 0.09 then
                return smooth01((y - 0.06) / 0.03) * 0.03 + 0.37
            end
            if y < 0.66 then
                return 0.4 - 0.29 * (y - 0.09) / 0.57
            end
            if y < 0.74 then
                return 0.11 - smooth01((y - 0.66) / 0.08) * 0.005
            end
            if y < 1.08 then
                return 0.105
            end
            return smooth01((y - 1.08) / 0.04) * 0.02 + 0.105
        end,
    },
    fishbowl = {
        flow = 0.8,
        floor = 0.07,
        brim = 0.88,
        inner = function(y)
            if y < 0.8 then
                local d = y - 0.44
                return math.sqrt(math.max(0, 0.16 - d * d))
            end
            return smooth01((y - 0.8) / 0.08) * 0.012 + 0.174
        end,
    },
    shot = {
        flow = 1.7,
        floor = 0.13,
        brim = 0.52,
        inner = function(y)
            return 0.145 + 0.03 * (y - 0.13) / 0.39
        end,
    },
    floatmug = {
        flow = 0.62,
        sink = true,
        floor = 0.07,
        brim = 0.62,
        inner = function(y)
            return 0.255 + 0.02 * (y - 0.07) / 0.55
        end,
    },
    floatbowl = {
        flow = 0.55,
        sink = true,
        floor = 0.06,
        brim = 0.46,
        inner = function(y)
            local q = (y - 0.06) / 0.4
            return math.sin(math.min(q, 1) * math.pi / 2) * 0.19 + 0.2
        end,
    },
    floatcan = {
        flow = 0.72,
        sink = true,
        floor = 0.07,
        brim = 0.74,
        inner = function(y)
            local q = (y - 0.07) / 0.67
            return 0.215 - smooth01((q - 0.82) / 0.18) * 0.03
        end,
    },
    sinkbasin = {
        flow = 1,
        floor = 0.04,
        brim = 0.78,
        inner = function(y)
            local q = (y - 0.04) / 0.74
            return 0.62 + 0.08 * q + smooth01((q - 0.9) / 0.1) * 0.04
        end,
    },
}

local glassVolumeCache = {}

-- Replicates Glasses build(): 64 equal-height Simpson volume samples, normalized.
local function glassVolumes(id)
    local def = GLASS_DEFS[id] or GLASS_DEFS.tumbler
    local cached = glassVolumeCache[id]
    if cached then
        return cached
    end
    local vs = {}
    local capp = 0
    local prevR = 0
    local prevY = 0
    for index = 0, 64 do
        local y = def.floor + (def.brim - def.floor) * index / 64
        local r = math.max(0, def.inner(y))
        if index > 0 then
            local f = prevR
            capp = capp + math.pi * (y - prevY) * (f * f + f * r + r * r) / 3
        end
        vs[index + 1] = capp
        prevR = r
        prevY = y
    end
    for i = 1, #vs do
        vs[i] = vs[i] / capp
    end
    glassVolumeCache[id] = vs
    return vs
end

-- Replicates Glasses hAt(volumeFraction) -> normalized height 0..1.
local function glassHAt(id, vol)
    if vol <= 0 then
        return 0
    end
    if vol >= 1 then
        return 1
    end
    local vs = glassVolumes(id)
    local length = #vs
    local key = 1
    local key2 = length
    while key2 - key > 1 do
        local q = math.floor((key + key2) / 2)
        if vol >= vs[q] then
            key = q
        else
            key2 = q
        end
    end
    local lo = vs[key]
    local hi = vs[key2]
    local choice = 0
    if lo < hi then
        choice = (vol - lo) / (hi - lo)
    end
    return (key - 1 + choice) / (length - 1)
end

-- ---------------------------------------------------------------- pump math

local PumpMath = {}
local pumpBeatsCache = {}

local function pumpBeats(p0)
    local key = tostring(p0)
    local list = pumpBeatsCache[key]
    if not list then
        list = { PUMP.lead }
        local v = p0
        while #list < PUMP.safety + 4 do
            list[#list + 1] = list[#list] + v
            v = math.max(PUMP.pMin, v * PUMP.pMul)
        end
        pumpBeatsCache[key] = list
    end
    return list
end

local function pumpPhase(p0, t)
    local beats = pumpBeats(p0)
    if t < beats[1] then
        return math.max(0.5, 1 + (t - beats[1]) / p0)
    end
    local key = 1
    local addend = #beats
    while key < addend do
        local q = math.floor((key + addend + 1) / 2)
        if t >= beats[q] then
            key = q
        else
            addend = q - 1
        end
    end
    if key == #beats then
        return key
    end
    return key + (t - beats[key]) / (beats[key + 1] - beats[key])
end

local function pumpZone(phaseValue)
    local power = PUMP.narrow ^ math.max(0, phaseValue - 1)
    return math.max(PUMP.perfectMin, PUMP.perfect * power), math.max(PUMP.goodMin, PUMP.good * power)
end

-- Returns beat index, quality (0 miss, 1 good, 2 perfect).
local function pumpJudge(p0, t)
    local v3 = pumpPhase(p0, t)
    if v3 <= 0.5 then
        return 0, 0
    end
    local rounded = math.floor(v3 + 0.5)
    local err = math.abs(math.sin(math.pi * (v3 - rounded)))
    if math.abs(v3 - rounded) > 0.499 then
        err = 1
    end
    local perfectZone, goodZone = pumpZone(v3)
    if err <= perfectZone then
        return rounded, 2
    end
    if err <= goodZone then
        return rounded, 1
    end
    return rounded, 0
end

PumpMath.beats = pumpBeats
PumpMath.phase = pumpPhase
PumpMath.zone = pumpZone
PumpMath.judge = pumpJudge

-- ---------------------------------------------------------------- ice math

local IceMath = { N = 19, HOLD = 3 }
do
    local dirs = { { 1, 0 }, { 0, 1 }, { -1, 1 }, { -1, 0 }, { 0, -1 }, { 1, -1 } }
    local tiles = { { 0, 0 } }
    for index = 1, 2 do
        local tx = dirs[5][1] * index
        local ty = dirs[5][2] * index
        for d = 1, 6 do
            for _ = 1, index do
                tiles[#tiles + 1] = { tx, ty }
                tx = tx + dirs[d][1]
                ty = ty + dirs[d][2]
            end
        end
    end
    IceMath.TILES = tiles
    IceMath.NEAR = {}
    for key, val in ipairs(tiles) do
        local near = {}
        for key2, val2 in ipairs(tiles) do
            for _, dv in ipairs(dirs) do
                if val2[1] == val[1] + dv[1] and val2[2] == val[2] + dv[2] then
                    near[#near + 1] = key2
                end
            end
        end
        IceMath.NEAR[key] = near
    end
end

local function bitHas(mask, bitIndex)
    if mask <= 0 then
        return false
    end
    local div = 2 ^ (bitIndex - 1)
    return (math.floor(mask / div) % 2) == 1
end

function IceMath.has(mask, tile)
    return bitHas(mask, tile)
end

function IceMath.without(mask, tile)
    if bitHas(mask, tile) then
        return mask - 2 ^ (tile - 1)
    end
    return mask
end

function IceMath.held(mask, tile)
    local near = IceMath.NEAR[tile] or {}
    local count = 6 - #near
    for _, nb in ipairs(near) do
        if bitHas(mask, nb) then
            count = count + 1
        end
    end
    return count
end

function IceMath.melt(mask, tile)
    local n11 = IceMath.without(mask, tile)
    local removed = { { tile } }
    while true do
        local layer = {}
        for index = 1, IceMath.N do
            if bitHas(n11, index) and IceMath.held(n11, index) <= IceMath.HOLD then
                layer[#layer + 1] = index
            end
        end
        if #layer == 0 then
            return n11, removed
        end
        for _, val in ipairs(layer) do
            n11 = IceMath.without(n11, val)
        end
        removed[#removed + 1] = layer
    end
end

local function penguinSafeTile(mask)
    for tile = 2, IceMath.N do
        if IceMath.has(mask, tile) then
            local after = IceMath.melt(mask, tile)
            if IceMath.has(after, 1) then
                return tile
            end
        end
    end
    for tile = 2, IceMath.N do
        if IceMath.has(mask, tile) then
            return tile
        end
    end
    return nil
end

-- ---------------------------------------------------------------- pour model

local function modelStep(state, holding, product)
    if holding then
        state.tilt = state.tilt + (1 - state.tilt) * (1 - math.exp(-POUR.tiltUp * STEP))
    else
        state.tilt = state.tilt - state.tilt * (1 - math.exp(-POUR.tiltDown * STEP))
    end
    local cl = clamp((state.tilt - POUR.startAt) / (1 - POUR.startAt), 0, 1)
    local target = POUR.maxFlow * product * cl ^ POUR.curve
    state.flow = state.flow + (target - state.flow) * (1 - math.exp(-POUR.follow * STEP))
    if target == 0 and state.flow < 0.002 * product then
        state.flow = 0
    end
    local dv = state.flow * STEP
    state.vol = state.vol + dv
    return dv
end

local function iceCount(sched, t)
    if not sched or t < sched.first then
        return 0
    end
    return math.floor((t - sched.first) / sched.every) + 1
end

-- Simulates hold steps then full release settle.
-- Returns finalAddedVolume, peakTotalLoadAdded (excluding pre-existing vol0).
local function simulatePour(steps, product, sinkOn, ice)
    local s = { tilt = 0, flow = 0, vol = 0 }
    local peak = 0
    local iceN = 0
    for i = 1, steps do
        modelStep(s, true, product)
        if ice then
            iceN = iceCount(ice, i * STEP)
        end
        local load = s.vol + (sinkOn and SINK_DIP * s.flow or 0) + (ice and iceN * ice.amt or 0)
        if load > peak then
            peak = load
        end
    end
    for _ = 1, 20000 do
        if s.flow == 0 and s.tilt < POUR.startAt then
            break
        end
        modelStep(s, false, product)
        local load = s.vol + (sinkOn and SINK_DIP * s.flow or 0) + (ice and iceN * ice.amt or 0)
        if load > peak then
            peak = load
        end
    end
    local finalLoad = s.vol + (ice and iceN * ice.amt or 0)
    if finalLoad > peak then
        peak = finalLoad
    end
    return finalLoad, peak
end

local function glassDef(id)
    return GLASS_DEFS[id] or GLASS_DEFS.tumbler
end

-- ---------------------------------------------------------------- state

local S = {
    enabled = true,
    status = "starting...",
    duel = nil,
    seatId = nil,
    seatPart = nil,
    sent = 0,
    voteKey = nil,
    pour = {
        key = nil,
        holding = false,
        stopAt = 0,
        stopArg = 0,
        round = nil,
        turnNo = nil,
        label = "",
    },
    minis = {},
    slapEnabled = true,
    slapTarget = SLAP.defaultTarget,
    slap = {
        key = nil,
        armedAt = nil,
        pressAt = nil,
        count = 0,
        lastZone = "-",
        lastCursor = 0,
        lastPressAt = nil,
        lastError = nil,
        label = "waiting",
    },
}
for _, g in ipairs({ "pump", "line", "color", "splash", "balloon", "plug", "penguin", "cups", "roulette" }) do
    S.minis[g] = {}
end

local actionRemote = nil

local function resolveAction()
    if actionRemote then
        return actionRemote
    end
    local ok, rs = pcall(function()
        return game:GetService("ReplicatedStorage")
    end)
    if not ok or not rs then
        return nil
    end
    local shared = rs:FindFirstChild("PourShared")
    if not shared then
        return nil
    end
    local remotes = shared:FindFirstChild("Remotes")
    if not remotes then
        return nil
    end
    local remote = remotes:FindFirstChild("Action")
    if not remote then
        return nil
    end
    actionRemote = remote
    return remote
end

local function serverNow()
    return workspace:GetServerTimeNow()
end

local function fireAction(...)
    local remote = resolveAction()
    if not remote then
        return false
    end
    local args = pack(...)
    local ok, err = pcall(function()
        remote:FireServer(table.unpack(args, 1, args.n))
    end)
    if ok then
        S.sent = S.sent + 1
        return true
    end
    S.status = "fire failed: " .. tostring(err)
    return false
end

local function fireMini(round, n, value)
    return fireAction("mini", round, n, value)
end

local function findMyTable()
    local ok, tagged = pcall(function()
        return CollectionService:GetTagged("PourDuel")
    end)
    if not ok or type(tagged) ~= "table" then
        return nil, nil, nil
    end
    local fallbackModel = nil
    local myUserId = LocalPlayer and LocalPlayer.UserId or 0
    for _, model in ipairs(tagged) do
        if typeof and typeof(model) ~= "Instance" then
            -- still attempt attribute reads below
        end
        if type(model) == "table" or type(model) == "userdata" then
            local phase = model:GetAttribute("Phase") or "Idle"
            if phase ~= "Away" then
                fallbackModel = fallbackModel or model
                for _, sId in ipairs({ "A", "B", "C", "D" }) do
                    local part = model:FindFirstChild("Seat" .. sId)
                    if part then
                        local owner = tonumber(part:GetAttribute("Owner")) or 0
                        if owner == myUserId then
                            return model, sId, part
                        end
                    end
                end
            end
        end
    end
    return fallbackModel, nil, nil
end

local function readMini(model, round)
    local raw = model:GetAttribute("Mini")
    local st = decode(raw)
    if type(st) ~= "table" then
        return nil
    end
    if tonumber(st.round) ~= tonumber(round) then
        return nil
    end
    if type(st.g) ~= "string" or type(st.k) ~= "string" or type(st.n) ~= "number" then
        return nil
    end
    return st
end

local function knownMini(name)
    return S.minis[name] ~= nil
end

-- ---------------------------------------------------------------- vote

local function parseModes(raw)
    local list = {}
    local seen = {}
    for piece in tostring(raw or ""):gmatch("[^,]+") do
        local m = piece:match("^%s*(.-)%s*$")
        if m ~= "" and not seen[m] then
            seen[m] = true
            list[#list + 1] = m
        end
    end
    return list
end

local function listHas(list, value)
    for _, v in ipairs(list) do
        if v == value then
            return true
        end
    end
    return false
end

local function chooseVote(model, modes)
    local lock = tostring(model:GetAttribute("VoteLock") or "")
    if lock ~= "" and lock ~= "flood" and listHas(modes, lock) then
        return lock
    end
    local usable = {}
    for _, m in ipairs(modes) do
        if m ~= "flood" then
            usable[#usable + 1] = m
        end
    end
    if #usable == 0 then
        return nil
    end
    return usable[math.random(1, #usable)]
end

local function handleVote(now, model, round, seatPart)
    local ends = tonumber(model:GetAttribute("VoteEnds")) or 0
    if ends <= 0 or now >= ends - 0.05 then
        return false
    end
    local key = tostring(round) .. ":" .. tostring(ends)
    if S.voteKey == key then
        return true
    end
    local modes = parseModes(model:GetAttribute("VoteModes") or "pour,dunk")
    local choice = chooseVote(model, modes)
    if not choice then
        S.voteKey = key
        S.status = "vote: no usable mode"
        return true
    end
    if seatPart and seatPart:GetAttribute("Vote") == choice then
        S.voteKey = key
        return true
    end
    if fireAction("vote", choice) then
        S.voteKey = key
        S.status = string.format("vote %s (round %s)", choice, tostring(round))
    end
    return true
end

-- ---------------------------------------------------------------- pour

local function readPourLimit(round, turnNo, sinkOn)
    local pg = nil
    pcall(function()
        pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
    end)
    if not pg then
        pcall(function()
            pg = LocalPlayer:FindFirstChild("PlayerGui")
        end)
    end
    if pg then
        local raw = pg:GetAttribute("PourLimit")
        if raw ~= nil then
            local a, b, c = string.match(tostring(raw), "^(%d+)/(%d+)/([%d%.]+)$")
            if a and tonumber(a) == round and tonumber(b) == turnNo and tonumber(c) then
                return tonumber(c)
            end
        end
    end
    if sinkOn then
        return 0.66
    end
    return 1.012
end

local function readIce(model, round)
    local raw = model:GetAttribute("Ice")
    local t = decode(raw)
    if type(t) ~= "table" then
        return nil
    end
    if tonumber(t.round) ~= tonumber(round) then
        return nil
    end
    if type(t.first) ~= "number" or type(t.every) ~= "number" or t.every <= 0 then
        return nil
    end
    return { first = t.first, every = t.every, amt = tonumber(t.amt) or 0 }
end

local function planPour(model, round, turnNo, now, seatPart)
    local mode = tostring(model:GetAttribute("Mode") or "pour")
    local glassId = tostring(model:GetAttribute("Glass") or "tumbler")
    local glass = glassDef(glassId)
    -- SinkView only activates when Mode == "sink" and the glass def carries sink.
    local sinkOn = mode == "sink" and glass.sink == true
    local mod = tostring(model:GetAttribute("Mod") or "")
    local flowK = mod == "turbo" and MOD_TURBO_FLOW or 1
    local product = glass.flow * flowK
    local vol0 = tonumber(model:GetAttribute("Vol")) or 0
    local limit = readPourLimit(round, turnNo, sinkOn)
    local ice = readIce(model, round)
    local minHold = tonumber(model:GetAttribute("MinHold")) or DUEL_MIN_HOLD
    local minSteps = math.max(1, math.ceil(minHold / STEP - 1e-7))
    local deadline = tonumber(model:GetAttribute("Deadline"))
    if not deadline then
        local turnAt = tonumber(model:GetAttribute("TurnAt")) or now
        deadline = turnAt + 10
    end
    local maxSeconds = math.min(POUR.maxHold, deadline - now - 0.30)
    if maxSeconds < minHold then
        return nil, "deadline too close"
    end
    local maxSteps = math.min(1440, math.floor(maxSeconds / STEP + 1e-6))
    if maxSteps < minSteps then
        return nil, "deadline too close"
    end

    local desiredTotal = sinkOn and math.min(0.60, limit - 0.05) or math.min(0.68, limit - 0.10)
    local safeLimit = sinkOn and math.min(limit - 0.010, 0.640) or (limit - 0.018)
    local addTarget = math.max(0, desiredTotal - vol0)

    local function evaluate(steps)
        local finalAdded, peakAdded = simulatePour(steps, product, sinkOn, ice)
        return vol0 + finalAdded, vol0 + peakAdded
    end

    -- Largest hold step count that keeps both the fill target and the safe cap.
    local lo = 0
    local hi = maxSteps
    local best = 0
    while lo <= hi do
        local mid = math.floor((lo + hi) / 2)
        if mid == 0 then
            best = math.max(best, 0)
            lo = 1
        else
            local finalTotal, peakTotal = evaluate(mid)
            if finalTotal <= desiredTotal + 1e-6 and peakTotal <= safeLimit then
                best = mid
                lo = mid + 1
            else
                hi = mid - 1
            end
        end
    end
    local steps = best
    if steps < minSteps then
        steps = minSteps
    end
    if steps > maxSteps then
        steps = maxSteps
    end
    local seconds = steps * STEP
    local finalTotal, peakTotal = evaluate(steps)
    return {
        steps = steps,
        seconds = seconds,
        stopArg = steps * STEP,
        glass = glassId,
        mode = mode,
        limit = limit,
        vol0 = vol0,
        finalTotal = finalTotal,
        peakTotal = peakTotal,
    }, nil
end

local function handlePour(now, model, round, turnNo, turnAt, seatPart)
    local p = S.pour
    local key = tostring(round) .. ":" .. tostring(turnNo) .. ":" .. tostring(turnAt)

    if p.key ~= key then
        -- New turn: drop any stale pending action (phase/turn changed).
        p.key = key
        p.holding = false
        p.stopAt = 0
        p.stopArg = 0
        p.round = round
        p.turnNo = turnNo
        p.label = ""
    end

    if p.holding then
        if now >= p.stopAt then
            if fireAction("stop", p.round, p.turnNo, p.stopArg) then
                S.status = string.format("stop pour %s/%s %.3fs", tostring(p.round), tostring(p.turnNo), p.stopArg)
            end
            p.holding = false
            p.label = "held"
        else
            S.status = string.format("holding pour %.2fs left", p.stopAt - now)
        end
        return
    end

    if p.key == key and p.label ~= "" then
        return
    end

    if now < turnAt then
        S.status = "pour waiting for turn"
        return
    end

    local plan, err = planPour(model, round, turnNo, now, seatPart)
    if not plan then
        p.label = "skipped"
        S.status = "pour skipped: " .. tostring(err)
        return
    end
    if fireAction("start", round, turnNo) then
        p.holding = true
        p.stopAt = now + plan.seconds
        p.stopArg = plan.stopArg
        p.round = round
        p.turnNo = turnNo
        p.label = "holding"
        S.status = string.format(
            "pour %s %s/%s hold=%.3fs final~%.3f limit=%.3f",
            plan.mode,
            tostring(round),
            tostring(turnNo),
            plan.seconds,
            plan.finalTotal,
            plan.limit
        )
    end
end

-- ---------------------------------------------------------------- minis

local function miniState(name)
    local st = S.minis[name]
    if not st then
        st = {}
        S.minis[name] = st
    end
    return st
end

local function handlePump(now, round, st)
    if st.k ~= "play" then
        return
    end
    local p0 = tonumber(st.p0) or 1.05
    local pickAt = tonumber(st.pickAt) or 0
    local m = miniState("pump")
    local token = tostring(round) .. ":" .. tostring(st.n) .. ":" .. tostring(st.try or 0) .. ":" .. tostring(pickAt) .. ":" .. tostring(p0)
    if m.token ~= token then
        m.token = token
        m.beats = PumpMath.beats(p0)
        m.idx = 1
        m.lastBeat = 0
        m.p0 = p0
        m.pickAt = pickAt
        m.done = false
    end
    if m.done then
        return
    end
    local t = now - pickAt
    if t < 0 then
        return
    end
    local beats = m.beats
    if m.idx > #beats then
        m.done = true
        return
    end
    if t >= beats[m.idx] - 1e-6 then
        -- Send the beat's exact millisecond, not the tick's arrival time: the
        -- server judges pick against pickAt, so a late frame no longer drifts
        -- out of the PERFECT zone.
        local beatAt = beats[m.idx]
        local beat, quality = PumpMath.judge(p0, beatAt + 1e-6)
        if quality > 0 and beat > m.lastBeat then
            local pick = math.floor(beatAt * 1000 + 0.5)
            if fireMini(round, st.n, pick) then
                m.lastBeat = beat
                S.status = string.format("pump beat %d q%d (%dms)", beat, quality, pick)
            end
        end
        while m.idx <= #beats and beats[m.idx] <= t + 0.02 do
            m.idx = m.idx + 1
        end
    end
end

local function handlePenguin(now, round, st, mySeatId)
    if st.k ~= "turn" or st.by ~= mySeatId then
        return
    end
    local at = tonumber(st.at) or 0
    if now < at then
        return
    end
    local m = miniState("penguin")
    local token = tostring(round) .. ":" .. tostring(st.n) .. ":" .. tostring(at) .. ":" .. tostring(st.try or 0)
    if m.token == token then
        return
    end
    local mask = tonumber(st.mask) or 0
    local tile = penguinSafeTile(mask)
    if tile then
        if fireMini(round, st.n, tile) then
            m.token = token
            S.status = string.format("penguin tile %d", tile)
        end
    end
end

local function finalSlots(st, row)
    local lookup = {}
    local cups = tonumber(st.cups) or 3
    for i = 1, cups do
        lookup[i] = i
    end
    for _, pair in ipairs(row.swaps or {}) do
        local i = tonumber(pair[1])
        local j = tonumber(pair[2])
        if i and j and lookup[i] and lookup[j] then
            lookup[i], lookup[j] = lookup[j], lookup[i]
        end
    end
    local inv = {}
    for key, val in pairs(lookup) do
        inv[val] = key
    end
    return inv
end

local function handleCups(now, round, st, mySeatId)
    if st.k ~= "play" or not mySeatId then
        return
    end
    local pickAt = tonumber(st.pickAt) or 0
    if now < pickAt - 0.3 - 1e-6 then
        return
    end
    local ends = tonumber(st.ends)
    if ends and now > ends then
        return
    end
    local rows = st.rows
    local row = type(rows) == "table" and rows[mySeatId] or nil
    if type(row) ~= "table" or row.dry == nil then
        return
    end
    local m = miniState("cups")
    local token = tostring(round) .. ":" .. tostring(st.n) .. ":" .. tostring(st.try or 0) .. ":" .. tostring(pickAt)
    if m.token == token then
        return
    end
    local slots = finalSlots(st, row)
    local target = slots[tonumber(row.dry)]
    if target then
        if fireMini(round, st.n, target) then
            m.token = token
            S.status = string.format("cups pick %d", target)
        end
    end
end

local function handleRoulette(now, round, st, mySeatId)
    local m = miniState("roulette")
    local at = tonumber(st.at) or 0
    if st.k == "hide" and st.by == mySeatId then
        if now < at - 0.2 then
            return
        end
        local token = tostring(round) .. ":" .. tostring(st.n) .. ":" .. tostring(st.try or 0) .. ":hide"
        if m.token == token then
            return
        end
        local pick = math.random(1, 3)
        if fireMini(round, st.n, pick) then
            m.token = token
            S.status = string.format("roulette hide bucket %d", pick)
        end
    elseif st.k == "pull" and st.to == mySeatId then
        if now < at then
            return
        end
        local token = tostring(round) .. ":" .. tostring(st.n) .. ":" .. tostring(st.try or 0) .. ":pull"
        if m.token == token then
            return
        end
        local pick = math.random(1, 3)
        if fireMini(round, st.n, pick) then
            m.token = token
            S.status = string.format("roulette pull rope %d", pick)
        end
    end
end

local function handleColor(now, round, st)
    if st.k ~= "play" or type(st.seq) ~= "table" then
        return
    end
    local pickAt = tonumber(st.pickAt) or 0
    if now < pickAt then
        return
    end
    local ends = tonumber(st.ends)
    if ends and now > ends then
        return
    end
    local m = miniState("color")
    local token = tostring(round) .. ":" .. tostring(st.n) .. ":" .. tostring(st.try or 0) .. ":" .. tostring(pickAt)
    if m.token ~= token then
        m.token = token
        m.idx = 0
        m.nextAt = 0
        m.code = 0
    end
    if m.idx >= #st.seq then
        return
    end
    if now < m.nextAt then
        return
    end
    local val = tonumber(st.seq[m.idx + 1])
    if not val then
        return
    end
    m.idx = m.idx + 1
    m.code = m.code * 5 + val
    if fireMini(round, st.n, m.code) then
        -- The client has no per-digit delay and slow ties go to the faster
        -- completion; 40ms per prefix stays one send per tick under lag.
        m.nextAt = now + 0.04
        S.status = string.format("color %d/%d code=%d", m.idx, #st.seq, m.code)
    else
        m.idx = m.idx - 1
        m.code = (m.code - val) / 5
    end
end

local function handleSplash(now, round, st)
    if st.k ~= "go" then
        return
    end
    local m = miniState("splash")
    local token = tostring(round) .. ":" .. tostring(st.n) .. ":" .. tostring(st.sn) .. ":" .. tostring(st.try or 0)
    if m.token ~= token then
        m.token = token
        m.seenAt = now
        m.sent = false
    end
    if m.sent then
        return
    end
    local elapsed = now - m.seenAt
    -- Config.Minis.splash.minRt = 0.1 s: never report a sub-100ms reaction.
    if elapsed >= 0.1 - 1e-6 then
        local pick = math.max(100, math.floor((elapsed + 1e-6) * 1000 + 0.5))
        if fireMini(round, st.n, pick) then
            m.sent = true
            S.status = string.format("splash shot %dms", pick)
        end
    end
end

local function handleBalloon(now, round, st, mySeatId)
    if st.k ~= "hold" or st.by ~= mySeatId then
        return
    end
    local at = tonumber(st.at) or 0
    local m = miniState("balloon")
    local token = tostring(round) .. ":" .. tostring(st.n) .. ":" .. tostring(at) .. ":" .. tostring(st.try or 0)
    if m.token ~= token then
        m.token = token
        m.sent = false
    end
    if m.sent then
        return
    end
    local elapsed = now - at
    local rate = tonumber(st.rate) or 1
    if rate <= 0 then
        rate = 1
    end
    local air = tonumber(st.air) or 0
    local total = air + math.max(0, elapsed) * rate
    -- Seconds from now until the balloon reaches limitMax / bursts.
    local burstIn = (BALLOON.limitMax - total) / rate
    local burstAt = tonumber(st.burstAt)
    if burstAt and burstAt > at then
        local deadline = burstAt + (tonumber(st.wait) or 0) - now
        if deadline < burstIn then
            burstIn = deadline
        end
    end
    if burstIn < 0 then
        burstIn = 0
    end
    -- Hold for cash when there is room; otherwise pass as soon as the
    -- 0.25s minHold allows, always leaving `safety` for the action to land.
    local passElapsed = elapsed + burstIn - BALLOON.safety
    if passElapsed > BALLOON.holdTarget then
        passElapsed = BALLOON.holdTarget
    end
    local minPass = BALLOON.minHold + BALLOON.fireLead
    if passElapsed < minPass then
        passElapsed = minPass
    end
    if elapsed >= passElapsed - 1e-6 then
        local pick = math.max(1, math.floor((elapsed + 1e-6) * 1000))
        if fireMini(round, st.n, pick) then
            m.sent = true
            S.status = string.format("balloon pass %dms (air %.1f rate %.2f)", pick, total, rate)
        end
    end
end

local function handlePlug(now, round, st, seatPart)
    if st.k ~= "play" or not seatPart then
        return
    end
    local pickAt = tonumber(st.pickAt) or 0
    if now < pickAt then
        return
    end
    local m = miniState("plug")
    local token = tostring(round) .. ":" .. tostring(st.n) .. ":" .. tostring(st.try or 0) .. ":" .. tostring(pickAt)
    if m.token ~= token then
        m.token = token
        m.lastHole = {}
    end
    local mask = tonumber(seatPart:GetAttribute("PlugOpen")) or 0
    if mask <= 0 then
        return
    end
    local elapsedMs = math.floor((now - pickAt) * 1000)
    local pickBase = elapsedMs * 10
    for hole = 1, 8 do
        if bitHas(mask, hole) then
            local last = m.lastHole[hole] or -1
            if now >= last then
                if fireMini(round, st.n, pickBase + hole) then
                    -- Config.Minis.plug.minGap = 0.05; retry just above it.
                    m.lastHole[hole] = now + 0.06
                    S.status = string.format("plug hole %d", hole)
                end
            end
        end
    end
end

local function lineTargetAt(st, t)
    local base = tonumber(st.line) or 0.5
    local mv = st.mv
    if type(mv) == "table" then
        local a = tonumber(mv.a) or 0
        local p = tonumber(mv.p) or 0
        local f = tonumber(mv.f) or 0
        local pickAt = tonumber(st.pickAt) or 0
        if p ~= 0 then
            return base + a * math.sin((t - pickAt) * 2 * math.pi / p + f)
        end
    end
    return base
end

local function handleLine(now, round, st)
    if st.k ~= "play" then
        return
    end
    local pickAt = tonumber(st.pickAt) or 0
    if now < pickAt then
        return
    end
    local ends = tonumber(st.ends) or (pickAt + LINE_MAX_HOLD)
    local glassId = tostring(st.glass or "tumbler")
    local rate = tonumber(st.rate) or 0.3
    local m = miniState("line")
    local token = tostring(round) .. ":" .. tostring(st.n) .. ":" .. tostring(st.try or 0) .. ":" .. tostring(pickAt) .. ":" .. glassId
    if m.token ~= token then
        m.token = token
        m.pressed = false
        m.released = false
        m.a = 0
        m.b = 0
        m.releaseAt = 0
        m.maxMs = 0
    end
    if m.released then
        return
    end
    if not m.pressed then
        local a = math.max(0, math.floor((now - pickAt) * 1000))
        if fireMini(round, st.n, a) then
            m.pressed = true
            m.a = a
            local maxMs = LINE_MAX_HOLD * 1000
            local endsMs = (ends - pickAt) * 1000
            if endsMs < maxMs then
                maxMs = math.max(a, endsMs)
            end
            maxMs = math.floor(math.max(a, maxMs))
            m.maxMs = maxMs
            local function gapAt(bMs)
                local d = (bMs - a) / 1000 - LINE_VOL_DELAY
                local vol = math.max(0, d) * rate
                local h = glassHAt(glassId, clamp(vol, 0, 1))
                return h - lineTargetAt(st, pickAt + bMs / 1000)
            end
            local scanStart = a + math.floor(LINE_VOL_DELAY * 1000)
            if scanStart > maxMs then
                scanStart = maxMs
            end
            local solved = maxMs
            local prevMs = scanStart
            local prevGap = gapAt(prevMs)
            if prevGap >= 0 then
                solved = prevMs
            else
                local ms = prevMs + 20
                while ms <= maxMs do
                    local g = gapAt(ms)
                    if g >= 0 then
                        local lo = prevMs
                        local hi = ms
                        for _ = 1, 14 do
                            local mid = (lo + hi) / 2
                            if gapAt(mid) >= 0 then
                                hi = mid
                            else
                                lo = mid
                            end
                        end
                        solved = hi
                        break
                    end
                    prevMs = ms
                    prevGap = g
                    ms = ms + 20
                end
            end
            m.b = math.floor(clamp(solved, a, maxMs))
            m.releaseAt = pickAt + m.b / 1000
            S.status = string.format("line press a=%d release=%dms", m.a, m.b)
        end
        return
    end
    if now >= m.releaseAt - 1e-9 or now >= ends then
        -- Send the solved release millisecond exactly. The client computes
        -- elapsed on its own clock; echoing m.b keeps the server's judged
        -- release on the solved point instead of the tick that noticed it.
        local b = m.b
        local value = 100000 * (m.a + 1) + b
        if fireMini(round, st.n, value) then
            m.released = true
            S.status = string.format("line release a=%d b=%d", m.a, b)
        end
    end
end

local MINI_HANDLERS = {
    pump = function(now, round, st)
        handlePump(now, round, st)
    end,
    penguin = function(now, round, st, mySeatId)
        handlePenguin(now, round, st, mySeatId)
    end,
    cups = function(now, round, st, mySeatId)
        handleCups(now, round, st, mySeatId)
    end,
    roulette = function(now, round, st, mySeatId)
        handleRoulette(now, round, st, mySeatId)
    end,
    color = function(now, round, st)
        handleColor(now, round, st)
    end,
    splash = function(now, round, st)
        handleSplash(now, round, st)
    end,
    balloon = function(now, round, st, mySeatId)
        handleBalloon(now, round, st, mySeatId)
    end,
    plug = function(now, round, st, mySeatId, seatPart)
        handlePlug(now, round, st, seatPart)
    end,
    line = function(now, round, st)
        handleLine(now, round, st)
    end,
}

-- ---------------------------------------------------------------- slap

local function slapCursorAt(t)
    if t <= 0 then
        return 0
    end
    local speed = SLAP.speed0
    local n = t
    local count = 0
    while count < 400 do
        local q = 1 / speed
        if n < q then
            local u = n / q
            if count % 2 == 0 then
                return u
            end
            return 1 - u
        end
        n = n - q
        speed = speed * 1.15
        count = count + 1
    end
    return 0
end

local function slapZone(cursor)
    for _, z in ipairs(SLAP.zones) do
        if cursor <= z.to then
            return z
        end
    end
    return SLAP.zones[#SLAP.zones]
end

local function handleSlap(now, model, round, phase, seatId)
    local sl = S.slap
    if not S.slapEnabled then
        sl.label = "off"
        return
    end
    if phase ~= "Slap" then
        sl.label = "waiting"
        return
    end
    local info = decode(model:GetAttribute("Slap"))
    if type(info) ~= "table" then
        sl.label = "waiting for Slap info"
        return
    end
    if not seatId or info.by ~= seatId then
        sl.label = "watching"
        return
    end
    local aim = tonumber(info.aim)
    local ends = tonumber(info.ends)
    if not aim or not ends or ends <= aim then
        sl.label = "bad slap window"
        return
    end
    local key = tostring(info.at) .. ":" .. tostring(info.round or round)
    if sl.key ~= key then
        sl.key = key
        sl.firedKey = nil
        local target = tonumber(S.slapTarget) or SLAP.defaultTarget
        if target < SLAP.minTarget then
            target = SLAP.minTarget
        end
        if target > SLAP.maxTarget then
            target = SLAP.maxTarget
        end
        local pressAt = aim + target / SLAP.speed0
        if pressAt > ends then
            pressAt = ends
        end
        sl.pressAt = pressAt
        sl.target = target
        sl.label = string.format("armed %.3f", target)
    end
    local pressAt = sl.pressAt
    if not pressAt then
        return
    end
    if now > ends + 0.1 then
        sl.label = "missed"
        return
    end
    if now < pressAt - SLAP.fireLead then
        sl.label = string.format("armed %.2fs", pressAt - now)
        return
    end
    if sl.firedKey == key then
        return
    end
    local cursor = slapCursorAt(pressAt - aim)
    local zone = slapZone(cursor)
    if fireAction("slap", tonumber(info.round) or round, pressAt) then
        -- Mark fired only after a successful send so a failed fire retries
        -- inside the remaining window.
        sl.firedKey = key
        sl.count = sl.count + 1
        sl.lastZone = zone.name
        sl.lastCursor = cursor
        sl.lastPressAt = pressAt
        sl.lastError = nil
        sl.label = string.format("%s %.3f", zone.name, cursor)
        S.status = string.format("slap %s cursor=%.3f", zone.name, cursor)
    else
        sl.lastError = "fire failed"
        sl.label = "fire failed"
    end
end

local function setSlapEnabled(v)
    S.slapEnabled = v and true or false
    API.slapEnabled = S.slapEnabled
end

-- ---------------------------------------------------------------- tick

local lastUiAt = 0
local uiRefresh = nil

local function tick()
    if API.destroyed then
        return
    end
    local now = serverNow()
    local model, seatId, seatPart = findMyTable()
    S.duel = model
    S.seatId = seatId
    S.seatPart = seatPart

    if not resolveAction() then
        S.status = "Action remote not found (ReplicatedStorage.PourShared.Remotes.Action)"
        return
    end
    if not model then
        S.status = "waiting for PourDuel table"
        return
    end

    local round = tonumber(model:GetAttribute("Round")) or 0
    local phase = tostring(model:GetAttribute("Phase") or "Idle")

    -- Auto Slap runs on its own toggle, independent of the Auto Farm master.
    handleSlap(now, model, round, phase, seatId)

    -- Finish a pending pour stop even if the panel was toggled off mid-hold.
    local p = S.pour
    if p.holding then
        if phase == "Turn" and tonumber(model:GetAttribute("TurnNo")) == p.turnNo and tonumber(model:GetAttribute("Round")) == p.round then
            if now >= p.stopAt then
                if fireAction("stop", p.round, p.turnNo, p.stopArg) then
                    S.status = string.format("stop pour %s/%s %.3fs", tostring(p.round), tostring(p.turnNo), p.stopArg)
                end
                p.holding = false
                p.label = "held"
            else
                S.status = string.format("holding pour %.2fs left", p.stopAt - now)
            end
        else
            -- Round ended early (spill/override): drop the stale stop.
            p.holding = false
            p.label = ""
            p.key = nil
        end
        if not S.enabled then
            return
        end
    end

    if not S.enabled then
        S.status = "paused"
        return
    end
    if not seatId then
        S.status = "no seat (sit at a PourDuel table)"
        return
    end

    if phase == "Vote" then
        handleVote(now, model, round, seatPart)
        return
    end

    if phase ~= "Turn" then
        p.label = ""
        S.status = string.format("waiting (%s)", phase)
        return
    end

    local miniSt = readMini(model, round)
    if miniSt and knownMini(miniSt.g) and type(MINI_HANDLERS[miniSt.g]) == "function" then
        -- Mini round for the whole table; ignore turn seat.
        MINI_HANDLERS[miniSt.g](now, round, miniSt, seatId, seatPart)
        return
    end

    local modeName = tostring(model:GetAttribute("Mode") or "")
    if knownMini(modeName) then
        -- Mini mode has not published a valid Mini JSON yet for this round.
        S.status = string.format("mini %s waiting for state", modeName)
        return
    end

    local turn = tostring(model:GetAttribute("Turn") or "")
    if turn ~= seatId then
        S.status = string.format("round %s turn %s (%s)", tostring(round), turn, tostring(model:GetAttribute("Mode") or "pour"))
        return
    end
    local turnNo = tonumber(model:GetAttribute("TurnNo")) or 0
    local turnAt = tonumber(model:GetAttribute("TurnAt")) or 0
    handlePour(now, model, round, turnNo, turnAt, seatPart)
end

local function updateUi(now)
    if type(uiRefresh) == "function" then
        if now - lastUiAt >= 0.2 then
            lastUiAt = now
            pcall(uiRefresh)
        end
    end
end

-- ---------------------------------------------------------------- UI

local LIB_URL = "https://raw.githubusercontent.com/kirty65/gui-library/main/gui_library.lua"
local LIB_URL_FALLBACK = "https://cdn.jsdelivr.net/gh/kirty65/gui-library@main/gui_library.lua"

local ui = {
    Library = nil,
    statusInfo = nil,
    sentInfo = nil,
    slapInfo = nil,
    slapPressInfo = nil,
    slapCountInfo = nil,
    farmToggle = nil,
    slapToggle = nil,
}

local function loadLibrary()
    for _, url in ipairs({ LIB_URL, LIB_URL_FALLBACK }) do
        local ok, res = pcall(function()
            local fn = loadstring(game:HttpGet(url))
            if type(fn) ~= "function" then
                error("loadstring returned " .. type(fn))
            end
            return fn()
        end)
        if ok and type(res) == "table" and type(res.CreateWindow) == "function" then
            return res
        end
    end
    return nil
end

local function setEnabled(v)
    S.enabled = v and true or false
    API.enabled = S.enabled
    if ui.farmToggle and ui.farmToggle.Value ~= S.enabled then
        pcall(function()
            ui.farmToggle:SetValue(S.enabled)
        end)
    end
end
API.setEnabled = setEnabled

local function setSlapEnabled(v)
    S.slapEnabled = v and true or false
    API.slapEnabled = S.slapEnabled
    if ui.slapToggle and ui.slapToggle.Value ~= S.slapEnabled then
        pcall(function()
            ui.slapToggle:SetValue(S.slapEnabled)
        end)
    end
end
API.setSlapEnabled = setSlapEnabled

local function setSlapTarget(v)
    local t = tonumber(v) or SLAP.defaultTarget
    if t < SLAP.minTarget then
        t = SLAP.minTarget
    end
    if t > SLAP.maxTarget then
        t = SLAP.maxTarget
    end
    S.slapTarget = t
    -- re-arm the current/next slap with the new target
    S.slap.key = nil
    S.slap.firedKey = nil
end
API.setSlapTarget = setSlapTarget

local function buildUi()
    local ok, err = pcall(function()
        local Library = loadLibrary()
        if not Library then
            warn("[WaterMiniAutoFarm] gui-library failed to load (raw + jsDelivr both failed)")
            return
        end
        ui.Library = Library
        pcall(function()
            Library:SetTheme("Sky")
        end)

        local Window = Library:CreateWindow({
            Title = "Water Mini Auto Farm",
            Author = "by kirty65  -  v5",
            Icon = "~",
            Footer = "RightShift to hide  -  Water Minigames! auto farm + Auto Slap",
            Size = UDim2.fromOffset(720, 520),
            AutoShow = true,
        })

        -- Farm tab ---------------------------------------------------------------------------------
        local farmTab = Window:AddTab("Farm")
        local farmG = farmTab:AddGroupbox({ Name = "Auto Farm", Side = "Left" })
        local slapG = farmTab:AddGroupbox({ Name = "Auto Slap", Side = "Right" })

        ui.farmToggle = farmG:AddToggle("AutoFarm", {
            Text = "Auto Farm (master)",
            Default = S.enabled == true,
        })
        ui.farmToggle:OnChanged(function(v)
            setEnabled(v == true)
        end)
        farmG:AddInfo({
            Title = "Modes",
            Text = "Vote, pour/sink, and all 9 minis: pump, line, color, splash, balloon, plug, penguin, cups, roulette.",
        })

        ui.slapToggle = slapG:AddToggle("AutoSlap", {
            Text = "Auto Slap (best ULTRA)",
            Default = S.slapEnabled == true,
        })
        ui.slapToggle:OnChanged(function(v)
            setSlapEnabled(v == true)
        end)

        local targetSlider = slapG:AddSlider("SlapTarget", {
            Text = "Target cursor power",
            Default = S.slapTarget,
            Min = SLAP.minTarget,
            Max = SLAP.maxTarget,
            Rounding = 3,
        })
        targetSlider:OnChanged(function(v)
            setSlapTarget(v)
        end)
        slapG:AddInfo({
            Title = "ULTRA window: 0.975 - 1.000 (37 dmg)",
            Text = "Fires on its own switch even when Auto Farm is off. Default 0.990 sits inside ULTRA with margin on both sides; the sent timestamp is computed from the game's 0.92 speed constant.",
        })

        -- Status tab -------------------------------------------------------------------------------
        local statusTab = Window:AddTab("Status")
        local liveG = statusTab:AddGroupbox({ Name = "Live Status", Side = "Left" })
        ui.statusInfo = liveG:AddInfo({ Title = "State", Text = S.status })
        ui.sentInfo = liveG:AddInfo({ Title = "Sends", Text = tostring(S.sent) })

        local slapStatusG = statusTab:AddGroupbox({ Name = "Auto Slap", Side = "Right" })
        ui.slapInfo = slapStatusG:AddInfo({ Title = "Last Slap", Text = "-" })
        ui.slapPressInfo = slapStatusG:AddInfo({ Title = "Press Timing", Text = "-" })
        ui.slapCountInfo = slapStatusG:AddInfo({ Title = "Slaps", Text = "0" })

        -- Info tab ---------------------------------------------------------------------------------
        local infoTab = Window:AddTab("Info")
        local howG = infoTab:AddGroupbox({ Name = "How it works", Side = "Left" })
        howG:AddLabel({
            Text = "Auto Farm reads the PourDuel attributes and fires the real Action remote: vote, start, stop, mini.",
            DoesWrap = true,
        })
        howG:AddLabel({
            Text = "Auto Slap reads the Slap attribute, waits for the slap phase on your seat, and sends Action:FireServer(\"slap\", Round, pressAt) where pressAt = aim + target / 0.92. The server computes the cursor from that value, so it lands on the chosen ULTRA power regardless of frame timing.",
            DoesWrap = true,
        })

        local ctrlG = infoTab:AddGroupbox({ Name = "Controls", Side = "Right" })
        ctrlG:AddLabel({
            Text = "RightShift toggles the menu. Change it under Settings > Controls.",
            DoesWrap = true,
        })
        ctrlG:AddLabel({
            Text = "Auto Slap has its own toggle and keeps working while Auto Farm is paused.",
            DoesWrap = true,
        })
        ctrlG:AddLabel({
            Text = "Themes, Hide window, Center and Destroy GUI live in the built-in Settings tab.",
            DoesWrap = true,
        })

        uiRefresh = function()
            if ui.statusInfo then
                ui.statusInfo:SetText(S.status)
            end
            if ui.sentInfo then
                ui.sentInfo:SetText(tostring(S.sent))
            end
            if ui.slapInfo then
                local sl = S.slap
                if sl.lastPressAt then
                    ui.slapInfo:SetText(string.format("%s  cursor %.3f  (%.0f dmg)", sl.lastZone, sl.lastCursor, (slapZone(sl.lastCursor).dmg)))
                else
                    ui.slapInfo:SetText(sl.label or "-")
                end
            end
            if ui.slapPressInfo then
                local sl = S.slap
                if sl.lastPressAt then
                    ui.slapPressInfo:SetText(string.format("pressAt %.4f", sl.lastPressAt))
                else
                    ui.slapPressInfo:SetText(sl.label or "-")
                end
            end
            if ui.slapCountInfo then
                ui.slapCountInfo:SetText(tostring(S.slap.count))
            end
        end

        Library:OnUnload(function()
            API.destroy()
        end)

        local okNotify, errNotify = pcall(function()
            Library:Notify({
                Title = "Water Mini Auto Farm",
                Description = "v5 loaded - random vote, exact mini timing, adaptive balloon pass, ULTRA Auto Slap. RightShift toggles.",
                Time = 4,
            })
        end)
        if not okNotify then
            warn("[WaterMiniAutoFarm] notify failed: " .. tostring(errNotify))
        end
    end)
    if not ok then
        warn("[WaterMiniAutoFarm] UI failed: " .. tostring(err))
    end
end

-- ---------------------------------------------------------------- boot

API.tick = tick
API.state = S
API.setEnabled = setEnabled
API.setSlapEnabled = setSlapEnabled
API.setSlapTarget = setSlapTarget
API.slapEnabled = S.slapEnabled
API._test = {
    PumpMath = PumpMath,
    IceMath = IceMath,
    glassHAt = glassHAt,
    glassVolumes = glassVolumes,
    glassDefs = GLASS_DEFS,
    simulatePour = simulatePour,
    planPour = planPour,
    finalSlots = finalSlots,
    penguinSafeTile = penguinSafeTile,
    slapCursorAt = slapCursorAt,
    slapZone = slapZone,
    SLAP = SLAP,
}

local manual = ENV.WATER_MINI_AUTOFARM_MANUAL == true

function API.destroy()
    if API.destroyed then
        return
    end
    API.destroyed = true
    local lib = ui.Library
    ui.Library = nil
    if lib then
        pcall(function()
            lib:Unload()
        end)
    end
end

ENV.WaterMiniAutoFarm = API

if not manual then
    buildUi()
    task.spawn(function()
        while not API.destroyed do
            local ok, err = pcall(tick)
            if not ok then
                S.status = "tick error: " .. tostring(err)
            end
            updateUi(serverNow())
            task.wait(0.012)
        end
    end)
end

return API
