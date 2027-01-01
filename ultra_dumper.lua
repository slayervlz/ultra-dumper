--[[
    Ultra Dumper v2.0.0
    Dex-style game explorer + deep script dumper + remote spy + auto-farm script maker.

    Tabs:
      Explorer   - lazy instance tree, search (name/class/attr), inspector, attributes, tags, copy path/Lua path, teleport
      Scripts    - scan every LuaSourceContainer, dump per-script files + bytecode + scripts_index.txt + all_scripts.txt
      Remotes    - remote inventory + remote spy (namecall hook), click a call to copy a runnable snippet
      Scanner    - scan engine config, full scan, delta watcher, limits, live stats
      Auto Maker - keyword-scored remote picks, one click emits a standalone auto-farm starter script
      Dump       - full dump, tree, properties, assets, remotes (txt + json), spy log, report, capabilities
      Settings   - executor capability readout, output path, unload

    Syntax: plain Lua 5.3 / Luau compatible source. No external dependencies, single file.
    Output: UltraDumper/<placeId>/... and UltraDumper/config.json (when writefile exists)
]]

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local HttpService = game:GetService("HttpService")

local SCRIPT_VERSION = "2.0.0"
local TOGGLE_KEY = Enum.KeyCode.RightShift
local OUTPUT_ROOT = "UltraDumper"

-- Runtime tunables. Persistent copy lives in UltraDumper/config.json.
-- Every cap here is enforced on both the scan side and the dump side.
local Config = {
    fastScan = true,
    includeDetached = true,
    storeBytecode = true,
    maxVisited = 800000,
    maxDepth = 128,
    detachedLimit = 5000,
    snapshotTtl = 4,
    maxScriptBytes = 4 * 1024 * 1024,
    maxScriptCache = 64 * 1024 * 1024,
    maxAllScriptsBytes = 64 * 1024 * 1024,
    maxBytecodeBytes = 2 * 1024 * 1024,
    maxTreeNodes = 500000,
    maxTreeText = 64 * 1024 * 1024,
    maxPropertyRows = 250000,
    maxPropertyText = 64 * 1024 * 1024,
    maxAssetRefs = 250000,
    maxSpyCalls = 2000,
    maxArgsString = 8000,
    maxTableItems = 64,
    maxArgsDepth = 10,
    maxPreview = 250000,
    maxTreeRows = 1200,
    maxSearchRows = 1500,
    watchInterval = 8,
}

Config.BOUNDS = {
    fastScan = { "bool" },
    includeDetached = { "bool" },
    storeBytecode = { "bool" },
    maxVisited = { 1000, 5000000, true },
    maxDepth = { 4, 1024, true },
    detachedLimit = { 0, 100000, true },
    snapshotTtl = { 0, 120, false },
    maxScriptBytes = { 4096, 32 * 1024 * 1024, true },
    maxScriptCache = { 1024 * 1024, 512 * 1024 * 1024, true },
    maxAllScriptsBytes = { 1024 * 1024, 512 * 1024 * 1024, true },
    maxBytecodeBytes = { 4096, 32 * 1024 * 1024, true },
    maxTreeNodes = { 1000, 5000000, true },
    maxTreeText = { 1024 * 1024, 512 * 1024 * 1024, true },
    maxPropertyRows = { 1000, 5000000, true },
    maxPropertyText = { 1024 * 1024, 512 * 1024 * 1024, true },
    maxAssetRefs = { 1000, 5000000, true },
    maxSpyCalls = { 100, 20000, true },
    maxArgsString = { 200, 100000, true },
    maxTableItems = { 4, 512, true },
    maxArgsDepth = { 1, 24, true },
    maxPreview = { 5000, 2000000, true },
    maxTreeRows = { 100, 5000, true },
    maxSearchRows = { 50, 10000, true },
    watchInterval = { 1, 300, false },
}

function Config.set(key, value)
    local spec = Config.BOUNDS[key]
    if not spec then return false end
    if spec[1] == "bool" then
        if type(value) == "string" then
            local v = string.lower(value)
            value = (v == "1" or v == "true" or v == "on" or v == "yes")
        else
            value = value == true or value == 1
        end
        Config[key] = value
        return true
    end
    local n = tonumber(value)
    if not n or n ~= n then return false end
    if spec[3] then n = math.floor(n) end
    if n < spec[1] then n = spec[1] end
    if n > spec[2] then n = spec[2] end
    Config[key] = n
    return true
end

function Config.apply(tbl)
    if type(tbl) ~= "table" then return 0 end
    local applied = 0
    for k, v in pairs(tbl) do
        if Config.BOUNDS[k] and Config.set(k, v) then
            applied = applied + 1
        end
    end
    return applied
end

function Config.text()
    return table.concat({
        "Ultra Dumper v" .. SCRIPT_VERSION .. " config",
        "fastScan=" .. tostring(Config.fastScan) .. "  includeDetached=" .. tostring(Config.includeDetached)
            .. "  storeBytecode=" .. tostring(Config.storeBytecode),
        "maxVisited=" .. Config.maxVisited .. "  maxDepth=" .. Config.maxDepth
            .. "  detachedLimit=" .. Config.detachedLimit .. "  snapshotTtl=" .. Config.snapshotTtl .. "s",
        "script cap=" .. Config.maxScriptBytes .. "  cache=" .. Config.maxScriptCache
            .. "  all_scripts=" .. Config.maxAllScriptsBytes .. "  bytecode=" .. Config.maxBytecodeBytes,
        "tree nodes=" .. Config.maxTreeNodes .. "  tree text=" .. Config.maxTreeText,
        "property rows=" .. Config.maxPropertyRows .. "  property text=" .. Config.maxPropertyText
            .. "  asset refs=" .. Config.maxAssetRefs,
        "spy calls=" .. Config.maxSpyCalls .. "  args=" .. Config.maxArgsString
            .. "  table items=" .. Config.maxTableItems .. "  args depth=" .. Config.maxArgsDepth,
        "preview=" .. Config.maxPreview .. "  tree rows=" .. Config.maxTreeRows .. "  search rows=" .. Config.maxSearchRows
            .. "  watch=" .. Config.watchInterval .. "s",
    }, "\n")
end

local MAX_SELECTED_REMOTES = 25
local MAX_AUTO_SELECTED_REMOTES = 12
local AUTO_SELECT_MIN_SCORE = 3
local MAX_MAKER_ROWS = 80

local T = {}
local FS = {}
local Cap = {}
local Scan = {}
local Scripts = {}
local Dump = {}
local Remotes = {}
local Spy = {}
local Maker = {}
local UI = {}
local Explorer = {}

local TYPE_OF = typeof or type
local LOCAL_PLAYER = Players.LocalPlayer
local ENV = (type(getgenv) == "function" and select(2, pcall(getgenv))) or _G
if type(ENV) ~= "table" then
    ENV = _G
end
local ALIVE = true

-- ---------------------------------------------------------------- helpers

function T.clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

function T.rtype(v)
    local ok, res = pcall(TYPE_OF, v)
    if ok then return res end
    return type(v)
end

function T.fmtNum(n)
    n = tonumber(n) or 0
    if n ~= n or n == math.huge or n == -math.huge then
        return "0"
    end
    if math.floor(n) == n and math.abs(n) < 1e15 then
        return tostring(math.floor(n))
    end
    local s = string.format("%.6g", n)
    if s == "-0" then s = "0" end
    return s
end

function T.luaQuote(str)
    local s = tostring(str)
    s = string.gsub(s, "\\", "\\\\")
    s = string.gsub(s, "\"", "\\\"")
    s = string.gsub(s, "\n", "\\n")
    s = string.gsub(s, "\r", "\\r")
    s = string.gsub(s, "\t", "\\t")
    s = string.gsub(s, "[%c]", function(c)
        return string.format("\\%03d", string.byte(c))
    end)
    return "\"" .. s .. "\""
end

function T.fullName(inst)
    if inst == game then return "game" end
    local ok, res = pcall(function()
        return inst:GetFullName()
    end)
    if ok and type(res) == "string" and res ~= "" then
        return res
    end
    return tostring(inst)
end

function T.className(inst)
    local ok, res = pcall(function()
        return inst.ClassName
    end)
    if ok then return tostring(res) end
    return "Instance"
end

function T.safeName(inst)
    local ok, res = pcall(function()
        return inst.Name
    end)
    if ok then return tostring(res) end
    return "?"
end

function T.hasTagged(inst, className)
    local ok, res = pcall(function()
        return inst:IsA(className)
    end)
    return ok and res == true
end

