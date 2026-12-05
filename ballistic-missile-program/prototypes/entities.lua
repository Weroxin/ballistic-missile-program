local missiles = require("missiles")
local warheads = require("warheads")
-- Custom art (tools/blender/render.py + tools/sprites.py): a sprite and its shadow as layers.
local S = require("prototypes.sprites").entity
local util = require("util")
-- A launch site: sprite, shadow, and its warning lamps as a two-frame glow layer, so they blink (about once a
-- second) while it preps a missile and sit dark when idle.
local function art(name)
  local layers = {}
  for i, key in pairs({name, name .. "-shadow", name .. "-lights"}) do
    local l = table.deepcopy(S[key])
    l.animation_speed = 1 / 30
    if i < 3 then l.repeat_count = 2 end
    layers[i] = l
  end
  return {layers = layers}
end

local function plain(name) return {layers = {S[name], S[name .. "-shadow"]}} end
-- The same picture moved dy tiles south (every layer).
local function nudge(picture, dy)
  local p = table.deepcopy(picture)
  for _, l in pairs(p.layers) do
    if l and l.shift then l.shift = {l.shift[1], l.shift[2] + dy} end
  end
  return p
end

-- The mod's sounds (tools/sfxship.py), every file already at
-- its game level: sound/<name>-1..count.ogg (count 0: sound/<name>.ogg). Takes play at a slightly different pitch
-- each time so nothing repeats, except steady ones: loops, and what control.lua times.
local function takes(name, count, steady)
  local variations = {}
  for v = 1, math.max(1, count) do
    variations[v] = {filename = "__ballistic-missile-program__/sound/" .. name .. (count > 0 and "-" .. v or "") .. ".ogg"}
    if count > 0 and not steady then variations[v].min_speed, variations[v].max_speed = 0.94, 1.06 end
  end
  return {variations = variations}
end

local radar = data.raw.radar.radar

-- Station and sensor: slot filters (set by control.lua) keep everything but telemetry out.
local function container(name, size, picture, extra)
  local c = {
    type = "container", name = name, icons = data.raw.item[name].icons,
    flags = {"placeable-neutral", "player-creation"}, minable = {mining_time = 0.5, result = name},
    max_health = 400, corpse = "medium-remnants",
    collision_box = {{-1.3, -1.3}, {1.3, 1.3}}, selection_box = {{-1.5, -1.5}, {1.5, 1.5}},
    inventory_size = size, inventory_type = "with_filters_and_bar", picture = picture, circuit_wire_max_distance = 9,
  }
  for k, v in pairs(extra or {}) do c[k] = v end
  return c
end

local function machine(src, name, category)
  local m = table.deepcopy(data.raw["assembling-machine"][src])
  m.name, m.icon, m.icons = name, nil, data.raw.item[name].icons
  m.minable.result = name
  m.crafting_categories = {category}
  m.fast_replaceable_group, m.next_upgrade, m.fixed_recipe = nil, nil, nil
  return m
end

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

