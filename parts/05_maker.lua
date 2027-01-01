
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
