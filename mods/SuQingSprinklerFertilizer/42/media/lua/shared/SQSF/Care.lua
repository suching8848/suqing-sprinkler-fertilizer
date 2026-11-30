require "SQSF/Resources"
local F = SQSF

function F.eligible(plant, kind)
    local spec = F.RESOURCES[kind]
    if not plant or not SPlantGlobalObject or plant[spec.method] ~= SPlantGlobalObject[spec.method]
        or type(plant.isAlive) ~= "function" or not plant:isAlive() or plant.state ~= "seeded"
        or type(plant.health) ~= "number" or plant.health <= 0 then return false end
    local prop = farming_vegetableconf and farming_vegetableconf.props[plant.typeOfSeed]
    if not prop then return false end
    if kind ~= "Fertilizer" then return type(plant[spec.field]) == "number" and plant[spec.field] > 0 end
    if type(plant.fertilizer) ~= "number" or plant.fertilizer ~= 0
        or type(plant.nextGrowing) ~= "number" or plant.nextGrowing <= 1
        or type(plant.nbOfGrow) ~= "number" then return false end
    if getSandboxOptions():getOptionByName("PlantGrowingSeasons"):getValue()
        and getClimateManager():getSeasonName() == "Winter" then return false end
    return true
end
function F.positionKey(x,y,z)
    return tostring(x)..":"..tostring(y)..":"..tostring(z)
end
function F.queuedPlants()
    local blocked = {}
    for i=0,getNumActivePlayers()-1 do
        local player = getSpecificPlayer(i)
        local queue = player and ISTimedActionQueue.getTimedActionQueue(player)
        if queue and queue.queue then
            for _,action in ipairs(queue.queue) do
                if (action.Type == "ISFertilizeAction" or action.Type == "ISCurePlantAction") and action.plant then
                    local p=action.plant
                    blocked[F.positionKey(p.x,p.y,p.z)] = true
                end
            end
        end
    end
    return blocked
end
function F.applyPlant(plant, kind, skill)
    if kind == "Fertilizer" then
        plant:fertilize({compost=false,skill=skill})
    else
        plant[F.RESOURCES[kind].method](plant,nil,1,skill)
    end
end

function F.chooseSource(localState,sources,kind,cost)
    if localState and localState.projectDisabled and localState.projectDisabled[kind] then return end
    if F.networkEnabled(localState,kind) then
        for _,entry in ipairs(sources) do
            local s=entry.state
            if s.switches[kind] and s.stock[kind]>=cost then return s,"Pump",entry.key end
        end
    end
    if localState and localState.switches[kind] and localState.stock[kind]>=cost then return localState,"Local" end
end
