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

-- Startup settings: the size of the mod's explosion sprites (not the shock ring, which marks the blast radius) and of
-- its smoke (every puff, haze and trail, and the launch clouds).
local function grow(layers, k)
  for _, l in pairs(layers) do
    local s = l.shift -- (a vector may be {x, y} or {x = x, y = y})
    l.scale, l.shift = (l.scale or 1) * k, s and {(s[1] or s.x) * k, (s[2] or s.y) * k}
  end
end
local FX_SIZE, SMOKE = settings.startup["bmp-explosion-size"].value, settings.startup["bmp-smoke-size"].value
for name, e in pairs(data.raw.explosion) do
  if FX_SIZE ~= 1 and name:find("^bmp%-fx%-") and not name:find("^bmp%-fx%-shock%-") then
    for _, a in pairs(e.animations) do grow(a.layers or {a}, FX_SIZE) end
  end
end
for name, s in pairs(data.raw["trivial-smoke"]) do
  if SMOKE ~= 1 and name:find("^bmp%-") then s.start_scale, s.end_scale = (s.start_scale or 1) * SMOKE, (s.end_scale or 1) * SMOKE end
end
for name, a in pairs(data.raw.animation) do
  if SMOKE ~= 1 and name:find("^bmp%-launchfx%-") then grow(a.layers, SMOKE) end
end
