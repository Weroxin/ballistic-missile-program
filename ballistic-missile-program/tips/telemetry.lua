-- Tips & tricks scene (bmp-telemetry): a launch recorded by the ground station, which stands well clear of the pad
-- (past the ~23 tiles a missile blowing up there would wreck, within the 50 it records from), and the telemetry lab
-- beside the station analysing telemetry into data packs.
local c = require("__ballistic-missile-program__/tips/common")
local s = c.setup({-12, 1}, 0.65)
local pad = s.create_entity{name = "bmp-launch-pad", position = {0, 0}, force = "player", raise_built = true}
pad.destructible = false
s.create_entity{name = "bmp-ground-station", position = {-25, 0}, force = "player", raise_built = true}
local lab = s.create_entity{name = "bmp-telemetry-lab", position = {-25, 6}, force = "player", raise_built = true}
c.power(s, 3.5, 2.5)
c.power(s, -22.5, 3.5) -- (between the station and the lab, clear of both footprints)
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
