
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
