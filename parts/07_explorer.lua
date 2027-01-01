
-- ---------------------------------------------------------------- explorer

Explorer.state = {
    selected = nil,
    expanded = {},
    childCache = {},
    rowsScroll = nil,
    inspectorScroll = nil,
    pathLabel = nil,
    searchBox = nil,
    searchMode = false,
    searchResults = {},
    searchToken = 0,
    teleportBtn = nil,
    rendered = false,
}

Explorer.PROPERTY_LIST = {
    { "BasePart", {
        "Position", "Size", "CFrame", "Orientation", "Anchored", "CanCollide", "CanTouch",
        "Transparency", "Reflectance", "Material", "Color", "BrickColor", "Massless", "AssemblyLinearVelocity",
    } },
    { "Model", { "PrimaryPart", "WorldPivot", "ModelStreamingMode" } },
    { "Player", { "DisplayName", "UserId", "Team", "Character", "AccountAge", "CameraMode" } },
    { "Humanoid", { "Health", "MaxHealth", "WalkSpeed", "JumpPower", "JumpHeight", "HipHeight", "RigType" } },
    { "Camera", { "FieldOfView", "CameraType", "CameraSubject", "CFrame" } },
    { "ValueBase", { "Value" } },
    { "GuiObject", { "Visible", "Position", "Size", "AbsolutePosition", "AbsoluteSize", "BackgroundTransparency", "ZIndex" } },
    { "BaseScript", { "Enabled", "RunContext", "Disabled" } },
    { "Sound", { "SoundId", "Volume", "Playing", "Looped", "PlaybackSpeed" } },
    { "Attachment", { "Position", "Orientation", "WorldPosition", "Visible" } },
    { "Tool", { "RequiresHandle", "CanBeDropped", "Enabled" } },
    { "Team", { "TeamColor", "Score" } },
    { "Texture", { "Texture", "StudsPerTileU", "StudsPerTileV" } },
    { "Decal", { "Texture", "Transparency", "ZIndex" } },
}

function Explorer.children(inst)
    local cache = Explorer.state.childCache
    local cached = cache[inst]
    if cached then
        return cached
    end
    local ok, kids = pcall(function()
        return inst:GetChildren()
    end)
    if not ok or type(kids) ~= "table" then
        kids = {}
    end
    pcall(table.sort, kids, function(a, b)
        local an = T.safeName(a)
        local bn = T.safeName(b)
        local al = string.lower(an)
        local bl = string.lower(bn)
        if al == bl then
            if an == bn then
                return T.className(a) < T.className(b)
            end
            return an < bn
        end
        return al < bl
    end)
    cache[inst] = kids
    return kids
end

function Explorer.fmtValue(v)
    local tv = type(v)
    if tv == "string" then return v end
    if tv == "number" then return T.fmtNum(v) end
    if tv == "boolean" or tv == "nil" then return tostring(v) end
    if T.rtype(v) == "Instance" then return T.fullName(v) end
    local ok, s = pcall(T.luaValue, v, 0, {})
    if ok and type(s) == "string" then return s end
    return tostring(v)
end

function Explorer.safeProp(inst, prop)
    local ok, v = pcall(function()
        return inst[prop]
    end)
    if ok then return v, true end
    return nil, false
end

function Explorer.addProp(scroll, order, key, valueText)
    local row = UI.new("Frame", {
        BackgroundColor3 = UI.THEME.panel2,
        BackgroundTransparency = 0.55,
        BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 0, 24),
        LayoutOrder = order,
        ZIndex = 3,
        Parent = scroll,
    })
    UI.corner(row, 6)
    UI.label(row, tostring(key), UDim2.new(0, 8, 0, 0), UDim2.new(0, 110, 1, 0), {
        textSize = 11,
        color = UI.THEME.muted,
        truncate = Enum.TextTruncate.AtEnd,
    })
    UI.label(row, tostring(valueText), UDim2.new(0, 120, 0, 0), UDim2.new(1, -128, 1, 0), {
        textSize = 11,
        truncate = Enum.TextTruncate.AtEnd,
        mono = true,
    })
    return row
end

