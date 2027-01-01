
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
