-- Tips & tricks scene (bmp-derelicts): a signal scanner turning beside the derelict munitions bunker it found.
local c = require("__ballistic-missile-program__/tips/common")
local s = c.setup({-0.5, -1}, 1.4)
s.create_entity{name = "bmp-signal-scanner", position = {-6, 0}, force = "player", raise_built = true}
c.power(s, -3.5, 1.5)
s.create_entity{name = "bmp-munitions-bunker", position = {5, 0}, force = "neutral"}
