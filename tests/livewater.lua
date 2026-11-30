-- Real LiveWater domain modules and the packaged care child in game Kahlua.
-- Native objects and the optional LiveWire API are controlled fixtures.
local loaded = {
    ["TimedActions/ISBaseTimedAction"] = ISBaseTimedAction,
    ["TimedActions/ISTimedActionQueue"] = ISTimedActionQueue,
    ["ISUI/ISCollapsableWindow"] = ISCollapsableWindow, ["ISUI/ISButton"] = ISButton,
    ["ISUI/ISTextEntryBox"] = ISTextEntryBox, ["ISUI/ISComboBox"] = ISComboBox,
}
function require(name)
    if loaded[name] ~= nil then return loaded[name] end
    local source = assert(liveWaterModules[name], "Missing test module " .. name)
    loaded[name] = true
    local result = assert(loadstring(source, name))()
    if result ~= nil then loaded[name] = result end
    return loaded[name]
end

local checkedVersion
for _, line in ipairs(assert(liveWaterSources["mod.info"])) do
    local value = string.match(line, "^%s*modversion%s*=%s*(%S+)%s*$")
    if value then checkedVersion = value end
end
assert(checkedVersion, "No modversion in LiveWater mod.info")
local alteredSource
function getModInfoByID(modId)
    if modId == "batman_LiveWater" then
        return { getModVersion = function() return checkedVersion end }
    end
end
function getModFileReader(modId, path)
    assert(modId == "batman_LiveWater")
    local source = liveWaterSources[path]
    if not source then return nil end
    local i = 0
    return {
        readLine = function()
            i = i + 1
            if alteredSource == path and i == 1 then return source[i] .. " -- altered" end
            return source[i]
        end,
        close = function() end,
    }
end

local function fire(event, ...)
    for _, callback in ipairs(Events[event].list) do callback(...) end
end

local function duplicate(value)
    if type(value) ~= "table" then return value end
    local copy = {}
    for k, v in pairs(value) do copy[k] = duplicate(v) end
    return copy
end

local stores = {}
ModData = { getOrCreate = function(key)
    stores[key] = stores[key] or {}
    return stores[key]
end }
local hour = 6
function getGameTime()
    return { getWorldAgeHours = function() return hour end }
end

require "LiveWater/LWT_API"
for _, name in ipairs({ "PondPump", "Pipe", "Valve", "Sprinkler", "SprinklerAuto", "DripLine" }) do
    require("LiveWater/Parts/LWT_Part" .. name)
end
fire("OnInitGlobalModData")

local L = LiveWater
local Grid = require "LiveWater/LWT_Grid"
local Clock = require "LiveWater/LWT_Clock"
local Flow = require "LiveWater/LWT_Flow"
local Network = require "LiveWater/LWT_Network"
local Registry = require "LiveWater/LWT_Registry"
local Topology = require "LiveWater/LWT_Topology"
local Power = require "LiveWater/LWT_Power"
local Plants = require "LiveWater/LWT_Plants"
local GameFarming = require "LiveWater/LWT_GameFarming"
local GameSettings = require "LiveWater/LWT_GameSettings"
local SprayArea = require "LiveWater/LWT_SprayArea"
local DripArea = require "LiveWater/LWT_DripArea"
local Outlets = require "LiveWater/LWT_Outlets"
local Manual, Auto, Drip = "LiveWater:Sprinkler", "LiveWater:SprinklerAuto", "LiveWater:DripLine"
local Pump, Pipe, Valve = "LiveWater:PondPump", "LiveWater:PipeGalvanized", "LiveWater:Valve"

local farm, devices, getPower, sourceAt = {}, {}, {}, {}
function getCell()
    return { getGridSquare = function(_, x, y, z)
        local device = devices[Grid.key(x, y, z)]
        return device and device:getSquare()
    end }
end
SFarmingSystem.instance.getLuaObjectAt = function(_, x, y, z) return farm[Grid.key(x, y, z)] end
local world = {
    site = function(_, x)
        return {
            source = function() if sourceAt[x] ~= "vessel" then return sourceAt[x] or "well" end end,
            hasVessel = function() return sourceAt[x] == "vessel" end,
        }
    end,
    object = function(_, x, y, z, typeId)
        local device = devices[Grid.key(x, y, z)]
        if device and device.type == typeId then return device end
    end,
    isLoaded = function() return true end,
    powerAt = function(_, x, y, z) return getPower[Grid.key(x, y, z)] ~= false, false end,
}

