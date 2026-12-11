-- Tips & tricks scene (bmp-air-defense): an enemy barrage salvo coming down on a defended spot; flak, point defense and
-- a counter-rocket battery shoot rockets out of the sky, the rest land behind them.
local c = require("__ballistic-missile-program__/tips/common")
if not settings.startup["bmp-rocket-artillery"].value or not settings.startup["bmp-air-defense"].value then return end
local s = c.setup({0, -2}, 1.4)
local red = game.forces["red"] or game.create_force("red")
red.research_all_technologies()
local defense = {
  {"bmp-flak-turret", {-5, 1}, "bmp-flak-shells"},
  {"bmp-point-defense-turret", {0, 2}, "piercing-rounds-magazine"},
  {"bmp-counter-rocket-battery", {5, 1}, "bmp-counter-rocket-interceptor"},
}
for _, d in pairs(defense) do
  local t = s.create_entity{name = d[1], position = d[2], force = "player", raise_built = true}
  t.destructible = false
  t.insert{name = d[3], count = 200}
end
c.power(s, 1.5, 3.5)
-- the enemy's launcher, out of the picture to the north, facing its target (a rocket truck fires only within its arc)
local l = s.create_entity{name = "bmp-barrage-launcher", position = {0, -50}, force = red, raise_built = true,
  direction = defines.direction.south}
l.destructible = false

tip_story_init({{
  {name = "start", init = function() c.load(l, "bmp-barrage-rocket", nil, 40) end,
    condition = function() c.hurry(l, 0.01) return c.ready(l) end},
  -- (aimed just south of the picture, inside every defender's cover: the rockets streak over and the turrets fire, the
  -- smoke of what gets through stays out of the frame)
  {condition = story_elapsed_check(0.5), action = function() c.fire(l, "red", 0, 16) end},
  {condition = story_elapsed_check(16), action = function() story_jump_to(storage.story, "start") end},
}})
