-- Shared by data and control stages. Air-defense sites engage enemy missiles and rockets landing within `radius`.
-- chance: kill chance per engagement by projectile family (missing = can't engage it). Every site has its own odds
-- for every family. Guns are best against small, slow barrage rockets and step down as targets get bigger and
-- faster. Each interceptor class is tuned to the threat of its era. Chances go through roll.failure_chance, so ammo
-- quality helps and, with `learns`, interceptor guidance research and firing experience help too.
-- ignore: families the site holds fire on until a player ticks them in its panel.
-- cooldown: ticks between engagements, so salvos saturate a site. ammo: rounds fired per engagement (a gun's burst
-- comes out of its magazine; a battery fires one interceptor).
-- energy: joules drawn from the turret's buffer per engagement. shot: how the engagement looks.
-- Batteries: interceptor = the ammo item they fire, category = its ammo category, tint = turret and missile colour.
-- Families: rocket (barrage), heavy-rocket, siege-rocket, quake-rocket, srbm, mrbm (much faster reentry: only the
-- upper tiers have a real chance), icbm (guns and counter-rocket batteries can't engage it at all).
local LEARN = "bmp-interceptor-guidance-"
local sites = {
  -- Inspired by self-propelled quad autocannons.
  ["bmp-flak-turret"] = {radius = 25, cooldown = 60, ammo = 3, shot = "flak", order = "a", tint = {0.72, 0.78, 0.5},
    chance = {rocket = 0.4, ["heavy-rocket"] = 0.3, ["siege-rocket"] = 0.22, ["quake-rocket"] = 0.12, srbm = 0.02, mrbm = 0.01}},
  -- Inspired by radar-guided close-in weapon systems.
  ["bmp-point-defense-turret"] = {radius = 20, cooldown = 30, ammo = 5, energy = 500000, shot = "cannon", order = "b",
    tint = {0.85, 0.9, 1},
    chance = {rocket = 0.6, ["heavy-rocket"] = 0.48, ["siege-rocket"] = 0.38, ["quake-rocket"] = 0.25, srbm = 0.12, mrbm = 0.04}},

  -- Inspired by the long-range SAMs pressed into anti-missile duty in the first Scud war: built for aircraft,
  -- so the odds are poor all round.
  ["bmp-interceptor-battery"] = {radius = 60, cooldown = 120, ammo = 1, shot = "interceptor", order = "c", learns = LEARN,
    interceptor = "bmp-interceptor-missile", category = "bmp-interceptor", tint = {0.9, 0.82, 0.62},
    chance = {rocket = 0.15, ["heavy-rocket"] = 0.2, ["siege-rocket"] = 0.25, ["quake-rocket"] = 0.28, srbm = 0.25, mrbm = 0.08,
      icbm = 0.03},
    ignore = {rocket = true, ["heavy-rocket"] = true}},
  -- Inspired by modern short-range counter-rocket systems: the answer to heavy rockets. It can take on barrages,
  -- but one interceptor costs about what a barrage rocket does, so trading with salvos is expensive.
  ["bmp-counter-rocket-battery"] = {radius = 45, cooldown = 45, ammo = 1, shot = "interceptor", order = "d", learns = LEARN,
    interceptor = "bmp-counter-rocket-interceptor", category = "bmp-counter-rocket", tint = {0.6, 0.75, 0.9},
    chance = {rocket = 0.5, ["heavy-rocket"] = 0.6, ["siege-rocket"] = 0.5, ["quake-rocket"] = 0.4, srbm = 0.05, mrbm = 0.02}},
  -- Inspired by medium-range interceptors that fill the gap between rocket and missile defense.
  ["bmp-sling-battery"] = {radius = 80, cooldown = 90, ammo = 1, shot = "interceptor", order = "e", learns = LEARN,
    interceptor = "bmp-sling-interceptor", category = "bmp-sling", tint = {0.75, 0.9, 0.7},
    chance = {rocket = 0.3, ["heavy-rocket"] = 0.5, ["siege-rocket"] = 0.55, ["quake-rocket"] = 0.6, srbm = 0.35, mrbm = 0.12,
      icbm = 0.06},
    ignore = {rocket = true}},
  -- Inspired by dedicated upper-tier anti-ballistic missile systems: too high and fast to bother with small rockets.
  -- Fully researched and experienced it stops ~85% of lone missiles, so volleys (saturation) are the answer.
  ["bmp-high-altitude-battery"] = {radius = 120, cooldown = 150, ammo = 1, shot = "interceptor", order = "f", learns = LEARN,
    interceptor = "bmp-high-altitude-interceptor", category = "bmp-high-altitude", tint = {0.95, 0.7, 0.6},
    chance = {["siege-rocket"] = 0.15, ["quake-rocket"] = 0.3, srbm = 0.5, mrbm = 0.3, icbm = 0.15}},
  -- Inspired by exo-atmospheric hit-to-kill interceptors: meets long-range missiles in space, far out (back: tiles short
  -- of the impact point), so it can kill a MIRV bus before it splits. SRBMs never leave the atmosphere. An MRBM is no
  -- harder to catch up there than an ICBM.
  ["bmp-exo-battery"] = {radius = 200, back = 150, cooldown = 300, ammo = 1, shot = "interceptor", order = "g", learns = LEARN,
    interceptor = "bmp-exo-interceptor", category = "bmp-exo", tint = {0.8, 0.75, 1},
    chance = {mrbm = 0.5, icbm = 0.5}},
}
-- Startup settings: every site's reach and the time between its engagements.
local RADIUS, COOLDOWN = settings.startup["bmp-ad-range-multiplier"].value, settings.startup["bmp-ad-cooldown-multiplier"].value
for _, d in pairs(sites) do
  d.radius, d.cooldown = d.radius * RADIUS, math.max(1, math.floor(d.cooldown * COOLDOWN + 0.5))
end
return sites