function T.pathSegments(inst)
    if not inst or inst == game then return {} end
    local chain = {}
    local node = inst
    local guard = 0
    while node and node ~= game and guard < 2000 do
        chain[#chain + 1] = T.safeName(node)
        local ok, parent = pcall(function()
            return node.Parent
        end)
        if not ok then break end
        node = parent
        guard = guard + 1
    end
    local out = {}
    for i = #chain, 1, -1 do
        out[#out + 1] = chain[i]
    end
    return out
end

function T.luaInstancePath(inst)
    if not inst or inst == game then return "game" end
    local out = "game"
    for _, part in ipairs(T.pathSegments(inst)) do
        if string.match(part, "^[%a_][%w_]*$") then
            out = out .. "." .. part
        else
            out = out .. ":FindFirstChild(" .. T.luaQuote(part) .. ")"
        end
    end
    return out
end

function T.packArgs(...)
    return { n = select("#", ...), ... }
end

-- Sampled FNV-style hash: fast on multi-megabyte sources, good enough to spot
-- identical script copies without walking every byte.
function T.hashString(s)
    s = tostring(s or "")
    local len = #s
    local h = 5381
    local function mix(byte)
        h = (h * 33 + byte) % 4294967296
    end
    local head = math.min(len, 4096)
    for i = 1, head do mix(string.byte(s, i)) end
    if len > head then
        local mid = math.floor(len / 2) - 2048
        if mid < 1 then mid = 1 end
        local midEnd = math.min(mid + 4095, len)
        for i = mid, midEnd do mix(string.byte(s, i)) end
        for i = math.max(1, len - 4095), len do mix(string.byte(s, i)) end
    end
    mix(len % 251)
    -- Manual hex: %x errors when h lands on a float subtype (Lua 5.3 semantics).
    local digits = "0123456789abcdef"
    local out = {}
    local n = h % 4294967296
    for i = 8, 1, -1 do
        local d = n % 16
        out[i] = string.sub(digits, d + 1, d + 1)
        n = (n - d) / 16
    end
    return table.concat(out)
end

function T.escapeField(s, maxLen)
    s = tostring(s or "")
    s = string.gsub(s, "\\", "\\\\")
    s = string.gsub(s, "\t", "\\t")
    s = string.gsub(s, "\n", "\\n")
    s = string.gsub(s, "\r", "\\r")
    if maxLen and #s > maxLen then
        s = string.sub(s, 1, maxLen) .. "..."
    end
    return s
end

function T.luaValue(v, depth, seen)
    depth = depth or 0
    seen = seen or {}
    local t = T.rtype(v)
    if t == "nil" then return "nil" end
    if t == "boolean" then return tostring(v) end
    if t == "number" then return T.fmtNum(v) end
    if t == "string" then
        if #v > 600 then
            return T.luaQuote(string.sub(v, 1, 600))
        end
        return T.luaQuote(v)
    end
    if depth > Config.maxArgsDepth then
        return "nil --[[max depth]]"
    end
    if t == "Instance" then
        local ok, res = pcall(T.luaInstancePath, v)
        if ok then return res end
        return "nil"
    end
    if t == "Vector3" then
        local ok, res = pcall(function()
            return string.format("Vector3.new(%s, %s, %s)", T.fmtNum(v.X), T.fmtNum(v.Y), T.fmtNum(v.Z))
        end)
        if ok then return res end
    elseif t == "Vector2" then
        local ok, res = pcall(function()
            return string.format("Vector2.new(%s, %s)", T.fmtNum(v.X), T.fmtNum(v.Y))
        end)
        if ok then return res end
    elseif t == "Vector3int16" or t == "Vector2int16" then
        local ok, res = pcall(function()
            return string.format("%s.new(%s, %s%s)", t, T.fmtNum(v.X), T.fmtNum(v.Y),
                t == "Vector3int16" and (", " .. T.fmtNum(v.Z)) or "")
        end)
        if ok then return res end
    elseif t == "CFrame" then
        local ok, comps = pcall(function()
            return { v:GetComponents() }
        end)
        if ok and type(comps) == "table" and #comps >= 12 then
            local nums = {}
            for i = 1, 12 do
                nums[i] = T.fmtNum(comps[i])
            end
            return "CFrame.new(" .. table.concat(nums, ", ") .. ")"
        end
    elseif t == "Color3" then
        local ok, res = pcall(function()
            return string.format("Color3.fromRGB(%d, %d, %d)",
                math.floor(v.R * 255 + 0.5), math.floor(v.G * 255 + 0.5), math.floor(v.B * 255 + 0.5))
        end)
        if ok then return res end
    elseif t == "BrickColor" then
        local ok, res = pcall(function()
            return "BrickColor.new(" .. T.fmtNum(v.Number) .. ")"
        end)
        if ok then return res end
    elseif t == "UDim" then
        local ok, res = pcall(function()
            return string.format("UDim.new(%s, %s)", T.fmtNum(v.Scale), T.fmtNum(v.Offset))
        end)
        if ok then return res end
    elseif t == "UDim2" then
        local ok, res = pcall(function()
            return string.format("UDim2.new(%s, %s, %s, %s)",
                T.fmtNum(v.X.Scale), T.fmtNum(v.X.Offset), T.fmtNum(v.Y.Scale), T.fmtNum(v.Y.Offset))
        end)
        if ok then return res end
    elseif t == "Ray" then
        local ok, res = pcall(function()
            return "Ray.new(" .. T.luaValue(v.Origin, depth + 1, seen) .. ", " .. T.luaValue(v.Direction, depth + 1, seen) .. ")"
        end)
        if ok then return res end
    elseif t == "NumberRange" then
        local ok, res = pcall(function()
            return string.format("NumberRange.new(%s, %s)", T.fmtNum(v.Min), T.fmtNum(v.Max))
        end)
        if ok then return res end
    elseif t == "Rect" then
        local ok, res = pcall(function()
            return "Rect.new(" .. T.luaValue(v.Min, depth + 1, seen) .. ", " .. T.luaValue(v.Max, depth + 1, seen) .. ")"
        end)
        if ok then return res end
    elseif t == "NumberSequence" then
        local ok, res = pcall(function()
            local kp = v.Keypoints
            if #kp == 0 then return "NumberSequence.new(0)" end
            return string.format("NumberSequence.new(%s, %s)", T.fmtNum(kp[1].Value), T.fmtNum(kp[#kp].Value))
        end)
        if ok then return res end
    elseif t == "ColorSequence" then
        local ok, res = pcall(function()
            local kp = v.Keypoints
            if #kp == 0 then return "ColorSequence.new(Color3.new(1, 1, 1))" end
            return "ColorSequence.new(" .. T.luaValue(kp[1].Value, depth + 1, seen) .. ")"
        end)
        if ok then return res end
    elseif t == "EnumItem" then
        local ok, res = pcall(function()
            local s = tostring(v)
            if string.match(s, "^Enum%.") then return s end
            return "Enum." .. s
        end)
        if ok then return res end
    elseif t == "TweenInfo" then
        local ok, res = pcall(function()
            return "TweenInfo.new()"
        end)
        if ok then return res end
    elseif t == "table" then
        if seen[v] then
            return "nil --[[cycle]]"
        end
        seen[v] = true
        local parts = {}
        local count = 0
        local arrayOk = true
        local maxIndex = 0
        local total = 0
        for k, val in pairs(v) do
            total = total + 1
            if type(k) ~= "number" or k < 1 or math.floor(k) ~= k then
                arrayOk = false
            else
                if k > maxIndex then maxIndex = k end
            end
            if total > Config.maxTableItems then
                arrayOk = false
                break
            end
        end
        if arrayOk and maxIndex == total then
            for i = 1, maxIndex do
                local val = v[i]
                parts[#parts + 1] = T.luaValue(val, depth + 1, seen)
            end
            seen[v] = nil
            return "{" .. table.concat(parts, ", ") .. "}"
        else
            for k, val in pairs(v) do
                count = count + 1
                if count > Config.maxTableItems then
                    parts[#parts + 1] = "... --[[more]]"
                    break
                end
                local keyCode
                local kt = type(k)
                if kt == "string" then
                    keyCode = string.match(k, "^[%a_][%w_]*$") and k or ("[" .. T.luaQuote(k) .. "]")
                elseif kt == "number" or kt == "boolean" then
                    keyCode = "[" .. T.luaValue(k, depth + 1, seen) .. "]"
                else
                    keyCode = "[tostring]"
                end
                parts[#parts + 1] = keyCode .. " = " .. T.luaValue(val, depth + 1, seen)
            end
        end
        seen[v] = nil
        return "{" .. table.concat(parts, ", ") .. "}"
    end
    return "nil --[[unsupported " .. tostring(t) .. "]]"
end

function T.serializeArgsPacked(packed)
    local parts = {}
    local seen = {}
    local total = 0
    local complete = true
    local n = packed.n or 0
    for i = 1, n do
        local ok, s = pcall(T.luaValue, packed[i], 0, seen)
        if not ok then
            s = "nil --[[error]]"
            complete = false
        end
        if #s > 800 then
            complete = false
            s = "nil --[[oversize arg skipped]]"
        end
        if total + #s > Config.maxArgsString then
            complete = false
            break
        end
        parts[#parts + 1] = s
        total = total + #s + 2
    end
    return table.concat(parts, ", "), complete
end

function T.sanitizeName(s)
    s = tostring(s or "script")
    s = string.gsub(s, "[^%w%._%-]", "_")
    if #s > 160 then
        s = string.sub(s, 1, 160)
    end
    return s
end

function T.shortText(s, maxLen)
    s = tostring(s or "")
    if #s <= maxLen then return s end
    return "..." .. string.sub(s, #s - maxLen + 4)
end

function T.timestamp()
    return os.date("%Y-%m-%d %H:%M:%S")
end

function T.clock()
    return os.date("%H:%M:%S")
end

function T.executorName()
    if type(identifyexecutor) == "function" then
        local ok, a, b = pcall(identifyexecutor)
        if ok then
            local name = tostring(a or "unknown")
            if b then
                name = name .. " " .. tostring(b)
            end
            return name
        end
    end
    return "unknown"
end

function T.placeId()
    local ok, res = pcall(function() return game.PlaceId end)
    if ok and res then return tostring(res) end
    return "0"
end

function T.copy(text, label)
    text = tostring(text or "")
    if type(setclipboard) == "function" then
        local ok = pcall(setclipboard, text)
        if ok then
            UI.notify("Copied", label or (tostring(#text) .. " chars copied to clipboard"), "ok")
            return true
        end
    end
    UI.notify("Clipboard unavailable", "Executor has no setclipboard", "error")
    return false
end


-- ---------------------------------------------------------------- capabilities + filesystem

Cap.flags = {
    { key = "writefile", test = function() return type(writefile) == "function" end, label = "writefile" },
    { key = "appendfile", test = function() return type(appendfile) == "function" end, label = "appendfile" },
    { key = "readfile", test = function() return type(readfile) == "function" end, label = "readfile" },
    { key = "delfile", test = function() return type(delfile) == "function" end, label = "delfile" },
    { key = "makefolder", test = function() return type(makefolder) == "function" end, label = "makefolder" },
    { key = "isfolder", test = function() return type(isfolder) == "function" end, label = "isfolder" },
    { key = "isfile", test = function() return type(isfile) == "function" end, label = "isfile" },
    { key = "listfiles", test = function() return type(listfiles) == "function" end, label = "listfiles" },
    { key = "decompile", test = function() return type(decompile) == "function" end, label = "decompile" },
    { key = "getscriptbytecode", test = function() return type(getscriptbytecode) == "function" end, label = "getscriptbytecode" },
    { key = "getscripthash", test = function() return type(getscripthash) == "function" end, label = "getscripthash" },
    { key = "getloadedmodules", test = function() return type(getloadedmodules) == "function" end, label = "getloadedmodules" },
    { key = "getrunningscripts", test = function() return type(getrunningscripts) == "function" end, label = "getrunningscripts" },
    { key = "getinstances", test = function() return type(getinstances) == "function" end, label = "getinstances" },
    { key = "getnilinstances", test = function() return type(getnilinstances) == "function" end, label = "getnilinstances" },
    { key = "getconnections", test = function() return type(getconnections) == "function" end, label = "getconnections" },
    { key = "firesignal", test = function() return type(firesignal) == "function" end, label = "firesignal" },
    { key = "fireclickdetector", test = function() return type(fireclickdetector) == "function" end, label = "fireclickdetector" },
    { key = "firetouchinterest", test = function() return type(firetouchinterest) == "function" end, label = "firetouchinterest" },
    { key = "setclipboard", test = function() return type(setclipboard) == "function" end, label = "setclipboard" },
    { key = "hookmetamethod", test = function() return type(hookmetamethod) == "function" end, label = "hookmetamethod" },
    { key = "hookfunction", test = function() return type(hookfunction) == "function" end, label = "hookfunction" },
    { key = "getrawmetatable", test = function() return type(getrawmetatable) == "function" end, label = "getrawmetatable" },
    { key = "setreadonly", test = function() return type(setreadonly) == "function" end, label = "setreadonly" },
    { key = "getnamecallmethod", test = function() return type(getnamecallmethod) == "function" end, label = "getnamecallmethod" },
    { key = "checkcaller", test = function() return type(checkcaller) == "function" end, label = "checkcaller" },
    { key = "newcclosure", test = function() return type(newcclosure) == "function" end, label = "newcclosure" },
    { key = "gethui", test = function() return type(gethui) == "function" end, label = "gethui" },
    { key = "protectgui", test = function() return type(protectgui) == "function" end, label = "protectgui" },
    { key = "getgenv", test = function() return type(getgenv) == "function" end, label = "getgenv" },
    { key = "getrenv", test = function() return type(getrenv) == "function" end, label = "getrenv" },
    { key = "setthreadidentity", test = function() return type(setthreadidentity) == "function" or type(syn) == "table" and type(syn.set_thread_identity) == "function" end, label = "setthreadidentity" },
    { key = "loadstring", test = function() return type(loadstring) == "function" end, label = "loadstring" },
    { key = "getgc", test = function() return type(getgc) == "function" end, label = "getgc" },
    { key = "getupvalues", test = function() return type(getupvalues) == "function" or type(debug) == "table" and type(debug.getupvalues) == "function" end, label = "getupvalues" },
    { key = "getconstants", test = function() return type(getconstants) == "function" or type(debug) == "table" and type(debug.getconstants) == "function" end, label = "getconstants" },
    { key = "getprotos", test = function() return type(getprotos) == "function" end, label = "getprotos" },
    { key = "queue_on_teleport", test = function() return type(queue_on_teleport) == "function" or type(queueonteleport) == "function" end, label = "queue_on_teleport" },
    { key = "setfpscap", test = function() return type(setfpscap) == "function" end, label = "setfpscap" },
    { key = "getcustomasset", test = function() return type(getcustomasset) == "function" end, label = "getcustomasset" },
    { key = "request", test = function()
        if type(request) == "function" then return true end
        if type(http_request) == "function" then return true end
        local ok, syn = pcall(function() return syn end)
        if ok and type(syn) == "table" and type(syn.request) == "function" then return true end
        return false
    end, label = "request" },
}

function Cap.refresh()
    Cap.map = {}
    for _, f in ipairs(Cap.flags) do
        local ok, res = pcall(f.test)
        Cap.map[f.key] = (ok and res == true)
    end
end

Cap.refresh()

function Cap.has(key)
    return Cap.map and Cap.map[key] == true
end

function Cap.count()
    local n = 0
    for _, f in ipairs(Cap.flags) do
        if Cap.has(f.key) then n = n + 1 end
    end
    return n, #Cap.flags
end

function Cap.text()
    local lines = {}
    local n, total = Cap.count()
    lines[#lines + 1] = "Ultra Dumper v" .. SCRIPT_VERSION .. " capability readout"
    lines[#lines + 1] = "executor: " .. T.executorName()
    lines[#lines + 1] = "placeId: " .. T.placeId()
    lines[#lines + 1] = "generated: " .. T.timestamp()
    lines[#lines + 1] = string.format("available: %d / %d", n, total)
    lines[#lines + 1] = ""
    for _, f in ipairs(Cap.flags) do
        lines[#lines + 1] = string.format("%-20s %s", f.label, Cap.has(f.key) and "yes" or "NO")
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "script dump: "
        .. ((Cap.has("writefile") or Cap.has("appendfile")) and "can write files" or "no writefile/appendfile - dump preview only")
    lines[#lines + 1] = "source extraction chain: .Source -> decompile(script) -> decompile(getscriptbytecode(script))"
    lines[#lines + 1] = "bytecode capture: " .. (Cap.has("getscriptbytecode") and "available" or "unavailable")
    lines[#lines + 1] = "detached instance scan: "
        .. ((Cap.has("getinstances") or Cap.has("getnilinstances")) and "available" or "not supported by executor")
    lines[#lines + 1] = "inbound connection inventory: " .. (Cap.has("getconnections") and "available" or "getconnections missing")
    lines[#lines + 1] = "remote spy: " .. ((Cap.has("hookmetamethod") and Cap.has("getnamecallmethod")) and "available" or "unavailable on this executor")
    return table.concat(lines, "\n")
end

function FS.placeFolder()
    return OUTPUT_ROOT .. "/" .. T.placeId()
end

function FS.scriptsFolder()
    return FS.placeFolder() .. "/scripts"
end

function FS.bytecodeFolder()
    return FS.placeFolder() .. "/bytecode"
end

function FS.ensureFolder(path)
    if not (Cap.has("makefolder") and Cap.has("isfolder")) then
        return false
    end
    path = tostring(path):gsub("\\", "/"):gsub("/+$", "")
    if path == "" then return false end
    local parts = {}
    for seg in string.gmatch(path, "[^/]+") do
        parts[#parts + 1] = seg
    end
    local cur = ""
    for i = 1, #parts do
        if i == 1 then
            cur = parts[i]
        else
            cur = cur .. "/" .. parts[i]
        end
        local okIs, isDir = pcall(isfolder, cur)
        if not (okIs and isDir) then
            pcall(makefolder, cur)
        end
    end
    local okFinal, finalIs = pcall(isfolder, path)
    return okFinal and finalIs == true
end

function FS.fileExists(path)
    if Cap.has("isfile") then
        local ok, res = pcall(isfile, path)
        if ok and res == true then return true end
    end
    if Cap.has("readfile") then
        local ok = pcall(readfile, path)
        return ok == true
    end
    return false
end

function FS.listDir(path)
    if not Cap.has("listfiles") then return nil end
    local ok, res = pcall(listfiles, path)
    if ok and type(res) == "table" then return res end
    return nil
end

function FS.writeFile(path, content)
    content = tostring(content or "")
    if type(writefile) == "function" then
        local ok, err = pcall(writefile, path, content)
        if ok then return true end
        return false, tostring(err)
    end
    if type(appendfile) == "function" then
        if type(delfile) == "function" then
            pcall(delfile, path)
        end
        local ok, err = pcall(appendfile, path, content)
        if ok then return true end
        return false, tostring(err)
    end
    return false, "executor has no writefile/appendfile"
end

function FS.canWrite()
    return Cap.has("writefile") or Cap.has("appendfile")
end

function FS.writeInPlace(folder, name, content)
    if FS.ensureFolder(folder) then
        return FS.writeFile(folder .. "/" .. name, content)
    end
    return FS.writeFile(folder .. "/" .. name, content)
end

function Config.path()
    return OUTPUT_ROOT .. "/config.json"
end

function Config.load()
    if not Cap.has("readfile") then return 0 end
    local okRead, raw = pcall(readfile, Config.path())
    if not okRead or type(raw) ~= "string" or raw == "" then return 0 end
    local okDec, tbl = pcall(function()
        return HttpService:JSONDecode(raw)
    end)
    if not okDec or type(tbl) ~= "table" then return 0 end
    return Config.apply(tbl)
end

function Config.save()
    local payload = {}
    for k in pairs(Config.BOUNDS) do
        payload[k] = Config[k]
    end
    local okEnc, json = pcall(function()
        return HttpService:JSONEncode(payload)
    end)
    if not okEnc or type(json) ~= "string" then return false, "json encode failed" end
    if not FS.canWrite() then return false, "executor has no writefile" end
    FS.ensureFolder(OUTPUT_ROOT)
    return FS.writeFile(Config.path(), json)
end

-- ---------------------------------------------------------------- dump log

Dump.busy = false
Dump.log = {}
Dump.fileLog = {}

function Dump.logLine(msg)
    local line = "[" .. T.clock() .. "] " .. tostring(msg)
    Dump.log[#Dump.log + 1] = line
    while #Dump.log > 400 do
        table.remove(Dump.log, 1)
    end
    Dump.fileLog[#Dump.fileLog + 1] = line
    while #Dump.fileLog > 12000 do
        table.remove(Dump.fileLog, 1)
    end
    if UI.pushLog then
        pcall(UI.pushLog, line)
    end
end

function Dump.runExclusive(label, fn)
    if Dump.busy then
        UI.notify("Busy", "Another dump is still running", "warn")
        return false
    end
    Dump.busy = true
    Dump.logLine("--- " .. label .. " ---")
    local ok, err = pcall(fn)
    Dump.busy = false
    if not ok then
        Dump.logLine("ERROR: " .. tostring(err))
        UI.notify(label .. " failed", tostring(err), "error")
        return false
    end
    return true
end

Config.load()


-- ---------------------------------------------------------------- scan engine
-- One bounded traversal shared by Scripts / Remotes / Dump / Explorer.
-- Fast path asks the client for game:GetDescendants() once and caches the
-- list for Config.snapshotTtl seconds; fallback path is a yielded DFS with
-- depth and visited caps. Detached (unparented) instances come from
-- getinstances/getnilinstances when the executor exposes them.

Scan.state = {
    snapshot = nil,
    generation = 0,
    cancelled = false,
    lastStats = nil,
    running = false,
    phase = "idle",
}

function Scan.invalidate()
    Scan.state.snapshot = nil
    Scan.state.generation = Scan.state.generation + 1
end

function Scan.cancel()
    Scan.state.cancelled = true
end

function Scan.resetCancel()
    Scan.state.cancelled = false
end

function Scan.isCancelled()
    return Scan.state.cancelled or not ALIVE
end

function Scan.underGame(inst)
    local node = inst
    local guard = 0
    while node and guard < 5000 do
        if node == game then return true end
        local ok, parent = pcall(function()
            return node.Parent
        end)
        if not ok or parent == nil then return false end
        node = parent
        guard = guard + 1
    end
    return false
end

function Scan.detached(limit)
    limit = limit or Config.detachedLimit
    local out = {}
    if limit <= 0 then return out end
    local seen = {}
    local function collect(fn)
        if type(fn) ~= "function" then return end
        local ok, list = pcall(fn)
        if not ok or type(list) ~= "table" then return end
        for i = 1, #list do
            if #out >= limit then return end
            local inst = list[i]
            if inst and inst ~= game and not seen[inst] and not Scan.underGame(inst) then
                seen[inst] = true
                out[#out + 1] = inst
            end
        end
    end
    collect(getinstances)
    collect(getnilinstances)
    return out
end

-- opts: force, cache, fast, includeDetached, onProgress
function Scan.snapshot(opts)
    opts = opts or {}
    local includeDetached = opts.includeDetached
    if includeDetached == nil then includeDetached = Config.includeDetached end
    local fast = opts.fast
    if fast == nil then fast = Config.fastScan end
    local now = os.clock()
    local cache = Scan.state.snapshot
    local ttl = Config.snapshotTtl
    if cache and not opts.force and ttl > 0 and (now - cache.at) < ttl
        and cache.includeDetached == includeDetached and cache.fast == fast then
        return cache, true
    end

    local t0 = os.clock()
    local nodes = {}
    local visited = 0
    local capped = false
    local cancelled = false
    local usedFast = false
    local maxVisited = Config.maxVisited

    if fast then
        local okD, desc = pcall(function()
            return game:GetDescendants()
        end)
        if okD and type(desc) == "table" then
            usedFast = true
            local n = #desc
            if n > maxVisited then
                capped = true
                n = maxVisited
            end
            for i = 1, n do
                nodes[i] = desc[i]
                visited = i
                if i % 100000 == 0 then
                    if opts.onProgress then pcall(opts.onProgress, i, #desc) end
                    if Scan.isCancelled() then
                        cancelled = true
                        break
                    end
                    task.wait()
                end
            end
        end
    end

    if not usedFast then
        local stI = { game }
        local stD = { 0 }
        local maxDepth = Config.maxDepth
        local yieldEvery = 300
        while #stI > 0 do
            if Scan.isCancelled() then
                cancelled = true
                break
            end
            if visited >= maxVisited then
                capped = true
                break
            end
            local node = table.remove(stI)
            local depth = table.remove(stD) or 0
            visited = visited + 1
            if node ~= game then
                nodes[#nodes + 1] = node
            end
            if depth < maxDepth then
                local okKids, kids = pcall(function()
                    return node:GetChildren()
                end)
                if okKids and type(kids) == "table" then
                    for i = #kids, 1, -1 do
                        stI[#stI + 1] = kids[i]
                        stD[#stD + 1] = depth + 1
                    end
                end
            end
            if visited % yieldEvery == 0 then
                if opts.onProgress then pcall(opts.onProgress, visited, maxVisited) end
                task.wait()
            end
        end
    end

    local detached = {}
    if includeDetached and not cancelled then
        detached = Scan.detached(Config.detachedLimit)
        for i = 1, #detached do
            nodes[#nodes + 1] = detached[i]
        end
    end

    local snap = {
        nodes = nodes,
        visited = visited,
        count = #nodes,
        capped = capped,
        cancelled = cancelled,
        detached = detached,
        detachedSet = {},
        includeDetached = includeDetached,
        fast = fast,
        usedFast = usedFast,
        elapsed = os.clock() - t0,
        at = os.clock(),
        generation = Scan.state.generation,
    }
    for i = 1, #detached do
        snap.detachedSet[detached[i]] = true
    end
    Scan.state.lastStats = snap
    if not cancelled and opts.cache ~= false then
        Scan.state.snapshot = snap
    end
    return snap, false
end

-- Yielded DFS in tree order with sorted children. onNode(inst, depth) may
-- return false to stop early. Used by tree / properties / report writers.
function Scan.walk(opts)
    opts = opts or {}
    local onNode = opts.onNode
    local maxNodes = opts.maxNodes or Config.maxTreeNodes
    local yieldEvery = opts.yieldEvery or 350
    local sortKids = opts.sort ~= false
    local includeDetached = opts.includeDetached
    if includeDetached == nil then includeDetached = Config.includeDetached end
    local t0 = os.clock()
    local stats = { processed = 0, capped = false, cancelled = false, elapsed = 0, detached = 0 }
    local stI = {}
    local stD = {}
    local stT = {}
    local function pushChildren(node, depth, det)
        local okKids, kids = pcall(function()
            return node:GetChildren()
        end)
        if not okKids or type(kids) ~= "table" then return end
        if sortKids then
            pcall(table.sort, kids, function(a, b)
                local an = T.safeName(a)
                local bn = T.safeName(b)
                if an == bn then
                    return T.className(a) < T.className(b)
                end
                return an < bn
            end)
        end
        for i = #kids, 1, -1 do
            stI[#stI + 1] = kids[i]
            stD[#stD + 1] = depth + 1
            stT[#stT + 1] = det
        end
    end
    if includeDetached then
        -- detached roots go at the bottom of the stack so game nodes come first
        local snap, _ = Scan.snapshot({ force = false, includeDetached = true })
        local detached = (snap and snap.detached) or {}
        for i = #detached, 1, -1 do
            stI[#stI + 1] = detached[i]
            stD[#stD + 1] = 1
            stT[#stT + 1] = true
        end
    end
    pushChildren(game, 0, false)
    while #stI > 0 do
        if Scan.isCancelled() then
            stats.cancelled = true
            break
        end
        if stats.processed >= maxNodes then
            stats.capped = true
            break
        end
        local node = table.remove(stI)
        local depth = table.remove(stD) or 1
        local det = table.remove(stT) == true
        stats.processed = stats.processed + 1
        if det then stats.detached = stats.detached + 1 end
        if node == game then
            if onNode then
                local keep = onNode(node, 0, false)
                if keep == false then break end
            end
        else
            if onNode then
                local keep = onNode(node, depth, det)
                if keep == false then break end
            end
        end
        pushChildren(node, depth, det)
        if stats.processed % yieldEvery == 0 then
            task.wait()
        end
    end
    stats.elapsed = os.clock() - t0
    return stats
end

function Scan.summaryText(snap)
    if not snap then return "no snapshot yet" end
    return string.format("%d nodes (visited %d) in %.2fs via %s%s%s%s",
        snap.count or 0, snap.visited or 0, snap.elapsed or 0,
        snap.usedFast and "GetDescendants" or "DFS",
        snap.includeDetached and (", detached " .. tostring(#(snap.detached or {}))) or "",
        snap.capped and ", CAPPED at maxVisited" or "",
        snap.cancelled and ", CANCELLED" or "")
end


-- ---------------------------------------------------------------- script scanning + dumping

Scripts.state = {
    scanned = false,
    scanning = false,
    items = {},
    totalBytes = 0,
    visited = 0,
    lastScanAt = 0,
    byInst = {},
    duplicates = 0,
    bytecodeCount = 0,
    methodCounts = {},
    cancelled = false,
    elapsed = 0,
    phase = "idle",
    watchEnabled = false,
    watchTask = false,
    watchNew = 0,
    watchRemoved = 0,
    lastWatchAt = nil,
}

function Scripts.isContainer(inst)
    if inst == game then return false end
    local ok, res = pcall(function()
        return inst:IsA("LuaSourceContainer")
    end)
    if ok then
        if res then return true end
    end
    local ok2, cls = pcall(function()
        return inst.ClassName
    end)
    if not ok2 then return false end
    return cls == "Script" or cls == "LocalScript" or cls == "ModuleScript"
end

-- Returns source, method, errorReason, bytecode, attempts
-- Bytecode is fetched even when .Source exists so storeBytecode can save the
-- compiled chunk next to the source; it doubles as the decompile fallback.
function Scripts.extract(obj)
    local attempts = {}
    local bytecode = nil
    if Cap.has("getscriptbytecode") then
        local okB, bc = pcall(getscriptbytecode, obj)
        if okB and type(bc) == "string" and #bc > 0 then
            if #bc > Config.maxBytecodeBytes then
                attempts[#attempts + 1] = "bytecode over cap (" .. tostring(#bc) .. " > " .. tostring(Config.maxBytecodeBytes) .. ")"
            else
                bytecode = bc
            end
        elseif okB and bc ~= nil then
            attempts[#attempts + 1] = "getscriptbytecode returned " .. T.rtype(bc)
        else
            attempts[#attempts + 1] = "getscriptbytecode failed"
        end
    else
        attempts[#attempts + 1] = "no getscriptbytecode"
    end

    local okS, raw = pcall(function()
        return obj.Source
    end)
    if okS and type(raw) == "string" and #raw > 0 then
        return raw, "Source", nil, bytecode, attempts
    end
    if okS and type(raw) == "string" then
        attempts[#attempts + 1] = "Source empty"
    else
        attempts[#attempts + 1] = "Source unreadable"
    end

    if Cap.has("decompile") then
        local okD, res = pcall(decompile, obj)
        if okD and type(res) == "string" and #res > 0 then
            return res, "decompile(script)", nil, bytecode, attempts
        end
        attempts[#attempts + 1] = "decompile(script) empty/error"
        if bytecode then
            local okD2, res2 = pcall(decompile, bytecode)
            if okD2 and type(res2) == "string" and #res2 > 0 then
                return res2, "decompile(getscriptbytecode)", nil, bytecode, attempts
            end
            attempts[#attempts + 1] = "decompile(bytecode) empty/error"
        end
    else
        attempts[#attempts + 1] = "no decompile"
    end

    local tail = table.concat(attempts, "; ")
    if bytecode then
        return nil, nil, "bytecode captured (" .. tostring(#bytecode) .. " bytes) but no decompiler output: " .. tail, bytecode, attempts
    end
    if okS and type(raw) == "string" and #raw == 0 then
        return nil, nil, "empty Source and no decompiler output: " .. tail, nil, attempts
    end
    return nil, nil, "no source method available: " .. tail, nil, attempts
end

function Scripts.requiresFromSource(src)
    local out = {}
    local seen = {}
    if type(src) ~= "string" or src == "" then return out end
    local sample = string.sub(src, 1, 262144)
    for expr in string.gmatch(sample, "require%s*%(%s*([^%\n%)]+)%)") do
        local e = string.match(expr, "^%s*(.-)%s*$")
        if e ~= "" and #e <= 180 and not seen[e] then
            seen[e] = true
            out[#out + 1] = e
            if #out >= 16 then break end
        end
    end
    return out
end

function Scripts.makeItem(node, detached)
    local path = T.fullName(node)
    if detached then path = "(detached) " .. path end
    local item = {
        path = path,
        class = T.className(node),
        inst = node,
        detached = detached == true,
    }
    pcall(function() item.runContext = tostring(node.RunContext) end)
    pcall(function() item.enabled = node.Enabled end)
    local src, method, err, bytecode, attempts = Scripts.extract(node)
    item.attempts = attempts
    if bytecode and Config.storeBytecode then
        item.bytecode = bytecode
        item.bytecodeBytes = #bytecode
    end
    if src then
        local bytes = #src
        item.bytes = bytes
        item.method = method
        item.hash = T.hashString(src)
        if bytes > Config.maxScriptBytes then
            src = string.sub(src, 1, Config.maxScriptBytes) .. "\n--[[ UltraDumper: truncated at " .. tostring(Config.maxScriptBytes) .. " bytes ]]"
            item.capped = true
        end
        item.source = src
        item.requires = Scripts.requiresFromSource(src)
    else
        item.bytes = 0
        item.error = err or "no source"
    end
    return item
end

function Scripts.scan(optsOrCb, maybeCb)
    local opts, onProgress
    if type(optsOrCb) == "function" then
        opts = {}
        onProgress = optsOrCb
    else
        opts = optsOrCb or {}
        onProgress = maybeCb
    end
    if Scripts.state.scanning then
        return false, "scan already running"
    end
    Scripts.state.scanning = true
    Scripts.state.phase = "snapshot"
    Scan.resetCancel()
    local t0 = os.clock()
    local items = {}
    local totalBytes = 0
    local visited = 0
    local count = 0
    local okRun, errRun = pcall(function()
        local snap = Scan.snapshot({
            force = opts.force ~= false,
            fast = opts.fast,
            includeDetached = opts.includeDetached,
            onProgress = function(done, total)
                if onProgress then
                    pcall(onProgress, 0, string.format("snapshot %d/%d", done, total or 0))
                end
            end,
        })
        visited = snap.visited
        Scripts.state.phase = "collect"
        local containers = {}
        for i = 1, #snap.nodes do
            local node = snap.nodes[i]
            if Scripts.isContainer(node) then
                containers[#containers + 1] = node
            end
            if i % 5000 == 0 then
                if Scan.isCancelled() then break end
                task.wait()
            end
        end
        Scripts.state.phase = "extract"
        local total = #containers
        for ci = 1, total do
            if Scan.isCancelled() then break end
            local node = containers[ci]
            count = count + 1
            local detached = snap.detachedSet[node] == true
            local item = Scripts.makeItem(node, detached)
            if onProgress then
                pcall(onProgress, count, item.path)
            end
            if item.source then
                local n = #item.source
                if totalBytes + n > Config.maxScriptCache then
                    -- Keep the metadata (method/hash/bytes/bytecode); source is
                    -- re-extracted on demand by dump/save/preview instead of
                    -- dropping the script or blowing the memory budget.
                    item.cacheSkipped = true
                    item.source = nil
                else
                    totalBytes = totalBytes + n
                end
            end
            items[#items + 1] = item
            if count % 4 == 0 then task.wait() end
        end
        table.sort(items, function(a, b)
            return a.path < b.path
        end)
    end)
    Scripts.state.scanning = false
    Scripts.state.phase = "idle"
    if not okRun then
        return false, tostring(errRun)
    end

    local seenHash = {}
    local dups, bytecodeCount, methodCounts = 0, 0, {}
    for i = 1, #items do
        local it = items[i]
        if it.bytecode then bytecodeCount = bytecodeCount + 1 end
        if it.method then
            methodCounts[it.method] = (methodCounts[it.method] or 0) + 1
        end
        if it.hash then
            local first = seenHash[it.hash]
            if not first then
                seenHash[it.hash] = i
            elseif items[first] and items[first].bytes == it.bytes
                and (it.source == nil or items[first].source == nil or items[first].source == it.source) then
                it.duplicateOf = first
                dups = dups + 1
            end
        end
    end
    local byInst = {}
    for i = 1, #items do
        if items[i].inst then byInst[items[i].inst] = i end
    end
    Scripts.state.items = items
    Scripts.state.totalBytes = totalBytes
    Scripts.state.visited = visited
    Scripts.state.byInst = byInst
    Scripts.state.duplicates = dups
    Scripts.state.bytecodeCount = bytecodeCount
    Scripts.state.methodCounts = methodCounts
    Scripts.state.scanned = true
    Scripts.state.lastScanAt = os.time()
    Scripts.state.cancelled = Scan.isCancelled()
    Scripts.state.elapsed = os.clock() - t0
    local failedCount, skippedCount = 0, 0
    for _, it in ipairs(items) do
        if it.cacheSkipped then
            skippedCount = skippedCount + 1
        elseif not it.source then
            failedCount = failedCount + 1
        end
    end
    Dump.logLine(string.format(
        "[scripts] scan: %d containers, %d with source (%d cached, %d on-demand), %d failed, %d duplicate, %d bytecode, visited %d, %.2fs",
        #items, #items - failedCount, #items - failedCount - skippedCount, skippedCount,
        failedCount, dups, bytecodeCount, visited, Scripts.state.elapsed))
    if Scripts.state.cancelled then
        return false, string.format("scan cancelled after %d scripts (partial results kept)", #items)
    end
    return true, count
end

function Scripts.counts()
    local withSrc, withoutSrc, bytes = 0, 0, 0
    for _, it in ipairs(Scripts.state.items) do
        if it.source then
            withSrc = withSrc + 1
            bytes = bytes + (it.bytes or #it.source)
        elseif it.cacheSkipped then
            -- extractable, just not held in memory - counted with source
            withSrc = withSrc + 1
            bytes = bytes + (it.bytes or 0)
        else
            withoutSrc = withoutSrc + 1
        end
    end
    return withSrc, withoutSrc, bytes
end

function Scripts.skippedCount()
    local n = 0
    for _, it in ipairs(Scripts.state.items or {}) do
        if it.cacheSkipped then n = n + 1 end
    end
    return n
end

-- Source for an item: cached copy if present, otherwise re-extracted from the
-- live instance when the scan skipped caching it. Bounded by maxScriptBytes.
function Scripts.ensureSource(item)
    if not item then return nil end
    if item.source then return item.source end
    if not item.cacheSkipped or not item.inst then return nil end
    local src, method = Scripts.extract(item.inst)
    if not src then return nil end
    if not item.method and method then item.method = method end
    if not item.hash then item.hash = T.hashString(src) end
    if #src > Config.maxScriptBytes then
        src = string.sub(src, 1, Config.maxScriptBytes) .. "\n--[[ UltraDumper: truncated at " .. tostring(Config.maxScriptBytes) .. " bytes ]]"
        item.capped = true
    end
    return src
end

function Scripts.buildIndex()
    local items = Scripts.state.items
    local lines = {}
    lines[#lines + 1] = "# Ultra Dumper script index"
    lines[#lines + 1] = "# place " .. T.placeId() .. "  generated " .. T.timestamp()
    local withSrc, withoutSrc, bytes = Scripts.counts()
    lines[#lines + 1] = string.format("# total %d  dumped %d  failed %d  not_cached %d  duplicate %d  bytecode %d  cached %d bytes",
        #items, withSrc, withoutSrc, Scripts.skippedCount(), Scripts.state.duplicates or 0,
        Scripts.state.bytecodeCount or 0, bytes)
    local methods = {}
    for m, n in pairs(Scripts.state.methodCounts or {}) do
        methods[#methods + 1] = m .. "=" .. n
    end
    table.sort(methods)
    lines[#lines + 1] = "# extraction: " .. (#methods > 0 and table.concat(methods, ", ") or "none")
    lines[#lines + 1] = ""
    for i = 1, #items do
        local it = items[i]
        local base = string.format("%03d_%s", i, T.sanitizeName(it.path))
        if it.source or it.cacheSkipped then
            local file = "scripts/" .. base .. ".lua"
            lines[#lines + 1] = string.format("%03d | %s | %s | %d bytes | %s | %s",
                i, it.class or "?", it.method or "?", it.bytes or 0, file, it.path)
            local notes = {}
            if it.cacheSkipped then notes[#notes + 1] = "source not cached (cache limit) - re-extracted on preview/dump/save" end
            if it.capped then notes[#notes + 1] = "source truncated to " .. tostring(Config.maxScriptBytes) .. " bytes" end
            if it.duplicateOf then notes[#notes + 1] = "duplicate of #" .. tostring(it.duplicateOf) end
            if it.hash then notes[#notes + 1] = "hash=" .. it.hash end
            if it.runContext and it.runContext ~= "" then notes[#notes + 1] = "context=" .. it.runContext end
            if it.enabled ~= nil then notes[#notes + 1] = "enabled=" .. tostring(it.enabled) end
            if it.bytecode then notes[#notes + 1] = "bytecode=bytecode/" .. base .. ".luac (" .. tostring(it.bytecodeBytes) .. "b)" end
            if it.bytecodeError then notes[#notes + 1] = it.bytecodeError end
            if it.detached then notes[#notes + 1] = "detached instance" end
            if it.requires and #it.requires > 0 then notes[#notes + 1] = "requires: " .. table.concat(it.requires, " ; ") end
            if #notes > 0 then lines[#lines + 1] = "      " .. table.concat(notes, " | ") end
        else
            lines[#lines + 1] = string.format("%03d | %s | FAILED | %s", i, it.class or "?", it.path)
            lines[#lines + 1] = "      reason: " .. tostring(it.error or "unknown")
            if it.requires and #it.requires > 0 then
                lines[#lines + 1] = "      requires: " .. table.concat(it.requires, " ; ")
            end
            if it.detached then lines[#lines + 1] = "      detached instance" end
        end
    end
    return table.concat(lines, "\n")
end

-- Always rescans the game for scripts before writing, so Dump All never
-- dumps a stale script list from an earlier scan.
function Scripts.dumpAllInternal(opts)
    opts = opts or {}
    if not FS.canWrite() then
        error("executor has no writefile/appendfile - scan and use Copy / preview instead")
    end
    if Scripts.state.scanning then
        error("scan already running - wait for it or press Stop, then Dump All again")
    end
    Dump.logLine("[scripts] scanning game for scripts before dump ...")
    if UI and UI.setStatus then pcall(UI.setStatus, "Scanning game scripts before dump...") end
    local ok, resOrErr = Scripts.scan({ force = opts.force ~= false }, function(count, path)
        if count > 0 and count % 10 == 0 then
            Dump.logLine(string.format("[scripts] found #%d %s", count, T.shortText(path, 90)))
            if UI and UI.setStatus then
                pcall(UI.setStatus, string.format("Scanning before dump: %d scripts (%s)", count, T.shortText(path, 40)))
            end
        end
    end)
    if not ok then
        if #Scripts.state.items == 0 then
            error("scan failed: " .. tostring(resOrErr))
        end
        Dump.logLine("[scripts] scan partial: " .. tostring(resOrErr))
    end
    Dump.logLine(string.format("[scripts] scan done: %d containers (visited %d, %.2fs) -> dumping",
        #Scripts.state.items, Scripts.state.visited or 0, Scripts.state.elapsed or 0))
    local folder = FS.scriptsFolder()
    local bcFolder = FS.bytecodeFolder()
    FS.ensureFolder(FS.placeFolder())
    FS.ensureFolder(folder)
    if Config.storeBytecode then FS.ensureFolder(bcFolder) end
    local items = Scripts.state.items
    local withSrc, withoutSrc, cachedBytes = Scripts.counts()
    Dump.logLine(string.format("[scripts] %d containers - %d with source, %d failed, %d cached bytes",
        #items, withSrc, withoutSrc, cachedBytes))
    local okCount, failCount, bcCount = 0, 0, 0
    local allParts = {}
    local allBytes = 0
    for i = 1, #items do
        if Scan.isCancelled() then
            Dump.logLine("[scripts] cancelled during dump at #" .. tostring(i))
            break
        end
        local it = items[i]
        local base = string.format("%03d_%s", i, T.sanitizeName(it.path))
        -- ensureSource re-extracts on demand for scripts the scan did not cache
        local src = Scripts.ensureSource(it)
        if src then
            local fileName = base .. ".lua"
            local okW, errW = FS.writeFile(folder .. "/" .. fileName, src)
            if okW then
                okCount = okCount + 1
            else
                failCount = failCount + 1
                Dump.logLine("[scripts] write failed: " .. tostring(fileName) .. " -> " .. tostring(errW))
            end
            if allBytes < Config.maxAllScriptsBytes then
                local header = "\n-- ============================================================\n"
                    .. "-- [" .. string.format("%03d", i) .. "] " .. it.path
                    .. "  (" .. tostring(it.method or "?") .. ", " .. tostring(it.bytes or #src) .. " bytes"
                    .. (it.hash and (", hash " .. it.hash) or "")
                    .. (it.duplicateOf and (", duplicate of #" .. tostring(it.duplicateOf)) or "") .. ")\n"
                    .. "-- ============================================================\n"
                local piece = header .. src .. "\n"
                local remaining = Config.maxAllScriptsBytes - allBytes
                if #piece > remaining then
                    piece = string.sub(piece, 1, remaining) .. "\n--[[ UltraDumper: all_scripts.txt truncated at " .. tostring(Config.maxAllScriptsBytes) .. " bytes ]]\n"
                end
                allParts[#allParts + 1] = piece
                allBytes = allBytes + #piece
            end
        else
            failCount = failCount + 1
            if it.cacheSkipped then
                Dump.logLine("[scripts] re-extract failed for #" .. tostring(i) .. " " .. tostring(it.path))
            end
        end
        if Config.storeBytecode and it.bytecode then
            local okB = FS.writeFile(bcFolder .. "/" .. base .. ".luac", it.bytecode)
            if okB then
                bcCount = bcCount + 1
            else
                Dump.logLine("[scripts] bytecode write failed: " .. base .. ".luac")
            end
        end
        if i % 4 == 0 then
            task.wait()
            if i % 40 == 0 then
                Dump.logLine(string.format("[scripts] dumping %d/%d ...", i, #items))
            end
        end
    end
    local okIdx, errIdx = FS.writeFile(folder .. "/scripts_index.txt", Scripts.buildIndex())
    if not okIdx then
        Dump.logLine("[scripts] scripts_index.txt write failed: " .. tostring(errIdx))
    end
    local okAll, errAll = FS.writeFile(folder .. "/all_scripts.txt", table.concat(allParts))
    if not okAll then
        Dump.logLine("[scripts] all_scripts.txt write failed: " .. tostring(errAll))
    end
    Dump.logLine(string.format("[scripts] done: %d written, %d failed, %d bytecode -> %s/", okCount, failCount, bcCount, folder))
    return okCount, failCount
end

function Scripts.dumpSingle(index)
    local it = Scripts.state.items[index]
    if not it then return false, "no such script" end
    local src = Scripts.ensureSource(it)
    if not src then
        UI.notify("No source", tostring(it.error or "unknown"), "warn")
        return false, it.error
    end
    if not FS.canWrite() then
        T.copy(src, "source copied (no writefile)")
        return true
    end
    FS.ensureFolder(FS.placeFolder())
    FS.ensureFolder(FS.scriptsFolder())
    local base = string.format("%03d_%s", index, T.sanitizeName(it.path))
    local ok, err = FS.writeFile(FS.scriptsFolder() .. "/" .. base .. ".lua", src)
    local bcNote = ""
    if ok and it.bytecode then
        FS.ensureFolder(FS.bytecodeFolder())
        local okB = FS.writeFile(FS.bytecodeFolder() .. "/" .. base .. ".luac", it.bytecode)
        bcNote = okB and " + bytecode" or ""
    end
    if ok then
        UI.notify("Saved", FS.scriptsFolder() .. "/" .. base .. ".lua" .. bcNote, "ok")
        Dump.logLine("[scripts] saved single: " .. base .. ".lua" .. bcNote)
        return true
    end
    UI.notify("Save failed", tostring(err), "error")
    return false, err
end

function Scripts.watchTick()
    if Scripts.state.scanning then return end
    local snap = Scan.snapshot({ force = true, cache = false })
    if snap.cancelled then return end
    local seen = {}
    local newContainers = {}
    local byInst = Scripts.state.byInst or {}
    for i = 1, #snap.nodes do
        local node = snap.nodes[i]
        if byInst[node] then
            seen[node] = true
        elseif Scripts.isContainer(node) then
            newContainers[#newContainers + 1] = node
        end
        if i % 5000 == 0 then
            if Scan.isCancelled() then return end
            task.wait()
        end
    end
    local removed = 0
    local kept = {}
    for _, it in ipairs(Scripts.state.items) do
        if it.inst and byInst[it.inst] and not seen[it.inst] then
            removed = removed + 1
        else
            kept[#kept + 1] = it
        end
    end
    local added = 0
    local totalBytes = Scripts.state.totalBytes or 0
    for _, node in ipairs(newContainers) do
        local detached = snap.detachedSet[node] == true
        local item = Scripts.makeItem(node, detached)
        if item.source then
            local n = #item.source
            if totalBytes + n <= Config.maxScriptCache then
                totalBytes = totalBytes + n
            else
                item.source = nil
                item.cacheSkipped = true
            end
        end
        kept[#kept + 1] = item
        added = added + 1
        Dump.logLine("[watch] new script: " .. item.path)
    end
    if added > 0 or removed > 0 then
        table.sort(kept, function(a, b) return a.path < b.path end)
        Scripts.state.items = kept
        Scripts.state.byInst = {}
        for i = 1, #kept do
            if kept[i].inst then Scripts.state.byInst[kept[i].inst] = i end
        end
        Scripts.state.totalBytes = totalBytes
        Scripts.state.watchNew = (Scripts.state.watchNew or 0) + added
        Scripts.state.watchRemoved = (Scripts.state.watchRemoved or 0) + removed
        Scripts.state.scanned = true
        Dump.logLine(string.format("[watch] +%d new, -%d removed, total %d", added, removed, #kept))
    end
    Scripts.state.lastWatchAt = os.time()
end

function Scripts.startWatch(interval)
    if interval then Config.set("watchInterval", interval) end
    Scripts.state.watchEnabled = true
    if Scripts.state.watchTask then return true end
    Scripts.state.watchTask = true
    task.spawn(function()
        while ALIVE and Scripts.state.watchEnabled do
            local iv = Config.watchInterval
            task.wait(iv)
            if ALIVE and Scripts.state.watchEnabled then
                local ok, err = pcall(Scripts.watchTick)
                if not ok then
                    Dump.logLine("[watch] error: " .. tostring(err))
                end
            end
        end
        Scripts.state.watchTask = false
    end)
    return true
end

function Scripts.stopWatch()
    Scripts.state.watchEnabled = false
end


-- ---------------------------------------------------------------- remote spy (namecall hook)

Spy.state = {
    enabled = false,
    hooked = false,
    oldNamecall = nil,
    calls = {},
    lastByRemote = {},
    dirty = false,
    hookError = nil,
    totalCaptured = 0,
}

Spy.REMOTE_CLASSES = {
    RemoteEvent = true,
    RemoteFunction = true,
    UnreliableRemoteEvent = true,
    BindableEvent = true,
    BindableFunction = true,
}

Spy.METHODS = {
    FireServer = true,
    InvokeServer = true,
    Fire = true,
    Invoke = true,
}

function Spy.isRemote(inst)
    if not inst then return false end
    local ok, res = pcall(function()
        return inst:IsA("RemoteEvent")
            or inst:IsA("RemoteFunction")
            or inst:IsA("UnreliableRemoteEvent")
            or inst:IsA("BindableEvent")
            or inst:IsA("BindableFunction")
    end)
    return ok and res == true
end

-- Count live handlers on a remote's client/server signals when the executor
-- exposes getconnections. Read-only inventory, no hook installed.
function Spy.connectionInfo(inst)
    if not Cap.has("getconnections") then return nil end
    local parts = {}
    local names = { "OnClientEvent", "OnServerEvent", "OnClientInvoke", "OnInvoke" }
    for _, name in ipairs(names) do
        local okSig, sig = pcall(function()
            return inst[name]
        end)
        if okSig and sig then
            local okC, conns = pcall(getconnections, sig)
            if okC and type(conns) == "table" and #conns > 0 then
                parts[#parts + 1] = name .. "=" .. tostring(#conns)
            end
        end
    end
    if #parts > 0 then return table.concat(parts, ",") end
    return nil
end

function Spy.record(inst, method, packed)
    if not Spy.state.enabled then return end
    if not Spy.isRemote(inst) then return end
    local argsCode, complete = T.serializeArgsPacked(packed)
    local cls = T.className(inst)
    local entry = {
        path = T.fullName(inst),
        class = cls,
        method = method,
        argsCode = argsCode,
        complete = complete,
        clock = T.clock(),
        inst = inst,
    }
    entry.snippet = T.luaInstancePath(inst) .. ":" .. method .. "(" .. argsCode .. ")"
    table.insert(Spy.state.calls, 1, entry)
    while #Spy.state.calls > Config.maxSpyCalls do
        table.remove(Spy.state.calls)
    end
    local prev = Spy.state.lastByRemote[inst]
    Spy.state.lastByRemote[inst] = {
        method = method,
        argsCode = argsCode,
        complete = complete,
        clock = entry.clock,
        count = ((prev and prev.count) or 0) + 1,
        returnsCode = nil,
        returnsComplete = nil,
    }
    Spy.state.totalCaptured = (Spy.state.totalCaptured or 0) + 1
    Spy.state.dirty = true
end

function Spy.recordReturn(inst, method, packed)
    if not Spy.state.enabled then return end
    local code, complete = T.serializeArgsPacked(packed)
    local last = Spy.state.lastByRemote[inst]
    if last and last.method == method then
        last.returnsCode = code
        last.returnsComplete = complete
    end
    local c = Spy.state.calls[1]
    if c and c.inst == inst and c.method == method then
        c.returnsCode = code
        c.returnsComplete = complete
    end
    Spy.state.dirty = true
end

function Spy.start()
    if Spy.state.hooked then
        Spy.state.enabled = true
        return true
    end
    if not (Cap.has("hookmetamethod") and Cap.has("getnamecallmethod")) then
        Spy.state.hookError = "executor lacks hookmetamethod/getnamecallmethod"
        UI.notify("Spy unavailable", Spy.state.hookError, "error")
        return false
    end
    local unpackFn = table.unpack or unpack
    local hookFn = function(self, ...)
        local method = nil
        local okM, m = pcall(getnamecallmethod)
        if okM then method = m end
        local tracked = false
        if method and Spy.METHODS[method] then
            local okT, isInst = pcall(TYPE_OF, self)
            if okT and isInst == "Instance" then
                local skip = false
                if Cap.has("checkcaller") then
                    local okC, caller = pcall(checkcaller)
                    if okC and caller then
                        skip = true
                    end
                end
                if not skip and Spy.state.enabled then
                    pcall(Spy.record, self, method, T.packArgs(...))
                    tracked = true
                end
            end
        end
        local old = Spy.state.oldNamecall
        if not old then
            return nil
        end
        if tracked and (method == "InvokeServer" or method == "Invoke") then
            local packed = T.packArgs(old(self, ...))
            pcall(Spy.recordReturn, self, method, packed)
            return unpackFn(packed, 1, packed.n)
        end
        return old(self, ...)
    end
    if type(newcclosure) == "function" then
        local okW, wrapped = pcall(newcclosure, hookFn)
        if okW and type(wrapped) == "function" then
            hookFn = wrapped
        end
    end
    local rawOld = nil
    if Cap.has("getrawmetatable") then
        local okM, mt = pcall(getrawmetatable, game)
        if okM and type(mt) == "table" then
            local okR, fn = pcall(rawget, mt, "__namecall")
            if okR and type(fn) == "function" then
                rawOld = fn
            end
        end
    end
    local okH, old = pcall(function()
        return hookmetamethod(game, "__namecall", hookFn)
    end)
    if okH and type(old) ~= "function" and rawOld then
        old = rawOld
    end
    if not okH or type(old) ~= "function" then
        local reason = okH and "hookmetamethod returned no previous __namecall" or tostring(old)
        Spy.state.hookError = reason
        UI.notify("Spy hook failed", reason, "error")
        return false
    end
    Spy.state.oldNamecall = old
    Spy.state.hooked = true
    Spy.state.enabled = true
    Spy.state.hookError = nil
    return true
end

function Spy.stop()
    Spy.state.enabled = false
    if not Spy.state.hooked then
        return true
    end
    local old = Spy.state.oldNamecall
    if old and Cap.has("hookmetamethod") then
        local ok = pcall(function()
            return hookmetamethod(game, "__namecall", old)
        end)
        if ok then
            Spy.state.hooked = false
            Spy.state.oldNamecall = nil
            return true
        end
    end
    return false
end

function Spy.clear()
    Spy.state.calls = {}
    Spy.state.dirty = true
end

function Spy.logText()
    local lines = {}
    lines[#lines + 1] = "-- Ultra Dumper remote spy log"
    lines[#lines + 1] = "-- place " .. T.placeId() .. "  generated " .. T.timestamp()
    lines[#lines + 1] = "-- captured " .. tostring(Spy.state.totalCaptured or 0) .. " calls, showing " .. tostring(#Spy.state.calls)
    lines[#lines + 1] = ""
    for i = #Spy.state.calls, 1, -1 do
        local c = Spy.state.calls[i]
        local line = "[" .. c.clock .. "] (" .. c.class .. ") " .. c.snippet
        if not c.complete then
            line = line .. "  -- args truncated"
        end
        if c.returnsCode and c.returnsCode ~= "" then
            line = line .. "  -- returns: " .. c.returnsCode
        end
        lines[#lines + 1] = line
    end
    return table.concat(lines, "\n")
end

function Spy.dumpLog()
    FS.ensureFolder(FS.placeFolder())
    local ok, err = FS.writeFile(FS.placeFolder() .. "/spy_log.txt", Spy.logText())
    if ok then
        Dump.logLine(string.format("[spy] %d calls -> %s/spy_log.txt", #Spy.state.calls, FS.placeFolder()))
    else
        Dump.logLine("[spy] write failed: " .. tostring(err))
    end
    return ok, err
end

-- ---------------------------------------------------------------- remote inventory

Remotes.state = {
    items = {},
    lastScanAt = 0,
    elapsed = 0,
}

function Remotes.scan(opts)
    opts = opts or {}
    local t0 = os.clock()
    local snap = Scan.snapshot({
        force = opts.force,
        cache = opts.cache,
        includeDetached = opts.includeDetached,
    })
    local items = {}
    for i = 1, #snap.nodes do
        local node = snap.nodes[i]
        if node ~= game and Spy.isRemote(node) then
            local detached = snap.detachedSet[node] == true
            local path = T.fullName(node)
            if detached then path = "(detached) " .. path end
            local item = {
                inst = node,
                path = path,
                segments = T.pathSegments(node),
                class = T.className(node),
                detached = detached,
                inbound = Spy.connectionInfo(node),
            }
            pcall(function() item.attrs = node:GetAttributes() end)
            pcall(function() item.tags = node:GetTags() end)
            items[#items + 1] = item
        end
        if i % 10000 == 0 then
            if Scan.isCancelled() then break end
            task.wait()
        end
    end
    table.sort(items, function(a, b)
        return a.path < b.path
    end)
    Remotes.state.items = items
    Remotes.state.lastScanAt = os.time()
    Remotes.state.elapsed = os.clock() - t0
    return items
end

function Remotes.plainItems(items)
    local out = {}
    for i = 1, #items do
        local r = items[i]
        local last = Spy.state.lastByRemote[r.inst]
        out[i] = {
            name = r.inst and T.safeName(r.inst) or nil,
            path = r.path,
            class = r.class,
            detached = r.detached == true,
            inbound = r.inbound,
            attrs = r.attrs and T.jsonSafe(r.attrs) or nil,
            tags = r.tags,
            lastCall = last and {
                method = last.method,
                args = last.argsCode,
                complete = last.complete,
                returns = last.returnsCode,
                clock = last.clock,
                count = last.count,
            } or nil,
        }
    end
    return out
end

function Remotes.dumpInternal()
    FS.ensureFolder(FS.placeFolder())
    local items = Remotes.scan()
    local classCounts = {}
    local lines = {}
    lines[#lines + 1] = "# Ultra Dumper remote inventory"
    lines[#lines + 1] = "# place " .. T.placeId() .. "  generated " .. T.timestamp()
    lines[#lines + 1] = "# count " .. tostring(#items)
    lines[#lines + 1] = ""
    for _, r in ipairs(items) do
        classCounts[r.class] = (classCounts[r.class] or 0) + 1
        local line = r.path .. "  [" .. r.class .. "]"
        if r.inbound then
            line = line .. "  inbound=" .. r.inbound
        end
        if r.attrs and next(r.attrs) ~= nil then
            local okJ, json = pcall(function()
                return HttpService:JSONEncode(T.jsonSafe(r.attrs))
            end)
            if okJ and type(json) == "string" then
                line = line .. "  attrs=" .. json
            end
        end
        if r.tags and #r.tags > 0 then
            line = line .. "  tags=" .. table.concat(r.tags, ",")
        end
        local last = Spy.state.lastByRemote[r.inst]
        if last then
            line = line .. string.format("  last=%s(%s) x%d @ %s", last.method, last.argsCode or "", last.count or 1, last.clock or "?")
            if not last.complete then
                line = line .. " (args truncated)"
            end
            if last.returnsCode and last.returnsCode ~= "" then
                line = line .. " returns=(" .. last.returnsCode .. ")"
            end
        end
        if r.detached then line = line .. "  detached" end
        lines[#lines + 1] = line
    end
    local ok, err = FS.writeFile(FS.placeFolder() .. "/remotes.txt", table.concat(lines, "\n"))
    if ok then
        Dump.logLine(string.format("[remotes] %d found -> %s/remotes.txt", #items, FS.placeFolder()))
    else
        Dump.logLine("[remotes] write failed: " .. tostring(err))
    end
    local okJ, json = pcall(function()
        return HttpService:JSONEncode(Remotes.plainItems(items))
    end)
    if okJ and type(json) == "string" then
        local okW, errW = FS.writeFile(FS.placeFolder() .. "/remotes.json", json)
        if okW then
            Dump.logLine("[remotes] json -> " .. FS.placeFolder() .. "/remotes.json")
        else
            Dump.logLine("[remotes] remotes.json write failed: " .. tostring(errW))
        end
    end
    return ok, err, items
end

-- ---------------------------------------------------------------- tree dump

function T.jsonSafe(v, depth)
    depth = depth or 0
    if depth > 4 then return tostring(v) end
    local tv = type(v)
    if tv == "string" or tv == "number" or tv == "boolean" then
        return v
    end
    if tv == "table" then
        local out = {}
        for k, val in pairs(v) do
            out[tostring(k)] = T.jsonSafe(val, depth + 1)
        end
        return out
    end
    local ok, s = pcall(T.luaValue, v, 0, {})
    if ok and type(s) == "string" then
        return s
    end
    return tostring(v)
end

T.DETAIL_PROPS = {
    { "ValueBase", { "Value" } },
    { "Sound", { "SoundId", "Volume", "Playing", "Looped", "PlaybackSpeed" } },
    { "Decal", { "Texture", "Transparency", "ZIndex" } },
    { "Texture", { "Texture", "Transparency" } },
    { "ImageLabel", { "Image", "ImageTransparency" } },
    { "ImageButton", { "Image", "ImageTransparency" } },
    { "MeshPart", { "MeshId", "TextureID", "RenderFidelity", "CollisionFidelity" } },
    { "SpecialMesh", { "MeshId", "TextureId", "MeshType" } },
    { "Animation", { "AnimationId" } },
    { "ParticleEmitter", { "Texture", "Rate", "Enabled" } },
    { "Beam", { "Texture", "Enabled" } },
    { "Trail", { "Texture", "Enabled" } },
    { "SurfaceAppearance", { "ColorMap", "NormalMap", "RoughnessMap", "MetalnessMap" } },
    { "Tool", { "RequiresHandle", "Enabled" } },
    { "ClickDetector", { "MaxActivationDistance" } },
    { "ProximityPrompt", { "ActionText", "ObjectText", "Enabled", "HoldDuration", "KeyboardKeyCode", "MaxActivationDistance" } },
    { "TextLabel", { "Text" } },
    { "TextButton", { "Text" } },
    { "TextBox", { "Text", "PlaceholderText" } },
    { "Sky", { "SkyboxBk", "SkyboxDn", "SkyboxFt", "SkyboxLf", "SkyboxRt", "SkyboxUp" } },
}

function T.detailExtra(inst)
    local out = {}
    for _, entry in ipairs(T.DETAIL_PROPS) do
        if T.hasTagged(inst, entry[1]) then
            for _, prop in ipairs(entry[2]) do
                local ok, v = pcall(function()
                    return inst[prop]
                end)
                if ok and v ~= nil then
                    local rendered
                    local tv = type(v)
                    if tv == "string" then
                        if #v > 160 then v = string.sub(v, 1, 160) .. "..." end
                        rendered = T.luaQuote(v)
                    elseif tv == "number" then
                        rendered = T.fmtNum(v)
                    elseif tv == "boolean" then
                        rendered = tostring(v)
                    else
                        local okL, s = pcall(T.luaValue, v, 0, {})
                        rendered = okL and s or tostring(v)
                    end
                    out[#out + 1] = prop .. "=" .. rendered
                end
            end
        end
    end
    return out
end

function T.instanceExtra(inst, detail)
    local parts = {}
    local okA, attrs = pcall(function()
        return inst:GetAttributes()
    end)
    if okA and type(attrs) == "table" and next(attrs) ~= nil then
        local okJ, json = pcall(function()
            return HttpService:JSONEncode(T.jsonSafe(attrs))
        end)
        if okJ and type(json) == "string" then
            parts[#parts + 1] = "attrs=" .. json
        else
            parts[#parts + 1] = "attrs=<unencodable>"
        end
    end
    local okT, tags = pcall(function()
        return inst:GetTags()
    end)
    if okT and type(tags) == "table" and #tags > 0 then
        parts[#parts + 1] = "tags=" .. table.concat(tags, ",")
    end
    if detail then
        local okD, list = pcall(T.detailExtra, inst)
        if okD and type(list) == "table" then
            for _, item in ipairs(list) do
                parts[#parts + 1] = item
            end
        end
    end
    if #parts == 0 then return "" end
    return " " .. table.concat(parts, " ")
end

function Dump.treeInternal()
    FS.ensureFolder(FS.placeFolder())
    Dump.logLine("[tree] walking game...")
    local t0 = os.clock()
    local lines = {}
    local bytes = 0
    local nodes = 0
    local truncated = false
    local cancelled = false
    local detachedHeader = false
    local function add(line)
        if bytes + #line + 1 > Config.maxTreeText then
            truncated = true
            return false
        end
        lines[#lines + 1] = line
        bytes = bytes + #line + 1
        return true
    end
    add("game [DataModel]" .. T.instanceExtra(game, false))
    local stats = Scan.walk({
        maxNodes = Config.maxTreeNodes,
        includeDetached = true,
        onNode = function(inst, depth, det)
            nodes = nodes + 1
            if det and not detachedHeader then
                if not add("-- detached instances (outside game) --") then return false end
                detachedHeader = true
            end
            local okLine, line = pcall(function()
                return string.rep("  ", depth) .. T.safeName(inst) .. " [" .. T.className(inst) .. "]" .. T.instanceExtra(inst, true)
            end)
            if not okLine then
                line = string.rep("  ", depth) .. "<?> [<error>]"
            end
            if not add(line) then return false end
            if nodes % 500 == 0 then
                Dump.logLine(string.format("[tree] %d nodes ...", nodes))
            end
            return true
        end,
    })
    truncated = truncated or stats.capped
    cancelled = stats.cancelled
    if cancelled then
        add("-- [[UltraDumper: tree cancelled at " .. tostring(nodes) .. " nodes]]")
    elseif truncated then
        add("-- [[UltraDumper: tree truncated at " .. tostring(nodes) .. " nodes / " .. tostring(bytes) .. " bytes]]")
    end
    local content = table.concat(lines, "\n")
    if #content > Config.maxTreeText then
        content = string.sub(content, 1, Config.maxTreeText) .. "\n-- [[UltraDumper: tree.txt truncated at " .. tostring(Config.maxTreeText) .. " bytes]]"
    end
    local ok, err = FS.writeFile(FS.placeFolder() .. "/tree.txt", content)
    if ok then
        Dump.logLine(string.format("[tree] %d nodes, %d bytes, %.2fs -> %s/tree.txt", nodes, #content, os.clock() - t0, FS.placeFolder()))
    else
        Dump.logLine("[tree] write failed: " .. tostring(err))
    end
    return ok, err, nodes
end

-- ---------------------------------------------------------------- properties dump

Dump.PROP_SCHEMA = {
    { "BasePart", { "Position", "Size", "Orientation", "Anchored", "CanCollide", "CanTouch", "CanQuery",
        "Transparency", "Reflectance", "Material", "Color", "BrickColor", "CastShadow", "Massless", "Shape",
        "AssemblyLinearVelocity", "AssemblyAngularVelocity" } },
    { "Model", { "PrimaryPart", "WorldPivot" } },
    { "Humanoid", { "Health", "MaxHealth", "WalkSpeed", "JumpPower", "JumpHeight", "HipHeight", "MoveDirection",
        "RigType", "DisplayDistanceType", "HealthDisplayDistance" } },
    { "Player", { "DisplayName", "UserId", "AccountAge", "Team", "Character", "CameraMode", "Neutral" } },
    { "Camera", { "FieldOfView", "CameraType", "CameraSubject", "CFrame", "Focus" } },
    { "ValueBase", { "Value" } },
    { "GuiObject", { "Visible", "Position", "Size", "AbsolutePosition", "AbsoluteSize", "BackgroundTransparency",
        "BackgroundColor3", "ZIndex", "Rotation", "AnchorPoint", "LayoutOrder", "Active" } },
    { "TextLabel", { "Text", "TextColor3", "TextSize", "Font", "TextScaled", "TextWrapped", "TextXAlignment" } },
    { "TextButton", { "Text", "TextColor3", "TextSize", "Font", "TextScaled", "TextWrapped", "TextXAlignment" } },
    { "TextBox", { "Text", "PlaceholderText", "TextColor3", "TextSize", "Font", "TextScaled", "TextWrapped" } },
    { "ImageLabel", { "Image", "ImageColor3", "ImageTransparency", "ScaleType", "ImageRectOffset", "ImageRectSize", "SliceCenter" } },
    { "ImageButton", { "Image", "ImageColor3", "ImageTransparency", "ScaleType", "ImageRectOffset", "ImageRectSize", "SliceCenter" } },
    { "Sound", { "SoundId", "Volume", "Playing", "Looped", "PlaybackSpeed", "SoundGroup" } },
    { "Attachment", { "Position", "Orientation", "WorldPosition", "Visible" } },
    { "Tool", { "RequiresHandle", "CanBeDropped", "Enabled", "Grip" } },
    { "Team", { "TeamColor", "Score" } },
    { "Decal", { "Texture", "Transparency", "ZIndex", "Face" } },
    { "Texture", { "Texture", "Transparency", "StudsPerTileU", "StudsPerTileV" } },
    { "MeshPart", { "MeshId", "TextureID", "RenderFidelity", "CollisionFidelity" } },
    { "SpecialMesh", { "MeshId", "TextureId", "Scale", "MeshType" } },
    { "Animation", { "AnimationId" } },
    { "ParticleEmitter", { "Texture", "Rate", "Lifetime", "Speed", "SpreadAngle", "Enabled", "Acceleration", "Drag", "LightEmission" } },
    { "Beam", { "Texture", "Enabled", "Width0", "Width1", "Transparency", "Color", "LightEmission" } },
    { "Trail", { "Texture", "Enabled", "Lifetime", "MinLength", "FaceCamera" } },
    { "SurfaceAppearance", { "ColorMap", "NormalMap", "RoughnessMap", "MetalnessMap", "AlphaMode" } },
    { "Sky", { "SkyboxBk", "SkyboxDn", "SkyboxFt", "SkyboxLf", "SkyboxRt", "SkyboxUp", "StarCount", "SunAngularSize" } },
    { "Lighting", { "ClockTime", "TimeOfDay", "Brightness", "Ambient", "OutdoorAmbient", "FogEnd", "FogStart",
        "FogColor", "GlobalShadows", "EnvironmentDiffuseScale", "EnvironmentSpecularScale", "Technology",
        "GeographicLatitude", "ExposureCompensation" } },
    { "ProximityPrompt", { "ActionText", "ObjectText", "HoldDuration", "MaxActivationDistance", "Enabled",
        "KeyboardKeyCode", "RequiresLineOfSight", "Style" } },
    { "ClickDetector", { "MaxActivationDistance", "CursorIcon" } },
    { "BaseScript", { "Enabled", "RunContext", "Disabled" } },
    { "PointLight", { "Brightness", "Color", "Range", "Enabled", "Shadows" } },
    { "SpotLight", { "Brightness", "Color", "Range", "Enabled", "Shadows", "Angle", "Face" } },
    { "SurfaceLight", { "Brightness", "Color", "Range", "Enabled", "Shadows", "Angle", "Face" } },
}

function Dump.propsForInstance(inst)
    local cls = T.className(inst)
    local cached = Dump.propClassCache and Dump.propClassCache[cls]
    if cached then return cached end
    if not Dump.propClassCache then Dump.propClassCache = {} end
    local props = {}
    local seen = {}
    for _, entry in ipairs(Dump.PROP_SCHEMA) do
        if T.hasTagged(inst, entry[1]) then
            for _, prop in ipairs(entry[2]) do
                if not seen[prop] then
                    seen[prop] = true
                    props[#props + 1] = prop
                end
            end
        end
    end
    Dump.propClassCache[cls] = props
    return props
end

function Dump.propertiesInternal()
    FS.ensureFolder(FS.placeFolder())
    Dump.logLine("[properties] walking game...")
    local t0 = os.clock()
    Dump.propClassCache = {}
    local lines = {}
    lines[#lines + 1] = "# Ultra Dumper properties"
    lines[#lines + 1] = "# place " .. T.placeId() .. "  generated " .. T.timestamp()
    lines[#lines + 1] = "# path\tclass\tproperty\tvalue"
    local rows = 0
    local bytes = 0
    local stopped = false
    local function row(path, cls, key, value)
        if rows >= Config.maxPropertyRows then
            stopped = true
            return false
        end
        local line = T.escapeField(path, 500) .. "\t" .. cls .. "\t" .. T.escapeField(key, 80)
            .. "\t" .. T.escapeField(value, 400)
        if bytes + #line + 1 > Config.maxPropertyText then
            stopped = true
            return false
        end
        lines[#lines + 1] = line
        bytes = bytes + #line + 1
        rows = rows + 1
        return true
    end
    local stats = Scan.walk({
        maxNodes = Config.maxTreeNodes,
        includeDetached = true,
        onNode = function(inst, depth, det)
            local path = T.fullName(inst)
            if det then path = "(detached) " .. path end
            local cls = T.className(inst)
            local props = Dump.propsForInstance(inst)
            for i = 1, #props do
                local prop = props[i]
                local ok, v = pcall(function()
                    return inst[prop]
                end)
                if ok and v ~= nil then
                    local okV, rendered = pcall(T.luaValue, v, 0, {})
                    if okV and type(rendered) == "string" then
                        if not row(path, cls, prop, rendered) then return false end
                    end
                end
            end
            local okA, attrs = pcall(function()
                return inst:GetAttributes()
            end)
            if okA and type(attrs) == "table" then
                local keys = {}
                for k in pairs(attrs) do keys[#keys + 1] = k end
                table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
                for _, k in ipairs(keys) do
                    local okV, rendered = pcall(T.luaValue, attrs[k], 0, {})
                    if okV and type(rendered) == "string" then
                        if not row(path, cls, "@attr:" .. tostring(k), rendered) then return false end
                    end
                end
            end
            local okT, tags = pcall(function()
                return inst:GetTags()
            end)
            if okT and type(tags) == "table" and #tags > 0 then
                local sorted = {}
                for _, tag in ipairs(tags) do sorted[#sorted + 1] = tostring(tag) end
                table.sort(sorted)
                if not row(path, cls, "@tags", table.concat(sorted, ",")) then return false end
            end
            return true
        end,
    })
    if stopped or stats.capped then
        lines[#lines + 1] = "-- [[UltraDumper: properties truncated at " .. tostring(rows) .. " rows / " .. tostring(bytes) .. " bytes]]"
    elseif stats.cancelled then
        lines[#lines + 1] = "-- [[UltraDumper: properties cancelled at " .. tostring(rows) .. " rows]]"
    end
    local content = table.concat(lines, "\n")
    if #content > Config.maxPropertyText then
        content = string.sub(content, 1, Config.maxPropertyText) .. "\n-- [[truncated at maxPropertyText]]"
    end
    local ok, err = FS.writeFile(FS.placeFolder() .. "/properties.txt", content)
    if ok then
        Dump.logLine(string.format("[properties] %d rows, %d bytes, %.2fs -> %s/properties.txt", rows, #content, os.clock() - t0, FS.placeFolder()))
    else
        Dump.logLine("[properties] write failed: " .. tostring(err))
    end
    return ok, err, rows
end

-- ---------------------------------------------------------------- asset id dump

Dump.ASSET_PROPS = {
    { "Sound", { "SoundId" } },
    { "Decal", { "Texture" } },
    { "Texture", { "Texture" } },
    { "ImageLabel", { "Image" } },
    { "ImageButton", { "Image" } },
    { "MeshPart", { "MeshId", "TextureID" } },
    { "SpecialMesh", { "MeshId", "TextureId" } },
    { "Animation", { "AnimationId" } },
    { "ParticleEmitter", { "Texture" } },
    { "Beam", { "Texture" } },
    { "Trail", { "Texture" } },
    { "SurfaceAppearance", { "ColorMap", "NormalMap", "RoughnessMap", "MetalnessMap" } },
    { "Sky", { "SkyboxBk", "SkyboxDn", "SkyboxFt", "SkyboxLf", "SkyboxRt", "SkyboxUp" } },
    { "ScrollingFrame", { "TopImage", "MidImage", "BottomImage" } },
}

function Dump.assetPropsForInstance(inst)
    local cls = T.className(inst)
    local cache = Dump.assetClassCache
    if not cache then
        cache = {}
        Dump.assetClassCache = cache
    end
    local cached = cache[cls]
    if cached then return cached end
    local props = {}
    local seen = {}
    for _, entry in ipairs(Dump.ASSET_PROPS) do
        if T.hasTagged(inst, entry[1]) then
            for _, prop in ipairs(entry[2]) do
                if not seen[prop] then
                    seen[prop] = true
                    props[#props + 1] = prop
                end
            end
        end
    end
    cache[cls] = props
    return props
end

function Dump.assetsInternal()
    FS.ensureFolder(FS.placeFolder())
    Dump.logLine("[assets] collecting asset ids...")
    local t0 = os.clock()
    Dump.assetClassCache = {}
    local assets = {}
    local uniqueCount = 0
    local totalRefs = 0
    local capped = false
    local function addId(id, owner)
        if type(id) ~= "string" or id == "" then return end
        if #id > 24 then return end
        local rec = assets[id]
        if not rec then
            if uniqueCount >= Config.maxAssetRefs then
                capped = true
                return
            end
            rec = { id = id, count = 0, owners = {} }
            assets[id] = rec
            uniqueCount = uniqueCount + 1
        end
        rec.count = rec.count + 1
        totalRefs = totalRefs + 1
        if #rec.owners < 6 and rec.owners[#rec.owners] ~= owner then
            rec.owners[#rec.owners + 1] = owner
        end
    end
    local function addFromString(value, owner, allowBare)
        if type(value) ~= "string" or value == "" then return end
        local found = false
        for id in string.gmatch(value, "rbxassetid://(%d+)") do
            addId(id, owner)
            found = true
        end
        if not found and allowBare and string.match(value, "^%d+$") then
            addId(value, owner)
        end
    end
    local stats = Scan.walk({
        maxNodes = Config.maxTreeNodes,
        includeDetached = true,
        onNode = function(inst, depth, det)
            local owner = T.fullName(inst)
            if det then owner = "(detached) " .. owner end
            local props = Dump.assetPropsForInstance(inst)
            for i = 1, #props do
                local ok, v = pcall(function()
                    return inst[props[i]]
                end)
                if ok then
                    addFromString(v, owner, true)
                end
            end
            local okA, attrs = pcall(function()
                return inst:GetAttributes()
            end)
            if okA and type(attrs) == "table" then
                for _, v in pairs(attrs) do
                    if type(v) == "string" then
                        addFromString(v, owner, false)
                    end
                end
            end
            if capped then return false end
            return true
        end,
    })
    -- Asset ids referenced inside dumped script sources
    local scriptItems = Scripts.state.items or {}
    for i = 1, #scriptItems do
        local it = scriptItems[i]
        if it.source then
            local owner = "script:" .. it.path
            for id in string.gmatch(it.source, "rbxassetid://(%d+)") do
                addId(id, owner)
                if capped then break end
            end
        end
        if i % 4 == 0 then task.wait() end
        if capped then break end
    end
    local list = {}
    for _, rec in pairs(assets) do list[#list + 1] = rec end
    table.sort(list, function(a, b)
        if a.count == b.count then
            return (tonumber(a.id) or 0) < (tonumber(b.id) or 0)
        end
        return a.count > b.count
    end)
    local lines = {}
    lines[#lines + 1] = "# Ultra Dumper asset ids"
    lines[#lines + 1] = "# place " .. T.placeId() .. "  generated " .. T.timestamp()
    lines[#lines + 1] = string.format("# unique %d  references %d%s", uniqueCount, totalRefs, capped and "  CAPPED at maxAssetRefs" or "")
    lines[#lines + 1] = ""
    local ids = {}
    for _, rec in ipairs(list) do
        ids[#ids + 1] = rec.id
        lines[#lines + 1] = string.format("%s | refs=%d | owners: %s", rec.id, rec.count, table.concat(rec.owners, " ; "))
    end
    local ok, err = FS.writeFile(FS.placeFolder() .. "/assets.txt", table.concat(lines, "\n"))
    if ok then
        Dump.logLine(string.format("[assets] %d unique ids, %d refs, %.2fs -> %s/assets.txt", uniqueCount, totalRefs, os.clock() - t0, FS.placeFolder()))
    else
        Dump.logLine("[assets] write failed: " .. tostring(err))
    end
    table.sort(ids, function(a, b)
        return (tonumber(a) or 0) < (tonumber(b) or 0)
    end)
    FS.writeFile(FS.placeFolder() .. "/asset_ids.txt", table.concat(ids, "\n"))
    return ok, err, uniqueCount, totalRefs
end

-- ---------------------------------------------------------------- report

function Dump.reportInternal()
    FS.ensureFolder(FS.placeFolder())
    local t0 = os.clock()
    local lines = {}
    local function add(s) lines[#lines + 1] = tostring(s) end
    add("Ultra Dumper v" .. SCRIPT_VERSION .. " report")
    add("place " .. T.placeId() .. "  generated " .. T.timestamp())
    add("executor " .. T.executorName())
    add("")
    local snap = Scan.state.snapshot or Scan.snapshot({ force = false })
    add("== snapshot ==")
    add(Scan.summaryText(snap))
    local classCounts = {}
    local nodes = snap.nodes or {}
    for i = 1, #nodes do
        local c = T.className(nodes[i])
        classCounts[c] = (classCounts[c] or 0) + 1
        if i % 20000 == 0 then task.wait() end
    end
    local classList = {}
    for c, n in pairs(classCounts) do classList[#classList + 1] = { c, n } end
    table.sort(classList, function(a, b)
        if a[2] == b[2] then return a[1] < b[1] end
        return a[2] > b[2]
    end)
    add("")
    add("== top classes ==")
    for i = 1, math.min(#classList, 40) do
        add(string.format("%-32s %d", classList[i][1], classList[i][2]))
    end

    add("")
    add("== scripts ==")
    local withSrc, withoutSrc, cachedBytes = Scripts.counts()
    add(string.format("scanned=%s  total=%d  with source=%d  failed=%d  not_cached=%d  duplicate=%d  bytecode=%d  cached=%d bytes",
        tostring(Scripts.state.scanned), #(Scripts.state.items or {}), withSrc, withoutSrc,
        Scripts.skippedCount and Scripts.skippedCount() or 0,
        Scripts.state.duplicates or 0, Scripts.state.bytecodeCount or 0, cachedBytes))
    local methods = {}
    for m, n in pairs(Scripts.state.methodCounts or {}) do methods[#methods + 1] = { m, n } end
    table.sort(methods, function(a, b) return a[2] > b[2] end)
    if #methods > 0 then
        local parts = {}
        for _, e in ipairs(methods) do parts[#parts + 1] = e[1] .. "=" .. e[2] end
        add("methods: " .. table.concat(parts, ", "))
    end
    local big = {}
    for _, it in ipairs(Scripts.state.items or {}) do
        if it.source then big[#big + 1] = it end
    end
    table.sort(big, function(a, b) return (a.bytes or 0) > (b.bytes or 0) end)
    add("largest scripts:")
    for i = 1, math.min(#big, 15) do
        add(string.format("  %8d  %s  [%s]", big[i].bytes or 0, big[i].path, tostring(big[i].method or "?")))
    end

    add("")
    add("== remotes ==")
    local remotes = Remotes.state.items or {}
    local rClass = {}
    local inbound = 0
    for _, r in ipairs(remotes) do
        rClass[r.class] = (rClass[r.class] or 0) + 1
        if r.inbound then inbound = inbound + 1 end
    end
    add(string.format("remotes=%d  with live inbound connections=%d", #remotes, inbound))
    local rNames = {}
    for c, n in pairs(rClass) do rNames[#rNames + 1] = { c, n } end
    table.sort(rNames, function(a, b) return a[2] > b[2] end)
    for _, e in ipairs(rNames) do
        add(string.format("  %-24s %d", e[1], e[2]))
    end

    add("")
    add("== spy ==")
    add(string.format("captured=%d  stored=%d  unique remotes spied=%d",
        Spy.state.totalCaptured or 0, #(Spy.state.calls or {}), (function()
            local n = 0
            for _ in pairs(Spy.state.lastByRemote or {}) do n = n + 1 end
            return n
        end)()))

    add("")
    add("== outputs ==")
    for _, name in ipairs({ "scripts/scripts_index.txt", "scripts/all_scripts.txt", "tree.txt", "properties.txt",
        "assets.txt", "asset_ids.txt", "remotes.txt", "remotes.json", "spy_log.txt", "capabilities.txt" }) do
        local path = FS.placeFolder() .. "/" .. name
        local exists = FS.fileExists(path)
        add(string.format("  %-32s %s", name, exists and "written" or "-"))
    end
    add(string.format("report generated in %.2fs", os.clock() - t0))
    local reportText = table.concat(lines, "\n")
    Dump.lastReport = reportText
    local ok, err = FS.writeFile(FS.placeFolder() .. "/report.txt", reportText)
    if ok then
        Dump.logLine("[report] -> " .. FS.placeFolder() .. "/report.txt")
    else
        Dump.logLine("[report] write failed: " .. tostring(err))
    end
    return ok, err
end

function Dump.fullInternal()
    local folder = FS.placeFolder()
    FS.ensureFolder(folder)
    Dump.logLine("=== FULL DUMP START " .. T.timestamp() .. " ===")
    Dump.logLine("place " .. T.placeId() .. "  executor " .. T.executorName() .. "  version " .. SCRIPT_VERSION)
    Dump.logLine(Scan.summaryText(Scan.snapshot({ force = true })))
    local function phase(name, fn)
        local t0 = os.clock()
        local ok, err = pcall(fn)
        if not ok then
            Dump.logLine("[" .. name .. "] ERROR: " .. tostring(err))
        else
            Dump.logLine(string.format("[%s] %.2fs", name, os.clock() - t0))
        end
        return ok
    end
    phase("scripts", Scripts.dumpAllInternal)
    if not Scan.isCancelled() then phase("tree", Dump.treeInternal) end
    if not Scan.isCancelled() then phase("properties", Dump.propertiesInternal) end
    if not Scan.isCancelled() then phase("assets", Dump.assetsInternal) end
    if not Scan.isCancelled() then phase("remotes", Remotes.dumpInternal) end
    phase("spy", Spy.dumpLog)
    phase("capabilities", function()
        local okC, errC = FS.writeFile(folder .. "/capabilities.txt", Cap.text())
        if not okC then error(tostring(errC)) end
    end)
    phase("report", Dump.reportInternal)
    Dump.logLine("=== FULL DUMP DONE " .. T.timestamp() .. " -> " .. folder .. "/ ===")
    FS.writeFile(folder .. "/dump_log.txt", table.concat(Dump.fileLog, "\n"))
end


-- ---------------------------------------------------------------- auto farm maker

Maker.state = {
    scanned = false,
    items = {},
    totalRemotes = 0,
    skippedRemotes = 0,
    preview = "",
    generated = false,
    generatedCode = "",
}

-- Only real server remotes are farm candidates. Bindables are client-side only.
Maker.ALLOWED_CLASSES = {
    RemoteEvent = true,
    RemoteFunction = true,
    UnreliableRemoteEvent = true,
}

-- Subtrees owned by Roblox internals or client-only GUI containers.
Maker.EXCLUDED_SEGMENTS = {
    RobloxReplicatedStorage = true,
    CoreGui = true,
    PlayerGui = true,
    PlayerScripts = true,
    StarterGui = true,
    StarterPack = true,
    StarterPlayer = true,
}

Maker.POSITIVE = {
    { "reward", 6 }, { "claim", 6 }, { "collect", 5 }, { "cash", 5 }, { "coin", 4 }, { "gem", 4 },
    { "spin", 5 }, { "daily", 5 }, { "quest", 4 }, { "gift", 4 }, { "bonus", 5 }, { "redeem", 5 },
    { "crate", 4 }, { "chest", 4 }, { "egg", 4 }, { "hatch", 4 }, { "pet", 3 },
    { "farm", 5 }, { "harvest", 5 }, { "mine", 4 }, { "attack", 4 }, { "hit", 3 }, { "damage", 3 },
    { "click", 3 }, { "tap", 3 }, { "earn", 4 }, { "win", 3 }, { "rebirth", 5 }, { "sell", 4 },
    { "deposit", 3 }, { "withdraw", 3 }, { "upgrade", 3 }, { "train", 3 }, { "auto", 4 },
    { "idle", 3 }, { "work", 3 }, { "fish", 4 }, { "catch", 4 }, { "fight", 3 }, { "boss", 3 },
    { "vote", 3 }, { "start", 2 }, { "play", 2 }, { "action", 2 }, { "event", 2 },
    { "spawn", 2 }, { "timer", 2 }, { "boost", 3 },
    { "power", 3 }, { "speed", 2 }, { "jump", 2 }, { "zone", 2 }, { "equip", 2 },
    { "clicked", 3 }, { "gain", 3 }, { "resource", 3 }, { "wood", 3 }, { "crop", 3 }, { "seed", 3 },
    { "plant", 4 }, { "water", 3 }, { "level", 2 }, { "xp", 3 }, { "progress", 2 },
}

Maker.NEGATIVE = {
    { "admin", 8 }, { "ban", 8 }, { "kick", 8 }, { "report", 6 }, { "chat", 6 }, { "message", 5 },
    { "send", 3 }, { "prompt", 6 }, { "purchase", 5 }, { "robux", 6 }, { "trade", 5 }, { "accept", 4 },
    { "decline", 4 }, { "friend", 5 }, { "guild", 4 }, { "clan", 4 }, { "leaderboard", 5 },
    { "teleport", 3 }, { "mute", 4 }, { "analytics", 3 }, { "debug", 4 }, { "test", 3 },
    { "internal", 3 }, { "system", 3 }, { "feedback", 4 }, { "delete", 4 }, { "reset", 2 },
    { "settings", 3 }, { "config", 3 }, { "error", 3 }, { "ping", 4 }, { "heartbeat", 4 },
    { "spam", 4 }, { "hack", 4 }, { "exploit", 4 },
    { "referred", 10 }, { "integrity", 10 }, { "device", 8 }, { "camera", 8 }, { "capability", 8 },
    { "profile", 6 }, { "block", 8 }, { "party", 8 }, { "details", 6 }, { "localization", 10 },
    { "processor", 8 }, { "capture", 8 }, { "asset", 6 }, { "sender", 6 },
}

function Maker.tokenize(str)
    local s = tostring(str or "")
    s = string.gsub(s, "(%l)(%u)", "%1 %2")
    local tokens = {}
    for word in string.gmatch(s, "[%a]+") do
        tokens[#tokens + 1] = string.lower(word)
    end
    return tokens
end

function Maker.wordHas(token, kw)
    if token == kw then return true end
    local kl = #kw
    if #token < kl then return false end
    if string.sub(token, 1, kl) == kw then return true end
    if string.sub(token, -kl) == kw then return true end
    return false
end

function Maker.isEligibleRemote(item)
    if not Maker.ALLOWED_CLASSES[item.class or ""] then
        return false
    end
    for _, seg in ipairs(item.segments or {}) do
        if Maker.EXCLUDED_SEGMENTS[seg] then
            return false
        end
    end
    return true
end

function Maker.argsFromLast(last)
    if last and last.complete and type(last.argsCode) == "string" and last.argsCode ~= "" then
        return last.argsCode
    end
    return ""
end

function Maker.scoreItem(item)
    -- Path only: class names like RemoteEvent would otherwise add a phantom "event" hit.
    local tokens = Maker.tokenize(item.path)
    local score = 0
    local positiveHits = 0
    for _, pair in ipairs(Maker.POSITIVE) do
        local kw = pair[1]
        for _, tok in ipairs(tokens) do
            if Maker.wordHas(tok, kw) then
                score = score + pair[2]
                positiveHits = positiveHits + 1
                break
            end
        end
    end
    for _, pair in ipairs(Maker.NEGATIVE) do
        local kw = pair[1]
        for _, tok in ipairs(tokens) do
            if Maker.wordHas(tok, kw) then
                score = score - pair[2]
                break
            end
        end
    end
    if item.class == "RemoteEvent" then
        score = score + 2
    elseif item.class == "RemoteFunction" then
        score = score + 1
    elseif item.class == "UnreliableRemoteEvent" then
        score = score + 1
    elseif item.class == "BindableEvent" or item.class == "BindableFunction" then
        score = score - 4
    end
    local last = Spy.state.lastByRemote[item.inst]
    local spyHit = false
    local argsKnown = false
    if last then
        if last.method == "FireServer" or last.method == "InvokeServer" then
            score = score + 5
            spyHit = true
        end
        if last.complete then
            score = score + 2
        end
        argsKnown = Maker.argsFromLast(last) ~= ""
    end
    return score, positiveHits, spyHit, argsKnown
end

function Maker.analyze()
    local remoteItems = Remotes.scan()
    local scored = {}
    local skipped = 0
    for _, r in ipairs(remoteItems) do
        local item = { inst = r.inst, path = r.path, segments = r.segments, class = r.class }
        if Maker.isEligibleRemote(item) then
            local score, positiveHits, spyHit, argsKnown = Maker.scoreItem(item)
            item.score = score
            item.positiveHits = positiveHits
            item.spyHit = spyHit
            item.argsKnown = argsKnown
            item.spied = Spy.state.lastByRemote[r.inst] ~= nil
            if score > 0 and (spyHit or positiveHits > 0) then
                scored[#scored + 1] = item
            end
        else
            skipped = skipped + 1
        end
    end
    table.sort(scored, function(a, b)
        if a.score == b.score then
            if a.spyHit ~= b.spyHit then
                return a.spyHit
            end
            if a.argsKnown ~= b.argsKnown then
                return a.argsKnown
            end
            return a.path < b.path
        end
        return a.score > b.score
    end)
    local pool = {}
    for _, it in ipairs(scored) do
        if #pool < MAX_MAKER_ROWS then
            pool[#pool + 1] = it
        end
    end
    local autoSelected = 0
    for _, it in ipairs(pool) do
        it.selected = false
        if autoSelected < MAX_AUTO_SELECTED_REMOTES and it.score >= AUTO_SELECT_MIN_SCORE then
            it.selected = true
            autoSelected = autoSelected + 1
        end
    end
    Maker.state.items = pool
    Maker.state.scanned = true
    Maker.state.totalRemotes = #remoteItems
    Maker.state.skippedRemotes = skipped
    if Maker.onChanged then
        pcall(Maker.onChanged)
    end
    return #pool, #remoteItems, skipped
end

function Maker.selectedCount()
    local count = 0
    for _, it in ipairs(Maker.state.items) do
        if it.selected then count = count + 1 end
    end
    return count
end

function Maker.toggle(index)
    local it = Maker.state.items[index]
    if not it then return false end
    if it.selected then
        it.selected = false
    else
        if Maker.selectedCount() >= MAX_SELECTED_REMOTES then
            UI.notify("Selection limit", "Max " .. tostring(MAX_SELECTED_REMOTES) .. " remotes selected", "warn")
            return false
        end
        it.selected = true
    end
    if Maker.onChanged then
        pcall(Maker.onChanged)
    end
    return true
end

function Maker.selectTop()
    for _, it in ipairs(Maker.state.items) do
        it.selected = false
    end
    local count = 0
    for _, it in ipairs(Maker.state.items) do
        if count >= MAX_AUTO_SELECTED_REMOTES then break end
        if (it.score or 0) >= AUTO_SELECT_MIN_SCORE then
            it.selected = true
            count = count + 1
        end
    end
    if Maker.onChanged then
        pcall(Maker.onChanged)
    end
end

function Maker.clearSelection()
    for _, it in ipairs(Maker.state.items) do
        it.selected = false
    end
    if Maker.onChanged then
        pcall(Maker.onChanged)
    end
end

function Maker.shortLabel(path)
    local parts = {}
    for seg in string.gmatch(tostring(path), "[^%.]+") do
        parts[#parts + 1] = seg
    end
    if #parts >= 3 then
        return parts[#parts - 1] .. "." .. parts[#parts]
    end
    return tostring(path)
end

function Maker.pickMethod(item)
    local cls = item.class
    local default
    if cls == "RemoteFunction" then
        default = "InvokeServer"
    elseif cls == "BindableEvent" then
        default = "Fire"
    elseif cls == "BindableFunction" then
        default = "Invoke"
    else
        default = "FireServer"
    end
    local last = Spy.state.lastByRemote[item.inst]
    if last and last.method then
        local valid = false
        if cls == "RemoteEvent" or cls == "UnreliableRemoteEvent" then
            valid = (last.method == "FireServer")
        elseif cls == "RemoteFunction" then
            valid = (last.method == "InvokeServer")
        elseif cls == "BindableEvent" then
            valid = (last.method == "Fire")
        elseif cls == "BindableFunction" then
            valid = (last.method == "Invoke")
        end
        if valid then
            return last.method, Maker.argsFromLast(last)
        end
    end
    return default, ""
end

Maker.TAIL = [==[
}

local State = {
    running = false,
    entries = {},
}

local function pack(...)
    return { n = select("#", ...), ... }
end

local function resolveRemote(segments)
    local node = game
    for _, segment in ipairs(segments) do
        if not node then return nil end
        local ok, child = pcall(function()
            return node:FindFirstChild(segment)
        end)
        if not ok or not child then return nil end
        node = child
    end
    return node
end

local function compileArgs(source)
    if source == nil or source == "" then
        return function() return end
    end
    if type(loadstring) ~= "function" then
        return function() return end
    end
    local ok, fn = pcall(function()
        return loadstring("return " .. source)
    end)
    if ok and type(fn) == "function" then
        return fn
    end
    return function() return end
end

for i = 1, #REMOTES do
    local def = REMOTES[i]
    local inst = resolveRemote(def.path)
    if inst then
        State.entries[#State.entries + 1] = {
            inst = inst,
            name = def.name,
            path = def.path,
            method = def.method,
            interval = def.interval or CONFIG.DefaultInterval,
            hasArgs = def.hasArgs == true,
            enabled = true,
            argFn = compileArgs(def.argsSource),
            nextAt = 0,
        }
    end
end

local function new(class, props, parent)
    local obj = Instance.new(class)
    if props then
        for k, v in pairs(props) do
            obj[k] = v
        end
    end
    if parent then
        obj.Parent = parent
    end
    return obj
end

local gui = Instance.new("ScreenGui")
gui.Name = "UltraAutoFarmGui"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
local mounted = false
if type(gethui) == "function" then
    local ok, h = pcall(gethui)
    if ok and h then
        local ok2 = pcall(function() gui.Parent = h end)
        if ok2 and gui.Parent == h then mounted = true end
    end
end
if not mounted then
    local ok = pcall(function() gui.Parent = game:GetService("CoreGui") end)
    if ok and gui.Parent then mounted = true end
end
if not mounted then
    pcall(function() gui.Parent = LocalPlayer:WaitForChild("PlayerGui", 5) end)
end
if type(protectgui) == "function" then
    pcall(protectgui, gui)
end

local panel = new("Frame", {
    Name = "UltraAutoFarmPanel",
    Position = UDim2.new(0, 24, 0, 24),
    Size = UDim2.new(0, 330, 0, 0),
    AutomaticSize = Enum.AutomaticSize.Y,
    BackgroundColor3 = Color3.fromRGB(16, 18, 28),
    BackgroundTransparency = 0.05,
    BorderSizePixel = 0,
}, gui)
new("UICorner", { CornerRadius = UDim.new(0, 14) }, panel)
new("UIStroke", { Color = Color3.fromRGB(255, 255, 255), Transparency = 0.82, Thickness = 1 }, panel)
new("UIPadding", {
    PaddingTop = UDim.new(0, 12),
    PaddingBottom = UDim.new(0, 12),
    PaddingLeft = UDim.new(0, 12),
    PaddingRight = UDim.new(0, 12),
}, panel)
new("UIListLayout", {
    Padding = UDim.new(0, 6),
    SortOrder = Enum.SortOrder.LayoutOrder,
}, panel)

local header = new("Frame", {
    Size = UDim2.new(1, 0, 0, 34),
    BackgroundTransparency = 1,
    LayoutOrder = 1,
}, panel)
new("TextLabel", {
    Text = "Ultra Auto Farm",
    Font = Enum.Font.GothamBold,
    TextSize = 15,
    TextColor3 = Color3.fromRGB(240, 244, 255),
    TextXAlignment = Enum.TextXAlignment.Left,
    BackgroundTransparency = 1,
    Position = UDim2.new(0, 0, 0, 0),
    Size = UDim2.new(1, 0, 0, 18),
}, header)
new("TextLabel", {
    Text = "generated by Ultra Dumper v]==] .. SCRIPT_VERSION .. [==[ - drag header to move",
    Font = Enum.Font.Gotham,
    TextSize = 10,
    TextColor3 = Color3.fromRGB(150, 160, 185),
    TextXAlignment = Enum.TextXAlignment.Left,
    BackgroundTransparency = 1,
    Position = UDim2.new(0, 0, 0, 18),
    Size = UDim2.new(1, 0, 0, 14),
}, header)

local controlRow = new("Frame", {
    Size = UDim2.new(1, 0, 0, 32),
    BackgroundTransparency = 1,
    LayoutOrder = 2,
}, panel)

local masterBtn = new("TextButton", {
    Text = "START",
    Font = Enum.Font.GothamBold,
    TextSize = 13,
    TextColor3 = Color3.fromRGB(240, 244, 255),
    BackgroundColor3 = Color3.fromRGB(40, 150, 100),
    BorderSizePixel = 0,
    AutoButtonColor = true,
    Size = UDim2.new(0, 92, 1, 0),
}, controlRow)
new("UICorner", { CornerRadius = UDim.new(0, 8) }, masterBtn)

local statusLabel = new("TextLabel", {
    Text = "Stopped",
    Font = Enum.Font.Gotham,
    TextSize = 11,
    TextColor3 = Color3.fromRGB(170, 180, 205),
    TextXAlignment = Enum.TextXAlignment.Right,
    BackgroundTransparency = 1,
    Position = UDim2.new(0, 100, 0, 0),
    Size = UDim2.new(1, -100, 1, 0),
}, controlRow)

local rowsHeight = 24
if #State.entries > 0 then
    rowsHeight = math.min(#State.entries, 8) * 36
end

local rows = new("ScrollingFrame", {
    Size = UDim2.new(1, 0, 0, rowsHeight),
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    ScrollBarThickness = 3,
    CanvasSize = UDim2.new(0, 0, 0, 0),
    AutomaticCanvasSize = Enum.AutomaticSize.Y,
    LayoutOrder = 3,
}, panel)
new("UIListLayout", {
    Padding = UDim.new(0, 4),
    SortOrder = Enum.SortOrder.LayoutOrder,
}, rows)

if #State.entries == 0 then
    new("TextLabel", {
        Text = "No remotes resolved - re-run Ultra Dumper and regenerate.",
        Font = Enum.Font.Gotham,
        TextSize = 11,
        TextColor3 = Color3.fromRGB(150, 160, 185),
        TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left,
        BackgroundTransparency = 1,
        Size = UDim2.new(1, 0, 0, 24),
    }, rows)
end

for i, e in ipairs(State.entries) do
    local entry = e
    local row = new("Frame", {
        Size = UDim2.new(1, 0, 0, 32),
        BackgroundColor3 = Color3.fromRGB(30, 34, 50),
        BackgroundTransparency = 0.25,
        BorderSizePixel = 0,
        LayoutOrder = i,
    }, rows)
    new("UICorner", { CornerRadius = UDim.new(0, 8) }, row)

    local enabledBtn = new("TextButton", {
        Text = "ON",
        Font = Enum.Font.GothamBold,
        TextSize = 11,
        TextColor3 = Color3.fromRGB(240, 244, 255),
        BackgroundColor3 = Color3.fromRGB(40, 150, 100),
        BorderSizePixel = 0,
        AutoButtonColor = true,
        AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(0, 6, 0.5, 0),
        Size = UDim2.new(0, 40, 0, 20),
    }, row)
    new("UICorner", { CornerRadius = UDim.new(0, 6) }, enabledBtn)

    new("TextLabel", {
        Text = entry.name,
        Font = Enum.Font.Gotham,
        TextSize = 12,
        TextColor3 = Color3.fromRGB(235, 240, 250),
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
        BackgroundTransparency = 1,
        Position = UDim2.new(0, 54, 0, 2),
        Size = UDim2.new(1, -150, 0, 14),
    }, row)

    local metaLabel = new("TextLabel", {
        Text = "",
        Font = Enum.Font.Gotham,
        TextSize = 10,
        TextColor3 = Color3.fromRGB(150, 160, 185),
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
        BackgroundTransparency = 1,
        Position = UDim2.new(0, 54, 0, 16),
        Size = UDim2.new(1, -150, 0, 12),
    }, row)

    local minusBtn = new("TextButton", {
        Text = "-",
        Font = Enum.Font.GothamBold,
        TextSize = 13,
        TextColor3 = Color3.fromRGB(230, 236, 250),
        BackgroundColor3 = Color3.fromRGB(60, 68, 92),
        BorderSizePixel = 0,
        AutoButtonColor = true,
        AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(1, -80, 0.5, 0),
        Size = UDim2.new(0, 22, 0, 20),
    }, row)
    new("UICorner", { CornerRadius = UDim.new(0, 6) }, minusBtn)

    local plusBtn = new("TextButton", {
        Text = "+",
        Font = Enum.Font.GothamBold,
        TextSize = 13,
        TextColor3 = Color3.fromRGB(230, 236, 250),
        BackgroundColor3 = Color3.fromRGB(60, 68, 92),
        BorderSizePixel = 0,
        AutoButtonColor = true,
        AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(1, -28, 0.5, 0),
        Size = UDim2.new(0, 22, 0, 20),
    }, row)
    new("UICorner", { CornerRadius = UDim.new(0, 6) }, plusBtn)

    local function paintRow()
        enabledBtn.Text = entry.enabled and "ON" or "OFF"
        enabledBtn.BackgroundColor3 = entry.enabled and Color3.fromRGB(40, 150, 100) or Color3.fromRGB(70, 75, 95)
        metaLabel.Text = string.format("%s  %.2fs%s", entry.method, entry.interval, entry.hasArgs and "" or "  no captured args")
    end
    enabledBtn.MouseButton1Click:Connect(function()
        entry.enabled = not entry.enabled
        paintRow()
    end)
    minusBtn.MouseButton1Click:Connect(function()
        entry.interval = math.max(CONFIG.MinInterval, entry.interval - 0.1)
        paintRow()
    end)
    plusBtn.MouseButton1Click:Connect(function()
        entry.interval = math.min(CONFIG.MaxInterval, entry.interval + 0.1)
        paintRow()
    end)
    paintRow()
end

local function refreshMaster()
    if State.running then
        masterBtn.Text = "STOP"
        masterBtn.BackgroundColor3 = Color3.fromRGB(190, 60, 70)
        statusLabel.Text = string.format("Running - %d remotes", #State.entries)
    else
        masterBtn.Text = "START"
        masterBtn.BackgroundColor3 = Color3.fromRGB(40, 150, 100)
        statusLabel.Text = string.format("Stopped - %d remotes loaded", #State.entries)
    end
end

masterBtn.MouseButton1Click:Connect(function()
    State.running = not State.running
    if State.running then
        local now = os.clock()
        for i = 1, #State.entries do
            State.entries[i].nextAt = now + (i - 1) * 0.05
        end
    end
    refreshMaster()
end)

local function fireEntry(e)
    local args = pack(e.argFn())
    local method = e.method
    if method == "InvokeServer" then
        e.inst:InvokeServer(unpack(args, 1, args.n))
    elseif method == "Fire" then
        e.inst:Fire(unpack(args, 1, args.n))
    elseif method == "Invoke" then
        e.inst:Invoke(unpack(args, 1, args.n))
    else
        e.inst:FireServer(unpack(args, 1, args.n))
    end
end

task.spawn(function()
    while gui.Parent ~= nil do
        if State.running then
            local now = os.clock()
            for i = 1, #State.entries do
                local e = State.entries[i]
                if e.enabled and now >= e.nextAt then
                    e.nextAt = now + e.interval
                    pcall(fireEntry, e)
                end
            end
        end
        task.wait(CONFIG.TickRate)
    end
end)

if CONFIG.StartEnabled and #State.entries > 0 then
    State.running = true
    local now = os.clock()
    for i = 1, #State.entries do
        State.entries[i].nextAt = now + (i - 1) * 0.05
    end
end
refreshMaster()

local dragging = false
local dragStart = nil
local startPos = nil
header.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        dragging = true
        dragStart = input.Position
        startPos = panel.Position
    end
end)
UserInputService.InputChanged:Connect(function(input)
    if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
        local delta = input.Position - dragStart
        panel.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
    end
end)
UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        dragging = false
    end
end)
]==]

Maker.HEAD = [==[
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local LocalPlayer = Players.LocalPlayer
local unpack = table.unpack or unpack

local CONFIG = {
    DefaultInterval = 1.0,
    MinInterval = 0.1,
    MaxInterval = 30.0,
    TickRate = 0.05,
    StartEnabled = false,
}

local REMOTES = {
]==]

function Maker.countWithArgs(entries)
    local count = 0
    for i = 1, #entries do
        local _, argsSource = Maker.pickMethod(entries[i])
        if argsSource ~= "" then
            count = count + 1
        end
    end
    return count
end

function Maker.buildScript(entries)
    local parts = {}
    local withArgs = Maker.countWithArgs(entries)
    parts[#parts + 1] = "--[[\n"
    parts[#parts + 1] = "    Ultra Auto Farm - generated by Ultra Dumper v" .. SCRIPT_VERSION .. "\n"
    parts[#parts + 1] = "    Place: " .. T.placeId() .. "\n"
    parts[#parts + 1] = "    Generated: " .. T.timestamp() .. "\n"
    parts[#parts + 1] = "    Entries: " .. tostring(#entries) .. "\n"
    parts[#parts + 1] = "    Args captured: " .. tostring(withArgs) .. " / " .. tostring(#entries)
        .. " (entries marked no captured args fire with no arguments)\n"
    parts[#parts + 1] = "    Starts STOPPED. Press START on the panel to run, per-remote ON/OFF and -/+ interval.\n"
    parts[#parts + 1] = "    Run Ultra Dumper > Remotes > Spy: ON, trigger each action once, then Scan & Score again\n"
    parts[#parts + 1] = "    so every entry carries the last spied arguments.\n"
    parts[#parts + 1] = "]]\n"
    parts[#parts + 1] = Maker.HEAD
    for i = 1, #entries do
        local e = entries[i]
        local method, argsSource = Maker.pickMethod(e)
        local interval = 0.9 + ((i * 7) % 5) * 0.1
        local line = "    { name = " .. T.luaQuote(Maker.shortLabel(e.path))
            .. ", path = " .. T.luaValue(e.segments or {}, 0, {})
            .. ", method = " .. T.luaQuote(method)
            .. ", interval = " .. string.format("%.2f", interval)
            .. ", hasArgs = " .. tostring(argsSource ~= "")
            .. ", argsSource = " .. T.luaQuote(argsSource)
            .. " },"
        parts[#parts + 1] = line .. "\n"
    end
    parts[#parts + 1] = Maker.TAIL
    return table.concat(parts)
end

function Maker.generate()
    local selected = {}
    for _, it in ipairs(Maker.state.items) do
        if it.selected then
            selected[#selected + 1] = it
        end
    end
    while #selected > MAX_SELECTED_REMOTES do
        table.remove(selected)
    end
    if #selected == 0 then
        UI.notify("Nothing selected", "Run Analyze first, then tick at least one remote", "warn")
        return false
    end
    local withArgs = Maker.countWithArgs(selected)
    local missingArgs = #selected - withArgs
    local code = Maker.buildScript(selected)
    Maker.state.generated = true
    Maker.state.generatedCode = code
    Maker.state.preview = string.sub(code, 1, Config.maxPreview)
    local saved, saveErr = false, nil
    if FS.canWrite() then
        FS.ensureFolder(FS.placeFolder())
        saved, saveErr = FS.writeFile(FS.placeFolder() .. "/autofarm_generated.lua", code)
    end
    local copied = false
    if type(setclipboard) == "function" then
        local okC = pcall(setclipboard, code)
        copied = okC
    end
    Dump.logLine(string.format("[maker] generated %d remotes (%d with args), %d bytes, saved=%s copied=%s%s",
        #selected, withArgs, #code, tostring(saved), tostring(copied), saved and "" or (" (" .. tostring(saveErr or "no writefile") .. ")")))
    UI.notify("Auto farm generated",
        string.format("%d remotes, %d with args | %s | %s", #selected, withArgs, saved and "saved to autofarm_generated.lua" or "not saved", copied and "copied" or "clipboard failed"),
        "ok")
    if missingArgs > 0 then
        UI.notify("Missing spy args",
            string.format("%d of %d entries have no captured args. Remotes > Spy: ON, trigger the action, then Scan & Score again.", missingArgs, #selected),
            "warn")
    end
    if Maker.onGenerated then
        pcall(Maker.onGenerated)
    end
    return true
end


-- ---------------------------------------------------------------- UI core

UI.THEME = {
    bg = Color3.fromRGB(14, 16, 24),
    panel = Color3.fromRGB(20, 24, 36),
    panel2 = Color3.fromRGB(32, 38, 56),
    text = Color3.fromRGB(236, 240, 250),
    muted = Color3.fromRGB(150, 160, 185),
    accent = Color3.fromRGB(104, 160, 255),
    accent2 = Color3.fromRGB(150, 120, 255),
    good = Color3.fromRGB(74, 222, 128),
    warn = Color3.fromRGB(251, 191, 36),
    bad = Color3.fromRGB(248, 113, 113),
}

UI.connections = {}
UI.pages = {}
UI.pageHooks = {}
UI.tabButtons = {}
UI.activeTab = nil
UI.visible = true
UI.logLines = {}
UI.logBox = nil

function UI.track(conn)
    UI.connections[#UI.connections + 1] = conn
    return conn
end

function UI.new(class, props, children)
    local inst = Instance.new(class)
    if props then
        for k, v in pairs(props) do
            if k ~= "Parent" then
                inst[k] = v
            end
        end
    end
    if children then
        for _, child in ipairs(children) do
            child.Parent = inst
        end
    end
    if props and props.Parent then
        inst.Parent = props.Parent
    end
    return inst
end

function UI.corner(inst, radius)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, radius or 8)
    c.Parent = inst
    return c
end

function UI.stroke(inst, color, thickness, transparency)
    local s = Instance.new("UIStroke")
    s.Color = color or UI.THEME.stroke or Color3.new(1, 1, 1)
    s.Thickness = thickness or 1
    s.Transparency = transparency or 0.85
    s.Parent = inst
    return s
end

function UI.pad(inst, l, r, t, b)
    local p = Instance.new("UIPadding")
    p.PaddingLeft = UDim.new(0, l)
    p.PaddingRight = UDim.new(0, r)
    p.PaddingTop = UDim.new(0, t)
    p.PaddingBottom = UDim.new(0, b)
    p.Parent = inst
    return p
end

function UI.list(inst, gap, order)
    local lay = Instance.new("UIListLayout")
    lay.Padding = UDim.new(0, gap or 4)
    lay.SortOrder = order or Enum.SortOrder.LayoutOrder
    lay.Parent = inst
    return lay
end

function UI.label(parent, text, position, size, opts)
    opts = opts or {}
    local lbl = UI.new("TextLabel", {
        Text = tostring(text),
        Font = opts.bold and Enum.Font.GothamBold or (opts.mono and Enum.Font.Code or Enum.Font.Gotham),
        TextSize = opts.textSize or 13,
        TextColor3 = opts.color or UI.THEME.text,
        TextXAlignment = opts.align or Enum.TextXAlignment.Left,
        TextYAlignment = opts.valign or Enum.TextYAlignment.Center,
        TextWrapped = opts.wrap == true,
        TextTruncate = opts.truncate or Enum.TextTruncate.None,
        BackgroundTransparency = opts.bgTransparency or 1,
        BackgroundColor3 = opts.bg or UI.THEME.panel,
        BorderSizePixel = 0,
        Position = position or UDim2.new(0, 0, 0, 0),
        Size = size or UDim2.new(1, 0, 0, 20),
        LayoutOrder = opts.order or opts.LayoutOrder or 0,
        AutomaticSize = (opts.autoY and Enum.AutomaticSize.Y) or Enum.AutomaticSize.None,
        ZIndex = opts.zIndex or 3,
        Parent = parent,
    })
    return lbl
end

function UI.button(parent, text, position, size, opts)
    opts = opts or {}
    local btn = UI.new("TextButton", {
        Text = tostring(text),
        Font = opts.bold and Enum.Font.GothamBold or Enum.Font.GothamMedium,
        TextSize = opts.textSize or 13,
        TextColor3 = opts.textColor or UI.THEME.text,
        BackgroundColor3 = opts.bg or UI.THEME.panel2,
        BackgroundTransparency = opts.transparency or 0.12,
        BorderSizePixel = 0,
        AutoButtonColor = true,
        Position = position or UDim2.new(0, 0, 0, 0),
        Size = size or UDim2.new(0, 100, 0, 30),
        AnchorPoint = opts.anchor or Vector2.new(0, 0),
        ZIndex = opts.zIndex or 3,
        Parent = parent,
    })
    UI.corner(btn, opts.radius or 8)
    UI.stroke(btn, opts.strokeColor or Color3.new(1, 1, 1), 1, opts.strokeTransparency or 0.88)
    if opts.onClick then
        btn.MouseButton1Click:Connect(opts.onClick)
    end
    return btn
end

function UI.textBox(parent, placeholder, position, size, opts)
    opts = opts or {}
    local box = UI.new("TextBox", {
        Text = opts.text or "",
        PlaceholderText = placeholder or "",
        PlaceholderColor3 = UI.THEME.muted,
        Font = opts.mono and Enum.Font.Code or Enum.Font.Gotham,
        TextSize = opts.textSize or 13,
        TextColor3 = UI.THEME.text,
        BackgroundColor3 = UI.THEME.panel2,
        BackgroundTransparency = 0.15,
        BorderSizePixel = 0,
        ClearTextOnFocus = false,
        TextEditable = opts.editable ~= false,
        TextXAlignment = opts.align or Enum.TextXAlignment.Left,
        Position = position or UDim2.new(0, 0, 0, 0),
        Size = size or UDim2.new(0, 140, 0, 30),
        ZIndex = opts.zIndex or 3,
        Parent = parent,
    })
    UI.corner(box, 8)
    UI.stroke(box, Color3.new(1, 1, 1), 1, 0.88)
    if opts.onSubmit then
        box.FocusLost:Connect(function(enterPressed)
            opts.onSubmit(box.Text, enterPressed)
        end)
    end
    return box
end

function UI.scroll(parent, position, size, opts)
    opts = opts or {}
    local sf = UI.new("ScrollingFrame", {
        BackgroundColor3 = UI.THEME.panel,
        BackgroundTransparency = opts.transparency or 0.3,
        BorderSizePixel = 0,
        Position = position or UDim2.new(0, 0, 0, 0),
        Size = size or UDim2.new(1, 0, 1, 0),
        CanvasSize = UDim2.new(0, 0, 0, 0),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        ScrollBarThickness = 4,
        ScrollBarImageColor3 = UI.THEME.accent,
        ZIndex = opts.zIndex or 3,
        Parent = parent,
    })
    UI.corner(sf, 10)
    UI.stroke(sf, Color3.new(1, 1, 1), 1, 0.9)
    UI.pad(sf, 8, 8, 8, 8)
    UI.list(sf, opts.gap or 4)
    return sf
end

function UI.clearScroll(sf)
    for _, child in ipairs(sf:GetChildren()) do
        if not child:IsA("UIListLayout") and not child:IsA("UIPadding") then
            child:Destroy()
        end
    end
end

function UI.row(parent, height, order)
    local row = UI.new("Frame", {
        BackgroundColor3 = UI.THEME.panel2,
        BackgroundTransparency = 0.5,
        BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 0, height or 28),
        LayoutOrder = order or 0,
        ZIndex = 3,
        Parent = parent,
    })
    UI.corner(row, 7)
    return row
end

function UI.textView(parent, position, size)
    local sf = UI.scroll(parent, position, size, { gap = 0 })
    local box = UI.new("TextBox", {
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        Text = "",
        PlaceholderText = "",
        Font = Enum.Font.Code,
        TextSize = 12,
        TextColor3 = UI.THEME.text,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top,
        TextWrapped = true,
        TextEditable = false,
        ClearTextOnFocus = false,
        MultiLine = true,
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        LayoutOrder = 1,
        ZIndex = 3,
        Parent = sf,
    })
    local view = { frame = sf, box = box }
    function view.set(text)
        local s = tostring(text or "")
        local cap = Config.maxPreview or 250000
        if #s > cap then
            s = string.sub(s, 1, cap) .. "\n\n-- [[Ultra Dumper: preview truncated at " .. tostring(cap) .. " chars]]"
        end
        box.Text = s
        sf.CanvasPosition = Vector2.new(0, 0)
    end
    return view
end

function UI.notify(title, desc, kind)
    local color = UI.THEME.accent
    if kind == "ok" then
        color = UI.THEME.good
    elseif kind == "warn" then
        color = UI.THEME.warn
    elseif kind == "error" then
        color = UI.THEME.bad
    end
    if not UI.toastHolder or not UI.toastHolder.Parent then
        return
    end
    local toast = UI.new("Frame", {
        BackgroundColor3 = UI.THEME.panel,
        BackgroundTransparency = 0.08,
        BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 0, 54),
        LayoutOrder = (UI.toastOrder or 0) + 1,
        ZIndex = 20,
        Parent = UI.toastHolder,
    })
    UI.toastOrder = (UI.toastOrder or 0) + 1
    UI.corner(toast, 10)
    UI.stroke(toast, Color3.new(1, 1, 1), 1, 0.86)
    local bar = UI.new("Frame", {
        BackgroundColor3 = color,
        BorderSizePixel = 0,
        Size = UDim2.new(0, 3, 1, -14),
        Position = UDim2.new(0, 8, 0, 7),
        ZIndex = 21,
        Parent = toast,
    })
    UI.corner(bar, 2)
    UI.label(toast, tostring(title or ""), UDim2.new(0, 18, 0, 7), UDim2.new(1, -26, 0, 18), {
        bold = true,
        textSize = 13,
        truncate = Enum.TextTruncate.AtEnd,
        zIndex = 21,
    })
    UI.label(toast, tostring(desc or ""), UDim2.new(0, 18, 0, 25), UDim2.new(1, -26, 0, 22), {
        textSize = 11,
        color = UI.THEME.muted,
        truncate = Enum.TextTruncate.AtEnd,
        zIndex = 21,
    })
    task.delay(4.2, function()
        if toast and toast.Parent then
            toast:Destroy()
        end
    end)
end

function UI.setStatus(text)
    if UI.statusLabel then
        UI.statusLabel.Text = tostring(text or "")
    end
end

function UI.pushLog(line)
    UI.logLines[#UI.logLines + 1] = tostring(line)
    while #UI.logLines > 250 do
        table.remove(UI.logLines, 1)
    end
    if UI.logBox then
        UI.logBox.Text = table.concat(UI.logLines, "\n")
    end
end

function UI.showPage(name)
    UI.activeTab = name
    for tabName, page in pairs(UI.pages) do
        page.Visible = (tabName == name)
    end
    for tabName, btn in pairs(UI.tabButtons) do
        local active = (tabName == name)
        btn.BackgroundTransparency = active and 0.68 or 1
        btn.BackgroundColor3 = UI.THEME.accent
        btn.TextColor3 = active and UI.THEME.text or UI.THEME.muted
        btn.Font = active and Enum.Font.GothamBold or Enum.Font.GothamMedium
        local bar = btn:FindFirstChild("ActiveBar")
        if bar then
            bar.Visible = active
        end
    end
    local hook = UI.pageHooks[name]
    if hook then
        pcall(hook)
    end
end

function UI.toggle(force)
    local want = force
    if want == nil then
        want = not UI.visible
    end
    UI.visible = want
    if UI.main then
        UI.main.Visible = want
    end
    if UI.shadow then
        UI.shadow.Visible = want
    end
    if UI.floatBtn then
        UI.floatBtn.Visible = not want
    end
end

function UI.makePage(name)
    local page = UI.new("Frame", {
        Name = "Page_" .. name,
        BackgroundTransparency = 1,
        Size = UDim2.new(1, 0, 1, 0),
        Visible = false,
        ZIndex = 2,
        Parent = UI.content,
    })
    UI.pages[name] = page
    return page
end

function UI.addTabButton(name, glyph)
    local order = 0
    for _ in pairs(UI.tabButtons) do
        order = order + 1
    end
    local btn = UI.button(UI.sidebar, glyph .. "  " .. name, UDim2.new(0, 0, 0, 0), UDim2.new(1, 0, 0, 34), {
        bold = false,
        onClick = function()
            UI.showPage(name)
        end,
    })
    btn.LayoutOrder = order
    btn.TextXAlignment = Enum.TextXAlignment.Left
    UI.pad(btn, 12, 6, 0, 0)
    local bar = UI.new("Frame", {
        Name = "ActiveBar",
        BackgroundColor3 = UI.THEME.accent,
        BorderSizePixel = 0,
        Size = UDim2.new(0, 3, 1, -12),
        Position = UDim2.new(0, 0, 0, 6),
        Visible = false,
        ZIndex = 5,
        Parent = btn,
    })
    UI.corner(bar, 2)
    UI.tabButtons[name] = btn
    return btn
end

function UI.build()
    local THEME = UI.THEME
    local screen = UI.new("ScreenGui", {
        Name = "UltraDumperGui",
        ResetOnSpawn = false,
        IgnoreGuiInset = true,
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
        DisplayOrder = 500,
    })
    local mounted = false
    if type(gethui) == "function" then
        local ok, h = pcall(gethui)
        if ok and h then
            local ok2 = pcall(function() screen.Parent = h end)
            if ok2 and screen.Parent == h then mounted = true end
        end
    end
    if not mounted then
        local ok = pcall(function() screen.Parent = game:GetService("CoreGui") end)
        if ok and screen.Parent then mounted = true end
    end
    if not mounted then
        local ok = pcall(function() screen.Parent = LOCAL_PLAYER:WaitForChild("PlayerGui", 5) end)
        if ok and screen.Parent then mounted = true end
    end
    if type(protectgui) == "function" then
        pcall(protectgui, screen)
    end
    UI.screen = screen

    local W, H = 900, 580

    local shadow = UI.new("Frame", {
        Name = "Shadow",
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 5, 0.5, 7),
        Size = UDim2.fromOffset(W + 10, H + 12),
        BackgroundColor3 = Color3.new(0, 0, 0),
        BackgroundTransparency = 0.45,
        BorderSizePixel = 0,
        ZIndex = 1,
        Parent = screen,
    })
    UI.corner(shadow, 20)
    UI.shadow = shadow

    local main = UI.new("Frame", {
        Name = "Main",
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, 0),
        Size = UDim2.fromOffset(W, H),
        BackgroundColor3 = THEME.bg,
        BackgroundTransparency = 0.04,
        BorderSizePixel = 0,
        ClipsDescendants = false,
        ZIndex = 2,
        Parent = screen,
    })
    UI.corner(main, 16)
    UI.stroke(main, Color3.new(1, 1, 1), 1, 0.82)
    UI.main = main

    -- header
    local header = UI.new("Frame", {
        Name = "Header",
        BackgroundTransparency = 1,
        Position = UDim2.new(0, 0, 0, 0),
        Size = UDim2.new(1, 0, 0, 54),
        ZIndex = 3,
        Parent = main,
    })
    local title = UI.label(header, "Ultra Dumper", UDim2.new(0, 18, 0, 9), UDim2.new(0, 300, 0, 22), {
        bold = true,
        textSize = 18,
    })
    local capShort, capTotal = Cap.count()
    UI.label(header, "v" .. SCRIPT_VERSION .. "  -  explorer  /  script dumper  /  remote spy  /  scanner  /  auto farm maker  -  caps " .. tostring(capShort) .. "/" .. tostring(capTotal),
        UDim2.new(0, 18, 0, 30), UDim2.new(0, 700, 0, 16), {
            textSize = 11,
            color = THEME.muted,
        })
    local minBtn = UI.button(header, "-", UDim2.new(1, -76, 0, 12), UDim2.fromOffset(28, 28), {
        textSize = 15,
        bold = true,
        onClick = function()
            UI.toggle(false)
        end,
    })
    local closeBtn = UI.button(header, "x", UDim2.new(1, -42, 0, 12), UDim2.fromOffset(28, 28), {
        textSize = 13,
        bold = true,
        bg = Color3.fromRGB(120, 40, 48),
        onClick = function()
            if UI.onClose then UI.onClose() end
        end,
    })
    UI.new("Frame", {
        BackgroundColor3 = Color3.new(1, 1, 1),
        BackgroundTransparency = 0.9,
        BorderSizePixel = 0,
        Position = UDim2.new(0, 14, 0, 53),
        Size = UDim2.new(1, -28, 0, 1),
        ZIndex = 3,
        Parent = main,
    })

    -- sidebar
    local sidebar = UI.new("Frame", {
        Name = "Sidebar",
        BackgroundColor3 = THEME.panel,
        BackgroundTransparency = 0.35,
        BorderSizePixel = 0,
        Position = UDim2.new(0, 12, 0, 62),
        Size = UDim2.fromOffset(146, H - 62 - 40),
        ZIndex = 3,
        Parent = main,
    })
    UI.corner(sidebar, 12)
    UI.stroke(sidebar, Color3.new(1, 1, 1), 1, 0.9)
    UI.pad(sidebar, 8, 8, 10, 10)
    UI.list(sidebar, 4)
    UI.sidebar = sidebar
    UI.addTabButton("Explorer", ">")
    UI.addTabButton("Scripts", "=")
    UI.addTabButton("Remotes", "<>")
    UI.addTabButton("Scanner", "%")
    UI.addTabButton("Auto Maker", "*")
    UI.addTabButton("Dump", "v")
    UI.addTabButton("Settings", "#")

    -- content
    local content = UI.new("Frame", {
        Name = "Content",
        BackgroundTransparency = 1,
        Position = UDim2.new(0, 170, 0, 62),
        Size = UDim2.new(1, -182, 1, -102),
        ZIndex = 2,
        Parent = main,
    })
    UI.content = content

    -- status bar
    local status = UI.label(main, "Ready", UDim2.new(0, 18, 1, -30), UDim2.new(0, 420, 0, 20), {
        textSize = 11,
        color = THEME.muted,
        truncate = Enum.TextTruncate.AtEnd,
    })
    UI.statusLabel = status
    local capsShort = string.format("writefile %s   decompile %s   spy %s",
        Cap.has("writefile") and "yes" or "no",
        Cap.has("decompile") and "yes" or "no",
        (Cap.has("hookmetamethod") and Cap.has("getnamecallmethod")) and "yes" or "no")
    UI.label(main, capsShort, UDim2.new(1, -18, 1, -30), UDim2.new(0, 300, 0, 20), {
        textSize = 11,
        color = THEME.muted,
        align = Enum.TextXAlignment.Right,
    })

    -- toasts
    local toastHolder = UI.new("Frame", {
        Name = "Toasts",
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, 0, 0, 0),
        Size = UDim2.fromOffset(290, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        ZIndex = 19,
        Parent = screen,
    })
    UI.toastHolder = toastHolder
    UI.list(toastHolder, 6)

    -- floating button
    local floatBtn = UI.new("TextButton", {
        Name = "FloatBtn",
        Text = "UD",
        Font = Enum.Font.GothamBold,
        TextSize = 14,
        TextColor3 = THEME.text,
        BackgroundColor3 = THEME.accent,
        BackgroundTransparency = 0.05,
        BorderSizePixel = 0,
        AutoButtonColor = false,
        Position = UDim2.new(0, 18, 0, 18),
        Size = UDim2.fromOffset(48, 48),
        Visible = false,
        ZIndex = 30,
        Parent = screen,
    })
    UI.corner(floatBtn, 24)
    UI.stroke(floatBtn, Color3.new(1, 1, 1), 1, 0.7)
    UI.floatBtn = floatBtn

    local floatDrag = { active = false, moved = false, btnStart = nil, pointerStart = nil }
    UI.track(floatBtn.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            floatDrag.active = true
            floatDrag.moved = false
            floatDrag.btnStart = floatBtn.Position
            floatDrag.pointerStart = input.Position
        end
    end))
    UI.track(UserInputService.InputChanged:Connect(function(input)
        if not floatDrag.active then return end
        if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
            local delta = input.Position - floatDrag.pointerStart
            if math.abs(delta.X) + math.abs(delta.Y) > 6 then
                floatDrag.moved = true
            end
            floatBtn.Position = UDim2.new(floatDrag.btnStart.X.Scale, floatDrag.btnStart.X.Offset + delta.X,
                floatDrag.btnStart.Y.Scale, floatDrag.btnStart.Y.Offset + delta.Y)
        end
    end))
    UI.track(UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            floatDrag.active = false
        end
    end))
    UI.track(floatBtn.MouseButton1Click:Connect(function()
        if floatDrag.moved then
            floatDrag.moved = false
            return
        end
        UI.toggle(true)
    end))

    -- window drag
    local winDrag = { active = false, startPos = nil, pointerStart = nil }
    UI.track(header.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            winDrag.active = true
            winDrag.startPos = main.Position
            winDrag.pointerStart = input.Position
        end
    end))
    UI.track(UserInputService.InputChanged:Connect(function(input)
        if not winDrag.active then return end
        if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
            local delta = input.Position - winDrag.pointerStart
            local newPos = UDim2.new(winDrag.startPos.X.Scale, winDrag.startPos.X.Offset + delta.X,
                winDrag.startPos.Y.Scale, winDrag.startPos.Y.Offset + delta.Y)
            main.Position = newPos
            shadow.Position = UDim2.new(newPos.X.Scale, newPos.X.Offset + 5, newPos.Y.Scale, newPos.Y.Offset + 7)
        end
    end))
    UI.track(UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            winDrag.active = false
        end
    end))

    -- pages
    local pages = {
        { "Explorer", Explorer.build },
        { "Scripts", Scripts.buildUI },
        { "Remotes", Remotes.buildUI },
        { "Scanner", Scan.buildUI },
        { "Auto Maker", Maker.buildUI },
        { "Dump", Dump.buildUI },
        { "Settings", UI.buildSettings },
    }
    for _, entry in ipairs(pages) do
        local page = UI.makePage(entry[1])
        local ok, err = pcall(entry[2], page)
        if not ok then
            warn("[UltraDumper] page " .. entry[1] .. " failed: " .. tostring(err))
        end
    end
    UI.showPage("Explorer")
    UI.notify("Ultra Dumper v" .. SCRIPT_VERSION, "RightShift toggles - " .. T.executorName(), "ok")
end


-- ---------------------------------------------------------------- explorer

Explorer.state = {
    selected = nil,
    expanded = {},
    childCache = {},
    rowsScroll = nil,
    inspectorScroll = nil,
    pathLabel = nil,
    searchBox = nil,
    searchMode = false,
    searchResults = {},
    searchToken = 0,
    teleportBtn = nil,
    rendered = false,
}

Explorer.PROPERTY_LIST = {
    { "BasePart", {
        "Position", "Size", "CFrame", "Orientation", "Anchored", "CanCollide", "CanTouch",
        "Transparency", "Reflectance", "Material", "Color", "BrickColor", "Massless", "AssemblyLinearVelocity",
    } },
    { "Model", { "PrimaryPart", "WorldPivot", "ModelStreamingMode" } },
    { "Player", { "DisplayName", "UserId", "Team", "Character", "AccountAge", "CameraMode" } },
    { "Humanoid", { "Health", "MaxHealth", "WalkSpeed", "JumpPower", "JumpHeight", "HipHeight", "RigType" } },
    { "Camera", { "FieldOfView", "CameraType", "CameraSubject", "CFrame" } },
    { "ValueBase", { "Value" } },
    { "GuiObject", { "Visible", "Position", "Size", "AbsolutePosition", "AbsoluteSize", "BackgroundTransparency", "ZIndex" } },
    { "BaseScript", { "Enabled", "RunContext", "Disabled" } },
    { "Sound", { "SoundId", "Volume", "Playing", "Looped", "PlaybackSpeed" } },
    { "Attachment", { "Position", "Orientation", "WorldPosition", "Visible" } },
    { "Tool", { "RequiresHandle", "CanBeDropped", "Enabled" } },
    { "Team", { "TeamColor", "Score" } },
    { "Texture", { "Texture", "StudsPerTileU", "StudsPerTileV" } },
    { "Decal", { "Texture", "Transparency", "ZIndex" } },
}

function Explorer.children(inst)
    local cache = Explorer.state.childCache
    local cached = cache[inst]
    if cached then
        return cached
    end
    local ok, kids = pcall(function()
        return inst:GetChildren()
    end)
    if not ok or type(kids) ~= "table" then
        kids = {}
    end
    pcall(table.sort, kids, function(a, b)
        local an = T.safeName(a)
        local bn = T.safeName(b)
        local al = string.lower(an)
        local bl = string.lower(bn)
        if al == bl then
            if an == bn then
                return T.className(a) < T.className(b)
            end
            return an < bn
        end
        return al < bl
    end)
    cache[inst] = kids
    return kids
end

function Explorer.fmtValue(v)
    local tv = type(v)
    if tv == "string" then return v end
    if tv == "number" then return T.fmtNum(v) end
    if tv == "boolean" or tv == "nil" then return tostring(v) end
    if T.rtype(v) == "Instance" then return T.fullName(v) end
    local ok, s = pcall(T.luaValue, v, 0, {})
    if ok and type(s) == "string" then return s end
    return tostring(v)
end

function Explorer.safeProp(inst, prop)
    local ok, v = pcall(function()
        return inst[prop]
    end)
    if ok then return v, true end
    return nil, false
end

function Explorer.addProp(scroll, order, key, valueText)
    local row = UI.new("Frame", {
        BackgroundColor3 = UI.THEME.panel2,
        BackgroundTransparency = 0.55,
        BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 0, 24),
        LayoutOrder = order,
        ZIndex = 3,
        Parent = scroll,
    })
    UI.corner(row, 6)
    UI.label(row, tostring(key), UDim2.new(0, 8, 0, 0), UDim2.new(0, 110, 1, 0), {
        textSize = 11,
        color = UI.THEME.muted,
        truncate = Enum.TextTruncate.AtEnd,
    })
    UI.label(row, tostring(valueText), UDim2.new(0, 120, 0, 0), UDim2.new(1, -128, 1, 0), {
        textSize = 11,
        truncate = Enum.TextTruncate.AtEnd,
        mono = true,
    })
    return row
end

function Explorer.addSection(scroll, order, title)
    local lbl = UI.label(scroll, tostring(title), UDim2.new(0, 2, 0, 22), UDim2.new(1, -4, 0, 18), {
        bold = true,
        textSize = 11,
        color = UI.THEME.accent,
        order = order,
    })
    return lbl
end

function Explorer.renderInspector(inst)
    local scroll = Explorer.state.inspectorScroll
    if not scroll then return end
    UI.clearScroll(scroll)
    if not inst then
        UI.label(scroll, "Select an instance in the tree.", UDim2.new(0, 0, 0, 0), UDim2.new(1, 0, 0, 24), {
            textSize = 12,
            color = UI.THEME.muted,
            LayoutOrder = 1,
        })
        return
    end
    local order = 0
    local function nextOrder()
        order = order + 1
        return order
    end

    local header = UI.new("Frame", {
        BackgroundTransparency = 1,
        Size = UDim2.new(1, 0, 0, 26),
        LayoutOrder = nextOrder(),
        ZIndex = 3,
        Parent = scroll,
    })
    UI.label(header, T.safeName(inst), UDim2.new(0, 2, 0, 0), UDim2.new(1, -110, 1, 0), {
        bold = true,
        textSize = 15,
        truncate = Enum.TextTruncate.AtEnd,
    })
    local clsChip = UI.label(header, T.className(inst), UDim2.new(1, -104, 0, 3), UDim2.new(0, 102, 0, 20), {
        textSize = 10,
        color = UI.THEME.text,
        align = Enum.TextXAlignment.Center,
        bg = UI.THEME.panel2,
        bgTransparency = 0.1,
    })
    UI.corner(clsChip, 6)

    Explorer.addSection(scroll, nextOrder(), "Properties")
    local generic = { "Name", "ClassName", "Parent", "Archivable", "ChildCount" }
    local seenKeys = {}
    for _, key in ipairs(generic) do
        seenKeys[key] = true
        local val, ok = Explorer.safeProp(inst, key)
        if ok then
            Explorer.addProp(scroll, nextOrder(), key, Explorer.fmtValue(val))
        end
    end
    for _, entry in ipairs(Explorer.PROPERTY_LIST) do
        local cls = entry[1]
        local props = entry[2]
        local okIs, isA = pcall(function()
            return inst:IsA(cls)
        end)
        if okIs and isA then
            for _, key in ipairs(props) do
                if not seenKeys[key] then
                    seenKeys[key] = true
                    local val, ok = Explorer.safeProp(inst, key)
                    if ok and val ~= nil then
                        Explorer.addProp(scroll, nextOrder(), key, Explorer.fmtValue(val))
                    end
                end
            end
        end
    end

    local okA, attrs = pcall(function()
        return inst:GetAttributes()
    end)
    local attrKeys = {}
    if okA and type(attrs) == "table" then
        for k in pairs(attrs) do
            attrKeys[#attrKeys + 1] = k
        end
        table.sort(attrKeys, function(a, b)
            return tostring(a) < tostring(b)
        end)
    end
    Explorer.addSection(scroll, nextOrder(), "Attributes (" .. tostring(#attrKeys) .. ")")
    if #attrKeys == 0 then
        Explorer.addProp(scroll, nextOrder(), "-", "(none)")
    else
        for _, k in ipairs(attrKeys) do
            local v = attrs[k]
            local vs
            local okV, s = pcall(T.luaValue, v, 0, {})
            vs = (okV and s) or tostring(v)
            Explorer.addProp(scroll, nextOrder(), tostring(k), vs)
        end
    end

    local okT, tags = pcall(function()
        return inst:GetTags()
    end)
    local tagList = {}
    if okT and type(tags) == "table" then
        for _, tag in ipairs(tags) do
            tagList[#tagList + 1] = tostring(tag)
        end
    end
    Explorer.addSection(scroll, nextOrder(), "Tags (" .. tostring(#tagList) .. ")")
    Explorer.addProp(scroll, nextOrder(), "tags", #tagList > 0 and table.concat(tagList, ", ") or "(none)")
end

function Explorer.select(inst, skipRender)
    Explorer.state.selected = inst
    if Explorer.state.pathLabel then
        Explorer.state.pathLabel.Text = inst and T.fullName(inst) or "no selection"
    end
    if Explorer.state.teleportBtn then
        local isPart = false
        if inst then
            local ok = pcall(function()
                isPart = inst:IsA("BasePart")
            end)
            isPart = ok and isPart
        end
        Explorer.state.teleportBtn.Visible = isPart
    end
    Explorer.renderInspector(inst)
    if not skipRender then
        Explorer.renderTree()
    end
end

function Explorer.makeRow(scroll, order, inst, depth, selected, arrowState, indentBase)
    local row = UI.new("TextButton", {
        Text = "",
        AutoButtonColor = false,
        BackgroundColor3 = selected and UI.THEME.accent or UI.THEME.panel2,
        BackgroundTransparency = selected and 0.72 or 1,
        BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 0, 22),
        LayoutOrder = order,
        ZIndex = 3,
        Parent = scroll,
    })
    row.MouseEnter:Connect(function()
        if not selected then
            row.BackgroundTransparency = 0.82
            row.BackgroundColor3 = UI.THEME.panel2
        end
    end)
    row.MouseLeave:Connect(function()
        if not selected then
            row.BackgroundTransparency = 1
        end
    end)
    local x = (indentBase or 4) + depth * 14
    if arrowState == "expanded" or arrowState == "collapsed" then
        local arrow = UI.new("TextButton", {
            Text = arrowState == "expanded" and "v" or ">",
            Font = Enum.Font.GothamBold,
            TextSize = 10,
            TextColor3 = UI.THEME.muted,
            BackgroundTransparency = 1,
            AutoButtonColor = true,
            Size = UDim2.fromOffset(16, 20),
            Position = UDim2.new(0, x, 0, 1),
            ZIndex = 5,
            Parent = row,
        })
        arrow.MouseButton1Click:Connect(function()
            local expanded = Explorer.state.expanded
            if expanded[inst] then
                expanded[inst] = nil
            else
                expanded[inst] = true
            end
            Explorer.renderTree()
        end)
    else
        UI.label(row, "-", UDim2.new(0, x, 0, 1), UDim2.fromOffset(16, 20), {
            textSize = 10,
            color = UI.THEME.muted,
            align = Enum.TextXAlignment.Center,
        })
    end
    UI.label(row, T.safeName(inst), UDim2.new(0, x + 18, 0, 1), UDim2.new(1, -(x + 18) - 108, 0, 20), {
        textSize = 12,
        truncate = Enum.TextTruncate.AtEnd,
    })
    UI.label(row, T.className(inst), UDim2.new(1, -104, 0, 1), UDim2.new(0, 100, 0, 20), {
        textSize = 10,
        color = UI.THEME.muted,
        align = Enum.TextXAlignment.Right,
        truncate = Enum.TextTruncate.AtEnd,
    })
    row.MouseButton1Click:Connect(function()
        Explorer.select(inst)
    end)
    return row
end

function Explorer.renderTree()
    local scroll = Explorer.state.rowsScroll
    if not scroll then return end
    UI.clearScroll(scroll)
    if Explorer.state.searchMode then
        Explorer.renderSearchRows()
        return
    end
    local expanded = Explorer.state.expanded
    expanded[game] = true
    local stack = { { inst = game, depth = 0 } }
    local order = 0
    local truncated = false
    while #stack > 0 do
        if order >= Config.maxTreeRows then
            truncated = true
            break
        end
        local entry = table.remove(stack)
        local inst = entry.inst
        local depth = entry.depth
        order = order + 1
        local kids = Explorer.children(inst)
        local state = "leaf"
        if #kids > 0 then
            state = expanded[inst] and "expanded" or "collapsed"
        end
        Explorer.makeRow(scroll, order, inst, depth, Explorer.state.selected == inst, state)
        if expanded[inst] and #kids > 0 then
            for i = #kids, 1, -1 do
                stack[#stack + 1] = { inst = kids[i], depth = depth + 1 }
            end
        end
    end
    if truncated then
        order = order + 1
        UI.label(scroll, ">> truncated at " .. tostring(Config.maxTreeRows) .. " rows - use search or raise maxTreeRows in Scanner", UDim2.new(0, 0, 0, 0), UDim2.new(1, 0, 0, 22), {
            textSize = 11,
            color = UI.THEME.warn,
            LayoutOrder = order,
        })
    end
    Explorer.state.rendered = true
end

function Explorer.renderSearchRows()
    local scroll = Explorer.state.rowsScroll
    UI.clearScroll(scroll)
    local results = Explorer.state.searchResults
    if #results == 0 then
        UI.label(scroll, "No matches (name / class / attr:key=val / tag: / path:, capped at " .. tostring(Config.maxSearchRows) .. ").", UDim2.new(0, 0, 0, 0), UDim2.new(1, 0, 0, 24), {
            textSize = 12,
            color = UI.THEME.muted,
            LayoutOrder = 1,
        })
        return
    end
    for i, inst in ipairs(results) do
        Explorer.makeSearchRow(scroll, i, inst)
    end
end

function Explorer.makeSearchRow(scroll, order, inst)
    local row = UI.new("TextButton", {
        Text = "",
        AutoButtonColor = false,
        BackgroundColor3 = UI.THEME.panel2,
        BackgroundTransparency = 0.5,
        BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 0, 34),
        LayoutOrder = order,
        ZIndex = 3,
        Parent = scroll,
    })
    UI.corner(row, 7)
    UI.label(row, T.safeName(inst), UDim2.new(0, 8, 0, 2), UDim2.new(1, -110, 0, 16), {
        textSize = 12,
        truncate = Enum.TextTruncate.AtEnd,
    })
    UI.label(row, T.className(inst), UDim2.new(1, -102, 0, 3), UDim2.new(0, 94, 0, 14), {
        textSize = 10,
        color = UI.THEME.muted,
        align = Enum.TextXAlignment.Right,
        truncate = Enum.TextTruncate.AtEnd,
    })
    UI.label(row, T.fullName(inst), UDim2.new(0, 8, 0, 17), UDim2.new(1, -16, 0, 14), {
        textSize = 10,
        color = UI.THEME.muted,
        truncate = Enum.TextTruncate.AtEnd,
    })
    row.MouseButton1Click:Connect(function()
        Explorer.reveal(inst)
    end)
end

function Explorer.reveal(inst)
    local expanded = Explorer.state.expanded
    local chain = {}
    local node = inst
    local guard = 0
    local root = nil
    while node and guard < 2000 do
        chain[#chain + 1] = node
        local ok, parent = pcall(function()
            return node.Parent
        end)
        if not ok then break end
        if parent == nil then
            root = node
            break
        end
        node = parent
        guard = guard + 1
    end
    for i = 1, #chain do
        expanded[chain[i]] = true
    end
    -- Detached nodes are not in the game tree; still select and inspect them.
    if root and root ~= game and not Scan.underGame(inst) then
        Explorer.state.searchMode = false
        Explorer.state.searchResults = {}
        Explorer.state.searchToken = Explorer.state.searchToken + 1
        if Explorer.state.searchBox then
            Explorer.state.searchBox.Text = ""
        end
        Explorer.select(inst)
        UI.setStatus("Detached instance: " .. T.fullName(inst))
        return
    end
    Explorer.state.searchMode = false
    Explorer.state.searchResults = {}
    Explorer.state.searchToken = Explorer.state.searchToken + 1
    if Explorer.state.searchBox then
        Explorer.state.searchBox.Text = ""
    end
    Explorer.select(inst)
end

function Explorer.refresh()
    Explorer.state.childCache = {}
    Explorer.renderTree()
    if Explorer.state.selected then
        Explorer.renderInspector(Explorer.state.selected)
    end
    Explorer.state.rendered = true
    UI.setStatus("Explorer refreshed")
end

-- Search grammar:
--   plain text          -> name / class / path / tag contains
--   name:<text>         -> instance name contains
--   class:<text>        -> ClassName contains
--   path:<text>         -> GetFullName contains
--   tag:<text>          -> any CollectionService tag contains
--   attr:<key>          -> attribute exists
--   attr:<key>=<value>  -> attribute key matches and value contains
--   det:                -> only detached (unparented) instances
-- Detached instances come from getinstances/getnilinstances via Scan.walk.
function Explorer.parseSearch(query)
    local q = string.lower(tostring(query or ""))
    local mode, needle = "any", q
    local prefix, rest = string.match(q, "^(%a+):(.*)$")
    if prefix then
        if prefix == "name" or prefix == "class" or prefix == "path" or prefix == "tag"
            or prefix == "attr" or prefix == "det" then
            mode = prefix
            needle = rest
        end
    end
    local key, val = nil, nil
    if mode == "attr" then
        local k, v = string.match(needle, "^([^=]*)=(.*)$")
        if k then
            key = k
            val = v
        else
            key = needle
        end
    end
    return mode, needle, key, val
end

function Explorer.matchSearch(node, isDetached, mode, needle, attrKey, attrVal)
    if mode == "det" then
        return isDetached
    end
    if mode == "name" then
        return string.find(string.lower(T.safeName(node)), needle, 1, true) ~= nil
    end
    if mode == "class" then
        return string.find(string.lower(T.className(node)), needle, 1, true) ~= nil
    end
    if mode == "path" then
        return string.find(string.lower(T.fullName(node)), needle, 1, true) ~= nil
    end
    if mode == "tag" then
        local ok, tags = pcall(function() return node:GetTags() end)
        if ok and type(tags) == "table" then
            for _, tag in ipairs(tags) do
                if string.find(string.lower(tostring(tag)), needle, 1, true) then return true end
            end
        end
        return false
    end
    if mode == "attr" then
        local ok, attrs = pcall(function() return node:GetAttributes() end)
        if not ok or type(attrs) ~= "table" then return false end
        for k, v in pairs(attrs) do
            if string.find(string.lower(tostring(k)), attrKey or "", 1, true) then
                if attrVal == nil or attrVal == "" then return true end
                if string.find(string.lower(tostring(v)), attrVal, 1, true) then return true end
            end
        end
        return false
    end
    if string.find(string.lower(T.safeName(node)), needle, 1, true) ~= nil then return true end
    if string.find(string.lower(T.className(node)), needle, 1, true) ~= nil then return true end
    if string.find(string.lower(T.fullName(node)), needle, 1, true) ~= nil then return true end
    local ok, tags = pcall(function() return node:GetTags() end)
    if ok and type(tags) == "table" then
        for _, tag in ipairs(tags) do
            if string.find(string.lower(tostring(tag)), needle, 1, true) then return true end
        end
    end
    return false
end

function Explorer.search(query)
    query = tostring(query or "")
    Explorer.state.searchToken = Explorer.state.searchToken + 1
    local token = Explorer.state.searchToken
    if query == "" then
        Explorer.state.searchMode = false
        Explorer.state.searchResults = {}
        Explorer.renderTree()
        UI.setStatus("Explorer tree")
        return
    end
    local mode, needle, attrKey, attrVal = Explorer.parseSearch(query)
    Explorer.state.searchMode = true
    Explorer.state.searchResults = {}
    Explorer.renderSearchRows()
    UI.label(Explorer.state.rowsScroll, "Searching for \"" .. query .. "\" ...", UDim2.new(0, 0, 0, 0), UDim2.new(1, 0, 0, 24), {
        textSize = 12,
        color = UI.THEME.muted,
        LayoutOrder = 2,
    })
    UI.setStatus("Searching: " .. query)
    task.spawn(function()
        local results = {}
        local visited = 0
        local maxRows = Config.maxSearchRows
        local stats = Scan.walk({
            maxNodes = Config.maxVisited,
            includeDetached = true,
            onNode = function(node, depth, det)
                if not ALIVE or Explorer.state.searchToken ~= token then return false end
                visited = visited + 1
                if #results < maxRows and Explorer.matchSearch(node, det, mode, needle, attrKey, attrVal) then
                    results[#results + 1] = node
                end
                if #results >= maxRows then return false end
                return true
            end,
        })
        if not ALIVE or Explorer.state.searchToken ~= token then return end
        Explorer.state.searchResults = results
        if Explorer.state.searchMode then
            Explorer.renderSearchRows()
        end
        UI.setStatus(string.format("Search \"%s\": %d match(es) in %d instances%s", query, #results, visited,
            stats.cancelled and " (cancelled)" or (stats.capped and " (capped)" or "")))
    end)
end

function Explorer.copySelected(text, label)
    local inst = Explorer.state.selected
    if not inst then
        UI.notify("No selection", "Pick an instance in the tree first", "warn")
        return
    end
    T.copy(text, label)
end

function Explorer.teleportSelected()
    local inst = Explorer.state.selected
    if not inst then
        UI.notify("No selection", "Pick a BasePart first", "warn")
        return
    end
    local okIs, isPart = pcall(function()
        return inst:IsA("BasePart")
    end)
    if not (okIs and isPart) then
        UI.notify("Not a BasePart", "Teleport works on Parts / MeshParts / etc.", "warn")
        return
    end
    local char = LOCAL_PLAYER and LOCAL_PLAYER.Character
    if not char then
        UI.notify("No character", "Character is not spawned yet", "warn")
        return
    end
    local target = inst.CFrame + Vector3.new(0, 4, 0)
    local ok, err = pcall(function()
        char:PivotTo(target)
    end)
    if ok then
        UI.notify("Teleported", T.fullName(inst), "ok")
    else
        UI.notify("Teleport failed", tostring(err), "error")
    end
end

function Explorer.build(page)
    UI.label(page, "Explorer", UDim2.new(0, 0, 0, 0), UDim2.new(0, 200, 0, 22), {
        bold = true,
        textSize = 16,
    })
    local searchBox = UI.textBox(page, "Search name / class / attr:key=val / tag: / det: - Enter", UDim2.new(0, 0, 0, 28), UDim2.fromOffset(248, 30), {
        onSubmit = function(text)
            Explorer.search(text)
        end,
    })
    Explorer.state.searchBox = searchBox
    UI.button(page, "Refresh", UDim2.new(0, 256, 0, 28), UDim2.fromOffset(72, 30), {
        onClick = function()
            Explorer.refresh()
        end,
    })
    UI.button(page, "Copy Path", UDim2.new(0, 336, 0, 28), UDim2.fromOffset(86, 30), {
        onClick = function()
            local inst = Explorer.state.selected
            if not inst then
                UI.notify("No selection", "Pick an instance first", "warn")
                return
            end
            T.copy(T.fullName(inst), T.fullName(inst))
        end,
    })
    UI.button(page, "Copy Lua Path", UDim2.new(0, 430, 0, 28), UDim2.fromOffset(104, 30), {
        onClick = function()
            local inst = Explorer.state.selected
            if not inst then
                UI.notify("No selection", "Pick an instance first", "warn")
                return
            end
            T.copy(T.luaInstancePath(inst), T.luaInstancePath(inst))
        end,
    })
    local tpBtn = UI.button(page, "Teleport", UDim2.new(0, 542, 0, 28), UDim2.fromOffset(84, 30), {
        bg = Color3.fromRGB(36, 58, 92),
        onClick = function()
            Explorer.teleportSelected()
        end,
    })
    tpBtn.Visible = false
    Explorer.state.teleportBtn = tpBtn

    local pathLabel = UI.label(page, "game", UDim2.new(0, 2, 0, 62), UDim2.new(1, -4, 0, 16), {
        textSize = 11,
        color = UI.THEME.muted,
        truncate = Enum.TextTruncate.AtEnd,
    })
    Explorer.state.pathLabel = pathLabel

    local rowsScroll = UI.scroll(page, UDim2.new(0, 0, 0, 82), UDim2.new(0, 420, 0, 398), { gap = 1 })
    Explorer.state.rowsScroll = rowsScroll
    local inspScroll = UI.scroll(page, UDim2.new(0, 428, 0, 82), UDim2.new(0, 290, 0, 398), { gap = 4 })
    Explorer.state.inspectorScroll = inspScroll

    Explorer.state.expanded[game] = true
    Explorer.renderInspector(nil)
    Explorer.renderTree()
    UI.pageHooks["Explorer"] = function()
        if not Explorer.state.rendered then
            Explorer.renderTree()
        end
    end
end


-- ---------------------------------------------------------------- scripts tab UI

Scripts.ui = {
    list = nil,
    preview = nil,
    info = nil,
    filter = "",
    selectedIndex = nil,
}

function Scripts.infoText()
    local withSrc, withoutSrc, bytes = Scripts.counts()
    local methods = {}
    for m, n in pairs(Scripts.state.methodCounts or {}) do
        methods[#methods + 1] = m .. "=" .. tostring(n)
    end
    table.sort(methods)
    local tail = ""
    if Scripts.state.watchEnabled then
        tail = string.format("  |  watch %ds +%d/-%d", Config.watchInterval,
            Scripts.state.watchNew or 0, Scripts.state.watchRemoved or 0)
    end
    local skipped = Scripts.skippedCount and Scripts.skippedCount() or 0
    return string.format("%d scripts  |  %d source (%d on-demand)  |  %d failed  |  %d dup  |  %d bytecode  |  %d bytes  |  %s%s",
        #Scripts.state.items, withSrc, skipped, withoutSrc, Scripts.state.duplicates or 0,
        Scripts.state.bytecodeCount or 0, bytes,
        #methods > 0 and table.concat(methods, ",") or "no extraction method", tail)
end

function Scripts.updateInfo()
    if Scripts.ui.info then
        Scripts.ui.info.Text = Scripts.infoText()
    end
end

function Scripts.showItem(index)
    Scripts.ui.selectedIndex = index
    local it = Scripts.state.items[index]
    if not it then
        Scripts.ui.preview.set("")
        return
    end
    local meta = {
        "-- path: " .. it.path,
        "-- class: " .. tostring(it.class) .. (it.detached and "  [detached]" or ""),
        "-- method: " .. tostring(it.method or "none") .. "  bytes: " .. tostring(it.bytes or 0)
            .. (it.runContext and ("  context: " .. tostring(it.runContext)) or "")
            .. (it.enabled ~= nil and ("  enabled: " .. tostring(it.enabled)) or ""),
    }
    if it.hash then meta[#meta + 1] = "-- hash: " .. tostring(it.hash) .. (it.duplicateOf and (" (duplicate of #" .. tostring(it.duplicateOf) .. ")") or "") end
    if it.bytecode then meta[#meta + 1] = "-- bytecode: " .. tostring(it.bytecodeBytes) .. " bytes (saved next to source by Dump All / Save This Script)" end
    if it.bytecodeError then meta[#meta + 1] = "-- bytecode: " .. tostring(it.bytecodeError) end
    if it.requires and #it.requires > 0 then meta[#meta + 1] = "-- requires: " .. table.concat(it.requires, " ; ") end
    if it.attempts and #it.attempts > 0 then meta[#meta + 1] = "-- attempts: " .. table.concat(it.attempts, "; ") end
    local src = Scripts.ensureSource(it)
    if src then
        local header = table.concat(meta, "\n")
        local note = it.cacheSkipped and "-- source not cached (cache limit) - re-extracted on preview/dump/save\n" or ""
        Scripts.ui.preview.set(header .. "\n" .. note .. "\n" .. src)
    else
        meta[#meta + 1] = "-- reason: " .. tostring(it.error or "unknown")
        Scripts.ui.preview.set("-- no source extracted\n" .. table.concat(meta, "\n"))
    end
end

function Scripts.makeRow(scroll, order, index, item, selected)
    local row = UI.new("TextButton", {
        Text = "",
        AutoButtonColor = false,
        BackgroundColor3 = selected and UI.THEME.accent or UI.THEME.panel2,
        BackgroundTransparency = selected and 0.72 or 0.5,
        BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 0, 24),
        LayoutOrder = order,
        ZIndex = 3,
        Parent = scroll,
    })
    UI.corner(row, 6)
    local color = item.source and UI.THEME.text or UI.THEME.muted
    UI.label(row, T.shortText(item.path, 70), UDim2.new(0, 8, 0, 0), UDim2.new(1, -86, 1, 0), {
        textSize = 11,
        color = color,
        truncate = Enum.TextTruncate.AtEnd,
    })
    UI.label(row, (item.source and tostring(item.bytes) .. "b" or "FAIL"), UDim2.new(1, -76, 0, 0), UDim2.new(0, 70, 1, 0), {
        textSize = 10,
        color = item.source and UI.THEME.muted or UI.THEME.bad,
        align = Enum.TextXAlignment.Right,
    })
    row.MouseButton1Click:Connect(function()
        Scripts.ui.selectedIndex = index
        Scripts.showItem(index)
        Scripts.refreshList()
    end)
end

function Scripts.refreshList()
    local list = Scripts.ui.list
    if not list then return end
    UI.clearScroll(list)
    local items = Scripts.state.items
    if #items == 0 then
        UI.label(list, "No scripts scanned yet. Press Scan Game Scripts.", UDim2.new(0, 0, 0, 0), UDim2.new(1, 0, 0, 26), {
            textSize = 12,
            color = UI.THEME.muted,
            wrap = true,
            LayoutOrder = 1,
        })
        Scripts.updateInfo()
        return
    end
    local filter = string.lower(Scripts.ui.filter or "")
    local order = 0
    for i = 1, #items do
        local it = items[i]
        local match = true
        if filter ~= "" then
            match = string.find(string.lower(it.path), filter, 1, true) ~= nil
                or string.find(string.lower(tostring(it.class)), filter, 1, true) ~= nil
        end
        if match then
            order = order + 1
            if order <= 400 then
                Scripts.makeRow(list, order, i, it, Scripts.ui.selectedIndex == i)
            end
        end
    end
    if order > 400 then
        UI.label(list, "... " .. tostring(order - 400) .. " more matches (filter to narrow)", UDim2.new(0, 0, 0, 0), UDim2.new(1, 0, 0, 22), {
            textSize = 11,
            color = UI.THEME.warn,
            LayoutOrder = 50000,
        })
    elseif order == 0 then
        UI.label(list, "No scripts match the filter.", UDim2.new(0, 0, 0, 0), UDim2.new(1, 0, 0, 24), {
            textSize = 12,
            color = UI.THEME.muted,
            LayoutOrder = 1,
        })
    end
    Scripts.updateInfo()
end

function Scripts.scanUI()
    if Scripts.state.scanning then
        UI.notify("Scan running", "Script scan is already in progress", "info")
        return
    end
    UI.setStatus("Scanning scripts...")
    task.spawn(function()
        local ok, resOrErr = Scripts.scan(function(count, path)
            if count % 5 == 0 then
                UI.setStatus(string.format("Scanning scripts: %d found  (%s)", count, T.shortText(path, 48)))
            end
        end)
        if not ALIVE then return end
        Scripts.refreshList()
        if ok then
            Scripts.ui.selectedIndex = nil
            if Scripts.ui.preview then Scripts.ui.preview.set("") end
            UI.setStatus(string.format("Script scan done: %d scripts (%d dup, %d bytecode, %d on-demand), %d bytes cached, visited %d in %.2fs",
                #Scripts.state.items, Scripts.state.duplicates or 0, Scripts.state.bytecodeCount or 0,
                Scripts.skippedCount and Scripts.skippedCount() or 0,
                Scripts.state.totalBytes, Scripts.state.visited, Scripts.state.elapsed or 0))
            UI.notify("Script scan done", #Scripts.state.items .. " script containers found", "ok")
        else
            UI.setStatus("Script scan: " .. tostring(resOrErr))
            if #Scripts.state.items > 0 then
                UI.notify("Partial scan", tostring(resOrErr), "warn")
            else
                UI.notify("Script scan failed", tostring(resOrErr), "error")
            end
        end
    end)
end

function Scripts.dumpAllUI()
    task.spawn(function()
        local ok = Dump.runExclusive("Dump all scripts", function()
            Scripts.dumpAllInternal()
        end)
        if not ALIVE then return end
        if ok then
            Scripts.refreshList()
            UI.setStatus(string.format("Scan + dump done: %d scripts -> %s/", #Scripts.state.items, FS.scriptsFolder()))
            UI.notify("Scripts scanned + dumped", #Scripts.state.items .. " scripts -> " .. FS.scriptsFolder() .. "/", "ok")
        end
    end)
end

function Scripts.buildUI(page)
    UI.label(page, "Scripts", UDim2.new(0, 0, 0, 0), UDim2.new(0, 200, 0, 22), {
        bold = true,
        textSize = 16,
    })
    UI.button(page, "Scan Game Scripts", UDim2.new(0, 0, 0, 28), UDim2.fromOffset(132, 30), {
        bg = Color3.fromRGB(36, 58, 92),
        onClick = function()
            Scripts.scanUI()
        end,
    })
    UI.button(page, "Dump All", UDim2.new(0, 140, 0, 28), UDim2.fromOffset(86, 30), {
        bg = Color3.fromRGB(36, 96, 76),
        onClick = function()
            Scripts.dumpAllUI()
        end,
    })
    UI.button(page, "Stop", UDim2.new(0, 460, 0, 28), UDim2.fromOffset(56, 30), {
        bg = Color3.fromRGB(110, 44, 52),
        onClick = function()
            Scan.cancel()
            UI.setStatus("Cancelling scan...")
        end,
    })
    UI.textBox(page, "Filter scripts - Enter", UDim2.new(0, 234, 0, 28), UDim2.fromOffset(220, 30), {
        onSubmit = function(text)
            Scripts.ui.filter = text
            Scripts.refreshList()
        end,
    })

    local info = UI.label(page, Scripts.infoText(), UDim2.new(0, 0, 0, 64), UDim2.new(1, 0, 0, 16), {
        textSize = 11,
        color = UI.THEME.muted,
        truncate = Enum.TextTruncate.AtEnd,
    })
    Scripts.ui.info = info

    local list = UI.scroll(page, UDim2.new(0, 0, 0, 86), UDim2.new(0, 320, 0, 394), { gap = 3 })
    Scripts.ui.list = list

    UI.button(page, "Copy Source", UDim2.new(0, 328, 0, 86), UDim2.fromOffset(120, 26), {
        textSize = 11,
        onClick = function()
            local it = Scripts.state.items[Scripts.ui.selectedIndex or 0]
            if not it or not it.source then
                UI.notify("No source", "Select a script with source first", "warn")
                return
            end
            T.copy(it.source, "source of " .. T.shortText(it.path, 40))
        end,
    })
    UI.button(page, "Save This Script", UDim2.new(0, 456, 0, 86), UDim2.fromOffset(120, 26), {
        textSize = 11,
        onClick = function()
            local idx = Scripts.ui.selectedIndex
            if not idx then
                UI.notify("No selection", "Pick a script from the list", "warn")
                return
            end
            Scripts.dumpSingle(idx)
        end,
    })
    UI.button(page, "Copy Path", UDim2.new(0, 584, 0, 86), UDim2.fromOffset(100, 26), {
        textSize = 11,
        onClick = function()
            local it = Scripts.state.items[Scripts.ui.selectedIndex or 0]
            if not it then
                UI.notify("No selection", "Pick a script from the list", "warn")
                return
            end
            T.copy(it.path, it.path)
        end,
    })
    local preview = UI.textView(page, UDim2.new(0, 328, 0, 118), UDim2.new(0, 390, 0, 362))
    Scripts.ui.preview = preview
    preview.set("-- Select a script on the left to preview its source.\n-- Scan reads .Source, then getscriptbytecode, then decompile(script),\n-- then decompile(bytecode). Dump All rescans game scripts first, then writes:\n--   " .. FS.scriptsFolder() .. "/<NNN>_<path>.lua\n--   " .. FS.bytecodeFolder() .. "/<NNN>_<path>.luac  (storeBytecode)\n--   " .. FS.scriptsFolder() .. "/scripts_index.txt\n--   " .. FS.scriptsFolder() .. "/all_scripts.txt\n-- Detached (unparented) scripts are included and marked (detached).")

    Scripts.refreshList()
    UI.pageHooks["Scripts"] = function()
        Scripts.updateInfo()
    end
end

-- ---------------------------------------------------------------- remotes tab UI

Remotes.ui = {
    list = nil,
    spyList = nil,
    toggleBtn = nil,
    countLabel = nil,
    filterBox = nil,
    selected = nil,
    items = nil,
    scanning = false,
    argsBox = nil,
    fireBtn = nil,
    selectedLabel = nil,
    resultLabel = nil,
    spyHooked = false,
}

function Remotes.updateCount()
    if not Remotes.ui.countLabel then return end
    local total = Remotes.ui.items and #Remotes.ui.items or 0
    local spied = 0
    for _ in pairs(Spy.state.lastByRemote or {}) do spied = spied + 1 end
    Remotes.ui.countLabel.Text = string.format("%d remotes | %d spied | %d calls (%d total)",
        total, spied, #Spy.state.calls, Spy.state.totalCaptured or 0)
end

function Remotes.refreshSpyButton()
    local btn = Remotes.ui.toggleBtn
    if not btn then return end
    if Spy.state.enabled then
        btn.Text = "Spy: ON"
        btn.BackgroundColor3 = Color3.fromRGB(36, 120, 84)
    else
        btn.Text = "Spy: OFF"
        btn.BackgroundColor3 = UI.THEME.panel2
    end
end

function Remotes.makeRemoteRow(scroll, order, item, selected)
    local row = UI.new("TextButton", {
        Text = "",
        AutoButtonColor = false,
        BackgroundColor3 = selected and UI.THEME.accent or UI.THEME.panel2,
        BackgroundTransparency = selected and 0.72 or 0.5,
        BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 0, 30),
        LayoutOrder = order,
        ZIndex = 3,
        Parent = scroll,
    })
    UI.corner(row, 6)
    local last = Spy.state.lastByRemote[item.inst]
    UI.label(row, T.shortText(item.path, 60), UDim2.new(0, 8, 0, 1), UDim2.new(1, -86, 0, 14), {
        textSize = 11,
        truncate = Enum.TextTruncate.AtEnd,
    })
    local sub = item.class
    if item.detached then sub = sub .. "  [detached]" end
    if item.inbound then sub = sub .. "  in:" .. tostring(item.inbound) end
    if last then sub = sub .. "  |  " .. last.method .. " x" .. tostring(last.count or 1) end
    UI.label(row, sub, UDim2.new(0, 8, 0, 15), UDim2.new(1, -64, 0, 13), {
        textSize = 10,
        color = last and UI.THEME.good or UI.THEME.muted,
        truncate = Enum.TextTruncate.AtEnd,
    })
    UI.label(row, last and "spied" or "idle", UDim2.new(1, -58, 0, 0), UDim2.new(0, 52, 1, 0), {
        textSize = 10,
        color = last and UI.THEME.good or UI.THEME.muted,
        align = Enum.TextXAlignment.Right,
    })
    row.MouseButton1Click:Connect(function()
        Remotes.ui.selected = item
        if Remotes.ui.selectedLabel then
            Remotes.ui.selectedLabel.Text = item.path .. "  [" .. item.class .. "]"
        end
        if Remotes.ui.fireBtn then
            local isFn = item.class == "RemoteFunction" or item.class == "BindableFunction"
            Remotes.ui.fireBtn.Text = isFn and "Invoke" or "Fire"
        end
        if Remotes.ui.resultLabel then
            Remotes.ui.resultLabel.Text = ""
        end
        Remotes.refreshList()
    end)
    return row
end

function Remotes.refreshList()
    local list = Remotes.ui.list
    if not list then return end
    UI.clearScroll(list)
    local filter = ""
    if Remotes.ui.filterBox then
        filter = string.lower(Remotes.ui.filterBox.Text or "")
    end
    local items = Remotes.ui.items
    if not items then
        UI.label(list, Remotes.ui.scanning and "Scanning remotes..." or "Press Rescan to find RemoteEvents / RemoteFunctions / Bindables.", UDim2.new(0, 0, 0, 0), UDim2.new(1, 0, 0, 40), {
            textSize = 12,
            color = UI.THEME.muted,
            wrap = true,
            LayoutOrder = 1,
        })
        Remotes.updateCount()
        return
    end
    local order = 0
    for _, item in ipairs(items) do
        local match = true
        if filter ~= "" then
            match = string.find(string.lower(item.path), filter, 1, true) ~= nil
                or string.find(string.lower(item.class), filter, 1, true) ~= nil
        end
        if match then
            order = order + 1
            if order <= 300 then
                Remotes.makeRemoteRow(list, order, item, Remotes.ui.selected == item)
            end
        end
    end
    if order == 0 then
        UI.label(list, "No remotes match.", UDim2.new(0, 0, 0, 0), UDim2.new(1, 0, 0, 24), {
            textSize = 12,
            color = UI.THEME.muted,
            LayoutOrder = 1,
        })
    end
    Remotes.updateCount()
end

function Remotes.rescanUI()
    if Remotes.ui.scanning then return end
    Remotes.ui.scanning = true
    Remotes.refreshList()
    UI.setStatus("Scanning remotes...")
    task.spawn(function()
        local ok, res = pcall(Remotes.scan)
        Remotes.ui.scanning = false
        if not ALIVE then return end
        if ok then
            Remotes.ui.items = res
            Remotes.ui.selected = nil
            Remotes.refreshList()
            UI.setStatus(string.format("Remote scan done: %d remotes", #res))
        else
            Remotes.ui.items = {}
            Remotes.refreshList()
            UI.setStatus("Remote scan failed: " .. tostring(res))
            UI.notify("Remote scan failed", tostring(res), "error")
        end
    end)
end

function Remotes.renderSpy()
    local list = Remotes.ui.spyList
    if not list then return end
    UI.clearScroll(list)
    local calls = Spy.state.calls
    if #calls == 0 then
        UI.label(list, "No calls captured. Turn Spy ON, then play the game or press a remote.", UDim2.new(0, 0, 0, 0), UDim2.new(1, 0, 0, 40), {
            textSize = 12,
            color = UI.THEME.muted,
            wrap = true,
            LayoutOrder = 1,
        })
        Remotes.updateCount()
        return
    end
    local limit = math.min(#calls, 250)
    for i = 1, limit do
        local c = calls[i]
        local row = UI.new("TextButton", {
            Text = "",
            AutoButtonColor = false,
            BackgroundColor3 = UI.THEME.panel2,
            BackgroundTransparency = 0.5,
            BorderSizePixel = 0,
            Size = UDim2.new(1, 0, 0, 34),
            LayoutOrder = i,
            ZIndex = 3,
            Parent = list,
        })
        UI.corner(row, 6)
        local title = string.format("[%s]  %s  -  %s.%s", c.clock, c.method, tostring(c.class), T.shortText(Maker.shortLabel(c.path), 34))
        UI.label(row, title, UDim2.new(0, 8, 0, 1), UDim2.new(1, -44, 0, 15), {
            textSize = 11,
            truncate = Enum.TextTruncate.AtEnd,
        })
        local line2 = "(" .. (c.argsCode ~= "" and c.argsCode or "") .. ")" .. (c.complete and "" or "  [truncated]")
        if c.returnsCode and c.returnsCode ~= "" then
            line2 = line2 .. "  ->  (" .. c.returnsCode .. ")" .. (c.returnsComplete and "" or " [truncated]")
        end
        UI.label(row, line2, UDim2.new(0, 8, 0, 16), UDim2.new(1, -16, 0, 16), {
            textSize = 10,
            color = UI.THEME.muted,
            mono = true,
            truncate = Enum.TextTruncate.AtEnd,
        })
        UI.label(row, "copy", UDim2.new(1, -44, 0, 1), UDim2.new(0, 38, 0, 14), {
            textSize = 10,
            color = UI.THEME.accent,
            align = Enum.TextXAlignment.Right,
        })
        row.MouseButton1Click:Connect(function()
            T.copy(c.snippet, string.format("%s %s", c.method, Maker.shortLabel(c.path)))
        end)
    end
    if #calls > limit then
        UI.label(list, "... " .. tostring(#calls - limit) .. " older calls hidden", UDim2.new(0, 0, 0, 0), UDim2.new(1, 0, 0, 22), {
            textSize = 11,
            color = UI.THEME.warn,
            LayoutOrder = 9999,
        })
    end
    Remotes.updateCount()
end

function Remotes.fireSelected()
    local item = Remotes.ui.selected
    if not item then
        UI.notify("No remote selected", "Click a remote in the left list", "warn")
        return
    end
    local inst = item.inst
    local okParent, parent = pcall(function()
        return inst.Parent
    end)
    if not okParent or parent == nil then
        UI.notify("Remote gone", "That instance is no longer in the game", "error")
        return
    end
    local method
    if item.class == "RemoteFunction" then
        method = "InvokeServer"
    elseif item.class == "BindableEvent" then
        method = "Fire"
    elseif item.class == "BindableFunction" then
        method = "Invoke"
    else
        method = "FireServer"
    end
    local argsText = Remotes.ui.argsBox.Text or ""
    local args = { n = 0 }
    if argsText ~= "" then
        if type(loadstring) ~= "function" then
            UI.notify("No loadstring", "Executor cannot parse args text", "error")
            return
        end
        local chunk, err = loadstring("return " .. argsText)
        if type(chunk) ~= "function" then
            UI.notify("Args syntax error", tostring(err), "error")
            return
        end
        local okEval, packed = pcall(function()
            return T.packArgs(chunk())
        end)
        if not okEval then
            UI.notify("Args evaluate error", tostring(packed), "error")
            return
        end
        args = packed
    end
    local unpackFn = table.unpack or unpack
    local result
    if method == "InvokeServer" or method == "Invoke" then
        local okInvoke, packedResult = pcall(function()
            return T.packArgs(inst[method](inst, unpackFn(args, 1, args.n)))
        end)
        if okInvoke then
            local parts = {}
            for i = 1, packedResult.n do
                parts[#parts + 1] = Explorer.fmtValue(packedResult[i])
            end
            result = "OK: " .. (#parts > 0 and table.concat(parts, ", ") or "(no return values)")
        else
            result = "ERR: " .. tostring(packedResult)
        end
    else
        local okFire, errFire = pcall(function()
            inst[method](inst, unpackFn(args, 1, args.n))
        end)
        result = okFire and ("OK: " .. method .. " sent with " .. tostring(args.n) .. " arg(s)") or ("ERR: " .. tostring(errFire))
    end
    if Remotes.ui.resultLabel then
        Remotes.ui.resultLabel.Text = result
        Remotes.ui.resultLabel.TextColor3 = (string.sub(result, 1, 2) == "OK") and UI.THEME.good or UI.THEME.bad
    end
    Dump.logLine(string.format("[fire] %s:%s(%s) -> %s", item.path, method, argsText, result))
end

function Remotes.buildUI(page)
    UI.label(page, "Remotes", UDim2.new(0, 0, 0, 0), UDim2.new(0, 200, 0, 22), {
        bold = true,
        textSize = 16,
    })
    local toggleBtn = UI.button(page, "Spy: OFF", UDim2.new(0, 0, 0, 28), UDim2.fromOffset(100, 30), {
        bold = true,
        bg = Color3.fromRGB(36, 120, 84),
        onClick = function()
            if Spy.state.enabled then
                Spy.stop()
                UI.setStatus("Remote spy disabled")
            else
                if Spy.start() then
                    UI.setStatus("Remote spy enabled - calls are captured into the list")
                end
            end
            Remotes.refreshSpyButton()
        end,
    })
    Remotes.ui.toggleBtn = toggleBtn

    UI.button(page, "Clear", UDim2.new(0, 106, 0, 28), UDim2.fromOffset(64, 30), {
        onClick = function()
            Spy.clear()
            Remotes.renderSpy()
            UI.setStatus("Spy log cleared")
        end,
    })
    UI.button(page, "Copy Log", UDim2.new(0, 176, 0, 28), UDim2.fromOffset(84, 30), {
        onClick = function()
            local text = Spy.logText()
            T.copy(text, string.format("%d spy calls copied", #Spy.state.calls))
        end,
    })
    UI.button(page, "Save Log", UDim2.new(0, 266, 0, 28), UDim2.fromOffset(82, 30), {
        onClick = function()
            if not FS.canWrite() then
                UI.notify("No writefile", "Copy Log works without it", "warn")
                return
            end
            FS.ensureFolder(FS.placeFolder())
            local ok, err = Spy.dumpLog()
            if ok then
                UI.notify("Spy log saved", FS.placeFolder() .. "/spy_log.txt", "ok")
                UI.setStatus("Spy log saved -> " .. FS.placeFolder() .. "/spy_log.txt")
            else
                UI.notify("Save failed", tostring(err), "error")
            end
        end,
    })
    UI.button(page, "Rescan", UDim2.new(0, 354, 0, 28), UDim2.fromOffset(74, 30), {
        onClick = function()
            Remotes.rescanUI()
        end,
    })
    local filterBox = UI.textBox(page, "Filter remotes", UDim2.new(0, 434, 0, 28), UDim2.fromOffset(146, 30), {
        onSubmit = function()
            Remotes.refreshList()
        end,
    })
    Remotes.ui.filterBox = filterBox

    local countLabel = UI.label(page, "0 remotes | 0 calls", UDim2.new(0, 586, 0, 28), UDim2.new(1, -586, 0, 30), {
        textSize = 11,
        color = UI.THEME.muted,
        align = Enum.TextXAlignment.Right,
        truncate = Enum.TextTruncate.AtEnd,
    })
    Remotes.ui.countLabel = countLabel

    local list = UI.scroll(page, UDim2.new(0, 0, 0, 66), UDim2.new(0, 296, 0, 414), { gap = 3 })
    Remotes.ui.list = list

    local spyList = UI.scroll(page, UDim2.new(0, 304, 0, 66), UDim2.new(0, 414, 0, 268), { gap = 3 })
    Remotes.ui.spyList = spyList
    Remotes.ui.renderedCount = 0

    local selectedLabel = UI.label(page, "No remote selected", UDim2.new(0, 306, 0, 340), UDim2.new(0, 412, 0, 16), {
        textSize = 11,
        color = UI.THEME.muted,
        truncate = Enum.TextTruncate.AtEnd,
    })
    Remotes.ui.selectedLabel = selectedLabel

    local argsBox = UI.textBox(page, "args: \"hello\", 1, true   (leave empty for no args)", UDim2.new(0, 304, 0, 360), UDim2.new(0, 290, 0, 30), {
        onSubmit = function()
            Remotes.fireSelected()
        end,
    })
    Remotes.ui.argsBox = argsBox
    local fireBtn = UI.button(page, "Fire", UDim2.new(0, 600, 0, 360), UDim2.fromOffset(118, 30), {
        bg = Color3.fromRGB(36, 58, 92),
        onClick = function()
            Remotes.fireSelected()
        end,
    })
    Remotes.ui.fireBtn = fireBtn

    local resultLabel = UI.label(page, "", UDim2.new(0, 306, 0, 398), UDim2.new(0, 412, 0, 34), {
        textSize = 11,
        color = UI.THEME.muted,
        wrap = true,
        truncate = Enum.TextTruncate.AtEnd,
    })
    Remotes.ui.resultLabel = resultLabel

    Remotes.refreshSpyButton()
    Remotes.renderSpy()
    Remotes.refreshList()

    UI.pageHooks["Remotes"] = function()
        Remotes.refreshSpyButton()
        Remotes.updateCount()
        if not Remotes.ui.items and not Remotes.ui.scanning then
            Remotes.rescanUI()
        end
    end

    task.spawn(function()
        while ALIVE do
            if Spy.state.dirty then
                Spy.state.dirty = false
                pcall(Remotes.renderSpy)
            end
            task.wait(0.25)
        end
    end)
end


-- ---------------------------------------------------------------- auto maker tab UI

Maker.ui = {
    list = nil,
    info = nil,
    preview = nil,
}

function Maker.updateInfo()
    if Maker.ui.info then
        Maker.ui.info.Text = string.format("%d selected  /  %d candidates  /  %d remotes  /  %d filtered",
            Maker.selectedCount(), #Maker.state.items, Maker.state.totalRemotes or 0, Maker.state.skippedRemotes or 0)
    end
end

function Maker.makePickRow(scroll, order, index, item)
    local row = UI.new("TextButton", {
        Text = "",
        AutoButtonColor = false,
        BackgroundColor3 = UI.THEME.panel2,
        BackgroundTransparency = item.selected and 0.35 or 0.6,
        BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 0, 38),
        LayoutOrder = order,
        ZIndex = 3,
        Parent = scroll,
    })
    UI.corner(row, 7)
    local mark = UI.label(row, item.selected and "[x]" or "[ ]", UDim2.new(0, 8, 0, 2), UDim2.fromOffset(28, 16), {
        textSize = 12,
        bold = true,
        color = item.selected and UI.THEME.accent or UI.THEME.muted,
        mono = true,
    })
    UI.label(row, Maker.shortLabel(item.path), UDim2.new(0, 38, 0, 2), UDim2.new(1, -108, 0, 16), {
        textSize = 12,
        truncate = Enum.TextTruncate.AtEnd,
        bold = item.selected,
    })
    UI.label(row, string.format("score %+d", item.score or 0), UDim2.new(1, -66, 0, 2), UDim2.new(0, 58, 0, 16), {
        textSize = 11,
        align = Enum.TextXAlignment.Right,
        color = (item.score or 0) > 0 and UI.THEME.good or UI.THEME.muted,
    })
    local tags = {}
    if item.spyHit then tags[#tags + 1] = "spied" end
    if item.argsKnown then
        tags[#tags + 1] = "args captured"
    elseif item.spied then
        tags[#tags + 1] = "no args"
    end
    local sub = item.path .. (#tags > 0 and ("  |  " .. table.concat(tags, ", ")) or "")
    UI.label(row, sub, UDim2.new(0, 38, 0, 19), UDim2.new(1, -46, 0, 15), {
        textSize = 10,
        color = UI.THEME.muted,
        truncate = Enum.TextTruncate.AtEnd,
    })
    row.MouseButton1Click:Connect(function()
        Maker.toggle(index)
    end)
    return row
end

function Maker.renderList()
    local list = Maker.ui.list
    if not list then return end
    UI.clearScroll(list)
    if not Maker.state.scanned then
        UI.label(list, "No scan yet.\nPress Scan & Score to walk the game and rank remotes by farm-likelihood.", UDim2.new(0, 0, 0, 0), UDim2.new(1, 0, 0, 44), {
            textSize = 12,
            color = UI.THEME.muted,
            wrap = true,
            LayoutOrder = 1,
        })
        Maker.updateInfo()
        return
    end
    if #Maker.state.items == 0 then
        UI.label(list, "No farm-like server remotes matched.\nEnable Remotes > Spy: ON, trigger the game's actions once, then press Scan & Score again.\nBindables, Roblox internals and PlayerGui remotes are filtered out.", UDim2.new(0, 0, 0, 0), UDim2.new(1, 0, 0, 76), {
            textSize = 12,
            color = UI.THEME.muted,
            wrap = true,
            LayoutOrder = 1,
        })
        Maker.updateInfo()
        return
    end
    for i, item in ipairs(Maker.state.items) do
        Maker.makePickRow(list, i, i, item)
    end
    Maker.updateInfo()
end

function Maker.scanUI()
    UI.setStatus("Scoring remotes for auto farm...")
    task.spawn(function()
        local ok, pool, total, skipped = pcall(Maker.analyze)
        if not ALIVE then return end
        if not ok then
            UI.setStatus("Auto Maker scan failed: " .. tostring(pool))
            UI.notify("Auto Maker scan failed", tostring(pool), "error")
            return
        end
        Maker.renderList()
        UI.setStatus(string.format("Auto Maker: %d candidates / %d remotes (%d filtered), %d selected", pool, total, skipped or 0, Maker.selectedCount()))
        if pool == 0 then
            UI.notify("No candidates", "Turn Remotes > Spy: ON, trigger gameplay actions once, then Scan & Score", "warn")
        else
            UI.notify("Remotes scored", string.format("%d candidates, top %d auto-selected (score %d+)", pool, Maker.selectedCount(), AUTO_SELECT_MIN_SCORE), "ok")
            if Maker.selectedCount() == 0 then
                UI.notify("Nothing auto-selected", "Scores are below " .. tostring(AUTO_SELECT_MIN_SCORE) .. ". Enable spy, trigger actions, or tick picks manually.", "warn")
            end
        end
    end)
end

function Maker.buildUI(page)
    UI.label(page, "Auto Maker", UDim2.new(0, 0, 0, 0), UDim2.new(0, 240, 0, 22), {
        bold = true,
        textSize = 16,
    })
    UI.button(page, "Scan & Score", UDim2.new(0, 0, 0, 28), UDim2.fromOffset(108, 30), {
        bg = Color3.fromRGB(36, 58, 92),
        onClick = function()
            Maker.scanUI()
        end,
    })
    UI.button(page, "Select Top", UDim2.new(0, 114, 0, 28), UDim2.fromOffset(82, 30), {
        onClick = function()
            if not Maker.state.scanned then
                UI.notify("Scan first", "Press Scan & Score", "warn")
                return
            end
            Maker.selectTop()
        end,
    })
    UI.button(page, "Clear", UDim2.new(0, 202, 0, 28), UDim2.fromOffset(64, 30), {
        onClick = function()
            Maker.clearSelection()
        end,
    })
    UI.button(page, "Generate Auto Farm", UDim2.new(0, 272, 0, 28), UDim2.fromOffset(150, 30), {
        bold = true,
        bg = Color3.fromRGB(36, 110, 82),
        onClick = function()
            Maker.generate()
        end,
    })
    UI.button(page, "Copy Script", UDim2.new(0, 428, 0, 28), UDim2.fromOffset(96, 30), {
        onClick = function()
            if not Maker.state.generatedCode or Maker.state.generatedCode == "" then
                UI.notify("Nothing generated", "Press Generate Auto Farm first", "warn")
                return
            end
            T.copy(Maker.state.generatedCode, "generated auto farm script")
        end,
    })
    local info = UI.label(page, "", UDim2.new(0, 532, 0, 28), UDim2.new(1, -532, 0, 30), {
        textSize = 11,
        color = UI.THEME.muted,
        align = Enum.TextXAlignment.Right,
        truncate = Enum.TextTruncate.AtEnd,
    })
    Maker.ui.info = info

    UI.label(page, "Spy captures real args first (Remotes tab > Spy: ON). Scan & Score keeps only server remotes, filters Roblox internals / PlayerGui / Bindables, auto-selects up to " .. tostring(MAX_AUTO_SELECTED_REMOTES) .. " with score " .. tostring(AUTO_SELECT_MIN_SCORE) .. "+. Tick picks (max " .. tostring(MAX_SELECTED_REMOTES) .. ") then Generate -> autofarm_generated.lua + clipboard + preview.",
        UDim2.new(0, 0, 0, 62), UDim2.new(1, 0, 0, 44), {
            textSize = 11,
            color = UI.THEME.muted,
            wrap = true,
        })

    local list = UI.scroll(page, UDim2.new(0, 0, 0, 110), UDim2.new(0, 346, 0, 364), { gap = 3 })
    Maker.ui.list = list

    local preview = UI.textView(page, UDim2.new(0, 354, 0, 110), UDim2.new(0, 364, 0, 364))
    Maker.ui.preview = preview
    preview.set("-- Auto Maker\n-- 1. Remotes tab > Spy: ON, then play / trigger the action once per remote\n-- 2. Press Scan & Score (filters internal / PlayerGui / Bindables; auto-selects top " .. tostring(MAX_AUTO_SELECTED_REMOTES) .. " scoring " .. tostring(AUTO_SELECT_MIN_SCORE) .. "+)\n-- 3. Tick / untick remotes (max " .. tostring(MAX_SELECTED_REMOTES) .. ")\n-- 4. Press Generate Auto Farm\n--    -> UltraDumper/" .. T.placeId() .. "/autofarm_generated.lua\n--    -> copied to clipboard + previewed here\n-- Entries with no captured args are marked in the generated panel.")

    Maker.onChanged = function()
        Maker.renderList()
        Maker.updateInfo()
    end
    Maker.onGenerated = function()
        if Maker.ui.preview then
            Maker.ui.preview.set(Maker.state.preview or "")
        end
        Maker.updateInfo()
    end
    Maker.ui.previewSet = true
    Maker.renderList()
    UI.pageHooks["Auto Maker"] = function()
        Maker.updateInfo()
    end
end

-- ---------------------------------------------------------------- scanner tab UI

Scan.defaults = {}
for k, v in pairs(Config.BOUNDS) do
    if type(Config[k]) ~= "table" then
        Scan.defaults[k] = Config[k]
    end
end

Scan.ui = {
    fields = {},
    info = nil,
    watchBtn = nil,
    toggles = {},
}

Scan.FIELD_ORDER = {
    "maxVisited", "maxDepth", "detachedLimit", "snapshotTtl",
    "maxScriptBytes", "maxScriptCache", "maxAllScriptsBytes", "maxBytecodeBytes",
    "maxTreeNodes", "maxTreeText", "maxPropertyRows", "maxPropertyText",
    "maxAssetRefs", "maxSpyCalls", "maxArgsString", "maxTableItems",
    "maxArgsDepth", "maxPreview", "maxTreeRows", "maxSearchRows", "watchInterval",
}

Scan.BOOL_ORDER = { "fastScan", "includeDetached", "storeBytecode" }

function Scan.formatBytes(n)
    n = tonumber(n) or 0
    if n >= 1024 * 1024 then return string.format("%.1f MiB", n / (1024 * 1024)) end
    if n >= 1024 then return string.format("%.1f KiB", n / 1024) end
    return tostring(n) .. " B"
end

function Scan.updateInfo()
    local lbl = Scan.ui and Scan.ui.info
    if not lbl then return end
    local snap = Scan.state.snapshot
    local snapText = snap and Scan.summaryText(snap) or "no snapshot cached"
    local items = #(Scripts.state.items or {})
    local watchText = Scripts.state.watchEnabled
        and string.format("watch ON every %ds (+%d/-%d)", Config.watchInterval,
            Scripts.state.watchNew or 0, Scripts.state.watchRemoved or 0)
        or "watch OFF"
    lbl.Text = string.format("snapshot: %s\nscripts: %d scanned  |  %s  |  visited %d  |  %.2fs\nremotes: %d  |  spy captured %d  |  %s",
        snapText, items, Scripts.state.scanned and Scripts.infoText() or "not scanned",
        Scripts.state.visited or 0, Scripts.state.elapsed or 0,
        #(Remotes.state.items or {}), Spy.state.totalCaptured or 0, watchText)
end

function Scan.syncFields()
    if not Scan.ui then return end
    for key, box in pairs(Scan.ui.fields or {}) do
        box.Text = tostring(Config[key])
    end
    for key, btn in pairs(Scan.ui.toggles or {}) do
        local on = Config[key] == true
        btn.Text = key .. ": " .. (on and "ON" or "OFF")
        btn.BackgroundColor3 = on and Color3.fromRGB(36, 110, 82) or UI.THEME.panel2
    end
    if Scan.ui.watchBtn then
        local on = Scripts.state.watchEnabled
        Scan.ui.watchBtn.Text = on and "Watch: ON" or "Watch: OFF"
        Scan.ui.watchBtn.BackgroundColor3 = on and Color3.fromRGB(36, 110, 82) or UI.THEME.panel2
    end
end

function Scan.refreshUI()
    Scan.syncFields()
    Scan.updateInfo()
end

function Scan.commitField(key, text)
    local ok = Config.set(key, text)
    local box = Scan.ui and Scan.ui.fields and Scan.ui.fields[key]
    if box then
        box.Text = tostring(Config[key])
    end
    if not ok then
        UI.notify("Bad value", key .. " expects a number within bounds", "warn")
    end
    Scan.updateInfo()
    return ok
end

function Scan.runAllUI()
    if Scripts.state.scanning then
        UI.notify("Scan running", "Wait for the current scan or press Stop", "info")
        return
    end
    task.spawn(function()
        Scan.resetCancel()
        UI.setStatus("Scanner: full snapshot + script + remote scan...")
        Scan.state.running = true
        local okS, resS = Scripts.scan(function(count, path)
            if count % 5 == 0 then
                UI.setStatus(string.format("Scanner: %d scripts (%s)", count, T.shortText(path, 48)))
            end
        end)
        if not ALIVE then return end
        local remotes = {}
        if not Scan.isCancelled() then
            local okR, resR = pcall(Remotes.scan, { force = false })
            if okR and type(resR) == "table" then remotes = resR end
        end
        Scan.state.running = false
        if Scripts.ui and Scripts.ui.list then
            pcall(Scripts.refreshList)
        end
        if Remotes.ui and Remotes.ui.list then
            Remotes.ui.items = remotes
            pcall(Remotes.refreshList)
        end
        Scan.updateInfo()
        local snap = Scan.state.snapshot
        local msg = string.format("%s | %d scripts | %d remotes",
            snap and Scan.summaryText(snap) or "no snapshot", #Scripts.state.items, #remotes)
        Dump.logLine("[scanner] " .. msg)
        if okS then
            UI.setStatus("Scan complete: " .. msg)
            UI.notify("Scan complete", #Scripts.state.items .. " scripts, " .. #remotes .. " remotes", "ok")
        else
            UI.setStatus("Scan: " .. tostring(resS))
            UI.notify("Scan ended", tostring(resS), #Scripts.state.items > 0 and "warn" or "error")
        end
    end)
end

function Scan.buildUI(page)
    UI.label(page, "Scanner", UDim2.new(0, 0, 0, 0), UDim2.new(0, 200, 0, 22), {
        bold = true,
        textSize = 16,
    })
    local rowY = 28
    UI.button(page, "Run Full Scan", UDim2.new(0, 0, 0, rowY), UDim2.fromOffset(110, 30), {
        bold = true,
        bg = Color3.fromRGB(36, 58, 92),
        onClick = function() Scan.runAllUI() end,
    })
    UI.button(page, "Stop", UDim2.new(0, 116, 0, rowY), UDim2.fromOffset(56, 30), {
        bg = Color3.fromRGB(110, 44, 52),
        onClick = function()
            Scan.cancel()
            UI.setStatus("Cancel requested")
        end,
    })
    local watchBtn = UI.button(page, "Watch: OFF", UDim2.new(0, 178, 0, rowY), UDim2.fromOffset(102, 30), {
        onClick = function()
            if Scripts.state.watchEnabled then
                Scripts.stopWatch()
                UI.setStatus("Script watch stopped")
            else
                Scripts.startWatch(Config.watchInterval)
                UI.setStatus("Script watch every " .. tostring(Config.watchInterval) .. "s")
            end
            Scan.syncFields()
            Scan.updateInfo()
        end,
    })
    Scan.ui.watchBtn = watchBtn
    UI.button(page, "Save Config", UDim2.new(0, 286, 0, rowY), UDim2.fromOffset(92, 30), {
        bg = Color3.fromRGB(36, 110, 82),
        onClick = function()
            local ok, err = Config.save()
            if ok then
                UI.notify("Config saved", Config.path(), "ok")
                Dump.logLine("[config] saved -> " .. Config.path())
            else
                UI.notify("Config save failed", tostring(err), "error")
            end
        end,
    })
    UI.button(page, "Reload", UDim2.new(0, 384, 0, rowY), UDim2.fromOffset(70, 30), {
        onClick = function()
            local n = Config.load()
            Scan.refreshUI()
            UI.notify("Config reloaded", tostring(n) .. " values applied", n > 0 and "ok" or "warn")
        end,
    })
    UI.button(page, "Defaults", UDim2.new(0, 460, 0, rowY), UDim2.fromOffset(78, 30), {
        onClick = function()
            Config.apply(Scan.defaults)
            Scan.invalidate()
            Scan.refreshUI()
            UI.setStatus("Scanner config reset to defaults")
        end,
    })
    UI.button(page, "Copy Config", UDim2.new(0, 544, 0, rowY), UDim2.fromOffset(92, 30), {
        onClick = function()
            T.copy(Config.text(), "scanner config")
        end,
    })

    -- three columns: 21 numeric fields + 3 toggles
    local keys = {}
    for _, k in ipairs(Scan.FIELD_ORDER) do keys[#keys + 1] = k end
    for _, k in ipairs(Scan.BOOL_ORDER) do keys[#keys + 1] = k end
    local cols = 3
    local colW = 240
    local rowH = 30
    local startY = 68
    local infoTop = startY
    for i, key in ipairs(keys) do
        local col = (i - 1) % cols
        local row = math.floor((i - 1) / cols)
        local x = col * colW
        local y = startY + row * rowH
        if y + rowH > infoTop then infoTop = y + rowH end
        if Config.BOUNDS[key][1] == "bool" then
            local btn = UI.button(page, key .. ": OFF", UDim2.new(0, x + 4, 0, y + 3), UDim2.fromOffset(colW - 12, 24), {
                textSize = 10,
                textColor = UI.THEME.text,
                onClick = function()
                    Config.set(key, not Config[key])
                    Scan.syncFields()
                    Scan.updateInfo()
                    if key ~= "storeBytecode" and key ~= "maxVisited" then
                        Scan.invalidate()
                    end
                end,
            })
            Scan.ui.toggles[key] = btn
        else
            UI.label(page, key, UDim2.new(0, x + 2, 0, y + 3), UDim2.fromOffset(120, 24), {
                textSize = 10,
                color = UI.THEME.muted,
                truncate = Enum.TextTruncate.AtEnd,
            })
            local box = UI.textBox(page, "", UDim2.new(0, x + 124, 0, y + 3), UDim2.fromOffset(110, 24), {
                text = tostring(Config[key]),
                mono = true,
                textSize = 10,
                onSubmit = function(text)
                    Scan.commitField(key, text)
                end,
            })
            Scan.ui.fields[key] = box
        end
    end

    local info = UI.label(page, "", UDim2.new(0, 0, 0, infoTop + 8), UDim2.new(1, 0, 0, 86), {
        textSize = 11,
        color = UI.THEME.muted,
        wrap = true,
        valign = Enum.TextYAlignment.Top,
    })
    Scan.ui.info = info
    Scan.syncFields()
    Scan.updateInfo()

    UI.pageHooks["Scanner"] = function()
        Scan.updateInfo()
    end
end

-- ---------------------------------------------------------------- dump tab UI

Dump.ui = {
    logView = nil,
}

function Dump.requireWrite(label)
    if FS.canWrite() then
        return true
    end
    UI.notify("No writefile", "This executor cannot write files - use Copy instead", "warn")
    Dump.logLine("[" .. tostring(label) .. "] skipped: executor has no writefile/appendfile")
    return false
end

function Dump.buildUI(page)
    UI.label(page, "Dump", UDim2.new(0, 0, 0, 0), UDim2.new(0, 200, 0, 22), {
        bold = true,
        textSize = 16,
    })
    UI.button(page, "Full Dump", UDim2.new(0, 0, 0, 28), UDim2.fromOffset(106, 32), {
        bold = true,
        bg = Color3.fromRGB(36, 110, 82),
        onClick = function()
            if not Dump.requireWrite("Full dump") then return end
            task.spawn(function()
                local ok = Dump.runExclusive("Full dump", Dump.fullInternal)
                if ok and ALIVE then
                    UI.setStatus("Full dump done -> " .. FS.placeFolder() .. "/")
                    UI.notify("Full dump done", FS.placeFolder() .. "/", "ok")
                end
            end)
        end,
    })
    UI.button(page, "Dump Game Tree", UDim2.new(0, 114, 0, 28), UDim2.fromOffset(124, 32), {
        onClick = function()
            if not Dump.requireWrite("Tree dump") then return end
            task.spawn(function()
                local ok = Dump.runExclusive("Tree dump", Dump.treeInternal)
                if ok and ALIVE then
                    UI.setStatus("Tree dump done -> " .. FS.placeFolder() .. "/tree.txt")
                    UI.notify("Tree dump done", FS.placeFolder() .. "/tree.txt", "ok")
                end
            end)
        end,
    })
    UI.button(page, "Dump Remotes", UDim2.new(0, 246, 0, 28), UDim2.fromOffset(108, 32), {
        onClick = function()
            if not Dump.requireWrite("Remotes dump") then return end
            task.spawn(function()
                local ok = Dump.runExclusive("Remotes dump", Remotes.dumpInternal)
                if ok and ALIVE then
                    UI.setStatus("Remotes dump done -> " .. FS.placeFolder() .. "/remotes.txt")
                    UI.notify("Remotes dump done", FS.placeFolder() .. "/remotes.txt", "ok")
                end
            end)
        end,
    })
    UI.button(page, "Dump Spy Log", UDim2.new(0, 362, 0, 28), UDim2.fromOffset(104, 32), {
        onClick = function()
            if not Dump.requireWrite("Spy log dump") then return end
            task.spawn(function()
                local ok = Dump.runExclusive("Spy log dump", function()
                    local written, err = Spy.dumpLog()
                    if not written then
                        error(tostring(err))
                    end
                end)
                if ok and ALIVE then
                    UI.setStatus("Spy log saved -> " .. FS.placeFolder() .. "/spy_log.txt")
                    UI.notify("Spy log saved", FS.placeFolder() .. "/spy_log.txt", "ok")
                end
            end)
        end,
    })
    UI.button(page, "Copy Capabilities", UDim2.new(0, 474, 0, 28), UDim2.fromOffset(134, 32), {
        onClick = function()
            T.copy(Cap.text(), "capability readout")
        end,
    })

    -- row 2: extended dumps
    UI.button(page, "Dump Properties", UDim2.new(0, 0, 0, 64), UDim2.fromOffset(118, 30), {
        bg = Color3.fromRGB(36, 58, 92),
        onClick = function()
            if not Dump.requireWrite("Properties dump") then return end
            task.spawn(function()
                local ok = Dump.runExclusive("Properties dump", Dump.propertiesInternal)
                if ok and ALIVE then
                    UI.setStatus("Properties dump done -> " .. FS.placeFolder() .. "/properties.txt")
                    UI.notify("Properties dump done", FS.placeFolder() .. "/properties.txt", "ok")
                end
            end)
        end,
    })
    UI.button(page, "Dump Assets", UDim2.new(0, 126, 0, 64), UDim2.fromOffset(100, 30), {
        bg = Color3.fromRGB(36, 58, 92),
        onClick = function()
            if not Dump.requireWrite("Assets dump") then return end
            task.spawn(function()
                local ok = Dump.runExclusive("Assets dump", Dump.assetsInternal)
                if ok and ALIVE then
                    UI.setStatus("Assets dump done -> " .. FS.placeFolder() .. "/assets.txt")
                    UI.notify("Assets dump done", FS.placeFolder() .. "/assets.txt", "ok")
                end
            end)
        end,
    })
    UI.button(page, "Report", UDim2.new(0, 234, 0, 64), UDim2.fromOffset(70, 30), {
        onClick = function()
            if not Dump.requireWrite("Report") then return end
            task.spawn(function()
                local ok = Dump.runExclusive("Report", Dump.reportInternal)
                if ok and ALIVE then
                    UI.setStatus("Report done -> " .. FS.placeFolder() .. "/report.txt")
                    UI.notify("Report done", FS.placeFolder() .. "/report.txt", "ok")
                end
            end)
        end,
    })
    UI.button(page, "Stop Dump", UDim2.new(0, 312, 0, 64), UDim2.fromOffset(84, 30), {
        bg = Color3.fromRGB(110, 44, 52),
        onClick = function()
            Scan.cancel()
            UI.setStatus("Cancel requested for running dump/scan")
        end,
    })
    UI.button(page, "Copy Log", UDim2.new(0, 404, 0, 64), UDim2.fromOffset(78, 30), {
        onClick = function()
            T.copy(table.concat(Dump.fileLog, "\n"), #Dump.fileLog .. " log lines copied")
        end,
    })
    UI.button(page, "Copy Report", UDim2.new(0, 490, 0, 64), UDim2.fromOffset(96, 30), {
        onClick = function()
            T.copy((Dump.lastReport or ""), "last report")
        end,
    })

    local folderNote = "Output: " .. FS.placeFolder() .. "/   |   writefile: " .. (Cap.has("writefile") and "yes" or "no")
        .. "   |   decompile: " .. (Cap.has("decompile") and "yes" or "no")
        .. "   |   bytecode: " .. (Cap.has("getscriptbytecode") and "yes" or "no")
    UI.label(page, folderNote, UDim2.new(0, 0, 0, 100), UDim2.new(1, 0, 0, 16), {
        textSize = 11,
        color = UI.THEME.muted,
        truncate = Enum.TextTruncate.AtEnd,
    })

    local view = UI.textView(page, UDim2.new(0, 0, 0, 124), UDim2.new(1, 0, 1, -124))
    Dump.ui.logView = view
    UI.logBox = view.box
    UI.logLines = {}
    for _, line in ipairs(Dump.log) do
        UI.logLines[#UI.logLines + 1] = line
    end
    view.box.Text = table.concat(UI.logLines, "\n")
end

-- ---------------------------------------------------------------- settings tab UI

function UI.buildSettings(page)
    UI.label(page, "Settings", UDim2.new(0, 0, 0, 0), UDim2.new(0, 200, 0, 22), {
        bold = true,
        textSize = 16,
    })

    UI.label(page, "Controls", UDim2.new(0, 0, 0, 34), UDim2.new(0, 330, 0, 16), {
        bold = true,
        textSize = 11,
        color = UI.THEME.accent,
    })
    UI.label(page,
        "RightShift  toggles the window open / hidden.\n"
        .. "Floating \"UD\" button  drag to move, tap to reopen the window.\n"
        .. "Header  drag to move the window anywhere on screen.\n"
        .. "\"-" .. "\"  hides the window.   \"x\"  unloads the script, restores the namecall hook, destroys the GUI.\n"
        .. "Re-executing the script tears the old instance down first (getgenv().UltraDumper).",
        UDim2.new(0, 0, 0, 54), UDim2.new(0, 330, 0, 118), {
            textSize = 12,
            color = UI.THEME.text,
            wrap = true,
            valign = Enum.TextYAlignment.Top,
        })

    UI.label(page, "Output", UDim2.new(0, 0, 0, 178), UDim2.new(0, 330, 0, 16), {
        bold = true,
        textSize = 11,
        color = UI.THEME.accent,
    })
    UI.label(page,
        "Root: " .. OUTPUT_ROOT .. "/" .. T.placeId() .. "/   config: " .. Config.path() .. "\n"
        .. "  scripts/<NNN>_<path>.lua + scripts_index.txt + all_scripts.txt\n"
        .. "  bytecode/<NNN>_<path>.luac  (when storeBytecode + getscriptbytecode)\n"
        .. "  tree.txt  (structure + attrs + tags + value/asset/text fields + detached)\n"
        .. "  properties.txt  (TSV path/class/property/value + @attr + @tags)\n"
        .. "  assets.txt + asset_ids.txt  (unique asset ids, ref counts, owners)\n"
        .. "  remotes.txt + remotes.json  (inventory + attrs/tags + inbound + last spy)\n"
        .. "  spy_log.txt  (captured remote calls + invoke returns as runnable snippets)\n"
        .. "  report.txt  (snapshot/class/script/remote/spy summary)\n"
        .. "  autofarm_generated.lua  (Auto Maker output)\n"
        .. "  capabilities.txt + dump_log.txt\n"
        .. "writefile: " .. (Cap.has("writefile") and "available" or "missing - clipboard fallback only"),
        UDim2.new(0, 0, 0, 198), UDim2.new(0, 330, 0, 148), {
            textSize = 11,
            color = UI.THEME.muted,
            wrap = true,
            valign = Enum.TextYAlignment.Top,
        })

    UI.label(page, "About", UDim2.new(0, 0, 0, 352), UDim2.new(0, 330, 0, 16), {
        bold = true,
        textSize = 11,
        color = UI.THEME.accent,
    })
    local jobId = "?"
    pcall(function()
        jobId = tostring(game.JobId)
    end)
    local capsOk, capsTotal = Cap.count()
    UI.label(page,
        "Ultra Dumper v" .. SCRIPT_VERSION .. " - single file, no HTTP dependencies.\n"
        .. "Executor: " .. T.executorName() .. "\n"
        .. "PlaceId: " .. T.placeId() .. "   JobId: " .. T.shortText(jobId, 18) .. "\n"
        .. "Decompiler: " .. (Cap.has("decompile") and "decompile()" or "none, .Source only")
        .. "   Bytecode: " .. (Cap.has("getscriptbytecode") and "yes" or "no") .. "\n"
        .. "Scan engine: " .. (Config.fastScan and "fast GetDescendants + cache" or "yielded DFS")
        .. "  |  detached scan: " .. (Config.includeDetached and "on" or "off")
        .. "  |  caps " .. tostring(capsOk) .. "/" .. tostring(capsTotal),
        UDim2.new(0, 0, 0, 372), UDim2.new(0, 330, 0, 74), {
            textSize = 11,
            color = UI.THEME.muted,
            wrap = true,
            valign = Enum.TextYAlignment.Top,
        })

    UI.button(page, "Hide Window", UDim2.new(0, 0, 0, 452), UDim2.fromOffset(150, 32), {
        onClick = function()
            UI.toggle(false)
        end,
    })
    UI.button(page, "Destroy / Unload", UDim2.new(0, 158, 0, 452), UDim2.fromOffset(160, 32), {
        bg = Color3.fromRGB(120, 40, 48),
        onClick = function()
            if UI.onClose then UI.onClose() end
        end,
    })

    local caps = UI.textView(page, UDim2.new(0, 342, 0, 34), UDim2.new(0, 376, 0, 428))
    caps.set(Cap.text())
    UI.capsView = caps
end


-- ---------------------------------------------------------------- init + destroy

local API = {
    Version = SCRIPT_VERSION,
    Config = Config,
    Scan = Scan,
    Scripts = Scripts,
    Remotes = Remotes,
    Spy = Spy,
    Dump = Dump,
    Maker = Maker,
    Cap = Cap,
    Explorer = Explorer,
}

local function destroy()
    if not ALIVE then return end
    ALIVE = false
    pcall(Scan.cancel)
    pcall(function() Scripts.state.watchEnabled = false end)
    pcall(Spy.stop)
    for _, conn in ipairs(UI.connections) do
        pcall(function()
            conn:Disconnect()
        end)
    end
    UI.connections = {}
    if UI.screen then
        pcall(function()
            UI.screen:Destroy()
        end)
        UI.screen = nil
    end
    UI.main = nil
    UI.shadow = nil
    UI.floatBtn = nil
    UI.toastHolder = nil
    UI.logBox = nil
    if type(getgenv) == "function" then
        pcall(function()
            if getgenv().UltraDumper == API then
                getgenv().UltraDumper = nil
            end
        end)
    end
end

API.Destroy = destroy
API.Open = function(tab)
    if tab and UI.pages and UI.pages[tab] then
        UI.toggle(true)
        UI.showPage(tab)
    end
end

if type(getgenv) == "function" then
    pcall(function()
        local old = getgenv().UltraDumper
        if type(old) == "table" and type(old.Destroy) == "function" then
            old.Destroy()
        end
    end)
end

-- Breadcrumb on disk: the console is not always visible, so last_load.txt
-- records whether the script actually reached init and whether the UI mounted.
local function bootNote(status)
    local mounted = UI.screen ~= nil
    local line = string.format("Ultra Dumper v%s | %s | place %s | %s | %s | ui=%s\n",
        SCRIPT_VERSION, tostring(status), tostring(T.placeId()), tostring(T.executorName()),
        tostring(T.timestamp()), tostring(mounted))
    pcall(FS.writeFile, OUTPUT_ROOT .. "/last_load.txt", line)
end

bootNote("init reached")
local okBuild, errBuild = pcall(UI.build)
if not okBuild then
    bootNote("UI build failed: " .. tostring(errBuild))
    warn("[UltraDumper] UI build failed: " .. tostring(errBuild))
    pcall(destroy)
else
    UI.onClose = destroy

    UI.pageHooks["Settings"] = function()
        if UI.capsView then
            UI.capsView.set(Cap.text())
        end
    end

    UI.track(UserInputService.InputBegan:Connect(function(input, gameProcessed)
        if gameProcessed then return end
        if input.KeyCode == TOGGLE_KEY then
            UI.toggle()
        end
    end))

    Dump.logLine(string.format("Ultra Dumper v%s ready - place %s - %s", SCRIPT_VERSION, T.placeId(), T.executorName()))
    UI.setStatus("Ready - RightShift toggles the window")

    if type(getgenv) == "function" then
        pcall(function()
            getgenv().UltraDumper = API
        end)
    end
    bootNote("ready")
end

