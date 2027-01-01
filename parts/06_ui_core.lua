
-- ---------------------------------------------------------------- UI core

UI.THEME = {
    bg = Color3.fromRGB(14, 16, 24),
    panel = Color3.fromRGB(20, 24, 36),
    panel2 = Color3.fromRGB(32, 38, 56),
    text = Color3.fromRGB(236, 240, 250),
    muted = Color3.fromRGB(150, 160, 185),
    accent = Color3.fromRGB(104, 160, 255),
    accent2 = Color3.fromRGB(150, 120, 255),
    good = Color3.fromRGB(74, 222, 128),
    warn = Color3.fromRGB(251, 191, 36),
    bad = Color3.fromRGB(248, 113, 113),
}

UI.connections = {}
UI.pages = {}
UI.pageHooks = {}
UI.tabButtons = {}
UI.activeTab = nil
UI.visible = true
UI.logLines = {}
UI.logBox = nil

function UI.track(conn)
    UI.connections[#UI.connections + 1] = conn
    return conn
end

function UI.new(class, props, children)
    local inst = Instance.new(class)
    if props then
        for k, v in pairs(props) do
            if k ~= "Parent" then
                inst[k] = v
            end
        end
    end
    if children then
        for _, child in ipairs(children) do
            child.Parent = inst
        end
    end
    if props and props.Parent then
        inst.Parent = props.Parent
    end
    return inst
end

function UI.corner(inst, radius)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, radius or 8)
    c.Parent = inst
    return c
end

function UI.stroke(inst, color, thickness, transparency)
    local s = Instance.new("UIStroke")
    s.Color = color or UI.THEME.stroke or Color3.new(1, 1, 1)
    s.Thickness = thickness or 1
    s.Transparency = transparency or 0.85
    s.Parent = inst
    return s
end

function UI.pad(inst, l, r, t, b)
    local p = Instance.new("UIPadding")
    p.PaddingLeft = UDim.new(0, l)
    p.PaddingRight = UDim.new(0, r)
    p.PaddingTop = UDim.new(0, t)
    p.PaddingBottom = UDim.new(0, b)
    p.Parent = inst
    return p
end

function UI.list(inst, gap, order)
    local lay = Instance.new("UIListLayout")
    lay.Padding = UDim.new(0, gap or 4)
    lay.SortOrder = order or Enum.SortOrder.LayoutOrder
    lay.Parent = inst
    return lay
end

function UI.label(parent, text, position, size, opts)
    opts = opts or {}
    local lbl = UI.new("TextLabel", {
        Text = tostring(text),
        Font = opts.bold and Enum.Font.GothamBold or (opts.mono and Enum.Font.Code or Enum.Font.Gotham),
        TextSize = opts.textSize or 13,
        TextColor3 = opts.color or UI.THEME.text,
        TextXAlignment = opts.align or Enum.TextXAlignment.Left,
        TextYAlignment = opts.valign or Enum.TextYAlignment.Center,
        TextWrapped = opts.wrap == true,
        TextTruncate = opts.truncate or Enum.TextTruncate.None,
        BackgroundTransparency = opts.bgTransparency or 1,
        BackgroundColor3 = opts.bg or UI.THEME.panel,
        BorderSizePixel = 0,
        Position = position or UDim2.new(0, 0, 0, 0),
        Size = size or UDim2.new(1, 0, 0, 20),
        LayoutOrder = opts.order or opts.LayoutOrder or 0,
        AutomaticSize = (opts.autoY and Enum.AutomaticSize.Y) or Enum.AutomaticSize.None,
        ZIndex = opts.zIndex or 3,
        Parent = parent,
    })
    return lbl
end

function UI.button(parent, text, position, size, opts)
    opts = opts or {}
    local btn = UI.new("TextButton", {
        Text = tostring(text),
        Font = opts.bold and Enum.Font.GothamBold or Enum.Font.GothamMedium,
        TextSize = opts.textSize or 13,
        TextColor3 = opts.textColor or UI.THEME.text,
        BackgroundColor3 = opts.bg or UI.THEME.panel2,
        BackgroundTransparency = opts.transparency or 0.12,
        BorderSizePixel = 0,
        AutoButtonColor = true,
        Position = position or UDim2.new(0, 0, 0, 0),
        Size = size or UDim2.new(0, 100, 0, 30),
        AnchorPoint = opts.anchor or Vector2.new(0, 0),
        ZIndex = opts.zIndex or 3,
        Parent = parent,
    })
    UI.corner(btn, opts.radius or 8)
    UI.stroke(btn, opts.strokeColor or Color3.new(1, 1, 1), 1, opts.strokeTransparency or 0.88)
    if opts.onClick then
        btn.MouseButton1Click:Connect(opts.onClick)
    end
    return btn
