-- Tips & tricks scene (bmp-rocket-trucks): a deployed barrage rocket truck reloading and firing its salvo.
local c = require("__ballistic-missile-program__/tips/common")
if not prototypes.entity["bmp-barrage-launcher"] then return end -- (switched off in the mod settings)
local s = c.setup({0, -1}, 1.5)
local l = s.create_entity{name = "bmp-barrage-launcher", position = {0, 0}, force = "player", raise_built = true}

tip_story_init({{
  {name = "start", init = function() c.load(l, "bmp-barrage-rocket", nil, 40) end,
    condition = function() c.hurry(l, 0.01) return c.ready(l) end},
  {condition = story_elapsed_check(1), action = function() c.fire(l, "player", -8, -50) end},
  {condition = story_elapsed_check(12), action = function() story_jump_to(storage.story, "start") end},
}})
