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
