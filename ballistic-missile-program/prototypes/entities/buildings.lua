-- The buildings: launch pads and the ICBM silo, the early-warning radars, the ground station and test sensor (and
-- their hidden power draw), the workshops, the telemetry lab and the warhead plant, with their looks and sounds.
local common = require("prototypes.entities.common")
local machine, art, takes, container, plain = common.machine, common.art, common.takes, common.container, common.plain
local connector = common.connector
local nudge, S, util = common.nudge, common.S, common.util

local radar = data.raw.radar.radar

-- Launch pad works like the rocket silo: its recipe picks the round, which takes launch prep time.
-- The prep recipe yields nothing; control.lua watches products_finished and holds one missile ready.
local pad = machine("assembling-machine-1", "bmp-launch-pad", "bmp-launch-prep")
local function ground_only() return {{property = "gravity", min = 0.1}} end
pad.surface_conditions = ground_only()
pad.graphics_set = {animation = art("launch-pad")}
-- One warhead slot: a module slot that takes only warheads. Warheads have no effect; the engine still wants one
-- allowed effect, so allow consumption and ignore beacons entirely.
local function warhead_slot(m)
  -- Every weight class; each launch prep recipe narrows it to what its missile can lift.
  m.module_slots, m.allowed_module_categories, m.allowed_effects = 1, require("roll").slot_categories(), {"consumption"}
  m.effect_receiver = {uses_module_effects = true, uses_beacon_effects = false, uses_surface_effects = true}
end
pad.crafting_speed, pad.energy_usage = 1, "150kW"
warhead_slot(pad)
pad.max_health, pad.corpse, pad.dying_explosion = 800, "big-remnants", "big-explosion"
pad.resistances = {{type = "explosion", percent = 30}, {type = "fire", percent = 50}}
pad.collision_box, pad.selection_box = {{-1.8, -1.8}, {1.8, 1.8}}, {{-2, -2}, {2, 2}} -- 4x4
-- Both propellants come in on the same (north) side, one tile apart so the two pipes never join. The art doesn't
-- turn, so each input draws vanilla's assembler pipe where it really is, whichever way the building faces.
local PIPE = data.raw["assembling-machine"]["assembling-machine-2"].fluid_boxes[1].pipe_picture
local function fluid_in(direction, position)
  return {production_type = "input", volume = 1000, pipe_covers = pipecoverspictures(), pipe_picture = table.deepcopy(PIPE),
    pipe_connections = {{flow_direction = "input", direction = direction, position = position}}}
