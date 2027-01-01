
-- ---------------------------------------------------------------- script scanning + dumping

Scripts.state = {
    scanned = false,
    scanning = false,
    items = {},
    totalBytes = 0,
    visited = 0,
    lastScanAt = 0,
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

function Scripts.extract(obj)
    local okS, src = pcall(function()
        return obj.Source
    end)
    if okS and type(src) == "string" and #src > 0 then
        return src, "Source"
    end
    if Cap.has("decompile") then
        local okD, res = pcall(decompile, obj)
        if okD and type(res) == "string" and #res > 0 then
            return res, "decompile(script)"
        end
        if Cap.has("getscriptbytecode") then
            local okB, bc = pcall(getscriptbytecode, obj)
            if okB and bc ~= nil then
                local okD2, res2 = pcall(decompile, bc)
                if okD2 and type(res2) == "string" and #res2 > 0 then
                    return res2, "decompile(getscriptbytecode)"
                end
            end
        end
    end
    if okS and type(src) == "string" and #src == 0 then
        return nil, nil, "empty Source and no decompiler output"
    end
    return nil, nil, "no source method available"
end

function Scripts.scan(onProgress)
    if Scripts.state.scanning then
        return false, "scan already running"
    end
    Scripts.state.scanning = true
    local items = {}
    local totalBytes = 0
    local visited = 0
    local count = 0
    local okRun, errRun = pcall(function()
        local stack = { game }
        while #stack > 0 and visited < MAX_SCAN_VISITED do
            local node = table.remove(stack)
            visited = visited + 1
            if node ~= game and Scripts.isContainer(node) then
                count = count + 1
                local path = T.fullName(node)
                local cls = T.className(node)
                if onProgress then
                    pcall(onProgress, count, path)
                end
                local src, method, err = Scripts.extract(node)
                if src then
                    local bytes = #src
                    local capped = false
                    if bytes > MAX_SCRIPT_BYTES then
                        src = string.sub(src, 1, MAX_SCRIPT_BYTES) .. "\n--[[ UltraDumper: truncated at " .. tostring(MAX_SCRIPT_BYTES) .. " bytes ]]"
                        capped = true
                    end
                    if totalBytes + #src > MAX_SCRIPT_CACHE then
                        items[#items + 1] = {
                            path = path, class = cls, source = nil, method = method,
                            bytes = bytes, capped = capped, error = "cache limit reached (16 MiB)",
                        }
                    else
                        totalBytes = totalBytes + #src
                        items[#items + 1] = {
                            path = path, class = cls, source = src, method = method,
                            bytes = #src, capped = capped,
                        }
                    end
                else
                    items[#items + 1] = {
                        path = path, class = cls, source = nil, method = nil,
                        bytes = 0, error = err or "no source",
                    }
                end
                if count % 3 == 0 then
                    task.wait()
                end
            end
            local okKids, kids = pcall(function()
                return node:GetChildren()
            end)
            if okKids and kids then
                for i = #kids, 1, -1 do
                    stack[#stack + 1] = kids[i]
                end
            end
            if visited % 250 == 0 then
                task.wait()
            end
        end
        table.sort(items, function(a, b)
            return a.path < b.path
        end)
    end)
    Scripts.state.scanning = false
    if not okRun then
        return false, tostring(errRun)
    end
    Scripts.state.items = items
    Scripts.state.totalBytes = totalBytes
    Scripts.state.visited = visited
    Scripts.state.scanned = true
    Scripts.state.lastScanAt = os.time()
    return true, count
end

function Scripts.counts()
    local withSrc, withoutSrc, bytes = 0, 0, 0
    for _, it in ipairs(Scripts.state.items) do
        if it.source then
            withSrc = withSrc + 1
            bytes = bytes + (it.bytes or #it.source)
        else
            withoutSrc = withoutSrc + 1
        end
    end
    return withSrc, withoutSrc, bytes
end

function Scripts.buildIndex()
    local items = Scripts.state.items
    local lines = {}
    lines[#lines + 1] = "# Ultra Dumper script index"
    lines[#lines + 1] = "# place " .. T.placeId() .. "  generated " .. T.timestamp()
    local withSrc, withoutSrc, bytes = Scripts.counts()
    lines[#lines + 1] = string.format("# total %d  dumped %d  failed %d  cached %d bytes", #items, withSrc, withoutSrc, bytes)
    lines[#lines + 1] = ""
    for i = 1, #items do
        local it = items[i]
        if it.source then
            local file = string.format("scripts/%03d_%s.lua", i, T.sanitizeName(it.path))
            lines[#lines + 1] = string.format("%03d | %s | %s | %d bytes | %s | %s", i, it.class or "?", it.method or "?", it.bytes or 0, file, it.path)
            if it.capped then
                lines[#lines + 1] = "      note: source truncated to 1 MiB"
            end
        else
            lines[#lines + 1] = string.format("%03d | %s | FAILED | %s", i, it.class or "?", it.path)
            lines[#lines + 1] = "      reason: " .. tostring(it.error or "unknown")
        end
    end
    return table.concat(lines, "\n")
end

function Scripts.dumpAllInternal()
    if not FS.canWrite() then
        error("executor has no writefile/appendfile - scan and use Copy / preview instead")
    end
    if not Scripts.state.scanned or #Scripts.state.items == 0 then
        Dump.logLine("[scripts] scanning game for scripts ...")
        local ok, resOrErr = Scripts.scan(function(count, path)
            if count % 10 == 0 then
                Dump.logLine(string.format("[scripts] found #%d %s", count, T.shortText(path, 90)))
            end
        end)
        if not ok then
            error("scan failed: " .. tostring(resOrErr))
        end
    end
    local folder = FS.scriptsFolder()
    FS.ensureFolder(FS.placeFolder())
    FS.ensureFolder(folder)
    local items = Scripts.state.items
    local withSrc, withoutSrc, cachedBytes = Scripts.counts()
    Dump.logLine(string.format("[scripts] %d containers - %d with source, %d failed, %d cached bytes", #items, withSrc, withoutSrc, cachedBytes))
    local okCount, failCount = 0, 0
    local allParts = {}
    local allBytes = 0
    for i = 1, #items do
        local it = items[i]
        if it.source then
            local fileName = string.format("%03d_%s.lua", i, T.sanitizeName(it.path))
            local okW, errW = FS.writeFile(folder .. "/" .. fileName, it.source)
            if okW then
                okCount = okCount + 1
            else
                failCount = failCount + 1
                Dump.logLine("[scripts] write failed: " .. tostring(fileName) .. " -> " .. tostring(errW))
            end
            if allBytes < MAX_ALL_SCRIPTS_BYTES then
                local header = "\n-- ============================================================\n"
                    .. "-- [" .. string.format("%03d", i) .. "] " .. it.path
                    .. "  (" .. tostring(it.method or "?") .. ", " .. tostring(it.bytes or #it.source) .. " bytes)\n"
                    .. "-- ============================================================\n"
                local piece = header .. it.source .. "\n"
                local remaining = MAX_ALL_SCRIPTS_BYTES - allBytes
                if #piece > remaining then
                    piece = string.sub(piece, 1, remaining) .. "\n--[[ UltraDumper: all_scripts.txt truncated at 16 MiB ]]\n"
                end
                allParts[#allParts + 1] = piece
                allBytes = allBytes + #piece
            end
        else
            failCount = failCount + 1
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
    Dump.logLine(string.format("[scripts] done: %d written, %d failed -> %s/", okCount, failCount, folder))
    return okCount, failCount
end

function Scripts.dumpSingle(index)
    local it = Scripts.state.items[index]
    if not it then return false, "no such script" end
    if not it.source then
        UI.notify("No source", tostring(it.error or "unknown"), "warn")
        return false, it.error
    end
    if not FS.canWrite() then
        T.copy(it.source, "source copied (no writefile)")
        return true
    end
    FS.ensureFolder(FS.placeFolder())
    FS.ensureFolder(FS.scriptsFolder())
    local fileName = string.format("%03d_%s.lua", index, T.sanitizeName(it.path))
    local ok, err = FS.writeFile(FS.scriptsFolder() .. "/" .. fileName, it.source)
    if ok then
        UI.notify("Saved", FS.scriptsFolder() .. "/" .. fileName, "ok")
        Dump.logLine("[scripts] saved single: " .. fileName)
        return true
    end
    UI.notify("Save failed", tostring(err), "error")
    return false, err
end