-- Match the authoritative composition and subscription order relevant to care.
local registry, topology, clock, power, outlets
local received = {}
L.Events.on("waterDelivered", function(part, litres, quality)
    received[part.order] = { litres = litres, quality = quality }
    outlets:deliver(part, litres, quality)
end)
L.Events.on("networkChanged", function(id) clock:settle(id) end)
L.Events.on("valveChanged", function(part, open) clock:switched(part, open) end)
local function compose()
    local catalog = L.Parts
    local network = Network.new(catalog)
    registry = Registry.new(ModData.getOrCreate("LiveWater"), catalog)
    topology = Topology.new({ registry = registry, network = network, catalog = catalog, events = L.Events,
        sprites = { around = function() end }, sites = world })
    topology:rebuild()
    power = Power.new({ world = world, catalog = catalog })
    local farming = GameFarming.new()
    outlets = Outlets.new(catalog)
    outlets:register("sprinkler", Plants.new({ farming = farming, area = SprayArea.reach(catalog, GameSettings.scale) }))
    outlets:register("drip", Plants.new({ farming = farming, area = DripArea.reach(catalog, network, GameSettings.scale) }))
    clock = Clock.new({ catalog = catalog, network = network, flow = Flow.new(catalog), events = L.Events, power = power,
        scale = GameSettings.scale, hours = function() return hour end, sources = L.Sources,
        need = function(part) return outlets:need(part) end })
    L.Server = { registry = registry, topology = topology, network = network, clock = clock, power = power, world = world }
end
compose()

local H = require "SQSF_LiveWater/Hydraulics"
require "SQSF/Client"
local F = SQSF
fire("OnGameStart")
if not F.ready then
    local _, reason = H.start(F.waterDelivered, F.retirePart)
    error("Fixture could not enable LiveWater care: " .. tostring(reason))
end
check(H.active, "expected LiveWater source and authority enable care")
fire("OnGameStart")
check(F.ready, "starting again replaces the subscription")

local sprites = {
    [Pump] = "batman_livewater_01_24", [Manual] = "batman_livewater_01_48", [Auto] = "batman_livewater_01_56",
}
local function add(typeId, x, y, facing)
    local ok, part = topology:add(typeId, x, y, 0, nil, facing)
    assert(ok, "Fixture placement failed for " .. typeId .. " at " .. x .. "," .. y .. ": " .. tostring(part))
    if sprites[typeId] then
        local object = sprinkler(x, y)
        function object:getSpriteName() return sprites[typeId] end
        object.type = typeId
        devices[Grid.key(x, y, 0)] = object
    end
    return part
end

local function object(part) return world:object(part.x, part.y, part.z, part.type) end
local function changeValve(part, open, immediate)
    L.Parts:call(part, "open", open)
    if immediate then L.Events.emit("valveChanged", part, open) end
end

local function line(x, kind)
    local pump = add(Pump, x, 0)
    local pipe = add(Pipe, x + 1, 0)
    local emitter = add(kind or Manual, x + 2, 0, 4)
    return pump, emitter, pipe
end

local function step(part)
    clock.ctx.hours = hour
    clock:step(assert(L.Server.network:networkAt(part.x, part.y, part.z)))
end

local function crop(x, y, z, sick, thirsty)
    local p = plant(x, y)
    p.z, p.waterLvl = z, thirsty and 20 or 100
    if sick then p.mildewLvl, p.fliesLvl, p.aphidLvl, p.slugsLvl = 60, 60, 60, 60 end
    farm[Grid.key(x, y, z)] = p
    return p
end

local function supply(part, units, keys, skill)
    local state = assert(F.stateForPart(part, true))
    for _, k in ipairs(keys or F.ORDER) do
        state.stock[k], state.switches[k], state.skills[k] = units * F.SCALE, true, skill or 4
    end
    return state
end

local pump1, emitter1 = line(0)
local pumpState1 = supply(pump1, 12)
local sprinklerState1 = supply(emitter1, 12)
check(F.capacity(pumpState1) == 1000 and F.capacity(sprinklerState1) == 200,
    "device capacities distinguish pumps from sprinklers")
check(F.state(object(pump1), false) == pumpState1 and F.state(object(emitter1), false) == sprinklerState1,
    "world object management and persistent part order resolve the same inventory")
