-- Tips & tricks scene (bmp-rocket-trucks): a deployed truck reloading and firing.
local c = require("__ballistic-missile-program__/tips/common")
local barrage = settings.startup["bmp-rocket-artillery"].value
local s = c.setup({0, -1}, 1.5)
local l = s.create_entity{name = barrage and "bmp-barrage-launcher" or "bmp-missile-launcher",
  position = {0, 0}, force = "player", raise_built = true}
l.destructible = false

tip_story_init({{
  {name = "start", init = function()
      if barrage then
        c.load(l, "bmp-barrage-rocket", nil, 40)
      else
        l.set_recipe("bmp-tel-prep-bmp-vanguard-srbm")
        l.insert{name = "bmp-vanguard-srbm", count = 1}
        l.get_module_inventory().insert{name = "bmp-warhead-he-500", count = 1}
      end
    end,
    condition = function() c.hurry(l, 0.01) return c.ready(l) end},
  {condition = story_elapsed_check(1), action = function() c.fire(l, "player", -8, -50) end},
  {condition = story_elapsed_check(12), action = function() story_jump_to(storage.story, "start") end},
}})
