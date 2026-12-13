-- The custom art put over the prototypes made before: rocket trucks, air-defense turrets, radars, the workshop's
-- cycle, derelicts.
local common = require("prototypes.entities.common")
local S, plain = common.S, common.plain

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
  shop.fluid_boxes, shop.fluid_boxes_off_when_no_fluid_recipe = nil, nil
  shop.circuit_connector = common.connector(1.6, 1.2) -- (on the hangar floor, beside the warhead stand)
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

return {
  nothing = nothing, TURN = TURN, shop = shop,
}
