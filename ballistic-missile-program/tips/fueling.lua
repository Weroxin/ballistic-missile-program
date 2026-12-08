-- Tips & tricks scene (bmp-fueling): missile fuel and oxidizer piped into the launch pad's two north inputs, a liquid
-- SRBM fueled, raised and fired; then one left fueled past 10 minutes (its alt-mode bar turns orange) leaking on the
-- pad, which then waits until someone opens it.
local c = require("__ballistic-missile-program__/tips/common")
local s = c.setup({0, -1}, 1.3)
local pad = s.create_entity{name = "bmp-launch-pad", position = {0, 2}, force = "player", raise_built = true}
pad.destructible = false
c.power(s, -2.5, 4.5)
-- (the pad's inputs: x -0.5 and 1.5 on its north edge; the lines run north out of the picture, to an endless source)
for x, fluid in pairs({[-0.5] = "bmp-missile-fuel", [1.5] = "bmp-oxidizer"}) do
  for y = -0.5, -16.5, -1 do s.create_entity{name = "pipe", position = {x, y}, force = "player"}.destructible = false end
  local source = s.create_entity{name = "infinity-pipe", position = {x, -17.5}, force = "player"}
  source.destructible = false
  source.set_infinity_pipe_filter{name = fluid, percentage = 1}
end

local finished, retry_at
local function load_round()
  finished, retry_at = pad.products_finished, nil
  c.load(pad, "bmp-imported-srbm")
end
local function prepped()
  if c.ready(pad) then return true end
  if pad.products_finished > finished then
    -- Prep ended: the pad reports the round ready within 10 ticks, or it leaked and the round is gone.
    retry_at = retry_at or game.tick + 20
    if game.tick >= retry_at then load_round() end
  end
  c.hurry(pad, 0.004)
  return false
end

tip_story_init({{
  {name = "start", init = load_round, condition = prepped},
  {condition = story_elapsed_check(1.5), action = function() c.fire(pad, "player", 0, -280) end},
  {condition = story_elapsed_check(9)},
  -- The next one sits fueled: 12 minutes on (the bar turns orange), the oxidizer eats through and it leaks.
  {init = load_round, condition = prepped, action = function() remote.call("bmp", "fueled", pad.unit_number, 12) end},
  {condition = story_elapsed_check(3), action = function() remote.call("bmp", "leak", pad.unit_number) end},
  {condition = story_elapsed_check(4), action = function()
      for _, e in pairs(s.find_entities_filtered{name = {"bmp-missile-wreck", "fire-flame"}}) do e.destroy() end
      remote.call("bmp", "release", pad.unit_number) -- (as opening the pad does)
      story_jump_to(storage.story, "start")
    end},
}})
