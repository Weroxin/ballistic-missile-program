-- Tips & tricks scene (bmp-overview): a missile launch pad raising a solid SRBM and firing it, again and again.
local c = require("__ballistic-missile-program__/tips/common")
local s = c.setup({0, -2}, 1.4)
local pad = s.create_entity{name = "bmp-launch-pad", position = {0, 0}, force = "player", raise_built = true}
pad.destructible = false
c.power(s, 2.5, 2.5)
-- (its ground station out of the picture, beyond the ~23 tiles a missile blowing up on the pad would wreck)
s.create_entity{name = "bmp-ground-station", position = {-26, 0}, force = "player", raise_built = true}
c.power(s, -26.5, 2.5)

tip_story_init({{
  {name = "start", init = function() c.load(pad, "bmp-vanguard-srbm", "bmp-warhead-he-500") end,
    condition = function() c.hurry(pad, 0.008) return c.ready(pad) end},
  {condition = story_elapsed_check(1.5), action = function() c.fire(pad, "player", 0, -260) end},
  {condition = story_elapsed_check(9), action = function() story_jump_to(storage.story, "start") end},
}})
