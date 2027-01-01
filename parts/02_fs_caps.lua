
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
