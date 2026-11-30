-- LiveWater 1.0.3 / API 25 on B42.22.2, single player.
local H = { active = false }

local MOD_ID = "batman_LiveWater"
local REGISTRY_SOURCE = { "media/lua/server/LiveWater/LWT_Registry.lua", 1263281067 }
local FLOW_SOURCES = {
    { "media/lua/server/LiveWater/LWT_Server.lua", 2764550612 },
    { "media/lua/server/LiveWater/LWT_Clock.lua", 3796747374 },
    { "media/lua/shared/LiveWater/LWT_Flow.lua", 1480539353 },
    { "media/lua/shared/LiveWater/LWT_Network.lua", 2164145961 },
    { "media/lua/shared/LiveWater/LWT_Parts.lua", 995951392 },
    { "media/lua/shared/LiveWater/LWT_SprayArea.lua", 2795739437 },
    { "media/lua/shared/LiveWater/Capabilities/LWT_CapSpray.lua", 945492659 },
}

local KINDS = {
    ["LiveWater:PondPump"] = "Pump",
    ["LiveWater:Sprinkler"] = "Sprinkler",
    ["LiveWater:SprinklerAuto"] = "Sprinkler",
}

local listeners, hooks, trustedRegistry

local function server()
    return LiveWater and LiveWater.Server
end

local function registry()
    local runtime = server()
    return runtime and runtime.registry
end

function H.kind(part)
    return type(part) == "table" and KINDS[part.type] or nil
end

local function knownPlacement(part)
    return H.kind(part) and type(part.order) == "number" and part.order > 0
        and part.order == math.floor(part.order)
end

function H.registryAvailable()
    return trustedRegistry ~= nil and trustedRegistry == registry()
end

