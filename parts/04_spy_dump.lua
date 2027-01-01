
-- ---------------------------------------------------------------- remote spy (namecall hook)

Spy.state = {
    enabled = false,
    hooked = false,
    oldNamecall = nil,
    calls = {},
    lastByRemote = {},
    dirty = false,
    hookError = nil,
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
    while #Spy.state.calls > MAX_SPY_CALLS do
        table.remove(Spy.state.calls)
    end
    Spy.state.lastByRemote[inst] = {
        method = method,
        argsCode = argsCode,
        complete = complete,
        clock = entry.clock,
    }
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
    local hookFn = function(self, ...)
        local okM, method = pcall(getnamecallmethod)
        if okM and Spy.state.enabled and Spy.METHODS[method] then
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
                end
            end
        end
        local old = Spy.state.oldNamecall
        if old then
            return old(self, ...)
        end
        return nil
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
    lines[#lines + 1] = ""
    for i = #Spy.state.calls, 1, -1 do
        local c = Spy.state.calls[i]
        local line = "[" .. c.clock .. "] (" .. c.class .. ") " .. c.snippet
        if not c.complete then
            line = line .. "  -- args truncated"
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

function Remotes.scan()
    local items = {}
    local stack = { game }
    local visited = 0
    while #stack > 0 and visited < MAX_SCAN_VISITED do
        local node = table.remove(stack)
        visited = visited + 1
        if node ~= game and Spy.isRemote(node) then
            items[#items + 1] = {
                inst = node,
                path = T.fullName(node),
                segments = T.pathSegments(node),
                class = T.className(node),
            }
        end
        local okKids, kids = pcall(function()
            return node:GetChildren()
        end)
        if okKids and kids then
            for i = #kids, 1, -1 do
                stack[#stack + 1] = kids[i]
            end
        end
        if visited % 400 == 0 then
            task.wait()
        end
    end
    table.sort(items, function(a, b)
        return a.path < b.path
    end)
    return items
end

function Remotes.dumpInternal()
    FS.ensureFolder(FS.placeFolder())
    local items = Remotes.scan()
    local lines = {}
    lines[#lines + 1] = "# Ultra Dumper remote inventory"
    lines[#lines + 1] = "# place " .. T.placeId() .. "  generated " .. T.timestamp()
    lines[#lines + 1] = "# count " .. tostring(#items)
    lines[#lines + 1] = ""
    for _, r in ipairs(items) do
        local line = r.path .. "  [" .. r.class .. "]"
        local last = Spy.state.lastByRemote[r.inst]
        if last then
            line = line .. string.format("  last=%s(%s) @ %s", last.method, last.argsCode or "", last.clock or "?")
            if not last.complete then
                line = line .. " (args truncated)"
            end
        end
        lines[#lines + 1] = line
    end
    local ok, err = FS.writeFile(FS.placeFolder() .. "/remotes.txt", table.concat(lines, "\n"))
    if ok then
        Dump.logLine(string.format("[remotes] %d found -> %s/remotes.txt", #items, FS.placeFolder()))
    else
        Dump.logLine("[remotes] write failed: " .. tostring(err))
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

function T.instanceExtra(inst)
    local extra = ""
    local okA, attrs = pcall(function()
        return inst:GetAttributes()
    end)
    if okA and type(attrs) == "table" and next(attrs) ~= nil then
        local okJ, json = pcall(function()
            return HttpService:JSONEncode(T.jsonSafe(attrs))
        end)
        if okJ and type(json) == "string" then
            extra = extra .. " attrs=" .. json
        else
            extra = extra .. " attrs=<unencodable>"
        end
    end
    local okT, tags = pcall(function()
        return inst:GetTags()
    end)
    if okT and type(tags) == "table" and #tags > 0 then
        extra = extra .. " tags=" .. table.concat(tags, ",")
    end
    return extra
end

function Dump.treeInternal()
    FS.ensureFolder(FS.placeFolder())
    Dump.logLine("[tree] walking game...")
    local lines = {}
    local bytes = 0
    local nodes = 0
    local truncated = false
    lines[#lines + 1] = "game [DataModel]" .. (function()
        local ok, extra = pcall(T.instanceExtra, game)
        return (ok and extra) or ""
    end)()
    local stack = {}
    local function pushChildren(node, depth)
        local okKids, kids = pcall(function()
            return node:GetChildren()
        end)
        if not okKids or not kids then return end
        local okSort = pcall(table.sort, kids, function(a, b)
            local an = T.safeName(a)
            local bn = T.safeName(b)
            if an == bn then
                return T.className(a) < T.className(b)
            end
            return an < bn
        end)
        for i = #kids, 1, -1 do
            stack[#stack + 1] = { inst = kids[i], depth = depth + 1 }
        end
    end
    pushChildren(game, 0)
    while #stack > 0 do
        if nodes >= MAX_TREE_NODES or bytes >= MAX_TREE_TEXT then
            truncated = true
            break
        end
        local entry = table.remove(stack)
        local inst = entry.inst
        local depth = entry.depth
        nodes = nodes + 1
        local okLine, line = pcall(function()
            local extra = T.instanceExtra(inst)
            return string.rep("  ", depth) .. T.safeName(inst) .. " [" .. T.className(inst) .. "]" .. extra
        end)
        if not okLine then
            line = string.rep("  ", depth) .. "<?> [<error>]"
        end
        lines[#lines + 1] = line
        bytes = bytes + #line + 1
        pushChildren(inst, depth)
        if nodes % 300 == 0 then
            Dump.logLine(string.format("[tree] %d nodes ...", nodes))
            task.wait()
        end
    end
    if truncated then
        lines[#lines + 1] = "-- [[UltraDumper: tree truncated at " .. tostring(nodes) .. " nodes / " .. tostring(bytes) .. " bytes]]"
    end
    local content = table.concat(lines, "\n")
    if #content > MAX_TREE_TEXT then
        content = string.sub(content, 1, MAX_TREE_TEXT) .. "\n-- [[UltraDumper: tree.txt truncated at 8 MiB]]"
    end
    local ok, err = FS.writeFile(FS.placeFolder() .. "/tree.txt", content)
    if ok then
        Dump.logLine(string.format("[tree] %d nodes, %d bytes -> %s/tree.txt", nodes, #content, FS.placeFolder()))
    else
        Dump.logLine("[tree] write failed: " .. tostring(err))
    end
    return ok, err, nodes
end

function Dump.fullInternal()
    local folder = FS.placeFolder()
    FS.ensureFolder(folder)
    Dump.logLine("=== FULL DUMP START " .. T.timestamp() .. " ===")
    Dump.logLine("place " .. T.placeId() .. "  executor " .. T.executorName() .. "  version " .. SCRIPT_VERSION)
    local okS, errS = pcall(Scripts.dumpAllInternal)
    if not okS then
        Dump.logLine("[scripts] ERROR: " .. tostring(errS))
    end
    local okT, errT = pcall(Dump.treeInternal)
    if not okT then
        Dump.logLine("[tree] ERROR: " .. tostring(errT))
    end
    local okR, errR = pcall(Remotes.dumpInternal)
    if not okR then
        Dump.logLine("[remotes] ERROR: " .. tostring(errR))
    end
    local okP, errP = pcall(Spy.dumpLog)
    if not okP then
        Dump.logLine("[spy] ERROR: " .. tostring(errP))
    end
    local okC, errC = FS.writeFile(folder .. "/capabilities.txt", Cap.text())
    if not okC then
        Dump.logLine("[caps] write failed: " .. tostring(errC))
    end
    FS.writeFile(folder .. "/dump_log.txt", table.concat(Dump.fileLog, "\n"))
    Dump.logLine("=== FULL DUMP DONE " .. T.timestamp() .. " -> " .. folder .. "/ ===")
    FS.writeFile(folder .. "/dump_log.txt", table.concat(Dump.fileLog, "\n"))
end