function Explorer.addSection(scroll, order, title)
    local lbl = UI.label(scroll, tostring(title), UDim2.new(0, 2, 0, 22), UDim2.new(1, -4, 0, 18), {
        bold = true,
        textSize = 11,
        color = UI.THEME.accent,
        order = order,
    })
    return lbl
end

function Explorer.renderInspector(inst)
    local scroll = Explorer.state.inspectorScroll
    if not scroll then return end
    UI.clearScroll(scroll)
    if not inst then
        UI.label(scroll, "Select an instance in the tree.", UDim2.new(0, 0, 0, 0), UDim2.new(1, 0, 0, 24), {
            textSize = 12,
            color = UI.THEME.muted,
            LayoutOrder = 1,
        })
        return
    end
    local order = 0
    local function nextOrder()
        order = order + 1
        return order
    end

    local header = UI.new("Frame", {
        BackgroundTransparency = 1,
        Size = UDim2.new(1, 0, 0, 26),
        LayoutOrder = nextOrder(),
        ZIndex = 3,
        Parent = scroll,
    })
    UI.label(header, T.safeName(inst), UDim2.new(0, 2, 0, 0), UDim2.new(1, -110, 1, 0), {
        bold = true,
        textSize = 15,
        truncate = Enum.TextTruncate.AtEnd,
    })
    local clsChip = UI.label(header, T.className(inst), UDim2.new(1, -104, 0, 3), UDim2.new(0, 102, 0, 20), {
        textSize = 10,
        color = UI.THEME.text,
        align = Enum.TextXAlignment.Center,
        bg = UI.THEME.panel2,
        bgTransparency = 0.1,
    })
    UI.corner(clsChip, 6)

    Explorer.addSection(scroll, nextOrder(), "Properties")
    local generic = { "Name", "ClassName", "Parent", "Archivable", "ChildCount" }
    local seenKeys = {}
    for _, key in ipairs(generic) do
        seenKeys[key] = true
        local val, ok = Explorer.safeProp(inst, key)
        if ok then
            Explorer.addProp(scroll, nextOrder(), key, Explorer.fmtValue(val))
        end
    end
    for _, entry in ipairs(Explorer.PROPERTY_LIST) do
        local cls = entry[1]
        local props = entry[2]
        local okIs, isA = pcall(function()
            return inst:IsA(cls)
        end)
        if okIs and isA then
            for _, key in ipairs(props) do
                if not seenKeys[key] then
                    seenKeys[key] = true
                    local val, ok = Explorer.safeProp(inst, key)
                    if ok and val ~= nil then
                        Explorer.addProp(scroll, nextOrder(), key, Explorer.fmtValue(val))
                    end
                end
            end
        end
    end

    local okA, attrs = pcall(function()
        return inst:GetAttributes()
    end)
    local attrKeys = {}
    if okA and type(attrs) == "table" then
        for k in pairs(attrs) do
            attrKeys[#attrKeys + 1] = k
        end
        table.sort(attrKeys, function(a, b)
            return tostring(a) < tostring(b)
        end)
    end
    Explorer.addSection(scroll, nextOrder(), "Attributes (" .. tostring(#attrKeys) .. ")")
    if #attrKeys == 0 then
        Explorer.addProp(scroll, nextOrder(), "-", "(none)")
    else
        for _, k in ipairs(attrKeys) do
            local v = attrs[k]
            local vs
            local okV, s = pcall(T.luaValue, v, 0, {})
            vs = (okV and s) or tostring(v)
            Explorer.addProp(scroll, nextOrder(), tostring(k), vs)
        end
    end

    local okT, tags = pcall(function()
        return inst:GetTags()
    end)
    local tagList = {}
    if okT and type(tags) == "table" then
        for _, tag in ipairs(tags) do
            tagList[#tagList + 1] = tostring(tag)
        end
    end
    Explorer.addSection(scroll, nextOrder(), "Tags (" .. tostring(#tagList) .. ")")
    Explorer.addProp(scroll, nextOrder(), "tags", #tagList > 0 and table.concat(tagList, ", ") or "(none)")
end

function Explorer.select(inst, skipRender)
    Explorer.state.selected = inst
    if Explorer.state.pathLabel then
        Explorer.state.pathLabel.Text = inst and T.fullName(inst) or "no selection"
    end
    if Explorer.state.teleportBtn then
        local isPart = false
        if inst then
            local ok = pcall(function()
                isPart = inst:IsA("BasePart")
            end)
            isPart = ok and isPart
        end
        Explorer.state.teleportBtn.Visible = isPart
    end
    Explorer.renderInspector(inst)
    if not skipRender then
        Explorer.renderTree()
    end
end

function Explorer.makeRow(scroll, order, inst, depth, selected, arrowState, indentBase)
    local row = UI.new("TextButton", {
        Text = "",
        AutoButtonColor = false,
        BackgroundColor3 = selected and UI.THEME.accent or UI.THEME.panel2,
        BackgroundTransparency = selected and 0.72 or 1,
        BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 0, 22),
        LayoutOrder = order,
        ZIndex = 3,
        Parent = scroll,
    })
    row.MouseEnter:Connect(function()
        if not selected then
            row.BackgroundTransparency = 0.82
            row.BackgroundColor3 = UI.THEME.panel2
        end
    end)
    row.MouseLeave:Connect(function()
        if not selected then
            row.BackgroundTransparency = 1
        end
    end)
    local x = (indentBase or 4) + depth * 14
    if arrowState == "expanded" or arrowState == "collapsed" then
        local arrow = UI.new("TextButton", {
            Text = arrowState == "expanded" and "v" or ">",
            Font = Enum.Font.GothamBold,
            TextSize = 10,
            TextColor3 = UI.THEME.muted,
            BackgroundTransparency = 1,
            AutoButtonColor = true,
            Size = UDim2.fromOffset(16, 20),
            Position = UDim2.new(0, x, 0, 1),
            ZIndex = 5,
            Parent = row,
        })
        arrow.MouseButton1Click:Connect(function()
            local expanded = Explorer.state.expanded
            if expanded[inst] then
                expanded[inst] = nil
            else
                expanded[inst] = true
            end
            Explorer.renderTree()
        end)
    else
        UI.label(row, "-", UDim2.new(0, x, 0, 1), UDim2.fromOffset(16, 20), {
            textSize = 10,
            color = UI.THEME.muted,
            align = Enum.TextXAlignment.Center,
        })
    end
    UI.label(row, T.safeName(inst), UDim2.new(0, x + 18, 0, 1), UDim2.new(1, -(x + 18) - 108, 0, 20), {
        textSize = 12,
        truncate = Enum.TextTruncate.AtEnd,
    })
    UI.label(row, T.className(inst), UDim2.new(1, -104, 0, 1), UDim2.new(0, 100, 0, 20), {
        textSize = 10,
        color = UI.THEME.muted,
        align = Enum.TextXAlignment.Right,
        truncate = Enum.TextTruncate.AtEnd,
    })
    row.MouseButton1Click:Connect(function()
        Explorer.select(inst)
    end)
    return row
end

function Explorer.renderTree()
    local scroll = Explorer.state.rowsScroll
    if not scroll then return end
    UI.clearScroll(scroll)
    if Explorer.state.searchMode then
        Explorer.renderSearchRows()
        return
    end
    local expanded = Explorer.state.expanded
    expanded[game] = true
    local stack = { { inst = game, depth = 0 } }
    local order = 0
    local truncated = false
    while #stack > 0 do
        if order >= Config.maxTreeRows then
            truncated = true
            break
        end
        local entry = table.remove(stack)
        local inst = entry.inst
        local depth = entry.depth
        order = order + 1
        local kids = Explorer.children(inst)
        local state = "leaf"
        if #kids > 0 then
            state = expanded[inst] and "expanded" or "collapsed"
        end
        Explorer.makeRow(scroll, order, inst, depth, Explorer.state.selected == inst, state)
        if expanded[inst] and #kids > 0 then
            for i = #kids, 1, -1 do
                stack[#stack + 1] = { inst = kids[i], depth = depth + 1 }
            end
        end
    end
    if truncated then
        order = order + 1
        UI.label(scroll, ">> truncated at " .. tostring(Config.maxTreeRows) .. " rows - use search or raise maxTreeRows in Scanner", UDim2.new(0, 0, 0, 0), UDim2.new(1, 0, 0, 22), {
            textSize = 11,
            color = UI.THEME.warn,
            LayoutOrder = order,
        })
    end
    Explorer.state.rendered = true
end

function Explorer.renderSearchRows()
    local scroll = Explorer.state.rowsScroll
    UI.clearScroll(scroll)
    local results = Explorer.state.searchResults
    if #results == 0 then
        UI.label(scroll, "No matches (name / class / attr:key=val / tag: / path:, capped at " .. tostring(Config.maxSearchRows) .. ").", UDim2.new(0, 0, 0, 0), UDim2.new(1, 0, 0, 24), {
            textSize = 12,
            color = UI.THEME.muted,
            LayoutOrder = 1,
        })
        return
    end
    for i, inst in ipairs(results) do
        Explorer.makeSearchRow(scroll, i, inst)
    end
end

function Explorer.makeSearchRow(scroll, order, inst)
    local row = UI.new("TextButton", {
        Text = "",
        AutoButtonColor = false,
        BackgroundColor3 = UI.THEME.panel2,
        BackgroundTransparency = 0.5,
        BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 0, 34),
        LayoutOrder = order,
        ZIndex = 3,
        Parent = scroll,
    })
    UI.corner(row, 7)
    UI.label(row, T.safeName(inst), UDim2.new(0, 8, 0, 2), UDim2.new(1, -110, 0, 16), {
        textSize = 12,
        truncate = Enum.TextTruncate.AtEnd,
    })
    UI.label(row, T.className(inst), UDim2.new(1, -102, 0, 3), UDim2.new(0, 94, 0, 14), {
        textSize = 10,
        color = UI.THEME.muted,
        align = Enum.TextXAlignment.Right,
        truncate = Enum.TextTruncate.AtEnd,
    })
    UI.label(row, T.fullName(inst), UDim2.new(0, 8, 0, 17), UDim2.new(1, -16, 0, 14), {
        textSize = 10,
        color = UI.THEME.muted,
        truncate = Enum.TextTruncate.AtEnd,
    })
    row.MouseButton1Click:Connect(function()
        Explorer.reveal(inst)
    end)
end

function Explorer.reveal(inst)
    local expanded = Explorer.state.expanded
    local chain = {}
    local node = inst
    local guard = 0
    local root = nil
    while node and guard < 2000 do
        chain[#chain + 1] = node
        local ok, parent = pcall(function()
            return node.Parent
        end)
        if not ok then break end
        if parent == nil then
            root = node
            break
        end
        node = parent
        guard = guard + 1
    end
    for i = 1, #chain do
        expanded[chain[i]] = true
    end
    -- Detached nodes are not in the game tree; still select and inspect them.
    if root and root ~= game and not Scan.underGame(inst) then
        Explorer.state.searchMode = false
        Explorer.state.searchResults = {}
        Explorer.state.searchToken = Explorer.state.searchToken + 1
        if Explorer.state.searchBox then
            Explorer.state.searchBox.Text = ""
        end
        Explorer.select(inst)
        UI.setStatus("Detached instance: " .. T.fullName(inst))
        return
    end
    Explorer.state.searchMode = false
    Explorer.state.searchResults = {}
    Explorer.state.searchToken = Explorer.state.searchToken + 1
    if Explorer.state.searchBox then
        Explorer.state.searchBox.Text = ""
    end
    Explorer.select(inst)
end

function Explorer.refresh()
    Explorer.state.childCache = {}
    Explorer.renderTree()
    if Explorer.state.selected then
        Explorer.renderInspector(Explorer.state.selected)
    end
    Explorer.state.rendered = true
    UI.setStatus("Explorer refreshed")
end

-- Search grammar:
--   plain text          -> name / class / path / tag contains
--   name:<text>         -> instance name contains
--   class:<text>        -> ClassName contains
--   path:<text>         -> GetFullName contains
--   tag:<text>          -> any CollectionService tag contains
--   attr:<key>          -> attribute exists
--   attr:<key>=<value>  -> attribute key matches and value contains
--   det:                -> only detached (unparented) instances
-- Detached instances come from getinstances/getnilinstances via Scan.walk.
function Explorer.parseSearch(query)
    local q = string.lower(tostring(query or ""))
    local mode, needle = "any", q
    local prefix, rest = string.match(q, "^(%a+):(.*)$")
    if prefix then
        if prefix == "name" or prefix == "class" or prefix == "path" or prefix == "tag"
            or prefix == "attr" or prefix == "det" then
            mode = prefix
            needle = rest
        end
    end
    local key, val = nil, nil
    if mode == "attr" then
        local k, v = string.match(needle, "^([^=]*)=(.*)$")
        if k then
            key = k
            val = v
        else
            key = needle
        end
    end
    return mode, needle, key, val
end

function Explorer.matchSearch(node, isDetached, mode, needle, attrKey, attrVal)
    if mode == "det" then
        return isDetached
    end
    if mode == "name" then
        return string.find(string.lower(T.safeName(node)), needle, 1, true) ~= nil
    end
    if mode == "class" then
        return string.find(string.lower(T.className(node)), needle, 1, true) ~= nil
    end
    if mode == "path" then
        return string.find(string.lower(T.fullName(node)), needle, 1, true) ~= nil
    end
    if mode == "tag" then
        local ok, tags = pcall(function() return node:GetTags() end)
        if ok and type(tags) == "table" then
            for _, tag in ipairs(tags) do
                if string.find(string.lower(tostring(tag)), needle, 1, true) then return true end
            end
        end
        return false
    end
    if mode == "attr" then
        local ok, attrs = pcall(function() return node:GetAttributes() end)
        if not ok or type(attrs) ~= "table" then return false end
        for k, v in pairs(attrs) do
            if string.find(string.lower(tostring(k)), attrKey or "", 1, true) then
                if attrVal == nil or attrVal == "" then return true end
                if string.find(string.lower(tostring(v)), attrVal, 1, true) then return true end
            end
        end
        return false
    end
    if string.find(string.lower(T.safeName(node)), needle, 1, true) ~= nil then return true end
    if string.find(string.lower(T.className(node)), needle, 1, true) ~= nil then return true end
    if string.find(string.lower(T.fullName(node)), needle, 1, true) ~= nil then return true end
    local ok, tags = pcall(function() return node:GetTags() end)
    if ok and type(tags) == "table" then
        for _, tag in ipairs(tags) do
            if string.find(string.lower(tostring(tag)), needle, 1, true) then return true end
        end
    end
    return false
end

function Explorer.search(query)
    query = tostring(query or "")
    Explorer.state.searchToken = Explorer.state.searchToken + 1
    local token = Explorer.state.searchToken
    if query == "" then
        Explorer.state.searchMode = false
        Explorer.state.searchResults = {}
        Explorer.renderTree()
        UI.setStatus("Explorer tree")
        return
    end
    local mode, needle, attrKey, attrVal = Explorer.parseSearch(query)
    Explorer.state.searchMode = true
    Explorer.state.searchResults = {}
    Explorer.renderSearchRows()
    UI.label(Explorer.state.rowsScroll, "Searching for \"" .. query .. "\" ...", UDim2.new(0, 0, 0, 0), UDim2.new(1, 0, 0, 24), {
        textSize = 12,
        color = UI.THEME.muted,
        LayoutOrder = 2,
    })
    UI.setStatus("Searching: " .. query)
    task.spawn(function()
        local results = {}
        local visited = 0
        local maxRows = Config.maxSearchRows
        local stats = Scan.walk({
            maxNodes = Config.maxVisited,
            includeDetached = true,
            onNode = function(node, depth, det)
                if not ALIVE or Explorer.state.searchToken ~= token then return false end
                visited = visited + 1
                if #results < maxRows and Explorer.matchSearch(node, det, mode, needle, attrKey, attrVal) then
                    results[#results + 1] = node
                end
                if #results >= maxRows then return false end
                return true
            end,
        })
        if not ALIVE or Explorer.state.searchToken ~= token then return end
        Explorer.state.searchResults = results
        if Explorer.state.searchMode then
            Explorer.renderSearchRows()
        end
        UI.setStatus(string.format("Search \"%s\": %d match(es) in %d instances%s", query, #results, visited,
            stats.cancelled and " (cancelled)" or (stats.capped and " (capped)" or "")))
    end)
end

function Explorer.copySelected(text, label)
    local inst = Explorer.state.selected
    if not inst then
        UI.notify("No selection", "Pick an instance in the tree first", "warn")
        return
    end
    T.copy(text, label)
end

function Explorer.teleportSelected()
    local inst = Explorer.state.selected
    if not inst then
        UI.notify("No selection", "Pick a BasePart first", "warn")
        return
    end
    local okIs, isPart = pcall(function()
        return inst:IsA("BasePart")
    end)
    if not (okIs and isPart) then
        UI.notify("Not a BasePart", "Teleport works on Parts / MeshParts / etc.", "warn")
        return
    end
    local char = LOCAL_PLAYER and LOCAL_PLAYER.Character
    if not char then
        UI.notify("No character", "Character is not spawned yet", "warn")
        return
    end
    local target = inst.CFrame + Vector3.new(0, 4, 0)
    local ok, err = pcall(function()
        char:PivotTo(target)
    end)
    if ok then
        UI.notify("Teleported", T.fullName(inst), "ok")
    else
        UI.notify("Teleport failed", tostring(err), "error")
    end
end

function Explorer.build(page)
    UI.label(page, "Explorer", UDim2.new(0, 0, 0, 0), UDim2.new(0, 200, 0, 22), {
        bold = true,
        textSize = 16,
    })
    local searchBox = UI.textBox(page, "Search name / class / attr:key=val / tag: / det: - Enter", UDim2.new(0, 0, 0, 28), UDim2.fromOffset(248, 30), {
        onSubmit = function(text)
            Explorer.search(text)
        end,
    })
    Explorer.state.searchBox = searchBox
    UI.button(page, "Refresh", UDim2.new(0, 256, 0, 28), UDim2.fromOffset(72, 30), {
        onClick = function()
            Explorer.refresh()
        end,
    })
    UI.button(page, "Copy Path", UDim2.new(0, 336, 0, 28), UDim2.fromOffset(86, 30), {
        onClick = function()
            local inst = Explorer.state.selected
            if not inst then
                UI.notify("No selection", "Pick an instance first", "warn")
                return
            end
            T.copy(T.fullName(inst), T.fullName(inst))
        end,
    })
    UI.button(page, "Copy Lua Path", UDim2.new(0, 430, 0, 28), UDim2.fromOffset(104, 30), {
        onClick = function()
            local inst = Explorer.state.selected
            if not inst then
                UI.notify("No selection", "Pick an instance first", "warn")
                return
            end
            T.copy(T.luaInstancePath(inst), T.luaInstancePath(inst))
        end,
    })
    local tpBtn = UI.button(page, "Teleport", UDim2.new(0, 542, 0, 28), UDim2.fromOffset(84, 30), {
        bg = Color3.fromRGB(36, 58, 92),
        onClick = function()
            Explorer.teleportSelected()
        end,
    })
    tpBtn.Visible = false
    Explorer.state.teleportBtn = tpBtn

    local pathLabel = UI.label(page, "game", UDim2.new(0, 2, 0, 62), UDim2.new(1, -4, 0, 16), {
        textSize = 11,
        color = UI.THEME.muted,
        truncate = Enum.TextTruncate.AtEnd,
    })
    Explorer.state.pathLabel = pathLabel

    local rowsScroll = UI.scroll(page, UDim2.new(0, 0, 0, 82), UDim2.new(0, 420, 0, 398), { gap = 1 })
    Explorer.state.rowsScroll = rowsScroll
    local inspScroll = UI.scroll(page, UDim2.new(0, 428, 0, 82), UDim2.new(0, 290, 0, 398), { gap = 4 })
    Explorer.state.inspectorScroll = inspScroll

    Explorer.state.expanded[game] = true
    Explorer.renderInspector(nil)
    Explorer.renderTree()
    UI.pageHooks["Explorer"] = function()
        if not Explorer.state.rendered then
            Explorer.renderTree()
        end
    end
end