function H.parts()
    if not H.registryAvailable() then return nil end
    local placements, seen = {}, {}
    -- The raw registry also retains placements whose part definitions are temporarily absent.
    for _, part in pairs(trustedRegistry.store.parts) do
        if H.kind(part) then
            if not knownPlacement(part) or seen[part.order] then return nil end
            seen[part.order] = true
            placements[#placements + 1] = part
        end
    end
    table.sort(placements, function(a, b) return a.order < b.order end)
    return placements
end

-- Use the current registry to resolve placement identity, including for inventory recovery
-- when the verified water hook cannot run.
function H.partAt(x, y, z)
    local placed = registry()
    if not placed or type(placed.at) ~= "function" then return nil end
    local ok, part = pcall(placed.at, placed, x, y, z)
    if ok and knownPlacement(part) and part.x == x and part.y == y and part.z == z then return part end
end

function H.object(part)
    if not knownPlacement(part) or H.partAt(part.x, part.y, part.z) ~= part then return nil end
    local runtime = server()
    local world = runtime and runtime.world
    if not world or type(world.object) ~= "function" then return nil end
    local ok, object = pcall(world.object, world, part.x, part.y, part.z, part.type)
    if ok then return object end
end

function H.reach(part)
    if H.active and H.kind(part) == "Sprinkler" then return hooks.sprayArea(part) end
    return {}
end

function H.flowStatus(part)
    if not H.active then return nil end
    local kind = H.kind(part)
    local data = part and part.data
    if kind == "Pump" then return data and data.pump and data.pump.running end
    if kind == "Sprinkler" then
        local on = data and data.spray and data.spray.on
        if type(on) == "boolean" then return on and not hooks.catalog:closed(part) end
    end
end

-- Walk open physical links from the clicked device for remote management. Outlets are endpoints.
-- Pump power, output and fluid only matter for the subsequent care event.
function H.connected(part)
    if not H.active or not knownPlacement(part) or hooks.catalog:closed(part) then return {} end
    local network, catalog = hooks.network, hooks.catalog
    if network:part(part.x, part.y, part.z) ~= part then return {} end
    local queue, seen, found = { part }, { [part] = true }, {}
    local head = 1
    while head <= #queue do
        local current = queue[head]
        head = head + 1
        for _, link in ipairs(network:linksOf(current)) do
            local neighbor = network.parts[link.key]
            if neighbor and not seen[neighbor] then
                seen[neighbor] = true
                if not catalog:closed(neighbor) then
                    if knownPlacement(neighbor) then found[#found + 1] = neighbor end
                    if catalog:any(neighbor, "pressurizes") or catalog:any(neighbor, "carries") then
                        queue[#queue + 1] = neighbor
                    end
                end
            end
        end
    end
    table.sort(found, function(a, b) return a.order < b.order end)
    return found
end

local function sourceMatches(signature)
    local reader = getModFileReader(MOD_ID, signature[1], false)
    if not reader then return false end
    local lines = {}
    while true do
        local line = reader:readLine()
        if line == nil then break end
        lines[#lines + 1] = line
    end
    reader:close()
    local source = table.concat(lines, "\n")
    local a, b = 1, 0
    for i = 1, #source do
        a = (a + string.byte(source, i)) % 65521
        b = (b + a) % 65521
    end
    return b * 65536 + a == signature[2]
end

local function validRegistry()
    local loaded = registry()
    if not loaded or not sourceMatches(REGISTRY_SOURCE) then return nil end
    local Registry = require "LiveWater/LWT_Registry"
    if getmetatable(loaded) == Registry and Registry.SCHEMA == 1
        and loaded.at == Registry.at and type(loaded.store) == "table"
        and type(loaded.store.parts) == "table" then return loaded end
end

local function water(quality)
    return quality == "clean" or quality == "tainted"
end

-- Flow:zone resolves open hydraulic zones and each pump's actual contribution before delivery.
-- Its given map distinguishes a supplying root from a nearer empty pump that merely got route
-- credit. A water delivery means every positive contributor in the zone supplied a share.
local function rememberZone(step, nodes, zone)
    if not water(zone.left.quality) then return end
    local pumps = {}
    for _, node in ipairs(nodes) do
        if node.root and H.kind(node.part) == "Pump" and knownPlacement(node.part)
            and (zone.given[node.key] or 0) > 0 then
            pumps[#pumps + 1] = node.part
        end
    end
    table.sort(pumps, function(a, b) return a.order < b.order end)
    for _, node in ipairs(nodes) do
        if H.kind(node.part) == "Sprinkler" and knownPlacement(node.part) then
            step.at[node.part] = pumps
        end
    end
end

local function installHooks()
    local modInfo = getModInfoByID(MOD_ID)
    local api = LiveWater and LiveWater.API
    local core = getCore()
    if not core or core:getGameAndBuildVersion() ~= "42.22.2" then return nil, "unsupported game build" end
    if not modInfo or modInfo:getModVersion() ~= "1.0.3" or not api or api.revision ~= 25 then
        return nil, "unsupported LiveWater version or API"
    end
    if not trustedRegistry then return nil, "unverified LiveWater placement registry" end
    for _, signature in ipairs(FLOW_SOURCES) do
        if not sourceMatches(signature) then return nil, "source changed or unavailable: " .. signature[1] end
    end

    local Clock = require "LiveWater/LWT_Clock"
    local Flow = require "LiveWater/LWT_Flow"
    local Network = require "LiveWater/LWT_Network"
    local SprayArea = require "LiveWater/LWT_SprayArea"
    local runtime = server()
    local clock, network, catalog = runtime.clock, runtime.network, LiveWater.Parts
    local flow = clock and clock.flow
    if not clock or not flow or not network or not catalog or getmetatable(clock) ~= Clock
        or getmetatable(flow) ~= Flow or getmetatable(network) ~= Network
        or clock.network ~= network or clock.catalog ~= catalog or flow.catalog ~= catalog
        or clock.step ~= Clock.step or flow.zone ~= Flow.zone then
        return nil, "unexpected LiveWater clock or flow instance"
    end

    local installed = { clock = clock, flow = flow, network = network, catalog = catalog,
        sprayArea = SprayArea.reach(catalog, clock.ctx.scale) }
    local upstreamStep, upstreamZone = Clock.step, Flow.zone
    local warned = false
    installed.step = function(self, id)
        local previous = installed.current
        installed.current = { at = {} }
        local ok, err = pcall(upstreamStep, self, id)
        installed.current = previous
        if not ok then error(err) end
    end
    installed.zone = function(self, nodes, ctx)
        local zone = upstreamZone(self, nodes, ctx)
        local step = installed.current
        if step and not step.failed then
            local ok, err = pcall(rememberZone, step, nodes, zone)
            if not ok then
                step.failed = true
                if not warned then
                    warned = true
                    print("[SQSF LiveWater] Could not read pump contributions: " .. tostring(err))
                end
            end
        end
        return zone
    end
    clock.step, flow.zone = installed.step, installed.zone
    return installed
end

local function guarded(callback, label)
    return function(...)
        local ok, err = pcall(callback, ...)
        if not ok then print("[SQSF LiveWater] " .. label .. ": " .. tostring(err)) end
    end
end

function H.stop()
    H.active = false
    if listeners then
        if listeners.delivered then listeners.bus.off("waterDelivered", listeners.delivered) end
        if listeners.removed then listeners.bus.off("partRemoved", listeners.removed) end
    end
    if hooks then
        if hooks.clock.step == hooks.step then hooks.clock.step = nil end
        if hooks.flow.zone == hooks.zone then hooks.flow.zone = nil end
    end
    listeners, hooks, trustedRegistry = nil, nil, nil
end

function H.start(onWaterDelivered, onPartRemoved, automationAllowed)
    H.stop()
    if isClient() or isServer() then return false, "single player only" end
    local bus = LiveWater and LiveWater.Events
    if not bus or type(bus.on) ~= "function" or type(bus.off) ~= "function" then
        return false, "LiveWater events unavailable"
    end
    listeners = { bus = bus }
    if onPartRemoved then
        listeners.removed = guarded(function(part)
            if knownPlacement(part) then onPartRemoved(part) end
        end, "device recovery callback failed")
        bus.on("partRemoved", listeners.removed)
    end

    local verified, placed = pcall(validRegistry)
    if verified then trustedRegistry = placed end
    if automationAllowed == false then return false, "care automation unavailable" end
    local ok, installed, reason = pcall(installHooks)
    if not ok then return false, tostring(installed) end
    if not installed then return false, reason end
    hooks = installed
    listeners.delivered = guarded(function(part, litres, quality)
        local step = installed.current
        if not step or step.failed or type(litres) ~= "number" or litres <= 0 or not water(quality) then return end
        local pumps = step.at[part]
        if pumps then onWaterDelivered(part, litres, quality, pumps) end
    end, "watering callback failed")
    if not bus.on("waterDelivered", listeners.delivered) then
        installed.clock.step, installed.flow.zone = nil, nil
        hooks, listeners.delivered = nil, nil
        return false, "LiveWater waterDelivered event unavailable"
    end
    H.active = true
    return true
end

return H
