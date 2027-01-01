
-- ---------------------------------------------------------------- scan engine
-- One bounded traversal shared by Scripts / Remotes / Dump / Explorer.
-- Fast path asks the client for game:GetDescendants() once and caches the
-- list for Config.snapshotTtl seconds; fallback path is a yielded DFS with
-- depth and visited caps. Detached (unparented) instances come from
-- getinstances/getnilinstances when the executor exposes them.

Scan.state = {
    snapshot = nil,
    generation = 0,
    cancelled = false,
    lastStats = nil,
    running = false,
    phase = "idle",
}

function Scan.invalidate()
    Scan.state.snapshot = nil
    Scan.state.generation = Scan.state.generation + 1
end

function Scan.cancel()
    Scan.state.cancelled = true
end

function Scan.resetCancel()
    Scan.state.cancelled = false
end

function Scan.isCancelled()
    return Scan.state.cancelled or not ALIVE
end

function Scan.underGame(inst)
    local node = inst
    local guard = 0
    while node and guard < 5000 do
        if node == game then return true end
        local ok, parent = pcall(function()
            return node.Parent
        end)
        if not ok or parent == nil then return false end
        node = parent
        guard = guard + 1
    end
    return false
end

function Scan.detached(limit)
    limit = limit or Config.detachedLimit
    local out = {}
    if limit <= 0 then return out end
    local seen = {}
    local function collect(fn)
        if type(fn) ~= "function" then return end
        local ok, list = pcall(fn)
        if not ok or type(list) ~= "table" then return end
        for i = 1, #list do
            if #out >= limit then return end
            local inst = list[i]
            if inst and inst ~= game and not seen[inst] and not Scan.underGame(inst) then
                seen[inst] = true
                out[#out + 1] = inst
            end
        end
    end
    collect(getinstances)
    collect(getnilinstances)
    return out
end

-- opts: force, cache, fast, includeDetached, onProgress
function Scan.snapshot(opts)
    opts = opts or {}
    local includeDetached = opts.includeDetached
    if includeDetached == nil then includeDetached = Config.includeDetached end
    local fast = opts.fast
    if fast == nil then fast = Config.fastScan end
    local now = os.clock()
    local cache = Scan.state.snapshot
    local ttl = Config.snapshotTtl
    if cache and not opts.force and ttl > 0 and (now - cache.at) < ttl
        and cache.includeDetached == includeDetached and cache.fast == fast then
        return cache, true
    end

    local t0 = os.clock()
    local nodes = {}
    local visited = 0
    local capped = false
    local cancelled = false
    local usedFast = false
    local maxVisited = Config.maxVisited

    if fast then
        local okD, desc = pcall(function()
            return game:GetDescendants()
        end)
        if okD and type(desc) == "table" then
            usedFast = true
            local n = #desc
            if n > maxVisited then
                capped = true
                n = maxVisited
            end
            for i = 1, n do
                nodes[i] = desc[i]
                visited = i
                if i % 100000 == 0 then
                    if opts.onProgress then pcall(opts.onProgress, i, #desc) end
                    if Scan.isCancelled() then
                        cancelled = true
                        break
                    end
                    task.wait()
                end
            end
        end
    end

    if not usedFast then
        local stI = { game }
        local stD = { 0 }
        local maxDepth = Config.maxDepth
        local yieldEvery = 300
        while #stI > 0 do
            if Scan.isCancelled() then
                cancelled = true
                break
            end
            if visited >= maxVisited then
                capped = true
                break
            end
            local node = table.remove(stI)
            local depth = table.remove(stD) or 0
            visited = visited + 1
            if node ~= game then
                nodes[#nodes + 1] = node
            end
            if depth < maxDepth then
                local okKids, kids = pcall(function()
                    return node:GetChildren()
                end)
                if okKids and type(kids) == "table" then
                    for i = #kids, 1, -1 do
                        stI[#stI + 1] = kids[i]
                        stD[#stD + 1] = depth + 1
                    end
                end
            end
            if visited % yieldEvery == 0 then
                if opts.onProgress then pcall(opts.onProgress, visited, maxVisited) end
                task.wait()
            end
        end
    end

    local detached = {}
    if includeDetached and not cancelled then
        detached = Scan.detached(Config.detachedLimit)
        for i = 1, #detached do
            nodes[#nodes + 1] = detached[i]
        end
    end

    local snap = {
        nodes = nodes,
        visited = visited,
        count = #nodes,
        capped = capped,
        cancelled = cancelled,
        detached = detached,
        detachedSet = {},
        includeDetached = includeDetached,
        fast = fast,
        usedFast = usedFast,
        elapsed = os.clock() - t0,
        at = os.clock(),
        generation = Scan.state.generation,
    }
    for i = 1, #detached do
        snap.detachedSet[detached[i]] = true
    end
    Scan.state.lastStats = snap
    if not cancelled and opts.cache ~= false then
        Scan.state.snapshot = snap
    end
    return snap, false
end

-- Yielded DFS in tree order with sorted children. onNode(inst, depth) may
-- return false to stop early. Used by tree / properties / report writers.
function Scan.walk(opts)
    opts = opts or {}
    local onNode = opts.onNode
    local maxNodes = opts.maxNodes or Config.maxTreeNodes
    local yieldEvery = opts.yieldEvery or 350
    local sortKids = opts.sort ~= false
    local includeDetached = opts.includeDetached
    if includeDetached == nil then includeDetached = Config.includeDetached end
    local t0 = os.clock()
    local stats = { processed = 0, capped = false, cancelled = false, elapsed = 0, detached = 0 }
    local stI = {}
    local stD = {}
    local stT = {}
    local function pushChildren(node, depth, det)
        local okKids, kids = pcall(function()
            return node:GetChildren()
        end)
        if not okKids or type(kids) ~= "table" then return end
        if sortKids then
            pcall(table.sort, kids, function(a, b)
                local an = T.safeName(a)
                local bn = T.safeName(b)
                if an == bn then
                    return T.className(a) < T.className(b)
                end
                return an < bn
            end)
        end
        for i = #kids, 1, -1 do
            stI[#stI + 1] = kids[i]
            stD[#stD + 1] = depth + 1
            stT[#stT + 1] = det
        end
    end
    if includeDetached then
        -- detached roots go at the bottom of the stack so game nodes come first
        local snap, _ = Scan.snapshot({ force = false, includeDetached = true })
        local detached = (snap and snap.detached) or {}
        for i = #detached, 1, -1 do
            stI[#stI + 1] = detached[i]
            stD[#stD + 1] = 1
            stT[#stT + 1] = true
        end
    end
    pushChildren(game, 0, false)
    while #stI > 0 do
        if Scan.isCancelled() then
            stats.cancelled = true
            break
        end
        if stats.processed >= maxNodes then
            stats.capped = true
            break
        end
        local node = table.remove(stI)
        local depth = table.remove(stD) or 1
        local det = table.remove(stT) == true
        stats.processed = stats.processed + 1
        if det then stats.detached = stats.detached + 1 end
        if node == game then
            if onNode then
                local keep = onNode(node, 0, false)
                if keep == false then break end
            end
        else
            if onNode then
                local keep = onNode(node, depth, det)
                if keep == false then break end
            end
        end
        pushChildren(node, depth, det)
        if stats.processed % yieldEvery == 0 then
            task.wait()
        end
    end
    stats.elapsed = os.clock() - t0
    return stats
end

function Scan.summaryText(snap)
    if not snap then return "no snapshot yet" end
    return string.format("%d nodes (visited %d) in %.2fs via %s%s%s%s",
        snap.count or 0, snap.visited or 0, snap.elapsed or 0,
        snap.usedFast and "GetDescendants" or "DFS",
        snap.includeDetached and (", detached " .. tostring(#(snap.detached or {}))) or "",
        snap.capped and ", CAPPED at maxVisited" or "",
        snap.cancelled and ", CANCELLED" or "")
end
