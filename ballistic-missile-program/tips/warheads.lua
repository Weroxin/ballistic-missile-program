-- Tips & tricks scene (bmp-warheads): the warhead plant filling 500 kg HE warheads: its line, welder, kettle and pour,
-- each with its own sound.
local c = require("__ballistic-missile-program__/tips/common")
local s = c.setup({-1, -1}, 1.6)
local plant = s.create_entity{name = "bmp-warhead-plant", position = {0, 0}, force = "player", raise_built = true}
c.power(s, 3.5, 2.5)
-- steam into its input on the west side ({-2, -1}), from out of the picture
local px, py = plant.position.x - 3, plant.position.y - 1 -- (the tile west of the input, wherever the plant snapped to)
for dx = 0, -13, -1 do s.create_entity{name = "pipe", position = {px + dx, py}, force = "player"} end
s.create_entity{name = "infinity-pipe", position = {px - 14, py}, force = "player"}.set_infinity_pipe_filter{name = "steam",
  percentage = 1, temperature = 165}
plant.set_recipe("bmp-warhead-he-500")
local function stock()
  for _, i in pairs(prototypes.recipe["bmp-warhead-he-500"].ingredients) do
    if i.type == "fluid" then plant.insert_fluid{name = i.name, amount = i.amount * 4, temperature = 165}
    else plant.insert{name = i.name, count = i.amount * 4} end
  end
  plant.get_output_inventory().clear()
end
tip_story_init({{
  {name = "start", init = stock, condition = story_elapsed_check(30)},
  {action = function() story_jump_to(storage.story, "start") end},
}})
