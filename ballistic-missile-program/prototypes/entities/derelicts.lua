-- The signal scanner and what it finds, the derelict munitions bunkers and missile silos; missile wrecks and debris.
local common = require("prototypes.entities.common")
local turrets_and_batteries = require("prototypes.entities.turrets_and_batteries")
local takes, own_icon = common.takes, common.own_icon
local tint_all = turrets_and_batteries.tint_all

-- Signal scanner: a radar tuned to the faint beacons of derelict bunkers. Each finished sector scan (~6 min),
-- control.lua points it at the nearest one it hasn't found yet; it also charts a little around itself like a radar.
local scanner = table.deepcopy(data.raw.radar.radar)
-- Derelicts lie only on Nauvis: the scanner stands only where the hidden bmp-derelicts property is set, which only
-- Nauvis has (any other surface, a space platform or a script-made one, has the default 0).
data:extend({{type = "surface-property", name = "bmp-derelicts", default_value = 0, hidden = true}})
data.raw.planet.nauvis.surface_properties["bmp-derelicts"] = 1
scanner.surface_conditions = {{property = "bmp-derelicts", min = 1}}
scanner.name, scanner.icon, scanner.icons = "bmp-signal-scanner", nil, data.raw.item["bmp-signal-scanner"].icons
scanner.minable = {mining_time = 0.5, result = "bmp-signal-scanner"}
scanner.fast_replaceable_group, scanner.next_upgrade = nil, nil
scanner.energy_usage, scanner.energy_per_sector = "500kW", "180MJ"
scanner.max_distance_of_sector_revealed, scanner.max_distance_of_nearby_sector_revealed = 2, 1
tint_all(scanner, data.raw.item["bmp-signal-scanner"].icons[1].tint)
scanner.working_sound = {sound = takes("scanner-motor", 0), max_sounds_per_prototype = 3, use_doppler_shift = false}
data:extend({scanner})

-- Main wreck (a whole airframe hitting the ground) and scattered debris.
-- The big one borrows the medium crash-site wreck's look (that one is a container, so not reused directly).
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

return {
}
