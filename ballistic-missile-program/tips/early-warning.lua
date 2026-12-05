-- Tips & tricks scene (bmp-early-warning): the lattice early-warning radar and the phased array turning.
local c = require("__ballistic-missile-program__/tips/common")
local s = c.setup({0.5, -1}, 1.7)
s.create_entity{name = "bmp-early-warning-radar", position = {-3, 0}, force = "player", raise_built = true}
s.create_entity{name = "bmp-early-warning-aesa", position = {4, 0}, force = "player", raise_built = true}
c.power(s, 0.5, 2.5)
