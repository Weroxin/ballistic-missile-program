-- Air defense: the flak and point-defense turrets, the interceptor batteries, the interceptors they fly and the
-- canister covers they blow off.
local common = require("prototypes.entities.common")
local buildings = require("prototypes.entities.buildings")
local util, takes, S, connector = common.util, common.takes, common.S, common.connector
local ground_only = buildings.ground_only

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
  -- the circuit connector on the foot of its south-east leg (the base doesn't turn: the same one every direction)
  local big = src == "rocket-turret"
  t.circuit_connector = connector(big and 1.1 or 0.6, big and 1.0 or 0.65, #t.circuit_connector)
  return t
end

-- The guns use the gun turret's native targets in biter defense.
local flak = turret("gun-turret", "bmp-flak-turret", "bmp-flak")
flak.attack_parameters.cooldown, flak.max_health = 10, 500
flak.surface_conditions = ground_only()
flak.localised_description = {"item-description.bmp-flak-turret"}

local pd = turret("gun-turret", "bmp-point-defense-turret", "bullet")
pd.attack_parameters.cooldown, pd.max_health = 3, 600
pd.surface_conditions = ground_only()
pd.localised_description = {"item-description.bmp-point-defense-turret"}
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
-- An interceptor leaving its canister (control.lua sets one off at the battery): the game's own artillery ground smoke
-- (artillery-smoke, drawn under buildings), thrown out round the battery like a small artillery shell's (vanilla's:
-- 240 puffs, 4 tiles). The heavy batteries' a little more. The explosion itself shows nothing.
for name, s in pairs({["bmp-interceptor-launch-smoke"] = {1.5, 50}, ["bmp-interceptor-launch-smoke-heavy"] = {2, 80}}) do
  data:extend({{type = "explosion", name = name, hidden = true, flags = {"not-on-map"},
    animations = {{filename = "__core__/graphics/empty.png", width = 1, height = 1, frame_count = 1}},
    created_effect = {type = "direct", action_delivery = {type = "instant", target_effects = {
      {type = "create-trivial-smoke", smoke_name = "artillery-smoke", initial_height = 0, speed_from_center = 0.04,
        speed_from_center_deviation = 0.005, offset_deviation = {{-s[1], -s[1]}, {s[1], s[1]}}, max_radius = s[1],
        repeat_count = s[2]},
    }}}}})
end

return {
  tint_all = tint_all,
}
