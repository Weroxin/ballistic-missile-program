-- Tips & tricks scene (bmp-fueling): missile fuel and oxidizer piped into the launch pad's two north inputs, a liquid
-- SRBM fueled, raised and fired.
local c = require("__ballistic-missile-program__/tips/common")
local s = c.setup({0, -1}, 1.3)
local pad = s.create_entity{name = "bmp-launch-pad", position = {0, 2}, force = "player", raise_built = true}
pad.destructible = false
c.power(s, -2.5, 4.5)
-- (the pad's inputs: x -0.5 and 1.5 on its north edge; the lines run north out of the picture, to an endless source)
for x, fluid in pairs({[-0.5] = "bmp-missile-fuel", [1.5] = "bmp-oxidizer"}) do
  for y = -0.5, -16.5, -1 do s.create_entity{name = "pipe", position = {x, y}, force = "player"} end
  local source = s.create_entity{name = "infinity-pipe", position = {x, -17.5}, force = "player"}
  source.set_infinity_pipe_filter{name = fluid, percentage = 1}
end

local finished, retry_at
local function load_round()
  finished, retry_at = pad.products_finished, nil
  c.load(pad, "bmp-imported-srbm")
end

tip_story_init({{
  {name = "start", init = load_round, condition = function()
      if c.ready(pad) then return true end
      if pad.products_finished > finished then
        -- Prep ended: the pad reports the round ready within 10 ticks, or it leaked and the round is gone.
        retry_at = retry_at or game.tick + 20
        if game.tick >= retry_at then load_round() end
      end
      c.hurry(pad, 0.004)
      return false
    end},
  {condition = story_elapsed_check(1.5), action = function() c.fire(pad, "player", 0, -280) end},
  {condition = story_elapsed_check(9), action = function() story_jump_to(storage.story, "start") end},
}})
