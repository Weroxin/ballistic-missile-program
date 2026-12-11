-- Tips & tricks scene (bmp-blast-walls): two stores of rockets, one in the open and one walled in on two sides, and a
-- heavy rocket coming down well short of them: the open store is wrecked and goes up, the walled one, behind the wall
-- from both blasts, takes half and stands. Each round puts back what the last one wrecked.
-- (The numbers: a 90 kg blast 18 tiles away is its heavy ring, 290 damage, and an iron chest has 200. The store going
-- up is a 20 kg blast 14 tiles from the other: its light ring. Halved, the walled store takes 145 + 30.)
local c = require("__ballistic-missile-program__/tips/common")
local s = c.setup({1, -6}, 1)
local OPEN, WALLED, AIM = {-6.5, 2.5}, {7.5, 2.5}, {0, -14}

local function rebuild()
  -- the wall north of the walled store (a shut door in it) and west of it, toward the open one
  local walls = {}
  for x = 5.5, 9.5 do walls[#walls + 1] = {x == 7.5 and "bmp-blast-door" or "bmp-blast-wall", {x, 0.5}} end
  for y = 1.5, 3.5 do walls[#walls + 1] = {"bmp-blast-wall", {5.5, y}} end
  for _, w in pairs(walls) do
    local e = s.find_entity(w[1], w[2]) or s.create_entity{name = w[1], position = w[2], force = "player",
      direction = defines.direction.east, raise_built = true}
    e.health = e.max_health
  end
  for _, at in pairs({OPEN, WALLED}) do
    local chest = s.find_entity("iron-chest", at) or s.create_entity{name = "iron-chest", position = at, force = "player"}
    chest.health = chest.max_health
    chest.clear_items_inside()
    chest.insert{name = "bmp-barrage-rocket", count = 10}
  end
end
rebuild()
-- the launcher, out of the picture to the north, facing its aim (a rocket truck fires only within its arc); one
-- rocket a round, reloaded when it has none left
local truck = s.create_entity{name = "bmp-heavy-launcher", position = {0, -50}, force = "player", raise_built = true,
  direction = defines.direction.south}
truck.destructible = false

tip_story_init({{
  {name = "start", init = function()
      rebuild()
      if not c.ready(truck) then c.load(truck, "bmp-heavy-rocket", nil, 12) end
    end,
    condition = function() c.hurry(truck, 0.05) return c.ready(truck) end},
  {condition = story_elapsed_check(0.5), action = function() c.fire(truck, "player", AIM[1], AIM[2], 1) end},
  {condition = story_elapsed_check(7), action = function() story_jump_to(storage.story, "start") end},
}})