-- ICBM silo: the same machine again at 9x9, no pipes (the ICBM is solid), a 5-minute prep.
local icbm = machine("assembling-machine-1", "bmp-icbm-silo", "bmp-icbm-prep")
icbm.surface_conditions = ground_only()
icbm.graphics_set = {animation = art("icbm-silo")}
icbm.crafting_speed, icbm.energy_usage = 1, "2MW"
warhead_slot(icbm)
icbm.max_health, icbm.corpse, icbm.dying_explosion = 4000, "big-remnants", "massive-explosion"
icbm.resistances = {{type = "explosion", percent = 50}, {type = "fire", percent = 70}}
icbm.collision_box, icbm.selection_box = {{-4.3, -4.3}, {4.3, 4.3}}, {{-4.5, -4.5}, {4.5, 4.5}} -- 9x9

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
aesa.working_sound.sound = takes("aesa-hum", 2, true)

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
  container("bmp-ground-station", 4, plain("bmp-ground-station"), {
    surface_conditions = ground_only(),
    collision_box = {{-1.8, -1.3}, {1.8, 1.3}}, selection_box = {{-2, -2.4}, {2, 1.5}},
  }),
  container("bmp-test-sensor", 3, nudge(plain("bmp-test-sensor"), 0.15), {
    surface_conditions = ground_only(),
    selection_box = {{-1.5, -2}, {1.5, 1.5}},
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
-- Placeholder look until its own art: the vanilla lab (its animation stands still while idle).
local lab = machine("assembling-machine-2", "bmp-telemetry-lab", "bmp-telemetry")
lab.graphics_set = {animation = table.deepcopy(data.raw.lab.lab.on_animation)}
lab.fluid_boxes, lab.fluid_boxes_off_when_no_fluid_recipe = nil, nil
data:extend({lab})

-- The workshop split's three buildings in their own art (2026-11-27): each one looping working animation (it stands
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
local plant = new_look("bmp-warhead-plant", 5)
plant.surface_conditions = ground_only()
plant.fluid_boxes = {{
  production_type = "input", volume = 1000, filter = "steam", pipe_covers = pipecoverspictures(),
  pipe_picture = table.deepcopy(PIPE), pipe_connections = {{flow_direction = "input", direction = defines.direction.west, position = {-2, -1}}},
}}
plant.fluid_boxes_off_when_no_fluid_recipe = true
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

-- Rocket trucks drive like a car; control.lua swaps each for its deployed launcher and back.
-- The launcher's reload recipes (category = launcher name) pick which rounds it fires; one round means a fixed recipe.
for name, t in pairs(require("trucks")) do
  local truck = table.deepcopy(data.raw.car.car)
  truck.surface_conditions = ground_only()
  truck.name, truck.icon, truck.icons = name, nil, data.raw.item[name].icons
  truck.minable = {mining_time = 1, result = name}
  truck.guns, truck.inventory_size, truck.max_health = nil, t.slots, t.health
  truck.working_sound.main_sounds[1].sound = takes("truck-engine", 2, true) -- (driving; idling stays the car's)
  truck.consumption, truck.weight = "250kW", 1500
  for _, l in pairs(truck.animation.layers) do
    if not l.draw_as_shadow and not l.apply_runtime_tint then l.tint = t.tint end
  end

  -- First frame of the car, standing still, as the deployed launcher's picture.
  local frame = {}
  for _, l in pairs(table.deepcopy(data.raw.car.car.animation.layers)) do
    if not l.apply_runtime_tint then
      l.filename = l.filename or (l.stripes and l.stripes[1].filename)
      l.stripes, l.frame_count, l.direction_count, l.animation_speed, l.max_advance, l.line_length = nil, nil, nil, nil, nil, nil
      if not l.draw_as_shadow then l.tint = t.tint end
      frame[#frame + 1] = l
    end
  end
  local rounds = {}
  for round, m in pairs(missiles) do
    if m.launcher == t.launcher then rounds[#rounds + 1] = "bmp-prep-" .. round end
  end
  local launcher = machine("assembling-machine-1", "bmp-launch-pad", t.launcher)
  launcher.surface_conditions = ground_only()
  launcher.name, launcher.icons = t.launcher, truck.icons
  launcher.minable = {mining_time = 1, result = name}
  launcher.graphics_set = {animation = {layers = frame}}
  launcher.energy_source, launcher.energy_usage = {type = "void"}, "50kW"
  launcher.crafting_speed, launcher.module_slots, launcher.allowed_effects = 1, 0, {}
  if t.fires then warhead_slot(launcher) end -- the missile truck fits a warhead to domestic bodies too
  launcher.fixed_recipe, launcher.fluid_boxes = #rounds == 1 and rounds[1] or nil, nil
  launcher.collision_box, launcher.selection_box = {{-0.9, -0.9}, {0.9, 0.9}}, {{-1, -1}, {1, 1}}
  -- Deployed where the truck stood, not snapped to the tile grid (the truck jumped up to 0.7 tiles when deployed).
  table.insert(launcher.flags, "placeable-off-grid")
  launcher.max_health, launcher.corpse, launcher.dying_explosion = t.health, "car-remnants", "car-explosion"
  launcher.resistances = table.deepcopy(truck.resistances)

  -- Deployed, the launcher (a building) can't turn its box with the truck, so an invisible vehicle on the truck's
  -- heading stands in for its body: it blocks like the truck and is what you point at (control.lua passes clicks
  -- and damage on to the launcher and keeps their health in step).
  local hull = table.deepcopy(truck)
  hull.name, hull.localised_name = name .. "-hull", {"entity-name." .. name}
  hull.hidden, hull.minable, hull.allow_passengers, hull.inventory_size = true, nil, false, 0
  hull.flags = {"placeable-off-grid", "not-on-map", "not-blueprintable", "not-deconstructable", "not-flammable", "no-copy-paste"}
  hull.animation = {filename = "__core__/graphics/empty.png", width = 1, height = 1, direction_count = 1}
  hull.turret_animation, hull.light_animation, hull.light, hull.working_sound = nil, nil, nil, nil
  hull.selection_priority = 40 -- the launcher's own box in the middle wins
  local half = t.long * 0.46
  hull.collision_box, hull.selection_box = {{-0.85, -half}, {0.85, half}}, {{-0.95, -half - 0.1}, {0.95, half + 0.1}}

  data:extend({{type = "recipe-category", name = t.launcher}, truck, launcher, hull})
end

-- Tints every sprite in a prototype, leaving shadows, glows and runtime-tint masks alone.
local function tint_all(t, tint)
  if type(t) ~= "table" then return end
  local file = t.filename or (t.filenames and t.filenames[1]) or (t.stripes and t.stripes[1].filename)
  if type(file) == "string" and file:find("%.png$") then
    if not (t.draw_as_shadow or t.draw_as_glow or t.draw_as_light or t.apply_runtime_tint) then t.tint = tint end
    return
  end
  for _, v in pairs(t) do tint_all(v, tint) end
end

-- Air defense: real turrets that also engage incoming missiles and rockets by script (control.lua).
local function turret(src, name, ammo_category)
  local t = table.deepcopy(data.raw["ammo-turret"][src])
  t.name, t.icon, t.icons = name, nil, data.raw.item[name].icons
  t.minable = {mining_time = 0.5, result = name}
  t.fast_replaceable_group, t.next_upgrade = nil, nil
  t.attack_parameters.ammo_category, t.attack_parameters.ammo_categories = ammo_category, nil
  tint_all(t, t.icons[1].tint)
  t.rotating_sound = { -- a heavy turret's traverse; the rocket turret's stop
    sound = util.merge({takes("battery-traverse", 2, true), {aggregation = {max_count = 2, remove = true, count_already_playing = true}}}),
    stopped_sound = table.deepcopy(data.raw["ammo-turret"]["rocket-turret"].rotating_sound.stopped_sound),
    minimal_change_per_tick = 0.001, minimal_sound_duration_for_stopped_sound = 10}
  return t
end

local flak = turret("gun-turret", "bmp-flak-turret", "bmp-flak")
flak.attack_parameters.cooldown, flak.max_health = 10, 500

local pd = turret("gun-turret", "bmp-point-defense-turret", "bullet")
pd.attack_parameters.cooldown, pd.max_health = 3, 600
pd.energy_source = {type = "electric", usage_priority = "primary-input", buffer_capacity = "5MJ", input_flow_limit = "1MW"}
pd.energy_per_shot = "5kJ"

-- Batteries only fire at incoming missiles, which no entity is, so they never shoot on their own.
for name, d in pairs(require("airdefense")) do
  if d.interceptor then
    local battery = turret("rocket-turret", name, d.category)
    battery.surface_conditions = ground_only()
    battery.attack_target_mask = {"bmp-incoming-missile"}
    battery.inventory_size, battery.automated_ammo_count, battery.max_health = 2, 4, 1200
    -- (its range in tooltips and the range circle: the radius it covers, which control.lua engages within; it never
    -- fires natively, attack_target_mask)
    battery.attack_parameters.range, battery.attack_parameters.min_range = d.radius, nil
    data:extend({battery})
  end
end

local interceptor = table.deepcopy(data.raw.projectile.rocket)
interceptor.name, interceptor.acceleration = "bmp-interceptor", 0
interceptor.turning_speed_increases_exponentially_with_projectile_speed = false
interceptor.action = {type = "direct", action_delivery = {type = "instant",
  target_effects = {{type = "create-entity", entity_name = "explosion"}}}}

data:extend({{type = "trigger-target-type", name = "bmp-incoming-missile"}, flak, pd, interceptor})
-- Each battery's interceptor flies as its own rendered round (bmp-fly-<ammo>; nose up, the engine turns it to its
-- heading), the rocket plume at its tail as control.lua draws a rocket's; bmp-interceptor stays the fallback.
for _, d in pairs(require("airdefense")) do
  local body, fl = d.interceptor and S["missile-" .. d.interceptor], S["flame-rocket"]
  if body and fl then
    local len = body.height * body.scale / 32
    local flame_h = fl.height * fl.scale * len / 32
    local p = table.deepcopy(interceptor)
    p.name = "bmp-fly-" .. d.interceptor
    p.localised_name = {"item-name." .. d.interceptor}
    p.animation = {layers = {
      util.merge({body, {repeat_count = fl.frame_count, rotate_shift = true}}),
      util.merge({fl, {scale = fl.scale * len, shift = {0, len / 2 + flame_h / 2 - 0.1}, rotate_shift = true}}),
    }}
    p.shadow = util.merge({body, {draw_as_shadow = true, rotate_shift = true}})
    data:extend({p})
  end
end
-- The front cover a cold launch blows off its canister (control.lua flies it): its 16-heading spin played as frames.
for _, kind in pairs({"interceptor", "counter-rocket", "sling", "high-altitude", "exo"}) do
  local s = S["bmp-" .. kind .. "-cover"]
  if s then
    local tumble = table.deepcopy(s)
    tumble.frame_count, tumble.direction_count, tumble.shift = s.direction_count, nil, nil
    data:extend({{type = "optimized-particle", name = "bmp-cover-" .. kind, life_time = 100, fade_away_duration = 40,
      render_layer = "projectile", render_layer_when_on_ground = "lower-object", movement_modifier_when_on_ground = 0,
      pictures = {tumble}, shadows = {util.merge({tumble, {draw_as_shadow = true}})}}})
  end
end

-- Signal scanner: a radar tuned to the faint beacons of derelict bunkers. Each finished sector scan (~6 min),
-- control.lua points it at the nearest one it hasn't found yet; it also charts a little around itself like a radar.
local scanner = table.deepcopy(data.raw.radar.radar)
scanner.surface_conditions = ground_only()
scanner.name, scanner.icon, scanner.icons = "bmp-signal-scanner", nil, data.raw.item["bmp-signal-scanner"].icons
scanner.minable = {mining_time = 0.5, result = "bmp-signal-scanner"}
scanner.fast_replaceable_group, scanner.next_upgrade = nil, nil
scanner.energy_usage, scanner.energy_per_sector = "500kW", "180MJ"
scanner.max_distance_of_sector_revealed, scanner.max_distance_of_nearby_sector_revealed = 2, 1
tint_all(scanner, data.raw.item["bmp-signal-scanner"].icons[1].tint)
scanner.working_sound = {sound = takes("scanner-motor", 0), max_sounds_per_prototype = 3, use_doppler_shift = false}
data:extend({scanner})


local blast = require("blast")

-- Main wreck (a whole airframe hitting the ground) and scattered debris.
-- The big one borrows the medium crash-site wreck's look (that one is a container, so not reused directly).
-- A ruin's own rendered icon (tools/sprites.py), if it has one.
local function own_icon(name)
  return require("prototypes.sprites").icons[name] and
    {{icon = "__ballistic-missile-program__/graphics/icons/" .. name .. ".png", icon_size = 64}}
end
local function wreck(name, look, wreckage)
  local w = table.deepcopy(data.raw["simple-entity-with-owner"]["crash-site-spaceship-wreck-small-1"])
  w.name, w.localised_name, w.hidden = name, nil, false
  w.icon, w.icons = nil, own_icon(name) or data.raw.item["bmp-missile-wreckage"].icons
  w.minable = {mining_time = 1.5, result = "bmp-missile-wreckage", count = wreckage}
  if look then
    w.picture, w.pictures, w.integration_patch = table.deepcopy(look.picture), nil, table.deepcopy(look.integration_patch)
    w.collision_box, w.selection_box = table.deepcopy(look.collision_box), table.deepcopy(look.selection_box)
  end
  return w
end
-- Derelict munitions bunker: placed across the map by control.lua, mined for old missiles.
local bunker = wreck("bmp-munitions-bunker", data.raw.container["crash-site-spaceship-wreck-big-1"], 1)
bunker.icon, bunker.icons = nil, own_icon("bmp-munitions-bunker") or {{icon = "__base__/graphics/icons/crash-site-spaceship-wreck-big-1.png", tint = {0.7, 0.8, 0.6}}}
bunker.minable = {mining_time = 10, results = {
  {type = "item", name = "bmp-imported-srbm", amount_min = 1, amount_max = 3},
  {type = "item", name = "steel-plate", amount_min = 10, amount_max = 20},
}}
bunker.max_health, bunker.map_color, bunker.flags = 1500, {r = 0.9, g = 0.35, b = 0.1}, {"placeable-neutral", "not-flammable"}
bunker.resistances = {{type = "fire", percent = 100}, {type = "explosion", percent = 50}}

-- Derelict missile silo: very rare, far out, holding one MRBM.
local silo = wreck("bmp-missile-silo", data.raw.container["crash-site-spaceship-wreck-big-2"], 1)
silo.icon, silo.icons = nil, own_icon("bmp-missile-silo") or {{icon = "__base__/graphics/icons/crash-site-spaceship-wreck-big-2.png", tint = {0.75, 0.6, 0.8}}}
silo.minable = {mining_time = 20, results = {
  {type = "item", name = "bmp-derelict-mrbm", amount = 1},
  {type = "item", name = "steel-plate", amount_min = 30, amount_max = 50},
  {type = "item", name = "low-density-structure", amount_min = 2, amount_max = 5},
}}
silo.max_health, silo.map_color, silo.flags = 3000, {r = 0.75, g = 0.2, b = 0.85}, {"placeable-neutral", "not-flammable"}
silo.resistances = {{type = "fire", percent = 100}, {type = "explosion", percent = 60}}

data:extend({
  wreck("bmp-missile-wreck", data.raw.container["crash-site-spaceship-wreck-medium-1"], 3),
  wreck("bmp-missile-debris", nil, 1),
  bunker,
  silo,
})

local DAMAGE_MULT = settings.startup["bmp-blast-damage-multiplier"].value
-- mask: only what carries these trigger target types, e.g. {"ground-unit"}: people, vehicles and biters, not buildings.
local function area(radius, damages, mask)
  local e = {}
  for _, d in pairs(damages) do e[#e + 1] = {type = "damage", damage = {amount = d[1] * DAMAGE_MULT, type = d[2]}} end
  return {type = "nested-result", action = {type = "area", radius = radius, trigger_target_mask = mask,
    action_delivery = {type = "instant", target_effects = e}}}
end

local function direct(effects)
  return {type = "direct", action_delivery = {type = "instant", target_effects = effects}}
end

local function scatter(projectile, count, distance)
  return {type = "nested-result", action = {type = "cluster", cluster_count = count, distance = distance,
    distance_deviation = distance * 0.6, action_delivery = {type = "projectile", projectile = projectile,
      starting_speed = 0.3, starting_speed_deviation = 0.3}}}
end

-- Dust kicked up by an impact; it lingers and drifts with the wind.
local function smoke(name, tint, duration, end_scale)
  local s = table.deepcopy(data.raw["trivial-smoke"]["artillery-smoke"])
  s.name, s.duration, s.fade_away_duration = name, duration, duration / 2
  s.start_scale, s.end_scale, s.spread_duration = 0.8, end_scale, duration / 3
  s.affected_by_wind, s.movement_slow_down_factor, s.render_layer = true, 0.97, "smoke"
  s.cyclic = true -- otherwise it vanishes when the animation ends (~2 s), whatever the duration
  s.animation.tint = tint
  return s
end
data:extend({
  smoke("bmp-dust-cloud", {0.62, 0.5, 0.36, 1}, 60 * 12, 5),
})

-- Sound travels at 343 m/s (1 tile = 1 m), so warhead explosions are silent where they happen: control.lua plays
-- the boom to each player when the sound reaches them, picked by distance and charge size (bmp-boom-<mass> trigger).
-- The sounds control.lua plays (takes(), above): name = number of takes.
local SOUNDS = {["boom-near-small"] = 2, ["boom-near-large"] = 4, ["boom-near-huge"] = 5, ["boom-mid"] = 4, ["boom-far"] = 4,
  ["launch-near"] = 4, ["launch-far"] = 4, ["launch-silo"] = 2, ["launch-solid"] = 4, ["launch-mrbm"] = 2,
  ["rocket-whoosh"] = 2, ["interceptor-launch"] = 2, ["interceptor-launch-heavy"] = 4, ["flyby-missile"] = 3,
  ["flyby-rocket"] = 3, ["flyby-supersonic"] = 2, ["flak-burst"] = 8, ["hydraulics"] = 2, ["hydraulics-end"] = 2,
  ["sonic-crack"] = 2, ["debris"] = 4, ["silo-doors"] = 0, ["ciws-spindown"] = 0, ["cover-pop"] = 8}
-- (steady: the workshop cycle, the deploy pump and the point defense's firing loops and their spin-ups, which
-- control.lua times to their length; the incoming-missile alarm, an air raid siren)
local STEADY = {["workshop-cycle"] = 2, ["hydraulics-loop"] = 2, ["alarm-incoming"] = 4}
for k = 1, 4 do STEADY["ciws-loop-" .. k], STEADY["ciws-spinup-" .. k] = 0, 0 end
for name, count in pairs(SOUNDS) do
  data:extend({util.merge({{type = "sound", name = "bmp-" .. name, category = "explosion"}, takes(name, count)})})
end
for name, count in pairs(STEADY) do
  data:extend({util.merge({{type = "sound", name = "bmp-" .. name, category = name == "workshop-cycle" and "game-effect"
    or name == "alarm-incoming" and "alert" or "explosion"}, takes(name, count, true)})})
end
local function boom(mass) return {type = "script", effect_id = "bmp-boom-" .. math.floor(mass)} end

local function dust(radius, count, speed)
  return {type = "create-trivial-smoke", smoke_name = "bmp-dust-cloud", initial_height = 0, speed_from_center = speed,
    speed_from_center_deviation = speed * 0.5, offset_deviation = {{-radius, -radius}, {radius, radius}},
    max_radius = radius, repeat_count = count}
end

-- The flash of the blast on the player's screen (camera-effect brightens the view: the vanilla nuke uses 6, a
-- whiteout, which would hide the fireball of any lesser charge).
local function shake(strength)
  return {type = "camera-effect", duration = 8, ease_in_duration = 2, ease_out_duration = 30, strength = strength / 3,
    full_strength_max_distance = 60, max_distance = 400}
end

-- Crater, blast rings, fireball and smoke for a charge of `mass` kg.
-- Small charges (rocket warheads, fired 40 at a time) get lighter effects to keep salvos cheap to simulate.
local FXP = require("prototypes.explosions")

-- Crater, blast rings, fireball and smoke for a charge of `mass` kg. kind: "he" or "thermobaric" (fx_mass: the
-- fuel-air charge itself, while `mass` is the HE it blasts like). With the sim sprites (prototypes/explosions.lua)
-- the look is theirs.
-- Small charges (rocket warheads, fired 40 at a time) get lighter effects to keep salvos cheap to simulate.
local function explosion(mass, extra, kind, fx_mass)
  local b = blast(mass)
  local small = mass < 100
  local function od(r) return {{-r, -r}, {r, r}} end
  local e = {
    boom(mass), -- (first: control.lua notes what blast walls shield before the damage lands)
    {type = "destroy-cliffs", radius = b.crater},
    {type = "destroy-decoratives", radius = b.severe, include_soft_decoratives = true, include_decals = true},
    area(b.severe, {{3000, "explosion"}, {1000, "physical"}}),
    area(b.heavy, {{230, "explosion"}}),
    area(b.light, {{60, "explosion"}}),
    scatter("bmp-burning-debris", small and 2 or math.max(4, math.floor(mass ^ (1 / 3))), b.severe * 0.8),
    shake(math.min(8, mass ^ (1 / 3) * 0.6)),
    {type = "show-explosion-on-chart", scale = b.severe / 32},
  }
  local look = FXP.effects(fx_mass or mass, kind or "he")
  for _, x in pairs(look) do e[#e + 1] = x end
  if not small then
    e[#e + 1] = {type = "create-entity", entity_name = "nuclear-smouldering-smoke-source", repeat_count = 3,
      offset_deviation = od(b.crater), tile_collision_mask = {layers = {water_tile = true}}}
  end
  for _, x in pairs(extra or {}) do e[#e + 1] = x end
  return e
end

local function grenade(name, effects, look)
  for _, x in pairs(look or {}) do effects[#effects + 1] = x end
  local p = table.deepcopy(data.raw.projectile.grenade)
  p.name, p.action, p.final_action = name, direct(effects), nil
  if name:find("^bmp%-bomblet%-") then p.acceleration = 0 end -- (control.lua times their fall from the burst)
  -- A bomblet falls as its own item render (the 64 px icon, ~0.45 tiles long) instead of vanilla's grenade.
  local item = "bmp-" .. (name:match("^bmp%-bomblet%-(%a+)$") or "") .. "-bomblet"
  if own_icon(item) then
    local pic = {filename = "__ballistic-missile-program__/graphics/icons/" .. item .. ".png", size = 64, scale = 0.25}
    p.animation, p.shadow = pic, util.merge({pic, {draw_as_shadow = true}})
  end
  return p
end

-- A frag bomblet carries its share of the warhead (300-800 kg in 3-10 bomblets: ~85 kg each). Fragments make it
-- deadly to people, vehicles and biters over a wide area, but against buildings it is weaker than the same weight of
-- unitary HE: only what it lands next to is wrecked.
local FRAG = blast(85)  -- crater 2.2, severe 11.9, heavy 19.8 tiles
data:extend({
  grenade("bmp-bomblet-frag", {
    boom(85), -- (first, as in explosion())
    area(FRAG.crater * 2, {{800, "explosion"}}),
    area(FRAG.severe * 0.6, {{250, "physical"}}),
    area(FRAG.severe, {{400, "physical"}}, {"ground-unit"}),
    area(FRAG.heavy, {{80, "physical"}}, {"ground-unit"}),
  }, FXP.frag_bomblet()),
  grenade("bmp-bomblet-incendiary", {
    area(4, {{150, "fire"}}),
    scatter("bmp-burning-debris", 3, 4),
    boom(5),
  }, FXP.incendiary_bomblet()),
  -- Burning propellant and airframe fragments.
  grenade("bmp-burning-debris", {
    area(2.5, {{80, "physical"}, {60, "explosion"}}),
    {type = "create-fire", entity_name = "fire-flame", initial_ground_flame_count = 3},
    {type = "create-entity", entity_name = "explosion"},
  }),
  grenade("bmp-falling-debris", {
    {type = "script", effect_id = "bmp-impact-debris"},
    area(3, {{200, "physical"}, {100, "explosion"}}),
    {type = "create-fire", entity_name = "fire-flame", initial_ground_flame_count = 4},
    {type = "create-entity", entity_name = "medium-explosion"},
    {type = "create-entity", entity_name = "small-scorchmark-tintable", check_buildability = true},
  }),
})

-- An unexploded missile still hits at several times the speed of sound: crater, shockwave, dust, wreck.
local function kinetic(mass, effect_id)
  local r = 1.5 + mass / 400
  local k = math.min(1, (mass / 500) ^ (1 / 3))
  return {
    boom(mass * 0.12), -- (first, as in explosion())
    {type = "script", effect_id = effect_id},
    {type = "set-tile", tile_name = "nuclear-ground", radius = r, apply_projection = true,
      tile_collision_mask = {layers = {water_tile = true, empty_space = true}}},
    {type = "destroy-cliffs", radius = r},
    area(r + 1.5, {{2000 * k, "physical"}}),
    area(r * 3, {{200 * k, "physical"}}),
    -- (the boom up top: half a ton at ~1 km/s carries the energy of roughly 60 kg of TNT)
    -- no fire: the rendered ejecta and dust of an inert impact (EmberGen, prototypes/explosions.lua kinetic takes)
    FXP.kinetic(mass),
    {type = "create-entity", entity_name = "big-scorchmark-tintable", check_buildability = true},
    dust(r * 2.5, 25, 0.15),
    scatter("bmp-falling-debris", 3, 8),
    shake(3),
    {type = "show-explosion-on-chart", scale = r / 32},
  }
end

-- Rocket impacts use their own id: no sensor telemetry, no wrecks (rockets teach little about missiles).
local function impact_id(m, kind)
  return m.salvo and "bmp-impact-rocket" or "bmp-impact-" .. kind
end

local function hit_effects(w, m)
  local id = impact_id(m, "hit")
  if w.kind == "he" then
    return direct(explosion(w.mass, {{type = "script", effect_id = id}}))
  elseif w.kind == "thermobaric" then
    -- Fuel-air: the blast of several times its weight in HE, a fire-damage pulse through the cloud, and burning ground.
    local r = blast(w.mass * w.blast_mult).heavy
    return direct(explosion(w.mass * w.blast_mult, {
      {type = "script", effect_id = id},
      area(r, {{120, "fire"}}),
      {type = "create-fire", entity_name = "fire-flame", initial_ground_flame_count = 6},
      scatter("bmp-burning-debris", 4, r * 0.6),
    }, settings.startup["bmp-rocket-artillery"].value and "thermobaric" or nil, w.mass)) -- (only rockets carry it)
  elseif w.kind == "kinetic" then
    return direct(kinetic(w.mass, id))
  end
  -- A cluster: control.lua opens the dispenser high over the aim point a little before the round gets there (the
  -- burst where the round is, the bomblets falling out of it in a ripple); this is what happens at the aim point then.
  local spread = 3 + w.count * 0.8
  return direct({
    {type = "script", effect_id = id},
    shake(2),
    {type = "show-explosion-on-chart", scale = spread / 32},
  })
end

-- Failures, sized per family. Pad explosion: the propellant going up at once. Breakup: the airframe and
-- leftover propellant come down as a fireball plus burning fragments. Dud: still hits at supersonic speed.
local function failure_effects(m)
  return {
    pad = explosion(m.pad_mass),
    breakup = explosion(m.breakup_mass, {
      {type = "script", effect_id = impact_id(m, "breakup")},
      m.salvo and scatter("bmp-burning-debris", 2, 5) or scatter("bmp-falling-debris", 8, 25),
    }),
    dud = kinetic(m.salvo and math.max(60, warheads[m.builtin].mass) or 500, impact_id(m, "dud")),
  }
end

-- look: the sprite it wears (nose up; the engine turns it along the flight path).
local function projectile(name, action, look, final)
  local p = table.deepcopy(data.raw["artillery-projectile"]["artillery-projectile"])
  p.name, p.action, p.localised_name = name, action, {"entity-name.bmp-missile-projectile"}
  p.picture, p.shadow = S[look], nil -- (it lives one tick, at the impact: a shadow would never be seen)
  if not final then p.final_action = nil end
  return p
end

-- Projectiles are per round, so each flies in its own paint: bmp-fly-<item>-<kind>. Failures (pad, breakup, dud)
-- once per item; a hit per warhead the item can carry, wearing that warhead's nose paint; and for a MIRV bus,
-- "rv-<warhead>": its reentry vehicles, which land as their own warhead.
for item, m in pairs(missiles) do
  local function look(w) return "missile-" .. item .. (m.builtin and "" or "+" .. w) end
  for kind, effects in pairs(failure_effects(m)) do
    data:extend({projectile("bmp-fly-" .. item .. "-" .. kind, direct(effects), look("bmp-warhead-he-500"))})
  end
  for name, w in pairs(warheads) do
    local fits = m.builtin == name
      or not m.builtin and not w.builtin_only and w.mass <= m.max_warhead and (not w.icbm_only or m.projectile == "icbm")
    if fits and w.kind == "mirv" then
      data:extend({projectile("bmp-fly-" .. item .. "-rv-" .. w.rv, hit_effects(warheads[w.rv], m), look(name), true)})
    elseif fits then
      data:extend({projectile("bmp-fly-" .. item .. "-hit-" .. name, hit_effects(w, m), look(name), true)})
    end
  end
end

-- A warhead plant's cook-off (control.lua): the HE it holds goes up as one blast, the HE warheads' own blast at
-- the nearest weight (bmp-cookoff-<kg>: the rockets' small ones too); its bomblets go off as bomblets.
for name, w in pairs(warheads) do
  if w.kind == "he" then
    local p = grenade("bmp-cookoff-" .. w.mass, explosion(w.mass))
    p.localised_name = {"item-name." .. name}
    data:extend({p})
  end
end

-- Sprites control.lua draws itself: every round (lying on the erector, raised, in flight; and standing, with its
-- shadow), the erector arms, the ICBM silo's two door halves, and the silo collar's near side that stands in front
-- of a rising ICBM.
for name, def in pairs(S) do
  if (name:find("^missile%-") or name:find("^erector%-") or name:find("^silo%-door") or name:find("%-front$") or name == "glare")
    and (not name:find("%-shadow$") or name:find("%-standing%-shadow$")) and not name:find("%-standing%-s%d+$") then
    local sprite = table.deepcopy(def)
    sprite.type, sprite.name = "sprite", "bmp-" .. name
    data:extend({sprite})
  end
end
-- An ICBM climbing out of the silo is drawn in SILO_SLICES strips of its standing picture (control.lua SLICES, keep
-- them equal), each shown once the collar can hide what of it is still in the shaft: sprites.py cuts 4, which popped
-- in a quarter of the missile at a time with dark shaft between; 29 strips of 17 px are a quarter
-- tile each.
local SILO_SLICES = 29
for name, def in pairs(S) do
  if name:find("%-standing$") and S[name .. "-s1"] then
    local h = math.floor(def.height / SILO_SLICES)
    for i = 1, SILO_SLICES do
      data:extend({{type = "sprite", name = "bmp-" .. name .. "-s" .. i, filename = def.filename, x = 0, y = (i - 1) * h,
        width = def.width, height = i < SILO_SLICES and h or def.height - (SILO_SLICES - 1) * h, scale = def.scale}})
    end
  end
end

-- The exhaust plume per propellant (tools/sprites.py paints them: smoke under an additive glow), launch smoke and
-- propellant vapour.
for _, kind in pairs({"liquid", "solid", "icbm", "rocket"}) do
  data:extend({{type = "animation", name = "bmp-flame-" .. kind,
    layers = {table.deepcopy(S["flame-" .. kind .. "-smoke"]), table.deepcopy(S["flame-" .. kind])}}})
end
data:extend({
  smoke("bmp-ignition-puff", {0.40, 0.33, 0.26, 0.55}, 42, 1.3),
  smoke("bmp-launch-smoke", {0.8, 0.78, 0.74, 0.9}, 60 * 13, 10),
  smoke("bmp-launch-dark", {0.34, 0.31, 0.28, 0.85}, 60 * 9, 7),
  smoke("bmp-trail-smoke", {0.75, 0.74, 0.72, 0.7}, 60 * 4, 3),
  smoke("bmp-vapour", {0.9, 0.93, 0.96, 0.5}, 60 * 3, 2.5),
})
-- Missile and rocket trails (EmberGen puffs, tools/trailsprites.py): dropped along a flight while the engine burns
-- (control.lua trail); each is born thin at the nozzle and swells as it ages, so the trail tapers from the flame
-- back, and hangs like a contrail for the "Missile trail lifetime" setting, fading over its last part. Texture side
-- in tiles at full size: the puff's EmberGen frame.
local TRAIL = math.floor(settings.startup["bmp-trail-seconds"].value * 60)
-- Two tiers (control.lua trail), for trails of 6 s or more: the puff dropped every 0.8 tiles (bmp-trail-<kind>) lives
-- CORE ticks, fading out from birth, while at every Nth of them a long-lived puff (bmp-trail-<kind>-long, its texture
-- N puffs stacked: tools/trailsprites.py) fades in over the same CORE ticks and hangs for the whole trail: the same
-- density everywhere, at about half the smoke alive. For puffs made late, when a view reaches a stretch of trail
-- nobody saw being laid (control.lua backfill), a copy of each as it is n * AGE_STEP ticks after birth:
-- bmp-trail-<kind>[-long]-a<n> (its size, its fade, its place in the animation, its time left).
-- control.lua works out CORE and AGE_STEP the same way.
local CORE = TRAIL >= 360 and 180 or TRAIL
local AGE_STEP = math.max(30, math.ceil(TRAIL / 30))
local SPREAD, FRAMES, SPEED = 240, 30, 0.05
local CYCLE = {} -- forward-then-backward, as the engine plays it
for f = 1, FRAMES do CYCLE[#CYCLE + 1] = f end
for f = FRAMES - 1, 2, -1 do CYCLE[#CYCLE + 1] = f end
-- (start 0.2, full size after the 4 s spread: smaller and slower left strings of beads; the liquid puff is thinnest)
-- Opacity per propellant (the liquid puff is the thinnest); tints are premultiplied, so a see-through smoke takes
-- {a, a, a, a} ({1, 1, 1, a} drew almost additively: glowing white bars).
-- One puff prototype, as it is `age` ticks after birth: it lives `life`, fades in over `fade_in` from birth and out
-- over the last `fade` ticks (already part way through either: it starts that far along).
local function trail_puff(name, file, tiles, alpha, life, fade_in, fade, age)
  local left = life - age
  local k = alpha * math.min(1, left / fade) -- already fading out: as faint as it would be by now
  local anim = {filename = "__ballistic-missile-program__/graphics/trail/" .. file .. ".png", width = 128,
    height = 128, line_length = 6, frame_count = FRAMES, animation_speed = SPEED, scale = tiles * 32 / 128,
    run_mode = "forward-then-backward", flags = {"smoke"}}  -- (looping back would jump thin -> dense)
  if age > 0 then
    local shift = math.floor(age * SPEED) % #CYCLE
    anim.run_mode, anim.frame_sequence = "forward", {}
    for i = 1, #CYCLE do anim.frame_sequence[i] = CYCLE[(i - 1 + shift) % #CYCLE + 1] end
  end
  -- (a copy part way through its fade-in starts it again over what is left: a little faint for a moment)
  return {type = "trivial-smoke", name = name, duration = left, fade_in_duration = math.max(0, fade_in - age),
    fade_away_duration = math.min(fade, left), spread_duration = math.max(1, SPREAD - age),
    start_scale = 0.2 + 0.8 * math.min(1, age / SPREAD), end_scale = 1, color = {k, k, k, k}, cyclic = true,
    affected_by_wind = true, movement_slow_down_factor = 0.98, render_layer = "higher-object-above", animation = anim}
end
for kind, t in pairs({liquid = {12, 0.85}, solid = {12, 0.5}, icbm = {14, 0.5}, rocket = {8, 0.65}}) do
  -- {name, texture, tint, life, fade in, fade out}
  local tex = "trail-" .. (kind == "icbm" and "solid" or kind) -- (the ICBM borrows the solid motor's puff for now)
  local tiers = {{"bmp-trail-" .. kind, tex, t[2], TRAIL, 6, math.floor(TRAIL * 0.45)}}
  if CORE < TRAIL then
    tiers = {{"bmp-trail-" .. kind, tex, t[2], CORE, 6, CORE - 6},
      {"bmp-trail-" .. kind .. "-long", tex .. "-long", 1, TRAIL, CORE, math.floor(TRAIL * 0.45)}}
  end
  for _, tier in pairs(tiers) do
    local n = 0
    while n * AGE_STEP < tier[4] do
      data:extend({trail_puff(tier[1] .. (n > 0 and "-a" .. n or ""), tier[2], t[1], tier[3], tier[4], tier[5], tier[6],
        n * AGE_STEP)})
      n = n + 1
    end
  end
end

-- ===== Custom art for everything else (tools/blender/render.py, slice 2) =====
-- Vehicles use separate chassis, transport loads and deploy overlays. Turning buildings use a stationary base and
-- a rotating head. Apply those layers when packed art is available.
local nothing = {filename = "__core__/graphics/empty.png", width = 1, height = 1}
-- A startup setting that turns a part of the mod off (its technologies hidden) also leaves its art unloaded: the
-- rocket trucks keep the tinted vanilla car, the air-defense turrets the vanilla turrets they are made from (both
-- loaded by the base game anyway). control.lua then draws no deploy or rack frames for those trucks.
local ROCKETS, AD = settings.startup["bmp-rocket-artillery"].value, settings.startup["bmp-air-defense"].value
local function truck_animation(key, name, shadow)
  local sheet = table.deepcopy(S[key])
  sheet.type, sheet.name, sheet.frame_count = "animation", name, sheet.direction_count * sheet.frame_count
  sheet.direction_count, sheet.step0, sheet.overlay, sheet.apply_projection, sheet.repeat_count = nil, nil, nil, nil, nil
  if shadow then sheet.draw_as_shadow, sheet.tint = nil, {0, 0, 0, 0.5} end
  data:extend({sheet})
end

for name, t in pairs(require("trucks")) do
  local car, launcher = data.raw.car[name], data.raw["assembling-machine"][t.launcher]
  local art = ROCKETS or not t.rack
  if S[name] and art then
    -- Two frames a heading: the wheels roll as it drives.
    local body, shadow = table.deepcopy(S[name]), table.deepcopy(S[name .. "-shadow"])
    body.animation_speed, body.max_advance = 8, 0.2
    if shadow then shadow.animation_speed, shadow.max_advance = 8, 0.2 end
    local layers = {body, shadow}
    if S[name .. "-load"] then
      for _, suffix in ipairs({"-load", "-load-shadow"}) do
        local load = table.deepcopy(S[name .. suffix])
        load.repeat_count, load.animation_speed, load.max_advance = body.frame_count, 8, 0.2
        layers[#layers + 1] = load
      end
    end
    car.animation = {layers = layers}
    car.turret_animation, car.light_animation = nil, nil
    -- As long as it looks; a long truck turns slowly.
    local half = t.long * 0.42
    car.collision_box, car.selection_box = {{-0.75, -half}, {0.75, half}}, {{-0.9, -half - 0.2}, {0.9, half + 0.2}}
    car.rotation_speed = car.rotation_speed * 3.3 / t.long
  end
  if S[t.launcher] and art then
    -- A deployed truck stays on the heading it was parked at, so the launcher entity itself draws nothing:
    -- control.lua draws this animation's frame for that heading and deploy step over it (heading-major: heading
    -- * frames + step), and a rocket truck's rack (bmp-<kind>-rack: direction * states + state) over that.
    -- A sheet over 255 frames comes in parts by heading (sprites.py): bmp-<key>-part<p>.
    for _, key in pairs({t.launcher, (t.launcher:gsub("%-launcher$", "-rack"))}) do
      local keys = {key}
      if S[key] and S[key].parts then
        keys = {}
        for p = 1, S[key].parts do keys[p] = key .. "-part" .. p end
      end
      for _, k in pairs(keys) do
        if S[k] then
          truck_animation(k, "bmp-" .. k)
        end
      end
    end
    -- The deployed chassis uses the same sprite and origin as the drivable truck.
    local first = S[t.launcher].overlay or S[t.launcher].step0
    if first then
      truck_animation(first, "bmp-" .. first .. "-drive")
      if S[t.launcher].overlay then
        truck_animation(first .. "-shadow", "bmp-" .. first .. "-ground-shadow", true)
      end
    end
    launcher.graphics_set = {animation = {layers = {nothing}}}
    launcher.selection_box = {{-1.3, -1.3}, {1.3, 1.3}}
  end
end
for name in pairs(require("airdefense")) do
  local t = data.raw["ammo-turret"][name]
  if S[name] and AD then
    local anim = {layers = {S[name], S[name .. "-shadow"]}}
    for _, k in pairs({"folded_animation", "preparing_animation", "prepared_animation", "attacking_animation",
      "folding_animation"}) do
      t[k] = anim
    end
    for _, k in pairs({"starting_attack_animation", "ending_attack_animation", "energy_glow_animation", "integration",
      "water_reflection"}) do
      t[k] = nil
    end
    local base = name .. "-base"
    t.graphics_set = S[base] and {base_visualisation = {animation = plain(base)}} or {}
  end
end
-- None of these chart the map or share signals like a radar: the type is only for power, the sweep and (the
-- scanner) the scan timer. control.lua does what they find.
-- Turning speed (turns a tick; vanilla's radar 0.01, a turn in 1.7 s): big search sets turn slowly.
local TURN = {["bmp-signal-scanner"] = 0.005, ["bmp-early-warning-radar"] = 0.003, ["bmp-early-warning-aesa"] = 0.002}
for _, name in pairs({"bmp-signal-scanner", "bmp-early-warning-radar", "bmp-early-warning-aesa"}) do
  local r = data.raw.radar[name]
  r.max_distance_of_sector_revealed, r.max_distance_of_nearby_sector_revealed, r.connects_to_other_radars = 0, 0, false
  r.rotation_speed = TURN[name]
  if S[name] then
    r.pictures, r.water_reflection = {layers = {S[name], S[name .. "-shadow"]}}, nil
    -- RotatedSprite requires its layers to have equal direction counts. Integration is a single sprite.
    if S[name .. "-base"] then r.integration_patch = plain(name .. "-base") end
  end
end
-- The workshop is a 5x5 hangar. Working, its crane travels out and back (the sheet holds both ways), the welding arc flickers and its lamps
-- blink; idle, it stands still.
local shop = data.raw["assembling-machine"]["bmp-re-workshop"]
if S["bmp-re-workshop"] then
  local layers = {}
  for i, key in pairs({"bmp-re-workshop", "bmp-re-workshop-shadow", "bmp-re-workshop-lights"}) do
    local l = table.deepcopy(S[key])
    l.animation_speed = 0.1
    if not l.frame_count then l.repeat_count = S["bmp-re-workshop"].frame_count end
    layers[i] = l
  end
  -- The building itself stands at rest (frame 3: the seam cold, the arc out). While it works, control.lua draws
  -- the cycle over it a step every 0.2 s, in step with the cycle's sound (bmp-workshop-body and -lights).
  local rest = table.deepcopy(layers[1])
  rest.frame_sequence = {3}
  shop.graphics_set = {animation = {layers = {rest, table.deepcopy(S["bmp-re-workshop-shadow"])}}}
  -- The cycle: 8 phases (the crane runs in, the arm swings over, it welds, the arc goes out and the seam cools),
  -- each held SHOP_STEPS steps of 0.2 s (control.lua plays it at a step per 12 ticks; SHOP_CYCLE = their sum).
  local SHOP_STEPS = {4, 4, 3, 2, 5, 5, 5, 7}
  local seq = {}
  for frame, steps in ipairs(SHOP_STEPS) do
    for _ = 1, steps do seq[#seq + 1] = frame end
  end
  for _, part in pairs({"", "-lights"}) do
    local a = table.deepcopy(S["bmp-re-workshop" .. part])
    a.type, a.name = "animation", part == "" and "bmp-workshop-body" or "bmp-workshop-lights"
    if part == "" then a.frame_sequence = seq end
    data:extend({a})
  end
  shop.collision_box, shop.selection_box = {{-2.3, -2.3}, {2.3, 2.3}}, {{-2.5, -2.5}, {2.5, 2.5}}
  shop.fluid_boxes, shop.fluid_boxes_off_when_no_fluid_recipe, shop.circuit_connector = nil, nil, nil
end
-- Derelicts at their real size: the bunker's doorway is taller than the player. Boxes (tiles from the origin) follow
-- the models: the bunker's earth berm runs 4.4 tiles back and 4.8 to each side; its headwall stands 2.4 in front.
local sizes = {["bmp-munitions-bunker"] = {{-4.8, -4.4}, {4.8, 2.4}}, ["bmp-missile-silo"] = {{-3.4, -3.4}, {3.4, 3.4}}}
for _, name in pairs({"bmp-munitions-bunker", "bmp-missile-silo", "bmp-missile-wreck", "bmp-missile-debris"}) do
  local e = data.raw["simple-entity-with-owner"][name]
  if S[name] then
    e.picture, e.pictures, e.integration_patch = plain(name), nil, nil
    local b = sizes[name]
    if b then
      e.collision_box, e.selection_box = b, {{b[1][1] - 0.2, b[1][2] - 0.2}, {b[2][1] + 0.2, b[2][2] + 0.2}}
    end
  end
end

-- Blast walls and the blast door (control.lua: what stands just behind one takes less of a blast). A blast that wrecks
-- buildings outright wrecks them too (1500 health, 60% explosion resistance), so they stop near misses, not direct hits.
-- The vanilla connections select a precast segment. Doors use their neighbours' orientation to select jambs.
local function darken(t)
  if type(t) ~= "table" then return end
  if (t.filename or t.filenames) and not t.draw_as_shadow then t.tint = {0.5, 0.5, 0.55} end
  for _, v in pairs(t) do darken(v) end
end
local TOUGH = {{type = "explosion", percent = 60}, {type = "physical", decrease = 10, percent = 50},
  {type = "impact", decrease = 45, percent = 60}, {type = "fire", percent = 100}, {type = "acid", decrease = 20, percent = 70}}
local bwall = table.deepcopy(data.raw.wall["stone-wall"])
bwall.name, bwall.icon, bwall.icons = "bmp-blast-wall", nil, data.raw.item["bmp-blast-wall"].icons
bwall.minable.result, bwall.max_health, bwall.resistances = "bmp-blast-wall", 1500, TOUGH
if S["bmp-blast-wall-single-1"] then
  for _, part in ipairs({"single", "straight_vertical", "straight_horizontal", "corner_right_down", "corner_left_down",
    "t_up", "ending_right", "ending_left", "filling"}) do
    local variations = {}
    for i = 1, 3 do variations[i] = plain("bmp-blast-wall-" .. part .. "-" .. i) end
    bwall.pictures[part] = variations
  end
  bwall.pictures.gate_connection_patch = {north = nothing, east = nothing, south = nothing, west = nothing}
else
  darken(bwall.pictures)
end
local bdoor = table.deepcopy(data.raw.gate.gate)
bdoor.name, bdoor.icon, bdoor.icons = "bmp-blast-door", nil, data.raw.item["bmp-blast-door"].icons
bdoor.minable.result, bdoor.max_health, bdoor.resistances = "bmp-blast-door", 1500, TOUGH
bdoor.opening_speed = bdoor.opening_speed / 2 -- (a heavy door)
bdoor.opening_sound = util.merge({takes("blast-door-open", 2), {aggregation = {max_count = 3, remove = true}}})
bdoor.closing_sound = util.merge({takes("blast-door-close", 2), {aggregation = {max_count = 3, remove = true}}})
for _, k in pairs({"vertical_animation", "horizontal_animation", "vertical_rail_animation_left", "vertical_rail_animation_right",
  "horizontal_rail_animation_left", "horizontal_rail_animation_right", "vertical_rail_base", "horizontal_rail_base", "wall_patch"}) do
  if S["bmp-blast-door-h0"] then bdoor[k] = nothing else darken(bdoor[k]) end
end
if S["bmp-blast-door-h0"] then
  -- The game draws the plain door itself (no end posts), opening with the gate: the cursor shows it, turned with R,
  -- and so do ghosts. blast-door-art.lua adds the end posts where a door meets no other door, and the shadow
  -- (otherwise there is no preview, and R doesn't show the door turned).
  bdoor.horizontal_animation = table.deepcopy(S["bmp-blast-door-h0"])
  bdoor.vertical_animation = table.deepcopy(S["bmp-blast-door-v0"])
  for name, sprite in pairs(require("prototypes.blast-door-caps")) do -- (tools/doorcaps.py)
    data:extend({util.merge({sprite, {type = "sprite", name = name}})})
  end
  for _, axis in ipairs({"h", "v"}) do
    for i = 0, 3 do
      local shadow = table.deepcopy(S["bmp-blast-door-" .. axis .. i .. "-shadow"])
      shadow.type, shadow.name, shadow.draw_as_shadow = "sprite", "bmp-blast-door-" .. axis .. i .. "-shadow", nil
      data:extend({shadow})
    end
  end
end
data:extend({bwall, bdoor})

local function use_remnant(entity, template, variations)
  local key = "remnants-" .. entity.name
  local animation = S[key]
  if variations then
    animation = {}
    for i = 1, variations do
      local sheet = S[key .. "-v" .. i]
      if not sheet then return end
      animation[i] = sheet
    end
  elseif not animation then
    return
  end

  local corpse = table.deepcopy(data.raw.corpse[template])
  corpse.name = entity.name .. "-remnants"
  corpse.localised_name = {"remnant-name", entity.localised_name or {"entity-name." .. entity.name}}
  corpse.animation = table.deepcopy(animation)
  local box = entity.selection_box or corpse.selection_box
  corpse.selection_box = table.deepcopy(box)
  local lo, hi = box.left_top or box[1], box.right_bottom or box[2]
  corpse.tile_width = math.max(1, math.ceil((hi.x or hi[1]) - (lo.x or lo[1])))
  corpse.tile_height = math.max(1, math.ceil((hi.y or hi[2]) - (lo.y or lo[2])))
  if corpse.collision_box then corpse.collision_box = table.deepcopy(entity.collision_box) end
  data:extend({corpse})
  entity.corpse = corpse.name
end

use_remnant(pad, "oil-refinery-remnants")
use_remnant(heavy, "oil-refinery-remnants")
use_remnant(icbm, "rocket-silo-remnants")
use_remnant(lab, "lab-remnants")
use_remnant(teardown, "assembling-machine-3-remnants")
use_remnant(plant, "chemical-plant-remnants")
use_remnant(shop, "assembling-machine-3-remnants")
for _, name in ipairs({"bmp-ground-station", "bmp-test-sensor"}) do
  use_remnant(data.raw.container[name], "radar-remnants")
end
for name in pairs(TURN) do use_remnant(data.raw.radar[name], "radar-remnants") end
for name, definition in pairs(require("airdefense")) do
  use_remnant(data.raw["ammo-turret"][name],
    definition.interceptor and "artillery-turret-remnants" or "gun-turret-remnants")
end
use_remnant(bwall, "wall-remnants", 4)
use_remnant(bdoor, "gate-remnants", 3)
for name, truck in pairs(require("trucks")) do
  use_remnant(data.raw.car[name], truck.long >= 5 and "tank-remnants" or "car-remnants")
end