local corner, outside, upper = crop(4, 2, 0, true), crop(5, 2, 0, true), crop(4, 2, 1, true)
local blockedFertilize, blockedCure = crop(3, 2, 0, true), crop(3, 1, 0, true)
local healthy = crop(2, 2, 0, false)
healthy.fertilizer = 1
actions = { { Type = "ISFertilizeAction", plant = blockedFertilize }, { Type = "ISCurePlantAction", plant = blockedCure } }
step(emitter1)
check(corner.mildewLvl == 60 and received[emitter1.order] == nil, "closed sprinkler emits no delivery")
changeValve(emitter1, true, true)
check(received[emitter1.order].quality == "clean" and received[emitter1.order].litres > 0,
    "real open-valve path immediately delivers clean water")
check(corner.fertilizer == 1 and corner.mildewLvl == 46 and corner.fliesLvl == 46
    and corner.aphidLvl == 46 and corner.slugsLvl == 46 and corner.waterLvl == 100,
    "all five treatments apply at the square corner to an already-watered crop")
for _, k in ipairs(F.ORDER) do
    check(pumpState1.stock[k] == 12 * F.SCALE - F.cost(k) and sprinklerState1.stock[k] == 12 * F.SCALE,
        "only the supplying pump pays the actual " .. k .. " dose")
end
check(outside.mildewLvl == 60 and upper.mildewLvl == 60 and healthy.mildewLvl == 0
    and healthy.fertilizer == 1, "no treatment outside the square, on another floor or without need")
check(blockedFertilize.mildewLvl == 60 and blockedCure.mildewLvl == 60,
    "queued manual fertilizing and cure both take priority")
changeValve(emitter1, false, true)
changeValve(emitter1, true, true)
check(corner.mildewLvl == 46, "same-window immediate re-opening cannot re-debit")
actions = {}

local pump2, emitter2, pipe2 = line(20)
local dry = crop(22, 0, 0, true, true)
changeValve(emitter2, true)
step(emitter2)
check(dry.waterLvl > 20 and dry.mildewLvl == 60 and dry.fertilizer == 0,
    "normal watering runs without any care stock")
local spray2 = supply(emitter2, 10, { "Mildew" })
getPower[Grid.key(pump2.x, pump2.y, 0)] = false
received[emitter2.order] = nil
step(emitter2)
check(dry.mildewLvl == 60 and received[emitter2.order] == nil and spray2.stock.Mildew == 10 * F.SCALE,
    "unpowered pump supplies neither water nor local treatment")
getPower[Grid.key(pump2.x, pump2.y, 0)] = true
topology:remove(pipe2.x, pipe2.y, pipe2.z)
step(emitter2)
check(dry.mildewLvl == 60 and received[emitter2.order] == nil, "broken pipe interrupts watering and care")

sourceAt[40] = "vessel"
local vessel, emitter3 = line(40)
local target3 = crop(42, 0, 0, true)
local state3 = supply(emitter3, 10, { "Mildew" })
changeValve(emitter3, true)
step(emitter3)
check(target3.mildewLvl == 60 and received[emitter3.order] == nil, "dry intake emits no water")
L.Parts:call(vessel, "sense", { found = true, amount = 50, fluid = "fuel" })
step(emitter3)
check(target3.mildewLvl == 60 and received[emitter3.order] == nil and state3.stock.Mildew == 10 * F.SCALE,
    "fuel cannot produce care even with stocked sprinkler")
L.Parts:call(vessel, "sense", { found = true, amount = 50, fluid = "tainted" })
step(emitter3)
check(received[emitter3.order].quality == "tainted" and target3.mildewLvl == 46
    and state3.stock.Mildew == 10 * F.SCALE - F.cost("Mildew"), "tainted water permits local fallback")

local _, auto = line(60, Auto)
local autoCrop = crop(62, 0, 0, true)
supply(auto, 10, { "Mildew" })
getPower[Grid.key(auto.x, auto.y, 0)] = false
step(auto)
check(autoCrop.mildewLvl == 60 and received[auto.order] == nil, "unpowered timer cannot start automatically")
changeValve(auto, true, true)
check(autoCrop.mildewLvl == 46, "unpowered timer sprinkler still treats after a manual opening")
changeValve(auto, false)
getPower[Grid.key(auto.x, auto.y, 0)] = true
hour = 12
for _ = 1, 3 do
    hour = hour + 0.17
    received[auto.order] = nil
    step(auto)
    check(received[auto.order] ~= nil, "each of the timer's three steps uses the recorded open zone")
