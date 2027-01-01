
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
