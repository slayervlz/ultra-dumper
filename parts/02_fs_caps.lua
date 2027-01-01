
-- ---------------------------------------------------------------- capabilities + filesystem

Cap.flags = {
    { key = "writefile", test = function() return type(writefile) == "function" end, label = "writefile" },
    { key = "appendfile", test = function() return type(appendfile) == "function" end, label = "appendfile" },
    { key = "readfile", test = function() return type(readfile) == "function" end, label = "readfile" },
    { key = "delfile", test = function() return type(delfile) == "function" end, label = "delfile" },
    { key = "makefolder", test = function() return type(makefolder) == "function" end, label = "makefolder" },
    { key = "isfolder", test = function() return type(isfolder) == "function" end, label = "isfolder" },
    { key = "decompile", test = function() return type(decompile) == "function" end, label = "decompile" },
    { key = "getscriptbytecode", test = function() return type(getscriptbytecode) == "function" end, label = "getscriptbytecode" },
    { key = "setclipboard", test = function() return type(setclipboard) == "function" end, label = "setclipboard" },
    { key = "hookmetamethod", test = function() return type(hookmetamethod) == "function" end, label = "hookmetamethod" },
    { key = "getrawmetatable", test = function() return type(getrawmetatable) == "function" end, label = "getrawmetatable" },
    { key = "setreadonly", test = function() return type(setreadonly) == "function" end, label = "setreadonly" },
    { key = "getnamecallmethod", test = function() return type(getnamecallmethod) == "function" end, label = "getnamecallmethod" },
    { key = "checkcaller", test = function() return type(checkcaller) == "function" end, label = "checkcaller" },
    { key = "newcclosure", test = function() return type(newcclosure) == "function" end, label = "newcclosure" },
    { key = "gethui", test = function() return type(gethui) == "function" end, label = "gethui" },
    { key = "getgenv", test = function() return type(getgenv) == "function" end, label = "getgenv" },
    { key = "loadstring", test = function() return type(loadstring) == "function" end, label = "loadstring" },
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

function Cap.text()
    local lines = {}
    lines[#lines + 1] = "Ultra Dumper v" .. SCRIPT_VERSION .. " capability readout"
    lines[#lines + 1] = "executor: " .. T.executorName()
    lines[#lines + 1] = "placeId: " .. T.placeId()
    lines[#lines + 1] = "generated: " .. T.timestamp()
    lines[#lines + 1] = ""
    for _, f in ipairs(Cap.flags) do
        lines[#lines + 1] = string.format("%-20s %s", f.label, Cap.has(f.key) and "yes" or "NO")
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "script dump: " .. ((Cap.has("writefile") or Cap.has("appendfile")) and "can write files" or "no writefile/appendfile - dump preview only")
    lines[#lines + 1] = "source extraction chain: .Source -> decompile(script) -> decompile(getscriptbytecode(script))"
    lines[#lines + 1] = "remote spy: " .. ((Cap.has("hookmetamethod") and Cap.has("getnamecallmethod")) and "available" or "unavailable on this executor")
    return table.concat(lines, "\n")
end

function FS.placeFolder()
    return OUTPUT_ROOT .. "/" .. T.placeId()
end

function FS.scriptsFolder()
    return FS.placeFolder() .. "/scripts"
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

-- ---------------------------------------------------------------- dump log

Dump.busy = false
Dump.log = {}
Dump.fileLog = {}

function Dump.logLine(msg)
    local line = "[" .. T.clock() .. "] " .. tostring(msg)
    Dump.log[#Dump.log + 1] = line
    while #Dump.log > 250 do
        table.remove(Dump.log, 1)
    end
    Dump.fileLog[#Dump.fileLog + 1] = line
    while #Dump.fileLog > 5000 do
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
