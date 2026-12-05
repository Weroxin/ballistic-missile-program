-- Warheads are module-type items so they can sit in a launcher's warhead slot. Keep them out of every other
-- machine and beacon: anything that takes modules without its own category list gets every category but warheads.
local others = {}
for name in pairs(data.raw["module-category"]) do
  if not name:find("^bmp%-warhead") then others[#others + 1] = name end
end
for _, prototypes in pairs(data.raw) do
  for _, p in pairs(prototypes) do
    if type(p) == "table" and (p.module_slots or p.type == "beacon") and not p.allowed_module_categories then
      p.allowed_module_categories = {table.unpack(others)}
    end
  end
end
