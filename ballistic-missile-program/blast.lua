-- Blast radii in tiles (1 tile = 1 m), scaled by the cube root of charge mass (Hopkinson-Cranz: R = Z * W^(1/3)).
-- Z values are the scaled distances (m/kg^(1/3)) of real surface-burst overpressures for a warhead whose fill is
-- ~70% of its mass: severe ~100+ kPa (steel and concrete structures destroyed), heavy ~35 kPa (buildings wrecked),
-- light ~7 kPa (trees down, windows, small creatures). crater: the apparent crater of a surface burst.
-- 1000 kg: crater 5, severe 27, heavy 45, light 100 tiles.
local K = settings.startup["bmp-blast-radius-multiplier"].value -- (startup setting)
return function(mass)
  local s = mass ^ (1 / 3) * K
  return {crater = 0.5 * s, severe = 2.7 * s, heavy = 4.5 * s, light = 10 * s}
end
