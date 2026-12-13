-- Helpers the entity files share: the data tables, sprite layers (art, plain, nudge), sound takes, the station and
-- sensor container, a copy of an assembling machine, a circuit connector, and a ruin's own icon.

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

-- The game's circuit connector, standing at (x, y) tiles from the centre on the building's art. The art doesn't turn,
-- so every direction gets the same one: `count` copies (4 for an assembling machine, 1 for a container).
local function connector(x, y, count)
  local c = circuit_connector_definitions.create_single(universal_connector_template,
    {variation = 26, main_offset = {x, y}, shadow_offset = {x + 0.14, y + 0.06}, show_shadow = true})
  local list = {}
  for i = 1, count or 4 do list[i] = c end
  return list
end

-- A ruin's own rendered icon (tools/sprites.py), if it has one.
local function own_icon(name)
  return require("prototypes.sprites").icons[name] and
    {{icon = "__ballistic-missile-program__/graphics/icons/" .. name .. ".png", icon_size = 64}}
end

return {
  missiles = missiles, warheads = warheads, S = S, util = util, art = art, plain = plain, nudge = nudge,
  takes = takes, container = container, machine = machine, own_icon = own_icon, connector = connector,
}