end
check(autoCrop.mildewLvl == 4, "powered timer treats via real delivery, including its final step")
received[auto.order] = nil
step(auto)
check(received[auto.order] == nil, "timer closes after the third step")

local _, drip = line(80, Drip)
local dripTarget = crop(82, 1, 0, true, true)
check(F.stateForPart(drip, true) == nil, "drip line cannot become a care device")
step(drip)
check(received[drip.order] ~= nil and dripTarget.mildewLvl == 60 and dripTarget.waterLvl > 20,
    "drip delivery waters but does not treat the crop")

local leftPump = add(Pump, 100, 0)
add(Pipe, 101, 0)
local gate = add(Valve, 102, 0, 2)
add(Pipe, 103, 0)
local rightPump = add(Pump, 104, 0)
local leftSpray = add(Manual, 101, 1, 3)
local rightSpray = add(Manual, 103, 1, 3)
local leftStock = supply(leftPump, 10, { "Mildew" }, 1)
local rightStock = supply(rightPump, 10, { "Mildew" }, 2)
local rightLocal = supply(rightSpray, 10, { "Mildew" }, 5)
local rightOnly = crop(105, 2, 0, true)
local overlap = crop(102, 2, 0, true)
changeValve(leftSpray, true)
changeValve(rightSpray, true)
changeValve(gate, false)
step(rightSpray)
check(rightOnly.mildewLvl == 48 and leftStock.stock.Mildew == 10 * F.SCALE - F.cost("Mildew")
    and rightStock.stock.Mildew == 10 * F.SCALE - F.cost("Mildew"), "closed inline valve separates two simultaneously supplying pumps")
check(overlap.mildewLvl == 49 and rightLocal.stock.Mildew == 10 * F.SCALE,
    "two overlapping live sprinklers debit only once in the window")
hour = hour + 0.17
rightStock.stock.Mildew = F.cost("Mildew") - 1
step(rightSpray)
check(rightOnly.mildewLvl == 33 and rightStock.stock.Mildew == F.cost("Mildew") - 1,
    "insufficient pump stock falls back locally without moving the remainder")
hour = hour + 0.17
rightStock.stock.Mildew = 10 * F.SCALE
changeValve(gate, true, true)
check(rightOnly.mildewLvl == 22 and rightStock.stock.Mildew == 10 * F.SCALE,
    "joined zone uses lowest actual contributing placement order")
hour = hour + 0.17
getPower[Grid.key(leftPump.x, 0, 0)] = false
step(rightSpray)
check(rightOnly.mildewLvl == 10 and rightStock.stock.Mildew < 10 * F.SCALE,
    "a lower-order pump with no flow is skipped in a working shared zone")

stores = duplicate(stores)
compose()
F.start()
check(F.ready and overlap.mildewLvl > 0, "reload restores stocks without treating on initialization")
rightSpray = registry:at(rightSpray.x, rightSpray.y, rightSpray.z)
rightPump = registry:at(rightPump.x, rightPump.y, rightPump.z)
local afterReload = assert(F.stateForPart(rightPump, false))
local balance = afterReload.stock.Mildew
step(rightSpray)
check(rightOnly.mildewLvl == 10 and afterReload.stock.Mildew == balance,
    "same-window reload respects persisted deduplication")

local oldOrder = rightPump.order
topology:remove(rightPump.x, rightPump.y, rightPump.z)
local replacement = add(Pump, rightPump.x, rightPump.y)
local newState = F.stateForPart(replacement, true)
local recovery = F.retiredUnits()
check(replacement.order > oldOrder and newState.stock.Mildew == 0 and #recovery == 1
    and recovery[1].state.stock.Mildew == balance, "same-square re-placement gives a fresh inventory and one archived balance")
local basePlayerX = player.getX
function player:getX() return replacement.x end
local empty = inventory:AddItem(instanceItem("SQSF.EmptyPack50"))
local beforeItems = #items
check(F.refundKind(object(replacement), player, "Mildew", recovery[1].id)
    and not inventory:contains(empty) and F.findItem(player, "Mildew"):getCurrentUses() == balance / F.SCALE,
    "archived stock is recoverable at the new device")
