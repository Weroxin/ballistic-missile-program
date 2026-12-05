-- Tips & tricks scene (bmp-long-range): the ICBM silo opening and the ICBM climbing out of it.
local c = require("__ballistic-missile-program__/tips/common")
local s = c.setup({0, -3.5}, 1.1)
local silo = s.create_entity{name = "bmp-icbm-silo", position = {0, 0}, force = "player", raise_built = true}
silo.destructible = false
c.power(s, 5.5, 0.5)

tip_story_init({{
  {name = "start", init = function() c.load(silo, "bmp-horizon-icbm", "bmp-warhead-he-1000") end,
    condition = function() c.hurry(silo, 0.006) return c.ready(silo) end},
  {condition = story_elapsed_check(1), action = function() c.fire(silo, "player", 0, -3000) end},
  {condition = story_elapsed_check(20), action = function() story_jump_to(storage.story, "start") end},
}})
