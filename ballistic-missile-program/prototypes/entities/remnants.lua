-- Remnants in each building's own art, where it has them.
local common = require("prototypes.entities.common")
local buildings = require("prototypes.entities.buildings")
local custom_art = require("prototypes.entities.art")
local walls = require("prototypes.entities.walls")
local S = common.S
local pad, heavy, icbm, lab = buildings.pad, buildings.heavy, buildings.icbm, buildings.lab
local teardown, plant = buildings.teardown, buildings.plant
local shop, TURN = custom_art.shop, custom_art.TURN
local bwall, bdoor = walls.bwall, walls.bdoor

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
  local car = data.raw.car[name]
  use_remnant(car, truck.long >= 5 and "tank-remnants" or "car-remnants")
  data.raw["assembling-machine"][truck.launcher].corpse = car.corpse
end

return {
}
