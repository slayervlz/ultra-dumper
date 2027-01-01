
-- ---------------------------------------------------------------- remote spy (namecall hook)

Spy.state = {
    enabled = false,
    hooked = false,
    oldNamecall = nil,
    calls = {},
    lastByRemote = {},
    dirty = false,
    hookError = nil,
    totalCaptured = 0,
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

-- Count live handlers on a remote's client/server signals when the executor
-- exposes getconnections. Read-only inventory, no hook installed.
function Spy.connectionInfo(inst)
    if not Cap.has("getconnections") then return nil end
    local parts = {}
    local names = { "OnClientEvent", "OnServerEvent", "OnClientInvoke", "OnInvoke" }
    for _, name in ipairs(names) do
        local okSig, sig = pcall(function()
            return inst[name]
        end)
        if okSig and sig then
            local okC, conns = pcall(getconnections, sig)
            if okC and type(conns) == "table" and #conns > 0 then
                parts[#parts + 1] = name .. "=" .. tostring(#conns)
            end
        end
    end
    if #parts > 0 then return table.concat(parts, ",") end
    return nil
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
    while #Spy.state.calls > Config.maxSpyCalls do
        table.remove(Spy.state.calls)
    end
    local prev = Spy.state.lastByRemote[inst]
    Spy.state.lastByRemote[inst] = {
        method = method,
        argsCode = argsCode,
        complete = complete,
        clock = entry.clock,
        count = ((prev and prev.count) or 0) + 1,
        returnsCode = nil,
        returnsComplete = nil,
    }
    Spy.state.totalCaptured = (Spy.state.totalCaptured or 0) + 1
    Spy.state.dirty = true
end

function Spy.recordReturn(inst, method, packed)
    if not Spy.state.enabled then return end
    local code, complete = T.serializeArgsPacked(packed)
    local last = Spy.state.lastByRemote[inst]
    if last and last.method == method then
        last.returnsCode = code
        last.returnsComplete = complete
    end
    local c = Spy.state.calls[1]
    if c and c.inst == inst and c.method == method then
        c.returnsCode = code
        c.returnsComplete = complete
    end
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
    local unpackFn = table.unpack or unpack
    local hookFn = function(self, ...)
        local method = nil
        local okM, m = pcall(getnamecallmethod)
        if okM then method = m end
        local tracked = false
        if method and Spy.METHODS[method] then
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
                    tracked = true
                end
            end
        end
        local old = Spy.state.oldNamecall
        if not old then
            return nil
        end
        if tracked and (method == "InvokeServer" or method == "Invoke") then
            local packed = T.packArgs(old(self, ...))
            pcall(Spy.recordReturn, self, method, packed)
            return unpackFn(packed, 1, packed.n)
        end
        return old(self, ...)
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
    lines[#lines + 1] = "-- captured " .. tostring(Spy.state.totalCaptured or 0) .. " calls, showing " .. tostring(#Spy.state.calls)
    lines[#lines + 1] = ""
    for i = #Spy.state.calls, 1, -1 do
        local c = Spy.state.calls[i]
        local line = "[" .. c.clock .. "] (" .. c.class .. ") " .. c.snippet
        if not c.complete then
            line = line .. "  -- args truncated"
        end
        if c.returnsCode and c.returnsCode ~= "" then
            line = line .. "  -- returns: " .. c.returnsCode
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

Remotes.state = {
    items = {},
    lastScanAt = 0,
    elapsed = 0,
}

function Remotes.scan(opts)
    opts = opts or {}
    local t0 = os.clock()
    local snap = Scan.snapshot({
        force = opts.force,
        cache = opts.cache,
        includeDetached = opts.includeDetached,
    })
    local items = {}
    for i = 1, #snap.nodes do
        local node = snap.nodes[i]
        if node ~= game and Spy.isRemote(node) then
            local detached = snap.detachedSet[node] == true
            local path = T.fullName(node)
            if detached then path = "(detached) " .. path end
            local item = {
                inst = node,
                path = path,
                segments = T.pathSegments(node),
                class = T.className(node),
                detached = detached,
                inbound = Spy.connectionInfo(node),
            }
            pcall(function() item.attrs = node:GetAttributes() end)
            pcall(function() item.tags = node:GetTags() end)
            items[#items + 1] = item
        end
        if i % 10000 == 0 then
            if Scan.isCancelled() then break end
            task.wait()
        end
    end
    table.sort(items, function(a, b)
        return a.path < b.path
    end)
    Remotes.state.items = items
    Remotes.state.lastScanAt = os.time()
    Remotes.state.elapsed = os.clock() - t0
    return items
end

function Remotes.plainItems(items)
    local out = {}
    for i = 1, #items do
        local r = items[i]
        local last = Spy.state.lastByRemote[r.inst]
        out[i] = {
            name = r.inst and T.safeName(r.inst) or nil,
            path = r.path,
            class = r.class,
            detached = r.detached == true,
            inbound = r.inbound,
            attrs = r.attrs and T.jsonSafe(r.attrs) or nil,
            tags = r.tags,
            lastCall = last and {
                method = last.method,
                args = last.argsCode,
                complete = last.complete,
                returns = last.returnsCode,
                clock = last.clock,
                count = last.count,
            } or nil,
        }
    end
    return out
end

function Remotes.dumpInternal()
    FS.ensureFolder(FS.placeFolder())
    local items = Remotes.scan()
    local classCounts = {}
    local lines = {}
    lines[#lines + 1] = "# Ultra Dumper remote inventory"
    lines[#lines + 1] = "# place " .. T.placeId() .. "  generated " .. T.timestamp()
    lines[#lines + 1] = "# count " .. tostring(#items)
    lines[#lines + 1] = ""
    for _, r in ipairs(items) do
        classCounts[r.class] = (classCounts[r.class] or 0) + 1
        local line = r.path .. "  [" .. r.class .. "]"
        if r.inbound then
            line = line .. "  inbound=" .. r.inbound
        end
        if r.attrs and next(r.attrs) ~= nil then
            local okJ, json = pcall(function()
                return HttpService:JSONEncode(T.jsonSafe(r.attrs))
            end)
            if okJ and type(json) == "string" then
                line = line .. "  attrs=" .. json
            end
        end
        if r.tags and #r.tags > 0 then
            line = line .. "  tags=" .. table.concat(r.tags, ",")
        end
        local last = Spy.state.lastByRemote[r.inst]
        if last then
            line = line .. string.format("  last=%s(%s) x%d @ %s", last.method, last.argsCode or "", last.count or 1, last.clock or "?")
            if not last.complete then
                line = line .. " (args truncated)"
            end
            if last.returnsCode and last.returnsCode ~= "" then
                line = line .. " returns=(" .. last.returnsCode .. ")"
            end
        end
        if r.detached then line = line .. "  detached" end
        lines[#lines + 1] = line
    end
    local ok, err = FS.writeFile(FS.placeFolder() .. "/remotes.txt", table.concat(lines, "\n"))
    if ok then
        Dump.logLine(string.format("[remotes] %d found -> %s/remotes.txt", #items, FS.placeFolder()))
    else
        Dump.logLine("[remotes] write failed: " .. tostring(err))
    end
    local okJ, json = pcall(function()
        return HttpService:JSONEncode(Remotes.plainItems(items))
    end)
    if okJ and type(json) == "string" then
        local okW, errW = FS.writeFile(FS.placeFolder() .. "/remotes.json", json)
        if okW then
            Dump.logLine("[remotes] json -> " .. FS.placeFolder() .. "/remotes.json")
        else
            Dump.logLine("[remotes] remotes.json write failed: " .. tostring(errW))
        end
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

T.DETAIL_PROPS = {
    { "ValueBase", { "Value" } },
    { "Sound", { "SoundId", "Volume", "Playing", "Looped", "PlaybackSpeed" } },
    { "Decal", { "Texture", "Transparency", "ZIndex" } },
    { "Texture", { "Texture", "Transparency" } },
    { "ImageLabel", { "Image", "ImageTransparency" } },
    { "ImageButton", { "Image", "ImageTransparency" } },
    { "MeshPart", { "MeshId", "TextureID", "RenderFidelity", "CollisionFidelity" } },
    { "SpecialMesh", { "MeshId", "TextureId", "MeshType" } },
    { "Animation", { "AnimationId" } },
    { "ParticleEmitter", { "Texture", "Rate", "Enabled" } },
    { "Beam", { "Texture", "Enabled" } },
    { "Trail", { "Texture", "Enabled" } },
    { "SurfaceAppearance", { "ColorMap", "NormalMap", "RoughnessMap", "MetalnessMap" } },
    { "Tool", { "RequiresHandle", "Enabled" } },
    { "ClickDetector", { "MaxActivationDistance" } },
    { "ProximityPrompt", { "ActionText", "ObjectText", "Enabled", "HoldDuration", "KeyboardKeyCode", "MaxActivationDistance" } },
    { "TextLabel", { "Text" } },
    { "TextButton", { "Text" } },
    { "TextBox", { "Text", "PlaceholderText" } },
    { "Sky", { "SkyboxBk", "SkyboxDn", "SkyboxFt", "SkyboxLf", "SkyboxRt", "SkyboxUp" } },
}

function T.detailExtra(inst)
    local out = {}
    for _, entry in ipairs(T.DETAIL_PROPS) do
        if T.hasTagged(inst, entry[1]) then
            for _, prop in ipairs(entry[2]) do
                local ok, v = pcall(function()
                    return inst[prop]
                end)
                if ok and v ~= nil then
                    local rendered
                    local tv = type(v)
                    if tv == "string" then
                        if #v > 160 then v = string.sub(v, 1, 160) .. "..." end
                        rendered = T.luaQuote(v)
                    elseif tv == "number" then
                        rendered = T.fmtNum(v)
                    elseif tv == "boolean" then
                        rendered = tostring(v)
                    else
                        local okL, s = pcall(T.luaValue, v, 0, {})
                        rendered = okL and s or tostring(v)
                    end
                    out[#out + 1] = prop .. "=" .. rendered
                end
            end
        end
    end
    return out
end

function T.instanceExtra(inst, detail)
    local parts = {}
    local okA, attrs = pcall(function()
        return inst:GetAttributes()
    end)
    if okA and type(attrs) == "table" and next(attrs) ~= nil then
        local okJ, json = pcall(function()
            return HttpService:JSONEncode(T.jsonSafe(attrs))
        end)
        if okJ and type(json) == "string" then
            parts[#parts + 1] = "attrs=" .. json
        else
            parts[#parts + 1] = "attrs=<unencodable>"
        end
    end
    local okT, tags = pcall(function()
        return inst:GetTags()
    end)
    if okT and type(tags) == "table" and #tags > 0 then
        parts[#parts + 1] = "tags=" .. table.concat(tags, ",")
    end
    if detail then
        local okD, list = pcall(T.detailExtra, inst)
        if okD and type(list) == "table" then
            for _, item in ipairs(list) do
                parts[#parts + 1] = item
            end
        end
    end
    if #parts == 0 then return "" end
    return " " .. table.concat(parts, " ")
end

function Dump.treeInternal()
    FS.ensureFolder(FS.placeFolder())
    Dump.logLine("[tree] walking game...")
    local t0 = os.clock()
    local lines = {}
    local bytes = 0
    local nodes = 0
    local truncated = false
    local cancelled = false
    local detachedHeader = false
    local function add(line)
        if bytes + #line + 1 > Config.maxTreeText then
            truncated = true
            return false
        end
        lines[#lines + 1] = line
        bytes = bytes + #line + 1
        return true
    end
    add("game [DataModel]" .. T.instanceExtra(game, false))
    local stats = Scan.walk({
        maxNodes = Config.maxTreeNodes,
        includeDetached = true,
        onNode = function(inst, depth, det)
            nodes = nodes + 1
            if det and not detachedHeader then
                if not add("-- detached instances (outside game) --") then return false end
                detachedHeader = true
            end
            local okLine, line = pcall(function()
                return string.rep("  ", depth) .. T.safeName(inst) .. " [" .. T.className(inst) .. "]" .. T.instanceExtra(inst, true)
            end)
            if not okLine then
                line = string.rep("  ", depth) .. "<?> [<error>]"
            end
            if not add(line) then return false end
            if nodes % 500 == 0 then
                Dump.logLine(string.format("[tree] %d nodes ...", nodes))
            end
            return true
        end,
    })
    truncated = truncated or stats.capped
    cancelled = stats.cancelled
    if cancelled then
        add("-- [[UltraDumper: tree cancelled at " .. tostring(nodes) .. " nodes]]")
    elseif truncated then
        add("-- [[UltraDumper: tree truncated at " .. tostring(nodes) .. " nodes / " .. tostring(bytes) .. " bytes]]")
    end
    local content = table.concat(lines, "\n")
    if #content > Config.maxTreeText then
        content = string.sub(content, 1, Config.maxTreeText) .. "\n-- [[UltraDumper: tree.txt truncated at " .. tostring(Config.maxTreeText) .. " bytes]]"
    end
    local ok, err = FS.writeFile(FS.placeFolder() .. "/tree.txt", content)
    if ok then
        Dump.logLine(string.format("[tree] %d nodes, %d bytes, %.2fs -> %s/tree.txt", nodes, #content, os.clock() - t0, FS.placeFolder()))
    else
        Dump.logLine("[tree] write failed: " .. tostring(err))
    end
    return ok, err, nodes
end

-- ---------------------------------------------------------------- properties dump

Dump.PROP_SCHEMA = {
    { "BasePart", { "Position", "Size", "Orientation", "Anchored", "CanCollide", "CanTouch", "CanQuery",
        "Transparency", "Reflectance", "Material", "Color", "BrickColor", "CastShadow", "Massless", "Shape",
        "AssemblyLinearVelocity", "AssemblyAngularVelocity" } },
    { "Model", { "PrimaryPart", "WorldPivot" } },
    { "Humanoid", { "Health", "MaxHealth", "WalkSpeed", "JumpPower", "JumpHeight", "HipHeight", "MoveDirection",
        "RigType", "DisplayDistanceType", "HealthDisplayDistance" } },
    { "Player", { "DisplayName", "UserId", "AccountAge", "Team", "Character", "CameraMode", "Neutral" } },
    { "Camera", { "FieldOfView", "CameraType", "CameraSubject", "CFrame", "Focus" } },
    { "ValueBase", { "Value" } },
    { "GuiObject", { "Visible", "Position", "Size", "AbsolutePosition", "AbsoluteSize", "BackgroundTransparency",
        "BackgroundColor3", "ZIndex", "Rotation", "AnchorPoint", "LayoutOrder", "Active" } },
    { "TextLabel", { "Text", "TextColor3", "TextSize", "Font", "TextScaled", "TextWrapped", "TextXAlignment" } },
    { "TextButton", { "Text", "TextColor3", "TextSize", "Font", "TextScaled", "TextWrapped", "TextXAlignment" } },
    { "TextBox", { "Text", "PlaceholderText", "TextColor3", "TextSize", "Font", "TextScaled", "TextWrapped" } },
    { "ImageLabel", { "Image", "ImageColor3", "ImageTransparency", "ScaleType", "ImageRectOffset", "ImageRectSize", "SliceCenter" } },
    { "ImageButton", { "Image", "ImageColor3", "ImageTransparency", "ScaleType", "ImageRectOffset", "ImageRectSize", "SliceCenter" } },
    { "Sound", { "SoundId", "Volume", "Playing", "Looped", "PlaybackSpeed", "SoundGroup" } },
    { "Attachment", { "Position", "Orientation", "WorldPosition", "Visible" } },
    { "Tool", { "RequiresHandle", "CanBeDropped", "Enabled", "Grip" } },
    { "Team", { "TeamColor", "Score" } },
    { "Decal", { "Texture", "Transparency", "ZIndex", "Face" } },
    { "Texture", { "Texture", "Transparency", "StudsPerTileU", "StudsPerTileV" } },
    { "MeshPart", { "MeshId", "TextureID", "RenderFidelity", "CollisionFidelity" } },
    { "SpecialMesh", { "MeshId", "TextureId", "Scale", "MeshType" } },
    { "Animation", { "AnimationId" } },
    { "ParticleEmitter", { "Texture", "Rate", "Lifetime", "Speed", "SpreadAngle", "Enabled", "Acceleration", "Drag", "LightEmission" } },
    { "Beam", { "Texture", "Enabled", "Width0", "Width1", "Transparency", "Color", "LightEmission" } },
    { "Trail", { "Texture", "Enabled", "Lifetime", "MinLength", "FaceCamera" } },
    { "SurfaceAppearance", { "ColorMap", "NormalMap", "RoughnessMap", "MetalnessMap", "AlphaMode" } },
    { "Sky", { "SkyboxBk", "SkyboxDn", "SkyboxFt", "SkyboxLf", "SkyboxRt", "SkyboxUp", "StarCount", "SunAngularSize" } },
    { "Lighting", { "ClockTime", "TimeOfDay", "Brightness", "Ambient", "OutdoorAmbient", "FogEnd", "FogStart",
        "FogColor", "GlobalShadows", "EnvironmentDiffuseScale", "EnvironmentSpecularScale", "Technology",
        "GeographicLatitude", "ExposureCompensation" } },
    { "ProximityPrompt", { "ActionText", "ObjectText", "HoldDuration", "MaxActivationDistance", "Enabled",
        "KeyboardKeyCode", "RequiresLineOfSight", "Style" } },
    { "ClickDetector", { "MaxActivationDistance", "CursorIcon" } },
    { "BaseScript", { "Enabled", "RunContext", "Disabled" } },
    { "PointLight", { "Brightness", "Color", "Range", "Enabled", "Shadows" } },
    { "SpotLight", { "Brightness", "Color", "Range", "Enabled", "Shadows", "Angle", "Face" } },
    { "SurfaceLight", { "Brightness", "Color", "Range", "Enabled", "Shadows", "Angle", "Face" } },
}

function Dump.propsForInstance(inst)
    local cls = T.className(inst)
    local cached = Dump.propClassCache and Dump.propClassCache[cls]
    if cached then return cached end
    if not Dump.propClassCache then Dump.propClassCache = {} end
    local props = {}
    local seen = {}
    for _, entry in ipairs(Dump.PROP_SCHEMA) do
        if T.hasTagged(inst, entry[1]) then
            for _, prop in ipairs(entry[2]) do
                if not seen[prop] then
                    seen[prop] = true
                    props[#props + 1] = prop
                end
            end
        end
    end
    Dump.propClassCache[cls] = props
    return props
end

function Dump.propertiesInternal()
    FS.ensureFolder(FS.placeFolder())
    Dump.logLine("[properties] walking game...")
    local t0 = os.clock()
    Dump.propClassCache = {}
    local lines = {}
    lines[#lines + 1] = "# Ultra Dumper properties"
    lines[#lines + 1] = "# place " .. T.placeId() .. "  generated " .. T.timestamp()
    lines[#lines + 1] = "# path\tclass\tproperty\tvalue"
    local rows = 0
    local bytes = 0
    local stopped = false
    local function row(path, cls, key, value)
        if rows >= Config.maxPropertyRows then
            stopped = true
            return false
        end
        local line = T.escapeField(path, 500) .. "\t" .. cls .. "\t" .. T.escapeField(key, 80)
            .. "\t" .. T.escapeField(value, 400)
        if bytes + #line + 1 > Config.maxPropertyText then
            stopped = true
            return false
        end
        lines[#lines + 1] = line
        bytes = bytes + #line + 1
        rows = rows + 1
        return true
    end
    local stats = Scan.walk({
        maxNodes = Config.maxTreeNodes,
        includeDetached = true,
        onNode = function(inst, depth, det)
            local path = T.fullName(inst)
            if det then path = "(detached) " .. path end
            local cls = T.className(inst)
            local props = Dump.propsForInstance(inst)
            for i = 1, #props do
                local prop = props[i]
                local ok, v = pcall(function()
                    return inst[prop]
                end)
                if ok and v ~= nil then
                    local okV, rendered = pcall(T.luaValue, v, 0, {})
                    if okV and type(rendered) == "string" then
                        if not row(path, cls, prop, rendered) then return false end
                    end
                end
            end
            local okA, attrs = pcall(function()
                return inst:GetAttributes()
            end)
            if okA and type(attrs) == "table" then
                local keys = {}
                for k in pairs(attrs) do keys[#keys + 1] = k end
                table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
                for _, k in ipairs(keys) do
                    local okV, rendered = pcall(T.luaValue, attrs[k], 0, {})
                    if okV and type(rendered) == "string" then
                        if not row(path, cls, "@attr:" .. tostring(k), rendered) then return false end
                    end
                end
            end
            local okT, tags = pcall(function()
                return inst:GetTags()
            end)
            if okT and type(tags) == "table" and #tags > 0 then
                local sorted = {}
                for _, tag in ipairs(tags) do sorted[#sorted + 1] = tostring(tag) end
                table.sort(sorted)
                if not row(path, cls, "@tags", table.concat(sorted, ",")) then return false end
            end
            return true
        end,
    })
    if stopped or stats.capped then
        lines[#lines + 1] = "-- [[UltraDumper: properties truncated at " .. tostring(rows) .. " rows / " .. tostring(bytes) .. " bytes]]"
    elseif stats.cancelled then
        lines[#lines + 1] = "-- [[UltraDumper: properties cancelled at " .. tostring(rows) .. " rows]]"
    end
    local content = table.concat(lines, "\n")
    if #content > Config.maxPropertyText then
        content = string.sub(content, 1, Config.maxPropertyText) .. "\n-- [[truncated at maxPropertyText]]"
    end
    local ok, err = FS.writeFile(FS.placeFolder() .. "/properties.txt", content)
    if ok then
        Dump.logLine(string.format("[properties] %d rows, %d bytes, %.2fs -> %s/properties.txt", rows, #content, os.clock() - t0, FS.placeFolder()))
    else
        Dump.logLine("[properties] write failed: " .. tostring(err))
    end
    return ok, err, rows
end

-- ---------------------------------------------------------------- asset id dump

Dump.ASSET_PROPS = {
    { "Sound", { "SoundId" } },
    { "Decal", { "Texture" } },
    { "Texture", { "Texture" } },
    { "ImageLabel", { "Image" } },
    { "ImageButton", { "Image" } },
    { "MeshPart", { "MeshId", "TextureID" } },
    { "SpecialMesh", { "MeshId", "TextureId" } },
    { "Animation", { "AnimationId" } },
    { "ParticleEmitter", { "Texture" } },
    { "Beam", { "Texture" } },
    { "Trail", { "Texture" } },
    { "SurfaceAppearance", { "ColorMap", "NormalMap", "RoughnessMap", "MetalnessMap" } },
    { "Sky", { "SkyboxBk", "SkyboxDn", "SkyboxFt", "SkyboxLf", "SkyboxRt", "SkyboxUp" } },
    { "ScrollingFrame", { "TopImage", "MidImage", "BottomImage" } },
}

function Dump.assetPropsForInstance(inst)
    local cls = T.className(inst)
    local cache = Dump.assetClassCache
    if not cache then
        cache = {}
        Dump.assetClassCache = cache
    end
    local cached = cache[cls]
    if cached then return cached end
    local props = {}
    local seen = {}
    for _, entry in ipairs(Dump.ASSET_PROPS) do
        if T.hasTagged(inst, entry[1]) then
            for _, prop in ipairs(entry[2]) do
                if not seen[prop] then
                    seen[prop] = true
                    props[#props + 1] = prop
                end
            end
        end
    end
    cache[cls] = props
    return props
end

function Dump.assetsInternal()
    FS.ensureFolder(FS.placeFolder())
    Dump.logLine("[assets] collecting asset ids...")
    local t0 = os.clock()
    Dump.assetClassCache = {}
    local assets = {}
    local uniqueCount = 0
    local totalRefs = 0
    local capped = false
    local function addId(id, owner)
        if type(id) ~= "string" or id == "" then return end
        if #id > 24 then return end
        local rec = assets[id]
        if not rec then
            if uniqueCount >= Config.maxAssetRefs then
                capped = true
                return
            end
            rec = { id = id, count = 0, owners = {} }
            assets[id] = rec
            uniqueCount = uniqueCount + 1
        end
        rec.count = rec.count + 1
        totalRefs = totalRefs + 1
        if #rec.owners < 6 and rec.owners[#rec.owners] ~= owner then
            rec.owners[#rec.owners + 1] = owner
        end
    end
    local function addFromString(value, owner, allowBare)
        if type(value) ~= "string" or value == "" then return end
        local found = false
        for id in string.gmatch(value, "rbxassetid://(%d+)") do
            addId(id, owner)
            found = true
        end
        if not found and allowBare and string.match(value, "^%d+$") then
            addId(value, owner)
        end
    end
    local stats = Scan.walk({
        maxNodes = Config.maxTreeNodes,
        includeDetached = true,
        onNode = function(inst, depth, det)
            local owner = T.fullName(inst)
            if det then owner = "(detached) " .. owner end
            local props = Dump.assetPropsForInstance(inst)
            for i = 1, #props do
                local ok, v = pcall(function()
                    return inst[props[i]]
                end)
                if ok then
                    addFromString(v, owner, true)
                end
            end
            local okA, attrs = pcall(function()
                return inst:GetAttributes()
            end)
            if okA and type(attrs) == "table" then
                for _, v in pairs(attrs) do
                    if type(v) == "string" then
                        addFromString(v, owner, false)
                    end
                end
            end
            if capped then return false end
            return true
        end,
    })
    -- Asset ids referenced inside dumped script sources
    local scriptItems = Scripts.state.items or {}
    for i = 1, #scriptItems do
        local it = scriptItems[i]
        if it.source then
            local owner = "script:" .. it.path
            for id in string.gmatch(it.source, "rbxassetid://(%d+)") do
                addId(id, owner)
                if capped then break end
            end
        end
        if i % 4 == 0 then task.wait() end
        if capped then break end
    end
    local list = {}
    for _, rec in pairs(assets) do list[#list + 1] = rec end
    table.sort(list, function(a, b)
        if a.count == b.count then
            return (tonumber(a.id) or 0) < (tonumber(b.id) or 0)
        end
        return a.count > b.count
    end)
    local lines = {}
    lines[#lines + 1] = "# Ultra Dumper asset ids"
    lines[#lines + 1] = "# place " .. T.placeId() .. "  generated " .. T.timestamp()
    lines[#lines + 1] = string.format("# unique %d  references %d%s", uniqueCount, totalRefs, capped and "  CAPPED at maxAssetRefs" or "")
    lines[#lines + 1] = ""
    local ids = {}
    for _, rec in ipairs(list) do
        ids[#ids + 1] = rec.id
        lines[#lines + 1] = string.format("%s | refs=%d | owners: %s", rec.id, rec.count, table.concat(rec.owners, " ; "))
    end
    local ok, err = FS.writeFile(FS.placeFolder() .. "/assets.txt", table.concat(lines, "\n"))
    if ok then
        Dump.logLine(string.format("[assets] %d unique ids, %d refs, %.2fs -> %s/assets.txt", uniqueCount, totalRefs, os.clock() - t0, FS.placeFolder()))
    else
        Dump.logLine("[assets] write failed: " .. tostring(err))
    end
    table.sort(ids, function(a, b)
        return (tonumber(a) or 0) < (tonumber(b) or 0)
    end)
    FS.writeFile(FS.placeFolder() .. "/asset_ids.txt", table.concat(ids, "\n"))
    return ok, err, uniqueCount, totalRefs
end

-- ---------------------------------------------------------------- report

function Dump.reportInternal()
    FS.ensureFolder(FS.placeFolder())
    local t0 = os.clock()
    local lines = {}
    local function add(s) lines[#lines + 1] = tostring(s) end
    add("Ultra Dumper v" .. SCRIPT_VERSION .. " report")
    add("place " .. T.placeId() .. "  generated " .. T.timestamp())
    add("executor " .. T.executorName())
    add("")
    local snap = Scan.state.snapshot or Scan.snapshot({ force = false })
    add("== snapshot ==")
    add(Scan.summaryText(snap))
    local classCounts = {}
    local nodes = snap.nodes or {}
    for i = 1, #nodes do
        local c = T.className(nodes[i])
        classCounts[c] = (classCounts[c] or 0) + 1
        if i % 20000 == 0 then task.wait() end
    end
    local classList = {}
    for c, n in pairs(classCounts) do classList[#classList + 1] = { c, n } end
    table.sort(classList, function(a, b)
        if a[2] == b[2] then return a[1] < b[1] end
        return a[2] > b[2]
    end)
    add("")
    add("== top classes ==")
    for i = 1, math.min(#classList, 40) do
        add(string.format("%-32s %d", classList[i][1], classList[i][2]))
    end

    add("")
    add("== scripts ==")
    local withSrc, withoutSrc, cachedBytes = Scripts.counts()
    add(string.format("scanned=%s  total=%d  with source=%d  failed=%d  not_cached=%d  duplicate=%d  bytecode=%d  cached=%d bytes",
        tostring(Scripts.state.scanned), #(Scripts.state.items or {}), withSrc, withoutSrc,
        Scripts.skippedCount and Scripts.skippedCount() or 0,
        Scripts.state.duplicates or 0, Scripts.state.bytecodeCount or 0, cachedBytes))
    local methods = {}
    for m, n in pairs(Scripts.state.methodCounts or {}) do methods[#methods + 1] = { m, n } end
    table.sort(methods, function(a, b) return a[2] > b[2] end)
    if #methods > 0 then
        local parts = {}
        for _, e in ipairs(methods) do parts[#parts + 1] = e[1] .. "=" .. e[2] end
        add("methods: " .. table.concat(parts, ", "))
    end
    local big = {}
    for _, it in ipairs(Scripts.state.items or {}) do
        if it.source then big[#big + 1] = it end
    end
    table.sort(big, function(a, b) return (a.bytes or 0) > (b.bytes or 0) end)
    add("largest scripts:")
    for i = 1, math.min(#big, 15) do
        add(string.format("  %8d  %s  [%s]", big[i].bytes or 0, big[i].path, tostring(big[i].method or "?")))
    end

    add("")
    add("== remotes ==")
    local remotes = Remotes.state.items or {}
    local rClass = {}
    local inbound = 0
    for _, r in ipairs(remotes) do
        rClass[r.class] = (rClass[r.class] or 0) + 1
        if r.inbound then inbound = inbound + 1 end
    end
    add(string.format("remotes=%d  with live inbound connections=%d", #remotes, inbound))
    local rNames = {}
    for c, n in pairs(rClass) do rNames[#rNames + 1] = { c, n } end
    table.sort(rNames, function(a, b) return a[2] > b[2] end)
    for _, e in ipairs(rNames) do
        add(string.format("  %-24s %d", e[1], e[2]))
    end

    add("")
    add("== spy ==")
    add(string.format("captured=%d  stored=%d  unique remotes spied=%d",
        Spy.state.totalCaptured or 0, #(Spy.state.calls or {}), (function()
            local n = 0
            for _ in pairs(Spy.state.lastByRemote or {}) do n = n + 1 end
            return n
        end)()))

    add("")
    add("== outputs ==")
    for _, name in ipairs({ "scripts/scripts_index.txt", "scripts/all_scripts.txt", "tree.txt", "properties.txt",
        "assets.txt", "asset_ids.txt", "remotes.txt", "remotes.json", "spy_log.txt", "capabilities.txt" }) do
        local path = FS.placeFolder() .. "/" .. name
        local exists = FS.fileExists(path)
        add(string.format("  %-32s %s", name, exists and "written" or "-"))
    end
    add(string.format("report generated in %.2fs", os.clock() - t0))
    local reportText = table.concat(lines, "\n")
    Dump.lastReport = reportText
    local ok, err = FS.writeFile(FS.placeFolder() .. "/report.txt", reportText)
    if ok then
        Dump.logLine("[report] -> " .. FS.placeFolder() .. "/report.txt")
    else
        Dump.logLine("[report] write failed: " .. tostring(err))
    end
    return ok, err
end

function Dump.fullInternal()
    local folder = FS.placeFolder()
    FS.ensureFolder(folder)
    Dump.logLine("=== FULL DUMP START " .. T.timestamp() .. " ===")
    Dump.logLine("place " .. T.placeId() .. "  executor " .. T.executorName() .. "  version " .. SCRIPT_VERSION)
    Dump.logLine(Scan.summaryText(Scan.snapshot({ force = true })))
    local function phase(name, fn)
        local t0 = os.clock()
        local ok, err = pcall(fn)
        if not ok then
            Dump.logLine("[" .. name .. "] ERROR: " .. tostring(err))
        else
            Dump.logLine(string.format("[%s] %.2fs", name, os.clock() - t0))
        end
        return ok
    end
    phase("scripts", Scripts.dumpAllInternal)
    if not Scan.isCancelled() then phase("tree", Dump.treeInternal) end
    if not Scan.isCancelled() then phase("properties", Dump.propertiesInternal) end
    if not Scan.isCancelled() then phase("assets", Dump.assetsInternal) end
    if not Scan.isCancelled() then phase("remotes", Remotes.dumpInternal) end
    phase("spy", Spy.dumpLog)
    phase("capabilities", function()
        local okC, errC = FS.writeFile(folder .. "/capabilities.txt", Cap.text())
        if not okC then error(tostring(errC)) end
    end)
    phase("report", Dump.reportInternal)
    Dump.logLine("=== FULL DUMP DONE " .. T.timestamp() .. " -> " .. folder .. "/ ===")
    FS.writeFile(folder .. "/dump_log.txt", table.concat(Dump.fileLog, "\n"))
end