end

function UI.textBox(parent, placeholder, position, size, opts)
    opts = opts or {}
    local box = UI.new("TextBox", {
        Text = opts.text or "",
        PlaceholderText = placeholder or "",
        PlaceholderColor3 = UI.THEME.muted,
        Font = opts.mono and Enum.Font.Code or Enum.Font.Gotham,
        TextSize = opts.textSize or 13,
        TextColor3 = UI.THEME.text,
        BackgroundColor3 = UI.THEME.panel2,
        BackgroundTransparency = 0.15,
        BorderSizePixel = 0,
        ClearTextOnFocus = false,
        TextEditable = opts.editable ~= false,
        TextXAlignment = opts.align or Enum.TextXAlignment.Left,
        Position = position or UDim2.new(0, 0, 0, 0),
        Size = size or UDim2.new(0, 140, 0, 30),
        ZIndex = opts.zIndex or 3,
        Parent = parent,
    })
    UI.corner(box, 8)
    UI.stroke(box, Color3.new(1, 1, 1), 1, 0.88)
    if opts.onSubmit then
        box.FocusLost:Connect(function(enterPressed)
            opts.onSubmit(box.Text, enterPressed)
        end)
    end
    return box
end

function UI.scroll(parent, position, size, opts)
    opts = opts or {}
    local sf = UI.new("ScrollingFrame", {
        BackgroundColor3 = UI.THEME.panel,
        BackgroundTransparency = opts.transparency or 0.3,
        BorderSizePixel = 0,
        Position = position or UDim2.new(0, 0, 0, 0),
        Size = size or UDim2.new(1, 0, 1, 0),
        CanvasSize = UDim2.new(0, 0, 0, 0),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        ScrollBarThickness = 4,
        ScrollBarImageColor3 = UI.THEME.accent,
        ZIndex = opts.zIndex or 3,
        Parent = parent,
    })
    UI.corner(sf, 10)
    UI.stroke(sf, Color3.new(1, 1, 1), 1, 0.9)
    UI.pad(sf, 8, 8, 8, 8)
    UI.list(sf, opts.gap or 4)
    return sf
end

function UI.clearScroll(sf)
    for _, child in ipairs(sf:GetChildren()) do
        if not child:IsA("UIListLayout") and not child:IsA("UIPadding") then
            child:Destroy()
        end
    end
end

function UI.row(parent, height, order)
    local row = UI.new("Frame", {
        BackgroundColor3 = UI.THEME.panel2,
        BackgroundTransparency = 0.5,
        BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 0, height or 28),
        LayoutOrder = order or 0,
        ZIndex = 3,
        Parent = parent,
    })
    UI.corner(row, 7)
    return row
end

function UI.textView(parent, position, size)
    local sf = UI.scroll(parent, position, size, { gap = 0 })
    local box = UI.new("TextBox", {
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        Text = "",
        PlaceholderText = "",
        Font = Enum.Font.Code,
        TextSize = 12,
        TextColor3 = UI.THEME.text,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top,
        TextWrapped = true,
        TextEditable = false,
        ClearTextOnFocus = false,
        MultiLine = true,
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        LayoutOrder = 1,
        ZIndex = 3,
        Parent = sf,
    })
    local view = { frame = sf, box = box }
    function view.set(text)
        local s = tostring(text or "")
        local cap = Config.maxPreview or 250000
        if #s > cap then
            s = string.sub(s, 1, cap) .. "\n\n-- [[Ultra Dumper: preview truncated at " .. tostring(cap) .. " chars]]"
        end
        box.Text = s
        sf.CanvasPosition = Vector2.new(0, 0)
    end
    return view
end

