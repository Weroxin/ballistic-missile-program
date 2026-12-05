-- Shared by data and control stages. Rocket trucks: the car you drive, the launcher it deploys into, the deploy/stow
-- time in seconds, its trunk slots (cargo rides along when deployed) and its length in tiles (long). Rocket trucks: the
-- turning part control.lua draws over the deployed truck (rack; tools/blender/render.py grad_rack/fajr_rack/quake_rack
-- x TRUCK_SCALE): its sprite's centre `at` tiles along the heading (negative = behind), its pivot `pivot` tiles on
-- from there and `h` up, the tube mouths (the Quake: its rocket's middle) `len` along the pack from the pivot and
-- `perp` above its axis; elevation per state (one: it only traverses; several: the first = travel, the second = rest,
-- then up for range), how far either side of the heading it fires (arc, degrees), and whether its frames show the
-- round (loaded). Rounds name their launcher in missiles.lua
-- (`launcher`), or a truck fires every round of one projectile family (`fires`) using `prep` recipes with barrels.
return {
  -- Missile launcher truck, inspired by Cold War transporter-erector-launchers: carries one SRBM and its propellant.
  -- tech: unlocks the truck's prep recipes. solid_only: never takes liquid rounds. conspicuous: once erected, enemies
  -- with radar coverage or an early-warning radar in range are alerted and get a map marker.
  ["bmp-missile-truck"] = {launcher = "bmp-missile-launcher", deploy = 60, tint = {0.5, 0.58, 0.42}, health = 1000, slots = 4,
    fires = "srbm", prep = 90, tech = "bmp-missile-truck", long = 7.0},
  -- Heavy missile truck, inspired by the road-mobile two-stage solid MRBMs: hard to find, so it is slow to set up and
  -- easy to spot once it stands up.
  ["bmp-heavy-missile-truck"] = {launcher = "bmp-heavy-missile-launcher", deploy = 180, tint = {0.42, 0.47, 0.38},
    health = 1500, slots = 4, fires = "mrbm", prep = 180, tech = "bmp-two-stage", solid_only = true, conspicuous = true, long = 9.7},
  ["bmp-barrage-truck"] = {launcher = "bmp-barrage-launcher", deploy = 30, tint = {0.75, 0.68, 0.5}, health = 700, slots = 4, long = 3.85,
    rack = {at = -1.12, pivot = 0, h = 1.75, len = 1.96, perp = 0.2, elevs = {25}, arc = 100}},
  ["bmp-heavy-truck"] = {launcher = "bmp-heavy-launcher", deploy = 45, tint = {0.55, 0.62, 0.45}, health = 900, slots = 3, long = 5.5,
    rack = {at = -1.96, pivot = 0, h = 1.456, len = 2.485, perp = 0.393, elevs = {25}, arc = 100}},
  ["bmp-quake-truck"] = {launcher = "bmp-quake-launcher", deploy = 60, tint = {0.62, 0.64, 0.68}, health = 1100, slots = 2, long = 6.3,
    rack = {at = -2.03, pivot = -0.35, h = 1.43, len = 2.24, perp = 0.53, elevs = {2, 15, 25, 35, 45, 55}, arc = 7.5,
      loaded = true}}, -- a fixed rail: face the truck at the target
}