end
pad.fluid_boxes = {fluid_in(defines.direction.north, {-0.5, -1.5}), fluid_in(defines.direction.north, {1.5, -1.5})}
pad.fluid_boxes_off_when_no_fluid_recipe = true
-- (circuit connectors: on each site's south-east corner; scripts/circuit.lua says what goes over the wires)
pad.circuit_connector = connector(1.35, 1.0) -- (on the grating beside the coil)

-- Heavy launch pad for MRBMs: the same machine at 6x6, with a bigger stand and a 3-minute prep.
local heavy = machine("assembling-machine-1", "bmp-heavy-launch-pad", "bmp-heavy-launch-prep")
heavy.surface_conditions = ground_only()
heavy.graphics_set = {animation = art("heavy-launch-pad")}
heavy.crafting_speed, heavy.energy_usage = 1, "400kW"
warhead_slot(heavy)
heavy.max_health, heavy.corpse, heavy.dying_explosion = 1500, "big-remnants", "massive-explosion"
heavy.resistances = table.deepcopy(pad.resistances)
heavy.collision_box, heavy.selection_box = {{-2.8, -2.8}, {2.8, 2.8}}, {{-3, -3}, {3, 3}} -- 6x6
heavy.fluid_boxes = {fluid_in(defines.direction.north, {0.5, -2.5}), fluid_in(defines.direction.north, {2.5, -2.5})}
heavy.fluid_boxes_off_when_no_fluid_recipe = true
heavy.circuit_connector = connector(2.45, 2.45)

-- ICBM silo: the same machine again at 9x9, no pipes (the ICBM is solid), a 5-minute prep.
local icbm = machine("assembling-machine-1", "bmp-icbm-silo", "bmp-icbm-prep")
icbm.surface_conditions = ground_only()
icbm.graphics_set = {animation = art("icbm-silo")}
icbm.crafting_speed, icbm.energy_usage = 1, "2MW"
warhead_slot(icbm)
icbm.max_health, icbm.corpse, icbm.dying_explosion = 4000, "big-remnants", "massive-explosion"
icbm.resistances = {{type = "explosion", percent = 50}, {type = "fire", percent = 70}}
icbm.collision_box, icbm.selection_box = {{-4.3, -4.3}, {4.3, 4.3}}, {{-4.5, -4.5}, {4.5, 4.5}} -- 9x9
icbm.circuit_connector = connector(3.9, 3.95)

-- Early-warning radar: an over-the-horizon set that hears launches far beyond what it charts. control.lua
-- raises the launch / incoming alert for any enemy launch or impact within 600 tiles of a powered one.
local ew = table.deepcopy(radar)
ew.surface_conditions = ground_only()
ew.name, ew.icon, ew.icons = "bmp-early-warning-radar", nil, data.raw.item["bmp-early-warning-radar"].icons
ew.minable = {mining_time = 0.5, result = "bmp-early-warning-radar"}
ew.fast_replaceable_group, ew.next_upgrade = nil, nil
ew.energy_usage, ew.max_health = "2MW", 600
ew.working_sound = {sound = takes("radar-hum", 0), max_sounds_per_prototype = 3, use_doppler_shift = false}
-- Phased-array early-warning radar: the late, long-range set (1500 tiles, in control.lua).
local aesa = table.deepcopy(ew)
aesa.name, aesa.icons = "bmp-early-warning-aesa", data.raw.item["bmp-early-warning-aesa"].icons
aesa.minable.result = "bmp-early-warning-aesa"
aesa.energy_usage, aesa.max_health = "5MW", 800
-- (radars take one connector: on the base's south-east corner, clear of the turning head)
ew.circuit_connector, aesa.circuit_connector = connector(1.1, 1.0, 1)[1], connector(1.1, 1.0, 1)[1]
aesa.working_sound.sound = takes("aesa-hum", 2, true)

local function reach(tiles)
  return {sprite = {filename = "__ballistic-missile-program__/graphics/radius-visualisation.png", size = 256},
    distance = tiles}
end
-- (what each early-warning radar hears: scripts/constants.lua EARLY_WARNING; the map shows it too, scripts/remote.lua)
ew.radius_visualisation_specification, aesa.radius_visualisation_specification = reach(600), reach(1500)

data:extend({
  {type = "recipe-category", name = "bmp-workshop"},
  {type = "recipe-category", name = "bmp-telemetry"},
  {type = "recipe-category", name = "bmp-teardown"},
  {type = "recipe-category", name = "bmp-warhead-plant"},
  {type = "recipe-category", name = "bmp-launch-prep"},
  {type = "recipe-category", name = "bmp-heavy-launch-prep"},
  {type = "recipe-category", name = "bmp-icbm-prep"},
  pad, heavy, icbm, ew, aesa,
  -- (the station's art is 4 tiles wide with the dish standing over its north edge: a 4x3 footprint, and the dish
  -- selectable too; the sensor's slab sat half a tile north of its footprint: moved down onto it, dome selectable)
  -- Placing or pointing at one shows its reach (scripts/constants.lua STATION_RANGE, SENSOR_RADIUS).
  container("bmp-ground-station", 4, plain("bmp-ground-station"), {
    surface_conditions = ground_only(), radius_visualisation_specification = reach(50),
    collision_box = {{-1.8, -1.3}, {1.8, 1.3}}, selection_box = {{-2, -2.4}, {2, 1.5}},
    circuit_connector = connector(1.55, 0.7, 1),
  }),
  container("bmp-test-sensor", 3, nudge(plain("bmp-test-sensor"), 0.15), {
    surface_conditions = ground_only(), radius_visualisation_specification = reach(40),
    selection_box = {{-1.5, -2}, {1.5, 1.5}}, circuit_connector = connector(0.9, 0.6, 1), -- (on its slab)
    max_health = 1000,
    resistances = {{type = "explosion", percent = 95}, {type = "physical", percent = 80}, {type = "fire", percent = 95}},
  }),
  -- The power the ground station and test sensor draw (control.lua puts a hidden one under each: unpowered, they
  -- record no telemetry). The game flags it with its no-power icon.
  {type = "electric-energy-interface", name = "bmp-telemetry-power", icon = "__base__/graphics/icons/radar.png",
    hidden = true, flags = {"not-on-map", "not-blueprintable", "not-deconstructable", "placeable-off-grid", "no-copy-paste"},
    selectable_in_game = false, collision_box = {{-1.2, -1.2}, {1.2, 1.2}}, collision_mask = {layers = {}},
    energy_source = {type = "electric", usage_priority = "secondary-input", buffer_capacity = "20kJ",
      input_flow_limit = "300kW"},
    energy_usage = "150kW"},
  -- bmp-re-workshop is the missile workshop (domestic missile bodies); the name dates from when it did everything.
  machine("assembling-machine-3", "bmp-re-workshop", "bmp-workshop"),
  machine("assembling-machine-3", "bmp-teardown-workshop", "bmp-teardown"),
  -- (steam for the melt-pour: the chemical plant's fluid boxes; control.lua sets off what it holds when it's destroyed)
  machine("chemical-plant", "bmp-warhead-plant", "bmp-warhead-plant"),
})
-- What a wired launcher, early-warning radar or air-defense site puts on its network: control.lua sets one of these
-- under it, joined to it by hidden wires (scripts/circuit.lua). Never seen, built, mined or hit.
local out = table.deepcopy(data.raw["constant-combinator"]["constant-combinator"])
out.name, out.hidden, out.hidden_in_factoriopedia, out.selectable_in_game = "bmp-circuit-out", true, true, false
out.flags = {"not-on-map", "not-blueprintable", "not-deconstructable", "not-upgradable", "placeable-off-grid",
  "no-copy-paste", "not-in-kill-statistics", "not-flammable"}
out.minable, out.corpse, out.dying_explosion, out.fast_replaceable_group, out.next_upgrade = nil, nil, nil, nil, nil
out.collision_box, out.selection_box, out.collision_mask = {{0, 0}, {0, 0}}, nil, {layers = {}}
out.sprites, out.activity_led_sprites, out.draw_circuit_wires, out.create_ghost_on_death = nil, nil, false, false
data:extend({out})

-- Placeholder look until its own art: the vanilla lab (its animation stands still while idle).
local lab = machine("assembling-machine-2", "bmp-telemetry-lab", "bmp-telemetry")
lab.graphics_set = {animation = table.deepcopy(data.raw.lab.lab.on_animation)}
lab.fluid_boxes, lab.fluid_boxes_off_when_no_fluid_recipe = nil, nil
data:extend({lab})

-- The three workshop buildings in their own art: each one looping working animation (it stands
-- still while idle) over a solid shadow, its lamps a lights layer while it works. Telemetry lab 4x4, reverse-engineering
-- workshop and warhead plant 5x5; the plant takes steam at one pipe, on its west edge beside the kettle ({-2, -1}).
-- (Until sprites.py has packed their frames they keep the placeholder looks above.)
local function new_look(name, size)
  local m = data.raw["assembling-machine"][name]
  local h = size / 2
  m.collision_box, m.selection_box = {{-h + 0.2, -h + 0.2}, {h - 0.2, h - 0.2}}, {{-h, -h}, {h, h}}
  if not S[name] then return m end
  local anim = table.deepcopy(S[name])
  anim.animation_speed = 0.16  -- 24 frames: one loop in about 2.5 s at crafting speed 1
  local shadow = table.deepcopy(S[name .. "-shadow"])
  shadow.repeat_count = anim.frame_count
  m.graphics_set = {animation = {layers = {anim, shadow}}}
  if S[name .. "-lights"] then
    local lights = table.deepcopy(S[name .. "-lights"])
    lights.animation_speed = 0.05
    m.graphics_set.working_visualisations = {{fadeout = true, animation = lights}}
  end
  return m
end
new_look("bmp-telemetry-lab", 4)
local teardown = new_look("bmp-teardown-workshop", 5)
teardown.fluid_boxes, teardown.fluid_boxes_off_when_no_fluid_recipe = nil, nil
-- The workshops and the lab stand on the ground only. The lab and the teardown workshop turn out data packs, so
-- they take no quality (or productivity) effect: modules or beacons there would multiply science.
for _, m in pairs({lab, teardown, data.raw["assembling-machine"]["bmp-re-workshop"]}) do m.surface_conditions = ground_only() end
lab.allowed_effects, teardown.allowed_effects = {"consumption", "speed", "pollution"}, {"consumption", "speed", "pollution"}
local plant = new_look("bmp-warhead-plant", 5)
plant.surface_conditions = ground_only()
plant.fluid_boxes = {{
  production_type = "input", volume = 1000, filter = "steam", pipe_covers = pipecoverspictures(),
  pipe_picture = table.deepcopy(PIPE), pipe_connections = {{flow_direction = "input", direction = defines.direction.west, position = {-2, -1}}},
}}
plant.fluid_boxes_off_when_no_fluid_recipe = true
-- (their circuit connectors on the south-east corner of the art, like the launch sites')
lab.circuit_connector, teardown.circuit_connector = connector(1.5, 1.45), connector(1.9, 1.3) -- (teardown: on the deck rail)
plant.circuit_connector = connector(2.0, 1.95)
-- Idle or unpowered it would stand on whatever frame it stopped at, every one with the hot casing out of the oven or
-- the arc lit; it shows a cold frame instead (tools/idleframe.py, after sprites.py).
if S["bmp-warhead-plant"] then
  local a = plant.graphics_set.animation.layers
  plant.graphics_set.idle_animation = {layers = {{filename = a[1].filename:gsub("%.png$", "-idle.png"), width = a[1].width,
    height = a[1].height, shift = a[1].shift, scale = a[1].scale, repeat_count = a[1].frame_count,
    animation_speed = a[1].animation_speed}, a[2]}}
end
-- Their sounds: the lab's loop; the two plants a quiet base loop and a sound for each stage of their animation on
-- its frame (24 frames a cycle), like vanilla's assembler (levels and frames: tools/sfxship.py).
local function machine_sound(base, count, accents)
  local w = {sound = takes(base, count, true), max_sounds_per_prototype = 3, fade_in_ticks = 4, fade_out_ticks = 20}
  if accents then
    w.sound_accents = {}
    for i, a in ipairs(accents) do
      w.sound_accents[i] = {sound = util.merge({takes(a[1], 2), {audible_distance_modifier = 0.5}}), frame = a[2]}
    end
  end
  return w
end
data.raw["assembling-machine"]["bmp-telemetry-lab"].working_sound = machine_sound("lab-loop", 0)
teardown.working_sound = machine_sound("teardown-base", 2, -- the gantry hoists the engine, the nut runner works
  {{"teardown-hoist", 1}, {"teardown-wrench", 4}, {"teardown-panel", 13}, {"teardown-wrench", 16}}) -- (and a panel goes on the belt)
plant.working_sound = machine_sound("warhead-base", 2, -- a casing moves along the line, the seam welder's arc, the pour
  {{"warhead-index", 1}, {"warhead-weld", 1}, {"warhead-pour", 13}})

return {
  pad = pad, ground_only = ground_only, warhead_slot = warhead_slot, heavy = heavy, icbm = icbm, lab = lab,
  teardown = teardown, plant = plant,
}
