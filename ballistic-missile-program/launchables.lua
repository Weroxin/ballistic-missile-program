-- Everything a launcher can be loaded with, by item: one entry per missile body or rocket. Derelict rounds and
-- rockets come with their warhead (builtin). Domestic bodies have warhead = nil: they take whichever warhead sits in
-- the launcher's warhead slot, fitted when launch prep finishes (range then scales with its mass: roll.range_factor).
local L = {}
for name, m in pairs(require("missiles")) do
  L[name] = {missile = name, warhead = m.builtin}
end
return L
