-- Read-only specs and the helpers every part of the runtime shares: the data tables, what the script tracks,
-- which rounds each launcher takes, research levels, telemetry stations, and a round's warhead and range.

require("util") -- (table.deepcopy: the data stage has it, the control stage only once util is loaded)
local missiles = require("missiles")
local roll = require("roll")
local launchables = require("launchables")
local warheads = require("warheads")
local SPR = require("prototypes.sprites").entity -- sprite sizes, for placing missiles

local SENSOR_RADIUS = 40
local STATION_RANGE = 50
local CHEST = defines.inventory.chest

-- Slot filters cycle through these, so inserters and players can only put telemetry in.
local FILTERS = {
  ["bmp-ground-station"] = {"bmp-propulsion-telemetry", "bmp-airframe-telemetry", "bmp-guidance-telemetry", "bmp-warhead-telemetry"},
  ["bmp-test-sensor"] = {"bmp-guidance-telemetry", "bmp-warhead-telemetry", "bmp-airframe-telemetry"},
}
local TRACKED = {"bmp-launch-pad", "bmp-heavy-launch-pad", "bmp-icbm-silo", "bmp-ground-station", "bmp-test-sensor",
  "bmp-re-workshop"}
local LAUNCHERS = {["bmp-launch-pad"] = true, ["bmp-heavy-launch-pad"] = true, ["bmp-icbm-silo"] = true}
-- The launch sites drawn in Wube's projection (a height draws at 0.707 of its length; the trucks are not yet).
local WUBE = {["bmp-launch-pad"] = true, ["bmp-heavy-launch-pad"] = true, ["bmp-icbm-silo"] = true}
-- Rocket trucks: TRUCK_OF maps a deployed launcher to its truck, LOADS to the rounds it fires.
local trucks = require("__ballistic-missile-program__.trucks") -- (require looks beside this file first)
local TRUCK_OF, LOADS, MINED = {}, {}, {{filter = "name", name = "bmp-launch-pad"}, {filter = "name", name = "bmp-heavy-launch-pad"},
  {filter = "name", name = "bmp-icbm-silo"}}