F.refundKind(object(replacement), player, "Mildew", recovery[1].id)
check(#items == beforeItems and #F.retiredUnits() == 0, "replaying a withdrawal cannot duplicate items")
player.getX = basePlayerX

local fakeLiveWire = {
    revision = 9,
    registerConsumer = function() return true end,
    consumerPowered = function(o) return o.type == Pump end,
}
check(power:register(fakeLiveWire) == 2, "upstream registers pump and timer on its optional LiveWire API")
local lwPump, lwSpray = line(120)
local lwCrop = crop(122, 0, 0, true)
supply(lwPump, 10, { "Mildew" })
getPower[Grid.key(lwPump.x, 0, 0)] = false
changeValve(lwSpray, true)
step(lwSpray)
check(lwCrop.mildewLvl == 46, "care follows upstream LiveWire-powered pump regardless of vanilla power")
fakeLiveWire.consumerPowered = function() return false end
hour = hour + 0.17
step(lwSpray)
check(lwCrop.mildewLvl == 46, "blocked LiveWire consumer stops the next water and care cycle")

alteredSource = "media/lua/shared/LiveWater/LWT_Flow.lua"
F.start()
check(not F.ready and F.stateForPart(lwPump, false) ~= nil, "source change disables care while existing stocks remain visible")
fakeLiveWire.consumerPowered = function() return true end
step(lwSpray)
check(lwCrop.mildewLvl == 46, "previously subscribed callback stops on mismatch")
alteredSource = nil
F.start()
check(F.ready, "restoring the supported source re-enables care")

power:register(nil)
sourceAt[142] = "vessel"
local actualPump = add(Pump, 140, 0)
add(Pipe, 141, 0)
local idlePump = add(Pump, 142, 0)
local routedSpray = add(Manual, 143, 0, 4)
local routedCrop = crop(143, 1, 0, true)
local realStock = supply(actualPump, 10, { "Mildew" }, 3)
local idleStock = supply(idlePump, 10, { "Mildew" }, 9)
changeValve(routedSpray, true)
step(routedSpray)
check(routedCrop.mildewLvl == 47 and idleStock.stock.Mildew == 10 * F.SCALE
    and realStock.stock.Mildew == 10 * F.SCALE - F.cost("Mildew"),
    "the nearer dry routing root does not charge stock for a farther producer")

local _, wideSpray = line(160)
local expandedTile = crop(166, 4, 0, true)
local beyondExpanded = crop(167, 4, 0, true)
local wideStock = supply(wideSpray, 10, { "Mildew" })
nativeOptions["LiveWater.SprinklerRadiusMultiplier"] = 2
nativeOptions["SuQingSprinklerFertilizer.MildewCost"] = 1.25
changeValve(wideSpray, true)
step(wideSpray)
check(expandedTile.mildewLvl == 46 and beyondExpanded.mildewLvl == 60 and wideStock.stock.Mildew == 87500,
    "the actual sandbox radius and independent fractional dose settings govern care")
nativeOptions["LiveWater.SprinklerRadiusMultiplier"] = nil
nativeOptions["SuQingSprinklerFertilizer.MildewCost"] = nil

local menuPump = add(Pump, 180, 0)
local menuGate = add(Valve, 181, 0, 2)
add(Pipe, 182, 0)
local menuSpray = add(Manual, 183, 0, 4)
changeValve(menuSpray, true)
function player:getX() return menuPump.x end
local context = { options = {}, addOption = function(self, label, target, callback, selected)
    local option = { label = label, target = target, callback = callback, object = selected }
    self.options[#self.options + 1] = option
    return option
end }
fire("OnFillWorldObjectContextMenu", 0, context, { object(menuPump) }, false)
check(#context.options == 1 and context.options[1].callback == F.openManager, "one actual context menu callback for a LiveWater pump")
F.openManager(player, object(menuPump))
local window = F.windows[0]
check(window and window.added and #window.rows == 5, "shared management UI displays its five rows on the LiveWater branch")
window:onAction(window.tabs.network)
window:update()
window:prerender()
check(window.connectedCount == 1 and F.canControlFromPump(player, object(menuPump), object(menuSpray)),
    "pump network UI resolves and can control the remote sprinkler")
check(F.controlFromPump(player, object(menuPump), object(menuSpray), "project", "Mildew")
    and not F.projectEnabled(F.state(object(menuSpray), false), "Mildew"),
    "remote project command changes the selected sprinkler's saved state")
changeValve(menuGate, false)
window:refreshNetwork()
check(window:inspectEntry().connection == "NodeDisconnected"
    and not F.canControlFromPump(player, object(menuPump), object(menuSpray)),
    "closing an inline valve updates the UI and blocks disconnected remote controls")
window:close()
player.getX = basePlayerX
return summary()