function UI.notify(title, desc, kind)
    local color = UI.THEME.accent
    if kind == "ok" then
        color = UI.THEME.good
    elseif kind == "warn" then
        color = UI.THEME.warn
    elseif kind == "error" then
        color = UI.THEME.bad
    end
    if not UI.toastHolder or not UI.toastHolder.Parent then
        return
    end
    local toast = UI.new("Frame", {
        BackgroundColor3 = UI.THEME.panel,
        BackgroundTransparency = 0.08,
        BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 0, 54),
        LayoutOrder = (UI.toastOrder or 0) + 1,
        ZIndex = 20,
        Parent = UI.toastHolder,
    })
    UI.toastOrder = (UI.toastOrder or 0) + 1
    UI.corner(toast, 10)
    UI.stroke(toast, Color3.new(1, 1, 1), 1, 0.86)
    local bar = UI.new("Frame", {
        BackgroundColor3 = color,
        BorderSizePixel = 0,
        Size = UDim2.new(0, 3, 1, -14),
        Position = UDim2.new(0, 8, 0, 7),
        ZIndex = 21,
        Parent = toast,
    })
    UI.corner(bar, 2)
    UI.label(toast, tostring(title or ""), UDim2.new(0, 18, 0, 7), UDim2.new(1, -26, 0, 18), {
        bold = true,
        textSize = 13,
        truncate = Enum.TextTruncate.AtEnd,
        zIndex = 21,
    })
    UI.label(toast, tostring(desc or ""), UDim2.new(0, 18, 0, 25), UDim2.new(1, -26, 0, 22), {
        textSize = 11,
        color = UI.THEME.muted,
        truncate = Enum.TextTruncate.AtEnd,
        zIndex = 21,
    })
    task.delay(4.2, function()
        if toast and toast.Parent then
            toast:Destroy()
        end
    end)
end

function UI.setStatus(text)
    if UI.statusLabel then
        UI.statusLabel.Text = tostring(text or "")
    end
end

