-- Tips & tricks scene (bmp-blast-walls): two warhead stores, one in the open and one behind a blast wall with a door,
-- and a missile coming down beside them: the open store goes up, the walled one takes half the blast. Each round puts
-- back what the last one wrecked.
local c = require("__ballistic-missile-program__/tips/common")
local s = c.setup({0, -0.5}, 1.4)

local function rebuild()
  for x = 1, 6 do
    local name = x == 3 and "bmp-blast-door" or "bmp-blast-wall"
    local at = {x + 0.5, 0.5}
    local e = s.find_entity(name, at) or s.create_entity{name = name, position = at, force = "player",
      direction = defines.direction.east, raise_built = true}
    e.health = e.max_health
  end
  for _, x in pairs({-3.5, 3.5}) do
    local chest = s.find_entity("steel-chest", {x, 2.5}) or s.create_entity{name = "steel-chest", position = {x, 2.5},
      force = "player"}
    chest.health = chest.max_health
    chest.clear_items_inside()
    chest.insert{name = "bmp-warhead-he-250", count = 2}
  end
end
rebuild()
-- the launcher, out of the picture to the north (the missile comes down from above)
local pad = s.create_entity{name = "bmp-launch-pad", position = {0, -50}, force = "player", raise_built = true}
pad.destructible = false
c.power(s, 2.5, -47.5)

tip_story_init({{
  {name = "start", init = function() rebuild() c.load(pad, "bmp-vanguard-srbm", "bmp-warhead-he-500") end,
    condition = function() c.hurry(pad, 0.01) return c.ready(pad) end},
  {condition = story_elapsed_check(0.5), action = function() c.fire(pad, "player", -2, -1) end},
  {condition = story_elapsed_check(12), action = function() story_jump_to(storage.story, "start") end},
}})
