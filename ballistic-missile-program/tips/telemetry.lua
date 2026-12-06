-- Tips & tricks scene (bmp-telemetry): a launch recorded by the ground station beside the pad, and the telemetry lab
-- analysing telemetry into data packs.
local c = require("__ballistic-missile-program__/tips/common")
local s = c.setup({0, -1}, 1.1)
local pad = s.create_entity{name = "bmp-launch-pad", position = {0, 0}, force = "player", raise_built = true}
pad.destructible = false
s.create_entity{name = "bmp-ground-station", position = {-6, 0}, force = "player", raise_built = true}
local lab = s.create_entity{name = "bmp-telemetry-lab", position = {7, 0}, force = "player", raise_built = true}
c.power(s, 3.5, 2.5)
c.power(s, -6.5, 2.5) -- (the station's own pole, clear of its footprint)
lab.set_recipe("bmp-analyze-propulsion")

tip_story_init({{
  {name = "start", init = function()
      c.load(pad, "bmp-vanguard-srbm", "bmp-warhead-he-500")
      lab.insert{name = "bmp-propulsion-telemetry", count = 20}
    end,
    condition = function() c.hurry(pad, 0.008) return c.ready(pad) end},
  {condition = story_elapsed_check(1.5), action = function() c.fire(pad, "player", 0, -260) end},
  {condition = story_elapsed_check(9), action = function() story_jump_to(storage.story, "start") end},
}})