for name, t in pairs(trucks) do
  TRUCK_OF[t.launcher], LOADS[t.launcher], LAUNCHERS[t.launcher] = name, {}, true
  TRACKED[#TRACKED + 1] = t.launcher
  MINED[#MINED + 1], MINED[#MINED + 2] = {filter = "name", name = name}, {filter = "name", name = t.launcher}
end
for name, m in pairs(missiles) do
  if m.launcher then LOADS[m.launcher][name] = true end
end
-- Trucks firing a whole family (the missile trucks) load any of its rounds plus propellant barrels; solid-only
-- trucks take no liquid rounds and no barrels.
for _, t in pairs(trucks) do
  if t.fires then
    for name, l in pairs(launchables) do
      local m = missiles[l.missile]
      if m.projectile == t.fires and not (t.solid_only and m.liquid) then LOADS[t.launcher][name] = true end
    end
    if not t.solid_only then
      LOADS[t.launcher]["bmp-missile-fuel-barrel"], LOADS[t.launcher]["bmp-oxidizer-barrel"] = true, true
    end
    for name, w in pairs(warheads) do
      if not w.builtin_only then LOADS[t.launcher][name] = true end -- fitted to domestic bodies from the slot
    end
  end
end
local function truck_def(name) return trucks[name] or trucks[TRUCK_OF[name]] end
if not settings.startup["bmp-rocket-artillery"].value then -- (their deploy and rack sheets aren't loaded: entities/art.lua)
  for _, t in pairs(trucks) do
    if t.rack then SPR[t.launcher], SPR[(t.launcher:gsub("%-launcher$", "-rack"))] = nil, nil end
  end
end

-- Which round a prep recipe loads: bmp-prep-<round> on pads and rocket trucks, bmp-tel-prep-<round> on the missile truck.
local function round_of(recipe_name)
  return recipe_name:match("^bmp%-tel%-prep%-(.+)$") or recipe_name:match("^bmp%-prep%-(.+)$")
end

local airdefense = require("airdefense")
local AIR_DEFENSE = settings.startup["bmp-air-defense"].value
local AD_NAMES = {}
for name in pairs(airdefense) do AD_NAMES[#AD_NAMES + 1] = name end
-- Early-warning radars: how far each notices a launch or impact (detects).
local EARLY_WARNING = {["bmp-early-warning-radar"] = 600, ["bmp-early-warning-aesa"] = 1500}
for name in pairs(EARLY_WARNING) do TRACKED[#TRACKED + 1] = name end
-- Launch-site fixes (early_warning.fix): one radar hearing a launch at the edge of its own range puts the launcher
-- somewhere within FIX_EDGE tiles of its mark; a fix of FIX_SNAP tiles or better is a lock, marked exactly.
local FIX_EDGE, FIX_SNAP = 60, 3
for _, name in pairs(AD_NAMES) do TRACKED[#TRACKED + 1] = name end
local INTERCEPTOR_SPEED = 1.5 -- tiles per tick
local INTERCEPTOR_STEP = 0.75 -- each interceptor guidance level cuts the miss chance by 25%
local MANEUVER = 0.8 -- kill chances against missiles with a maneuvering RV
local MAX_RING = 5000 -- reaches beyond this (ICBMs) draw no outer range ring
local IDLE_LEAK = 1 - 0.98 ^ (1 / 6) -- per 10 s check, so ~2% a minute once a fueled missile has corroded

-- Levels researched in a prefix-1, prefix-2, ... line. An infinite tech (the last of a line) is never "researched":
-- its `level` is the one in progress, so the levels done are level - 1. Kept per force and line in storage (so every
-- peer has the same) until research changes (the research events below).
local function tech_level(force, prefix)
  local known = storage.tech_levels[force.index]
  if not known then known = {} storage.tech_levels[force.index] = known end
  if known[prefix] then return known[prefix] end
  local l = 0
  while true do
    local tech = force.technologies[prefix .. (l + 1)]
    if not tech then break end
    if not tech.researched then l = math.max(l, tech.level - 1) break end
    l = l + 1
  end
  known[prefix] = l
  return l
end

-- Infinite levels past a line's finite ones are worth less each: `ratio` of a full level.
local function soft(level, finite, ratio)
  return level <= finite and level or finite + (level - finite) * ratio
end
-- Interceptor guidance 4+: -5% miss chance per level (the finite levels are -25%).
local INTERCEPTOR_EXTRA = math.log(0.95) / math.log(0.75)
-- Guidance refinement (infinite): CEP x0.95 per level, as a fraction of a guidance level (x0.7).
local REFINE = math.log(0.95) / math.log(0.7)
local RANGE_STEP = 0.05 -- Missile range research (infinite): +5% per level, missiles only

-- Map settings: a factor on each subsystem's failure chance (0 when its failures are off).
local function failure_scale()
  local g, t = settings.global, {}
  for _, s in pairs(roll.subsystems) do
    t[s] = g["bmp-" .. s .. "-failures"].value and g["bmp-failure-multiplier"].value or 0
  end
  return t
end

local function levels(force)
  local t = {}
  for _, s in pairs(roll.subsystems) do t[s] = tech_level(force, "bmp-" .. s .. "-") end
  return t
end

-- Counts one more launch of `key` by `force`; returns how many came before.
local function bump(force, key)
  storage.launches[force.index] = storage.launches[force.index] or {}
  local n = storage.launches[force.index][key] or 0
  storage.launches[force.index][key] = n + 1
  return n
end

local function give(entity, name, count, quality)
  local n = entity.insert({name = name, count = count, quality = quality})
  if n < count then
    entity.surface.spill_item_stack({position = entity.position, stack = {name = name, count = count - n, quality = quality}})
  end
end

local function gps(pos, surface)
  return string.format("[gps=%d,%d,%s]", pos.x, pos.y, surface.name)
end

local function spawn_wreck(surface, pos, name)
  name = name or "bmp-missile-wreck"
  local p = surface.find_non_colliding_position(name, pos, 10, 0.5)
  if p then surface.create_entity({name = name, position = p, force = "neutral"}) end
end

-- A round is a body (or rocket) item plus its warhead: builtin, or fitted from the launcher's warhead slot.
-- Range scales with a fitted warhead's mass against the body's design payload, and with the force's missile range
-- research (not rockets), up to the body's hard cap (ICBM 42000).
local function round_range(item, warhead, force)
  local m = missiles[item]
  local mult = not m.builtin and warhead and roll.range_factor(m.payload, warheads[warhead].mass) or 1
  if force and not m.salvo then mult = mult * (1 + RANGE_STEP * tech_level(force, "bmp-missile-range-")) end
  return m.min_range, math.floor(math.min(m.range * mult, m.max_range or math.huge))
end

-- Can this body carry that warhead? Small solid motors (max_warhead, kg) can't lift the heavy ones, and only an
-- ICBM carries a MIRV bus.
local function fits(item, warhead)
  local m, w = item and missiles[item], warheads[warhead]
  if not m then return true end
  if w.icbm_only and m.projectile ~= "icbm" then return false end
  return not m.max_warhead or (w.mass or 0) <= m.max_warhead
end

-- The warhead in a launcher's warhead slot, if it has one (with item: only if that body can carry it).
local function slot_warhead(e, item)
  local inv = e.get_module_inventory()
  local s = inv and #inv > 0 and inv[1]
  local w = s and s.valid_for_read and s.name or nil
  if w and item and not fits(item, w) then return nil end
  return w
end

-- What a launcher holds or is preparing: the item and the warhead it will carry (nil if a body still needs one).
local function loaded(p)
  if p.ready then return p.ready.item, p.ready.warhead end
  if not p.item then return nil end
  return p.item, launchables[p.item].warhead or slot_warhead(p.entity, p.item)
end

-- A freshly prepared round and a ready record from an older save both carry a full load.
local function ready_count(ready)
  return ready.left or missiles[ready.item].salvo or 1
end

local function round_key(item, warhead) return item .. "|" .. (warhead or "") end

-- Rich-text icons for a round: the body, plus its warhead when it's a fitted one.
local function round_icons(item, warhead)
  return "[item=" .. item .. "]" .. (warhead and not missiles[item].builtin and "[item=" .. warhead .. "]" or "")
end

-- Draw layers, bottom to top, so nothing depends on creation order.
local L_UNDER, L_MID, L_TOP = "higher-object-under", "higher-object-above", "wires"

-- Prototype lookups that can't change during a game, remembered (explosion takes and cold launches).
local EXISTS = {}
local function exists(name)
  local v = EXISTS[name]
  if v == nil then v = prototypes.entity[name] ~= nil EXISTS[name] = v end
  return v
end

-- Station and sensor record telemetry only while their power draw has energy.
local function powered(entity)
  local power = entity.surface.find_entity("bmp-telemetry-power", entity.position)
  return power and power.energy > 0
end

local function station_near(pad)
  for _, station in pairs(pad.surface.find_entities_filtered({name = "bmp-ground-station", force = pad.force,
    position = pad.position, radius = STATION_RANGE})) do
    if powered(station) then return station end
  end
end

-- Iterate occupied slots without flattening item tags, durability or nested inventories.
local function stacks_of(inv)
  local i = 0
  return function()
    while inv and i < #inv do
      i = i + 1
      if inv[i].valid_for_read then return i, inv[i] end
    end
  end
end

return {
  missiles = missiles, roll = roll, launchables = launchables, warheads = warheads, SPR = SPR,
  SENSOR_RADIUS = SENSOR_RADIUS, STATION_RANGE = STATION_RANGE, CHEST = CHEST, FILTERS = FILTERS, TRACKED = TRACKED,
  LAUNCHERS = LAUNCHERS,
  WUBE = WUBE, trucks = trucks, TRUCK_OF = TRUCK_OF, LOADS = LOADS, MINED = MINED, truck_def = truck_def,
  round_of = round_of, airdefense = airdefense, AIR_DEFENSE = AIR_DEFENSE, EARLY_WARNING = EARLY_WARNING,
  FIX_EDGE = FIX_EDGE, FIX_SNAP = FIX_SNAP,
  INTERCEPTOR_SPEED = INTERCEPTOR_SPEED, INTERCEPTOR_STEP = INTERCEPTOR_STEP,
  MANEUVER = MANEUVER, MAX_RING = MAX_RING, IDLE_LEAK = IDLE_LEAK, tech_level = tech_level, soft = soft, failure_scale = failure_scale,
  INTERCEPTOR_EXTRA = INTERCEPTOR_EXTRA, REFINE = REFINE, levels = levels, bump = bump, give = give, gps = gps,
  spawn_wreck = spawn_wreck, round_range = round_range, fits = fits, slot_warhead = slot_warhead, loaded = loaded,
  round_key = round_key, round_icons = round_icons, L_UNDER = L_UNDER, L_MID = L_MID, L_TOP = L_TOP, exists = exists,
  powered = powered, station_near = station_near, stacks_of = stacks_of, ready_count = ready_count,
}