function UI.pushLog(line)
    UI.logLines[#UI.logLines + 1] = tostring(line)
    while #UI.logLines > 250 do
        table.remove(UI.logLines, 1)
    end
    if UI.logBox then
        UI.logBox.Text = table.concat(UI.logLines, "\n")
    end
end

function UI.showPage(name)
    UI.activeTab = name
    for tabName, page in pairs(UI.pages) do
        page.Visible = (tabName == name)
    end
    for tabName, btn in pairs(UI.tabButtons) do
        local active = (tabName == name)
        btn.BackgroundTransparency = active and 0.68 or 1
        btn.BackgroundColor3 = UI.THEME.accent
        btn.TextColor3 = active and UI.THEME.text or UI.THEME.muted
        btn.Font = active and Enum.Font.GothamBold or Enum.Font.GothamMedium
        local bar = btn:FindFirstChild("ActiveBar")
        if bar then
            bar.Visible = active
        end
    end
    local hook = UI.pageHooks[name]
    if hook then
        pcall(hook)
    end
end

function UI.toggle(force)
    local want = force
    if want == nil then
        want = not UI.visible
    end
    UI.visible = want
    if UI.main then
        UI.main.Visible = want
    end
    if UI.shadow then
        UI.shadow.Visible = want
    end
    if UI.floatBtn then
        UI.floatBtn.Visible = not want
    end
end

function UI.makePage(name)
    local page = UI.new("Frame", {
        Name = "Page_" .. name,
        BackgroundTransparency = 1,
        Size = UDim2.new(1, 0, 1, 0),
        Visible = false,
        ZIndex = 2,
        Parent = UI.content,
    })
    UI.pages[name] = page
    return page
end

function UI.addTabButton(name, glyph)
    local order = 0
    for _ in pairs(UI.tabButtons) do
        order = order + 1
    end
    local btn = UI.button(UI.sidebar, glyph .. "  " .. name, UDim2.new(0, 0, 0, 0), UDim2.new(1, 0, 0, 34), {
        bold = false,
        onClick = function()
            UI.showPage(name)
        end,
    })
    btn.LayoutOrder = order
    btn.TextXAlignment = Enum.TextXAlignment.Left
    UI.pad(btn, 12, 6, 0, 0)
    local bar = UI.new("Frame", {
        Name = "ActiveBar",
        BackgroundColor3 = UI.THEME.accent,
        BorderSizePixel = 0,
        Size = UDim2.new(0, 3, 1, -12),
        Position = UDim2.new(0, 0, 0, 6),
        Visible = false,
        ZIndex = 5,
        Parent = btn,
    })
    UI.corner(bar, 2)
    UI.tabButtons[name] = btn
    return btn
end

function UI.build()
    local THEME = UI.THEME
    local screen = UI.new("ScreenGui", {
        Name = "UltraDumperGui",
        ResetOnSpawn = false,
        IgnoreGuiInset = true,
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
        DisplayOrder = 500,
    })
    local mounted = false
    if type(gethui) == "function" then
        local ok, h = pcall(gethui)
        if ok and h then
            local ok2 = pcall(function() screen.Parent = h end)
            if ok2 and screen.Parent == h then mounted = true end
        end
    end
    if not mounted then
        local ok = pcall(function() screen.Parent = game:GetService("CoreGui") end)
        if ok and screen.Parent then mounted = true end
    end
    if not mounted then
        local ok = pcall(function() screen.Parent = LOCAL_PLAYER:WaitForChild("PlayerGui", 5) end)
        if ok and screen.Parent then mounted = true end
    end
    if type(protectgui) == "function" then
        pcall(protectgui, screen)
    end
    UI.screen = screen

    local W, H = 900, 580

    local shadow = UI.new("Frame", {
        Name = "Shadow",
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 5, 0.5, 7),
        Size = UDim2.fromOffset(W + 10, H + 12),
        BackgroundColor3 = Color3.new(0, 0, 0),
        BackgroundTransparency = 0.45,
        BorderSizePixel = 0,
        ZIndex = 1,
        Parent = screen,
    })
    UI.corner(shadow, 20)
    UI.shadow = shadow

    local main = UI.new("Frame", {
        Name = "Main",
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, 0),
        Size = UDim2.fromOffset(W, H),
        BackgroundColor3 = THEME.bg,
        BackgroundTransparency = 0.04,
        BorderSizePixel = 0,
        ClipsDescendants = false,
        ZIndex = 2,
        Parent = screen,
    })
    UI.corner(main, 16)
    UI.stroke(main, Color3.new(1, 1, 1), 1, 0.82)
    UI.main = main

    -- header
    local header = UI.new("Frame", {
        Name = "Header",
        BackgroundTransparency = 1,
        Position = UDim2.new(0, 0, 0, 0),
        Size = UDim2.new(1, 0, 0, 54),
        ZIndex = 3,
        Parent = main,
    })
    local title = UI.label(header, "Ultra Dumper", UDim2.new(0, 18, 0, 9), UDim2.new(0, 300, 0, 22), {
        bold = true,
        textSize = 18,
    })
    local capShort, capTotal = Cap.count()
    UI.label(header, "v" .. SCRIPT_VERSION .. "  -  explorer  /  script dumper  /  remote spy  /  scanner  /  auto farm maker  -  caps " .. tostring(capShort) .. "/" .. tostring(capTotal),
        UDim2.new(0, 18, 0, 30), UDim2.new(0, 700, 0, 16), {
            textSize = 11,
            color = THEME.muted,
        })
    local minBtn = UI.button(header, "-", UDim2.new(1, -76, 0, 12), UDim2.fromOffset(28, 28), {
        textSize = 15,
        bold = true,
        onClick = function()
            UI.toggle(false)
        end,
    })
    local closeBtn = UI.button(header, "x", UDim2.new(1, -42, 0, 12), UDim2.fromOffset(28, 28), {
        textSize = 13,
        bold = true,
        bg = Color3.fromRGB(120, 40, 48),
        onClick = function()
            if UI.onClose then UI.onClose() end
        end,
    })
    UI.new("Frame", {
        BackgroundColor3 = Color3.new(1, 1, 1),
        BackgroundTransparency = 0.9,
        BorderSizePixel = 0,
        Position = UDim2.new(0, 14, 0, 53),
        Size = UDim2.new(1, -28, 0, 1),
        ZIndex = 3,
        Parent = main,
    })

    -- sidebar
    local sidebar = UI.new("Frame", {
        Name = "Sidebar",
        BackgroundColor3 = THEME.panel,
        BackgroundTransparency = 0.35,
        BorderSizePixel = 0,
        Position = UDim2.new(0, 12, 0, 62),
        Size = UDim2.fromOffset(146, H - 62 - 40),
        ZIndex = 3,
        Parent = main,
    })
    UI.corner(sidebar, 12)
    UI.stroke(sidebar, Color3.new(1, 1, 1), 1, 0.9)
    UI.pad(sidebar, 8, 8, 10, 10)
    UI.list(sidebar, 4)
    UI.sidebar = sidebar
    UI.addTabButton("Explorer", ">")
    UI.addTabButton("Scripts", "=")
    UI.addTabButton("Remotes", "<>")
    UI.addTabButton("Scanner", "%")
    UI.addTabButton("Auto Maker", "*")
    UI.addTabButton("Dump", "v")
    UI.addTabButton("Settings", "#")

    -- content
    local content = UI.new("Frame", {
        Name = "Content",
        BackgroundTransparency = 1,
        Position = UDim2.new(0, 170, 0, 62),
        Size = UDim2.new(1, -182, 1, -102),
        ZIndex = 2,
        Parent = main,
    })
    UI.content = content

    -- status bar
    local status = UI.label(main, "Ready", UDim2.new(0, 18, 1, -30), UDim2.new(0, 420, 0, 20), {
        textSize = 11,
        color = THEME.muted,
        truncate = Enum.TextTruncate.AtEnd,
    })
    UI.statusLabel = status
    local capsShort = string.format("writefile %s   decompile %s   spy %s",
        Cap.has("writefile") and "yes" or "no",
        Cap.has("decompile") and "yes" or "no",
        (Cap.has("hookmetamethod") and Cap.has("getnamecallmethod")) and "yes" or "no")
    UI.label(main, capsShort, UDim2.new(1, -18, 1, -30), UDim2.new(0, 300, 0, 20), {
        textSize = 11,
        color = THEME.muted,
        align = Enum.TextXAlignment.Right,
    })

    -- toasts
    local toastHolder = UI.new("Frame", {
        Name = "Toasts",
        AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, 0, 0, 0),
        Size = UDim2.fromOffset(290, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        ZIndex = 19,
        Parent = screen,
    })
    UI.toastHolder = toastHolder
    UI.list(toastHolder, 6)

    -- floating button
    local floatBtn = UI.new("TextButton", {
        Name = "FloatBtn",
        Text = "UD",
        Font = Enum.Font.GothamBold,
        TextSize = 14,
        TextColor3 = THEME.text,
        BackgroundColor3 = THEME.accent,
        BackgroundTransparency = 0.05,
        BorderSizePixel = 0,
        AutoButtonColor = false,
        Position = UDim2.new(0, 18, 0, 18),
        Size = UDim2.fromOffset(48, 48),
        Visible = false,
        ZIndex = 30,
        Parent = screen,
    })
    UI.corner(floatBtn, 24)
    UI.stroke(floatBtn, Color3.new(1, 1, 1), 1, 0.7)
    UI.floatBtn = floatBtn

    local floatDrag = { active = false, moved = false, btnStart = nil, pointerStart = nil }
    UI.track(floatBtn.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            floatDrag.active = true
            floatDrag.moved = false
            floatDrag.btnStart = floatBtn.Position
            floatDrag.pointerStart = input.Position
        end
    end))
    UI.track(UserInputService.InputChanged:Connect(function(input)
        if not floatDrag.active then return end
        if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
            local delta = input.Position - floatDrag.pointerStart
            if math.abs(delta.X) + math.abs(delta.Y) > 6 then
                floatDrag.moved = true
            end
            floatBtn.Position = UDim2.new(floatDrag.btnStart.X.Scale, floatDrag.btnStart.X.Offset + delta.X,
                floatDrag.btnStart.Y.Scale, floatDrag.btnStart.Y.Offset + delta.Y)
        end
    end))
    UI.track(UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            floatDrag.active = false
        end
    end))
    UI.track(floatBtn.MouseButton1Click:Connect(function()
        if floatDrag.moved then
            floatDrag.moved = false
            return
        end
        UI.toggle(true)
    end))

    -- window drag
    local winDrag = { active = false, startPos = nil, pointerStart = nil }
    UI.track(header.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            winDrag.active = true
            winDrag.startPos = main.Position
            winDrag.pointerStart = input.Position
        end
    end))
    UI.track(UserInputService.InputChanged:Connect(function(input)
        if not winDrag.active then return end
        if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
            local delta = input.Position - winDrag.pointerStart
            local newPos = UDim2.new(winDrag.startPos.X.Scale, winDrag.startPos.X.Offset + delta.X,
                winDrag.startPos.Y.Scale, winDrag.startPos.Y.Offset + delta.Y)
            main.Position = newPos
            shadow.Position = UDim2.new(newPos.X.Scale, newPos.X.Offset + 5, newPos.Y.Scale, newPos.Y.Offset + 7)
        end
    end))
    UI.track(UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            winDrag.active = false
        end
    end))

    -- pages
    local pages = {
        { "Explorer", Explorer.build },
        { "Scripts", Scripts.buildUI },
        { "Remotes", Remotes.buildUI },
        { "Scanner", Scan.buildUI },
        { "Auto Maker", Maker.buildUI },
        { "Dump", Dump.buildUI },
        { "Settings", UI.buildSettings },
    }
    for _, entry in ipairs(pages) do
        local page = UI.makePage(entry[1])
        local ok, err = pcall(entry[2], page)
        if not ok then
            warn("[UltraDumper] page " .. entry[1] .. " failed: " .. tostring(err))
        end
    end
    UI.showPage("Explorer")
    UI.notify("Ultra Dumper v" .. SCRIPT_VERSION, "RightShift toggles - " .. T.executorName(), "ok")
end
