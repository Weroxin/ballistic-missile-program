-- The blast door's end posts (tools/doorcaps.py, from the packed door sheets): blast-door-art.lua draws them.
local E = "__ballistic-missile-program__/graphics/entity/"
return {
  ["bmp-blast-door-h-cap1"] = {filename = E .. "bmp-blast-door-h-cap1.png", width = 13, height = 90, shift = {-0.4141, -0.3438}, scale = 0.5},
  ["bmp-blast-door-h-cap2"] = {filename = E .. "bmp-blast-door-h-cap2.png", width = 10, height = 90, shift = {0.4219, -0.3438}, scale = 0.5},
  ["bmp-blast-door-v-cap1"] = {filename = E .. "bmp-blast-door-v-cap1.png", width = 59, height = 64, shift = {0.0234, 0.0000}, scale = 0.5},
  ["bmp-blast-door-v-cap2"] = {filename = E .. "bmp-blast-door-v-cap2.png", width = 59, height = 65, shift = {0.0391, -0.8984}, scale = 0.5},
}
