-- Rocket trucks: each a drivable car, its deployed launcher, and the invisible hull standing in for its deployed body.
local common = require("prototypes.entities.common")
local buildings = require("prototypes.entities.buildings")
local takes, missiles, machine = common.takes, common.missiles, common.machine
local ground_only, warhead_slot = buildings.ground_only, buildings.warhead_slot

-- The dust off the wheels. Vanilla throws the car's from its own wheels, about a tile from its centre, and draws the
-- sand's on the projectile layer, over the car: on a truck it rose out of the bed and over the missile. A truck's
-- comes off its own axles (`half`: half its length), every kind drawn under the body, where the other dusts are.
local UNDER = {["lower-object"] = true, ["lower-object-above-shadow"] = true}
local function wheel_dust(trigger, half, seen)
  seen = seen or {}
  if seen[trigger] then return end -- (deepcopy keeps tables vanilla shares between triggers shared)
  seen[trigger] = true
  local particle = trigger.particle_name and data.raw["optimized-particle"][trigger.particle_name]
  if particle and not UNDER[particle.render_layer or "object"] then
    local name = "bmp-under-" .. particle.name
    if not data.raw["optimized-particle"][name] then
      local copy = table.deepcopy(particle)
      copy.name, copy.render_layer = name, "lower-object-above-shadow"
      data:extend({copy})
    end
    trigger.particle_name = name
  end
  if trigger.rotate_offsets and trigger.offsets then
    local axles = {}
    for i, o in pairs(trigger.offsets) do axles[i] = o[1] and o[2] and {o[1] * 1.15, o[2] * 0.85 * half} or o end
    trigger.offsets = axles
  end
  for k, v in pairs(trigger) do
    if type(v) == "table" and k ~= "offsets" then wheel_dust(v, half, seen) end
  end
end

-- Rocket trucks drive like a car; control.lua swaps each for its deployed launcher and back.
-- The launcher's reload recipes (category = launcher name) pick which rounds it fires; one round means a fixed recipe.
for name, t in pairs(require("trucks")) do
  local truck = table.deepcopy(data.raw.car.car)
  truck.surface_conditions = ground_only()
  truck.name, truck.icon, truck.icons = name, nil, data.raw.item[name].icons
  truck.minable = {mining_time = 1, result = name}
  truck.guns, truck.inventory_size, truck.max_health = nil, t.slots, t.health
  local driving = takes("truck-engine", 2, true)
  local working_sound = truck.working_sound
  if working_sound and working_sound.main_sounds and working_sound.main_sounds[1] then
    working_sound.main_sounds[1].sound = driving -- (idling stays the car's)
  else
    truck.working_sound = {sound = driving}
  end
  truck.consumption, truck.weight = "250kW", 1500
  wheel_dust(truck.track_particle_triggers or {}, t.long * 0.42)
  for _, l in pairs(truck.animation.layers or {truck.animation}) do
    if not l.draw_as_shadow and not l.apply_runtime_tint then l.tint = t.tint end
  end

  -- First frame of the car, standing still, as the deployed launcher's picture.
  local frame = {}
  local animation = data.raw.car.car.animation
  for _, l in pairs(table.deepcopy(animation.layers or {animation})) do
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
  -- Picking a deployed truck up by hand takes as long as stowing it (hand mining speed 0.5), so mining it is no
  -- faster way out of a firing position.
  launcher.minable = {mining_time = t.deploy / 2, result = name}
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

return {
}
