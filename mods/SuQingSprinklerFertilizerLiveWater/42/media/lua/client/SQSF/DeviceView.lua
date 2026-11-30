require "SQSF/Core"
local H = require "SQSF_LiveWater/Hydraulics"
local F = SQSF

local function key(part)
    return F.coord(part.x, part.y, part.z)
end

function F.pumpViewStatus(part)
    if not part then return "PulseUnknown" end
    local running = H.flowStatus(part)
    if running == nil then return "PulseUnknown" end
    return running and "LiveWaterPumped" or "LiveWaterIdle"
end

function F.pulseViewStatus(node)
    local part = H.partAt(node.x, node.y, node.z)
    local spraying = H.flowStatus(part)
    if spraying == nil then return "PulseUnknown" end
    return spraying and "PulseWet" or "PulseDry"
end

local function currentSources(sprinkler, linked, stamp)
    if not F.ready or not H.flowStatus(sprinkler) then return {} end
    local observation = F.waterCycle[sprinkler.order]
    if not observation or observation.stamp ~= stamp then return {} end
    local pumps = {}
    for _, part in ipairs(observation.pumps) do
        if linked[part.order] and H.flowStatus(part) then pumps[#pumps + 1] = part end
    end
    return F.sourceStates(pumps)
end

function F.networkView(object, previous)
    local origin = F.partForObject(object)
    local net = {pumps={}, sources={}}
    if not origin then return {}, {}, 0, net end
    local known, linked = {}, {[origin.order]=true}
    local originKind = H.kind(origin)
    local count = 0
    for id, entry in pairs(previous or {}) do
        known[id] = {kind=entry.kind, x=entry.x, y=entry.y, z=entry.z, key=entry.key}
    end
    for _, part in ipairs(H.connected(origin)) do
        linked[part.order] = true
        local kind = H.kind(part)
        if kind ~= originKind then
            local id = tostring(part.order)
            known[id] = {kind=kind, x=part.x, y=part.y, z=part.z, key=key(part)}
        end
    end
    local stamp = F.windowStamp()
    if originKind == "Pump" then
        net.pumps[key(origin)] = origin
    else
        net.sources[key(origin)] = currentSources(origin, linked, stamp)
    end

    local result = {}
    for id, entry in pairs(known) do
        local node = H.partAt(entry.x, entry.y, entry.z)
        if node and tostring(node.order) ~= id then node = nil end
        local square = getCell():getGridSquare(entry.x, entry.y, entry.z)
        entry.id, entry.node, entry.exists, entry.loaded = id, node, node ~= nil, square ~= nil
        entry.connected = node ~= nil and linked[node.order] == true
        entry.object = node and H.object(node)
        entry.state = entry.object and F.state(entry.object, false)
        entry.connection = not node and "NodeRemoved" or (entry.connected and "NodeConnected" or "NodeDisconnected")
        if entry.kind == "Pump" then
            entry.waterStatus = F.pumpViewStatus(node)
        else
            entry.waterStatus = node and F.pulseViewStatus(entry) or "PulseUnknown"
            if entry.connected then net.sources[entry.key] = currentSources(node, linked, stamp) end
        end
        if entry.connected then count = count + 1 end
        result[#result + 1] = entry
    end
    table.sort(result, function(a, b) return tonumber(a.id) < tonumber(b.id) end)
    return result, known, count, net
end

function F.connectedSources(node, net)
    return net and net.sources[key(node)] or {}
end

function F.viewSource(entry, kind, net)
    if not entry or not entry.object then return "StockUnknown" end
    local state = entry.state
    local cost = F.cost(kind)
    if entry.kind == "Pump" then
        local status = F.pumpViewStatus(entry.node)
        if status ~= "LiveWaterPumped" then return status end
        return state and state.switches[kind] and state.stock[kind] >= cost and "SupplyReady" or "SupplyNone"
    end
    if not F.projectEnabled(state, kind) then return "ProjectStopped" end
    local provider, mode, source = F.chooseSource(state, F.connectedSources(entry, net), kind, cost)
    if not provider then return "NoSource" end
    return mode == "Pump" and "SourcePump" or "SourceLocal", source or ""
end

function F.canControlFromPump(player, pump, target)
    local from, to = F.partForObject(pump), F.partForObject(target)
    if not F.singlePlayer() or H.kind(from) ~= "Pump" or H.kind(to) ~= "Sprinkler"
        or not F.near(player, pump) or pump:getObjectIndex() == -1 or target:getObjectIndex() == -1
        or F.busy(player, pump) or F.busy(player, target) then return false end
    for _, part in ipairs(H.connected(from)) do
        if part == to then return true end
    end
    return false
end

function F.controlFromPump(player, pump, target, mode, kind)
    if (mode ~= "project" and mode ~= "supply") or not F.RESOURCES[kind]
        or not F.canControlFromPump(player, pump, target) then return false, "Unavailable" end
    return F.changeSetting(player, F.state(target, true), mode, kind)
end
