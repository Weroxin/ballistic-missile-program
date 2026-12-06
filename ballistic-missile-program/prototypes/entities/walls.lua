-- Blast walls and the blast door.
local common = require("prototypes.entities.common")
local custom_art = require("prototypes.entities.art")
local S, plain, util, takes = common.S, common.plain, common.util, common.takes
local nothing = custom_art.nothing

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

return {
  bwall = bwall, bdoor = bdoor,
}
