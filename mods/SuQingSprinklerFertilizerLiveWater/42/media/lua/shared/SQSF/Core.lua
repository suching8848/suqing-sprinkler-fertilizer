require "SQSF/Care"
local H = require "SQSF_LiveWater/Hydraulics"
local F = SQSF

F.VERSION = "1.1.0-rc.1"
F.ready = false

function F.store()
    local db = ModData.getOrCreate("SQSF_LiveWater_v1")
    db.units = db.units or {}
    return db
end

function F.deviceAt(square)
    local part = H.partAt(square:getX(), square:getY(), square:getZ())
    if H.kind(part) then return H.object(part) end
end

function F.partForObject(object)
    local square = object and object:getSquare()
    if not square then return end
    local part = H.partAt(square:getX(), square:getY(), square:getZ())
    if H.kind(part) and H.object(part) == object then return part end
end

function F.deviceKind(object)
    return H.kind(F.partForObject(object))
end

local function samePlacement(state, part)
    return part and state.kind == H.kind(part)
        and state.x == part.x and state.y == part.y and state.z == part.z
end

function F.stateForPart(part, create)
    local kind = H.kind(part)
    if not kind or type(part.order) ~= "number" or part.order < 1 then return end
    local id = tostring(part.order)
    local units = F.store().units
    local state = units[id]
    if state then
        if state.retired or not samePlacement(state, part) then return end
    elseif create then
        if H.partAt(part.x, part.y, part.z) ~= part then return end
        state = F.migrate({kind=kind, x=part.x, y=part.y, z=part.z})
        units[id] = state
    end
    if state then return F.migrate(state), id end
end

function F.state(object, create)
    return F.stateForPart(F.partForObject(object), create)
end

function F.retirePart(part)
    F.waterCycle[part.order] = nil
    local state = F.stateForPart(part, false)
    if state then F.retireState(state) end
end

local function reconcileRemoved()
    if not H.registryAvailable() then return end
    local parts = H.parts()
    if not parts then return end
    local present = {}
    for _, part in ipairs(parts) do present[tostring(part.order)] = part end
    for id, state in pairs(F.store().units) do
        if not state.retired and not samePlacement(state, present[id]) then
            F.retireState(F.migrate(state))
        end
    end
end

function F.sourceStates(pumps)
    local sources = {}
    for _, pump in ipairs(pumps) do
        local state, id = F.stateForPart(pump, false)
        if state then
            sources[#sources + 1] = {state=state, id=id, key=F.coord(pump.x, pump.y, pump.z)}
        end
    end
    return sources
end

function F.windowStamp()
    return math.floor(getGameTime():getWorldAgeHours() * 6 + 0.000001)
end

local function applyCare(plant, kind, supply, cost, processed, key)
    local field = F.RESOURCES[kind].field or "fertilizer"
    local before = plant[field]
    local ok, err = pcall(F.applyPlant, plant, kind, supply.skills[kind])
    -- A native save/notification can fail after changing the plant. Account
    -- for the change once and disable further automation until reinitialized.
    if plant[field] ~= before then
        supply.stock[kind] = supply.stock[kind] - cost
        processed[key] = true
    end
    if not ok then
        F.ready = false
        print("[SQSF LiveWater] Native care failed; automation disabled: " .. tostring(err))
    end
    return ok
end

function F.waterDelivered(part, litres, quality, pumps)
    if not F.ready or not F.singlePlayer() or H.kind(part) ~= "Sprinkler"
        or type(litres) ~= "number" or not (litres > 0)
        or (quality ~= "clean" and quality ~= "tainted")
        or H.partAt(part.x, part.y, part.z) ~= part then return end
    local stamp = F.windowStamp()
    F.waterCycle[part.order] = {stamp=stamp, pumps=pumps}
    local farming = SFarmingSystem and SFarmingSystem.instance
    if not farming then return end
    local state = F.stateForPart(part, false)
    local sources = F.sourceStates(pumps)
    local costs = {}
    local active = false
    for _, kind in ipairs(F.ORDER) do
        costs[kind] = F.cost(kind)
        if F.chooseSource(state, sources, kind, costs[kind]) then active = true end
    end
    if not active then return end

    local db = F.store()
    if db.window ~= stamp then
        db.window, db.processed = stamp, {}
    end
    local blocked = F.queuedPlants()
    for _, tile in ipairs(H.reach(part)) do
        local pos = F.positionKey(tile.x, tile.y, part.z)
        if not blocked[pos] then
            local plant = farming:getLuaObjectAt(tile.x, tile.y, part.z)
            if plant then
                for _, kind in ipairs(F.ORDER) do
                    local key = pos .. ":" .. kind
                    if not db.processed[key] and F.eligible(plant, kind) then
                        local supply = F.chooseSource(state, sources, kind, costs[kind])
                        if supply and not applyCare(plant, kind, supply, costs[kind], db.processed, key) then
                            return
                        end
                    end
                end
            end
        end
    end
end

function F.start()
    F.ready = false
    F.waterCycle = {}
    if not F.singlePlayer() then
        H.stop()
        return
    end
    local core = getCore()
    local supported = core and core:getGameAndBuildVersion() == "42.22.2"
    for _, spec in pairs(F.RESOURCES) do
        supported = supported and SPlantGlobalObject and type(SPlantGlobalObject[spec.method]) == "function"
    end
    local active, reason = H.start(F.waterDelivered, F.retirePart, supported == true)
    reconcileRemoved()
    F.ready = supported == true and active == true
    if F.ready then
        print("[SQSF LiveWater] " .. F.VERSION .. " ready (single player)")
    else
        print("[SQSF LiveWater] Automation disabled, recovery available: "
            .. tostring(supported and reason or "unsupported game or plant API"))
    end
end
