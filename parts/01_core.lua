--[[
    Ultra Dumper v1.1.0
    Dex-style game explorer + script dumper + remote spy + auto-farm script maker.

    Tabs:
      Explorer   - lazy instance tree, search, inspector, attributes, tags, copy path/Lua path, teleport
      Scripts    - scan every LuaSourceContainer, dump per-script files + scripts_index.txt + all_scripts.txt
      Remotes    - remote inventory + remote spy (namecall hook), click a call to copy a runnable snippet
      Auto Maker - keyword-scored remote picks, one click emits a standalone auto-farm starter script
      Dump       - full dump, tree dump (attributes JSON + tags), remotes, spy log, capabilities
      Settings   - executor capability readout, output path, unload

    Syntax: plain Lua 5.3 / Luau compatible source. No external dependencies, single file.
    Output: UltraDumper/<placeId>/... (when the executor exposes writefile)
]]

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local HttpService = game:GetService("HttpService")

local SCRIPT_VERSION = "1.1.0"
local TOGGLE_KEY = Enum.KeyCode.RightShift
local OUTPUT_ROOT = "UltraDumper"
local MAX_TREE_ROWS = 400
local MAX_SEARCH_ROWS = 300
local MAX_SPY_CALLS = 400
local MAX_PREVIEW = 60000
local MAX_SCRIPT_CACHE = 16 * 1024 * 1024
local MAX_SCRIPT_BYTES = 1024 * 1024
local MAX_ALL_SCRIPTS_BYTES = 16 * 1024 * 1024
local MAX_TREE_NODES = 50000
local MAX_TREE_TEXT = 8 * 1024 * 1024
local MAX_SCAN_VISITED = 250000
local MAX_ARGS_DEPTH = 6
local MAX_ARGS_STRING = 2000
local MAX_TABLE_ITEMS = 24
local MAX_SELECTED_REMOTES = 25
local MAX_AUTO_SELECTED_REMOTES = 12
local AUTO_SELECT_MIN_SCORE = 3
local MAX_MAKER_ROWS = 80

local T = {}
local FS = {}
local Cap = {}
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
    if depth > MAX_ARGS_DEPTH then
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
            if total > MAX_TABLE_ITEMS then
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
                if count > MAX_TABLE_ITEMS then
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
            seen[v] = nil
            return "{" .. table.concat(parts, ", ") .. "}"
        end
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
        if total + #s > MAX_ARGS_STRING then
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
    if #s > 120 then
        s = string.sub(s, 1, 120)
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
