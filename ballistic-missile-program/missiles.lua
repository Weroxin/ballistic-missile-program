-- Shared by data and control stages. base = per-subsystem reliability before research.
-- builtin = arrives with this warhead fitted; otherwise it takes one in the launcher's warhead slot.
-- Domestic bodies: range is with a warhead of `payload` kg (lighter goes further, heavier less: roll.range_factor),
-- max_warhead = the heaviest it can lift, max_range = a hard cap. Builtin warheads: range is as listed.
-- pad_mass / breakup_mass: charge-equivalent of a launch-site explosion / airframe breakup (kg).
-- salvo: rockets fired per launch, rippled over salvo_seconds. cep: scatter as a fraction of range.
-- speed: flight speed in tiles per tick (SRBM 1.25, MRBM and ICBM 2, rockets 0.55).
-- Rockets: launcher = the deployed truck that fires them (trucks.lua), reload = seconds to load a salvo,
-- tech = what unlocks them. projectile = family, also used by air defense.
-- liquid: fueled with missile fuel + oxidizer during launch prep (see FUEL in recipes.lua), and corrodes if held fueled.
local rounds = {
  ["bmp-imported-srbm"] = {
    projectile = "srbm", range = 300, min_range = 40, builtin = "bmp-warhead-he-1000", pad_mass = 600, breakup_mass = 200, speed = 1.25, liquid = true,
    base = {propulsion = 0.85, guidance = 0.75, airframe = 0.9, warhead = 0.85},
  },
  ["bmp-aged-imported-srbm"] = {
    projectile = "srbm", range = 280, min_range = 40, builtin = "bmp-warhead-he-1000", pad_mass = 600, breakup_mass = 200, speed = 1.25, liquid = true,
    base = {propulsion = 0.65, guidance = 0.6, airframe = 0.8, warhead = 0.7},
  },
  ["bmp-copy-1-srbm"] = {
    projectile = "srbm", range = 300, min_range = 40, payload = 500, max_warhead = 1000, pad_mass = 600, breakup_mass = 200, speed = 1.25, liquid = true,
    base = {propulsion = 0.6, guidance = 0.5, airframe = 0.75, warhead = 0.7},
  },
  -- Copy-2 ER: stretched Copy-1 with more propellant, inspired by the extended-range Scud derivatives. More range,
  -- worse accuracy, and the long airframe tends to break up on reentry.
  ["bmp-copy-2-er-srbm"] = {
    projectile = "srbm", range = 450, min_range = 60, payload = 500, max_warhead = 500, pad_mass = 700, breakup_mass = 250, speed = 1.25, liquid = true,
    cep = 0.07, reentry_share = 0.7, tech = "bmp-extended-range",
    base = {propulsion = 0.62, guidance = 0.5, airframe = 0.6, warhead = 0.7},
  },
  -- Vanguard: the first solid-propellant missile, inspired by the Fateh-110 generation. No fueling, so no leaks or
  -- corrosion and a fast prep, but a small motor: shorter range, and it can't lift the 1000 kg HE.
  ["bmp-vanguard-srbm"] = {
    projectile = "srbm", range = 250, min_range = 40, pad_mass = 500, breakup_mass = 150, speed = 1.25,
    cep = 0.03, payload = 500, max_warhead = 500, tech = "bmp-solid-propellant",
    base = {propulsion = 0.72, guidance = 0.65, airframe = 0.85, warhead = 0.75},
  },
  -- MRBMs (inspired by the Nodong / Shahab-3 generation): found in rare derelict silos, then copied. They need the
  -- heavy launch pad (heavy = true), three times the propellant and a 3-minute prep.
  ["bmp-derelict-mrbm"] = {
    projectile = "mrbm", range = 1300, min_range = 200, builtin = "bmp-warhead-he-1000", pad_mass = 1500, breakup_mass = 500,
    speed = 2, liquid = true, heavy = true, cep = 0.03, reentry_share = 0.6, tech = "bmp-mrbm-program",
    base = {propulsion = 0.85, guidance = 0.8, airframe = 0.85, warhead = 0.85},
  },
  ["bmp-corroded-mrbm"] = {
    projectile = "mrbm", range = 1200, min_range = 200, builtin = "bmp-warhead-he-1000", pad_mass = 1500, breakup_mass = 500,
    speed = 2, liquid = true, heavy = true, cep = 0.035, reentry_share = 0.6, tech = "bmp-mrbm-program",
    base = {propulsion = 0.65, guidance = 0.65, airframe = 0.75, warhead = 0.7},
  },
  ["bmp-copy-3-mrbm"] = {
    projectile = "mrbm", range = 1300, min_range = 200, payload = 1000, max_warhead = 2000, pad_mass = 1500, breakup_mass = 500,
    speed = 2, liquid = true, heavy = true, cep = 0.04, reentry_share = 0.6, tech = "bmp-re-mrbm",
    base = {propulsion = 0.6, guidance = 0.55, airframe = 0.7, warhead = 0.7},
  },
  -- Kiln: two-stage solid MRBM, inspired by the Sejjil. MRBM reach with no fueling, from a heavy pad or the heavy
  -- missile truck. stages = 2 adds the stage-separation failure (airframe).
  ["bmp-kiln-mrbm"] = {
    projectile = "mrbm", range = 1300, min_range = 200, payload = 1000, max_warhead = 2000, pad_mass = 1200, breakup_mass = 400, speed = 2, heavy = true,
    stages = 2, cep = 0.03, reentry_share = 0.5, tech = "bmp-two-stage",
    base = {propulsion = 0.72, guidance = 0.7, airframe = 0.7, warhead = 0.75},
  },
  -- Horizon: a solid ICBM fired from the fixed ICBM silo (silo = true, prep in seconds): 500-42000 tiles with up to
-- 2000 kg, less with the heavier warheads.
  -- Every enemy sees its launch (early_warning.lua warn). Its own family, so only the upper air-defense tiers stand a chance.
  ["bmp-horizon-icbm"] = {
    projectile = "icbm", range = 42000, max_range = 42000, min_range = 500, payload = 2000, max_warhead = 5000, pad_mass = 3000, breakup_mass = 800, speed = 2, silo = true,
    prep = 300, stages = 2, cep = 0.004, reentry_share = 0.5, tech = "bmp-icbm",
    base = {propulsion = 0.75, guidance = 0.75, airframe = 0.72, warhead = 0.8},
  },
  -- Barrage rocket: unguided 122 mm-class rocket, 40 per salvo, inspired by Cold War multiple rocket launchers.
  ["bmp-barrage-rocket"] = {
    projectile = "rocket", range = 70, min_range = 15, builtin = "bmp-warhead-rocket-20", pad_mass = 20, breakup_mass = 5, speed = 0.55,
    salvo = 40, salvo_seconds = 20, cep = 0.12, spread = {0.16, 0.09}, propulsion_split = {0.6, 0.62},
    launcher = "bmp-barrage-launcher", reload = 120, tech = "bmp-rocket-artillery",
    base = {propulsion = 0.97, guidance = 0.92, airframe = 0.98, warhead = 0.95},
  },
  -- Thermobaric barrage rocket: same tube and range, fuel-air warhead. Inspired by heavy thermobaric rocket launchers.
  ["bmp-thermobaric-rocket"] = {
    projectile = "rocket", range = 70, min_range = 15, builtin = "bmp-warhead-rocket-thermobaric", pad_mass = 20, breakup_mass = 5,
    speed = 0.55, salvo = 40, salvo_seconds = 20, cep = 0.12, spread = {0.16, 0.09}, propulsion_split = {0.6, 0.62},
    launcher = "bmp-barrage-launcher", reload = 120, tech = "bmp-thermobaric-rockets",
    base = {propulsion = 0.96, guidance = 0.92, airframe = 0.98, warhead = 0.93},
  },
  -- Heavy rocket truck loads either 12 heavy rockets (240 mm-class) or 4 siege rockets (333 mm-class).
  ["bmp-heavy-rocket"] = {
    projectile = "heavy-rocket", range = 120, min_range = 30, builtin = "bmp-warhead-rocket-90", pad_mass = 60, breakup_mass = 20,
    speed = 0.55, salvo = 12, salvo_seconds = 12, cep = 0.1, propulsion_split = {0.6, 0.62},
    launcher = "bmp-heavy-launcher", reload = 180, tech = "bmp-heavy-rocket-artillery",
    base = {propulsion = 0.96, guidance = 0.92, airframe = 0.97, warhead = 0.95},
  },
  ["bmp-siege-rocket"] = {
    projectile = "siege-rocket", range = 120, min_range = 40, builtin = "bmp-warhead-rocket-175", pad_mass = 120, breakup_mass = 40,
    speed = 0.55, salvo = 4, salvo_seconds = 8, cep = 0.1, propulsion_split = {0.6, 0.62},
    launcher = "bmp-heavy-launcher", reload = 180, tech = "bmp-heavy-rocket-artillery",
    base = {propulsion = 0.95, guidance = 0.92, airframe = 0.97, warhead = 0.94},
  },
  -- Quake rocket: one huge unguided rocket, inspired by Zelzal ("earthquake"). Its niche: a cheap, mass-produced
  -- heavy hitter that outranges a light-warhead SRBM, with no missile parts, pad or propellant, off a fixed rail.
  ["bmp-quake-rocket"] = {
    projectile = "quake-rocket", range = 260, min_range = 60, builtin = "bmp-warhead-rocket-300", pad_mass = 300, breakup_mass = 100,
    speed = 0.55, salvo = 1, salvo_seconds = 1, cep = 0.1, propulsion_split = {0.5, 0.6},
    launcher = "bmp-quake-launcher", reload = 120, tech = "bmp-quake-rocket",
    base = {propulsion = 0.95, guidance = 0.94, airframe = 0.96, warhead = 0.935}, -- ~20% failures before research
  },
}
-- Startup settings: range (the dead zone only ever shrinks) and scatter of every round.
local RANGE, SCATTER = settings.startup["bmp-range-multiplier"].value, settings.startup["bmp-scatter-multiplier"].value
for _, m in pairs(rounds) do
  m.range, m.max_range, m.min_range = m.range * RANGE, m.max_range and m.max_range * RANGE, m.min_range * math.min(1, RANGE)
  m.cep, m.spread = (m.cep or 0.05) * SCATTER, m.spread and {m.spread[1] * SCATTER, m.spread[2] * SCATTER}
end
return rounds
