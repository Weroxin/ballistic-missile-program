-- Shared by data and control stages. mass in kg: every missile has a design payload and a heaviest warhead it can
-- lift (missiles.lua payload / max_warhead), and range scales with mass (roll.range_factor). tech = what unlocks it.
-- Progression: inert kinetic (ballast, no fuze) -> copy of the derelict 1000 kg HE -> lighter HE -> cluster ->
-- heavy HE for MRBMs -> super-heavy HE and the MIRV bus for ICBMs.
-- builtin_only: part of a round (derelicts, rockets), never its own item. severe: damage in the severe blast ring
-- (default 4000; rocket warheads, which land 40 at a time, hit lighter: they still clear a nest, not a behemoth). The rest are warhead items that go in a
-- launcher's warhead slot (module-type items of the "bmp-warhead" category, which fit nowhere else).
-- Cost (recipes.lua): casings = warhead casings, explosives ~1 per 10 kg of HE, steel ~1 per 30 kg, parts = fuzing and
-- guidance electronics on top.
local w = {
  ["bmp-warhead-rocket-20"] = {kind = "he", mass = 20, builtin_only = true, severe = 800},
  -- Fuel-air charge: a fuel cloud dispersed, then ignited. About twice the blast of the same weight of HE, plus fires.
  ["bmp-warhead-rocket-thermobaric"] = {kind = "thermobaric", mass = 20, blast_mult = 2, builtin_only = true, severe = 1000},
  ["bmp-warhead-rocket-90"] = {kind = "he", mass = 90, builtin_only = true},
  ["bmp-warhead-rocket-175"] = {kind = "he", mass = 175, builtin_only = true},
  ["bmp-warhead-rocket-300"] = {kind = "he", mass = 300, builtin_only = true},
  -- Ballast stays cheap on purpose: it's for test flights.
  ["bmp-warhead-kinetic"] = {kind = "kinetic", mass = 500, steel = 20, tech = "bmp-reverse-engineering"},
  ["bmp-warhead-he-1000"] = {kind = "he", mass = 1000, explosives = 100, steel = 30, casings = 1, tech = "bmp-re-warhead",
    parts = {["advanced-circuit"] = 2}},
  ["bmp-warhead-he-500"] = {kind = "he", mass = 500, explosives = 50, steel = 15, casings = 1, tech = "bmp-light-warheads",
    parts = {["advanced-circuit"] = 1}},
  ["bmp-warhead-he-250"] = {kind = "he", mass = 250, explosives = 25, steel = 8, casings = 1, tech = "bmp-light-warheads",
    parts = {["electronic-circuit"] = 5}},
  ["bmp-warhead-he-2000"] = {kind = "he", mass = 2000, explosives = 200, steel = 60, casings = 2, tech = "bmp-heavy-warheads",
    parts = {["advanced-circuit"] = 10}},
  ["bmp-warhead-he-5000"] = {kind = "he", mass = 5000, explosives = 500, steel = 150, casings = 4, tech = "bmp-icbm",
    parts = {["processing-unit"] = 10}},
  -- MIRV bus: splits into `count` reentry vehicles carrying `rv` each, aimed `footprint` tiles from the target
  -- center. Only an ICBM can lift it (icbm_only). Built from its RVs plus the bus that steers them.
  ["bmp-warhead-mirv"] = {kind = "mirv", count = 3, rv = "bmp-warhead-he-1000", footprint = 40, mass = 3300,
    icbm_only = true, tech = "bmp-mirv", parts = {["processing-unit"] = 25, ["low-density-structure"] = 20}},
}
local cluster_tech = {
  frag = {[3] = "bmp-cluster-warheads", [6] = "bmp-cluster-warheads", [10] = "bmp-advanced-submunitions"},
  incendiary = {[3] = "bmp-advanced-submunitions", [6] = "bmp-advanced-submunitions", [10] = "bmp-advanced-submunitions"},
}
for sub, by_count in pairs(cluster_tech) do
  for count, tech in pairs(by_count) do
    w["bmp-warhead-cluster-" .. sub .. "-" .. count] = {kind = "cluster", sub = sub, count = count, tech = tech,
      mass = ({[3] = 300, [6] = 500, [10] = 800})[count], parts = count == 10 and {["advanced-circuit"] = 3} or nil}
  end
end
return w
