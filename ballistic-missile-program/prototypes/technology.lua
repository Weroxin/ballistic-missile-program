local warheads = require("warheads")
local launchables = require("launchables")

local RED, GREEN, BLUE, MIL = "automation-science-pack", "logistic-science-pack", "chemical-science-pack", "military-science-pack"

local function tech(name, icon, prereqs, count, ingredients, effects, extra)
  local t = {type = "technology", name = name, icon = "__base__/graphics/technology/" .. icon .. ".png", icon_size = 256,
    prerequisites = prereqs, effects = effects, unit = {count = count, ingredients = ingredients, time = 30}}
  for k, v in pairs(extra or {}) do t[k] = v end
  if t.research_trigger then t.unit = nil end -- completed by doing, not by labs
  return t
end

-- Each warhead's tech also unlocks its disassembly and the mate/demate/prep recipes for rounds using it.
-- Rocket artillery comes first (unless disabled in startup settings); the telemetry chain unlocks with it.
local ROCKETS = settings.startup["bmp-rocket-artillery"].value
local FIRST = ROCKETS and "bmp-rocket-artillery" or "bmp-foreign-supplier"
local unlocks = {
  ["bmp-rocket-artillery"] = {"bmp-barrage-truck", "bmp-barrage-rocket"},
  ["bmp-thermobaric-rockets"] = {"bmp-thermobaric-rocket"},
  ["bmp-heavy-rocket-artillery"] = {"bmp-heavy-truck", "bmp-heavy-rocket", "bmp-siege-rocket"},
  ["bmp-quake-rocket"] = {"bmp-quake-truck", "bmp-quake-rocket"},
  ["bmp-missile-truck"] = {"bmp-missile-truck"},
  ["bmp-signal-scanning"] = {"bmp-signal-scanner"},
  ["bmp-blast-walls"] = {"bmp-blast-wall", "bmp-blast-door"},
  -- Derelict missiles can be studied straight away, but firing one needs reverse engineering first.
  ["bmp-foreign-supplier"] = {"bmp-teardown-workshop", "bmp-teardown-imported-srbm", "bmp-teardown-aged-imported-srbm", "bmp-teardown-wreckage",
    "bmp-study-propulsion", "bmp-study-guidance", "bmp-study-airframe", "bmp-study-warhead"},
  ["bmp-reverse-engineering"] = {"bmp-launch-pad", "bmp-re-workshop", "bmp-copy-1-srbm", "bmp-missile-fuel", "bmp-oxidizer"},
  ["bmp-re-engine"] = {"bmp-engine-assembly"},
  ["bmp-re-airframe"] = {"bmp-airframe-section"},
  ["bmp-re-warhead"] = {"bmp-warhead-casing", "bmp-warhead-plant"},
  ["bmp-re-guidance"] = {"bmp-guidance-unit"},
  ["bmp-light-warheads"] = {},
  ["bmp-heavy-warheads"] = {},
  ["bmp-extended-range"] = {"bmp-copy-2-er-srbm"},
  ["bmp-solid-propellant"] = {"bmp-solid-motor", "bmp-vanguard-srbm"},
  ["bmp-two-stage"] = {"bmp-kiln-mrbm", "bmp-heavy-missile-truck"},
  ["bmp-icbm"] = {"bmp-icbm-silo", "bmp-horizon-icbm"},
  ["bmp-mirv"] = {},
  ["bmp-exo-battery"] = {"bmp-exo-battery", "bmp-exo-interceptor"},
  ["bmp-mrbm-program"] = {"bmp-heavy-launch-pad", "bmp-teardown-derelict-mrbm", "bmp-teardown-corroded-mrbm",
    "bmp-study-mrbm-engine"},
  ["bmp-re-mrbm"] = {"bmp-mrbm-engine", "bmp-copy-3-mrbm"},
  ["bmp-early-warning"] = {"bmp-early-warning-radar"},
  ["bmp-phased-array-radar"] = {"bmp-early-warning-aesa"},
  ["bmp-cluster-warheads"] = {"bmp-frag-bomblet"},
  ["bmp-advanced-submunitions"] = {"bmp-incendiary-bomblet"},
  ["bmp-flak-turret"] = {"bmp-flak-turret", "bmp-flak-shells"},
  ["bmp-point-defense"] = {"bmp-point-defense-turret"},
  -- Interceptor firings send guidance telemetry to a nearby ground station, so defenders get the analysis chain too.
  ["bmp-interceptor-battery"] = {"bmp-interceptor-battery", "bmp-interceptor-missile", "bmp-ground-station",
    "bmp-telemetry-lab", "bmp-analyze-guidance"},
  ["bmp-counter-rocket-battery"] = {"bmp-counter-rocket-battery", "bmp-counter-rocket-interceptor"},
  ["bmp-sling-battery"] = {"bmp-sling-battery", "bmp-sling-interceptor"},
  ["bmp-high-altitude-battery"] = {"bmp-high-altitude-battery", "bmp-high-altitude-interceptor"},
}
local function add(t, r) table.insert(unlocks[t], r) end
for _, r in pairs({"bmp-ground-station", "bmp-test-sensor", "bmp-telemetry-lab", "bmp-analyze-propulsion",
  "bmp-analyze-airframe", "bmp-analyze-guidance", "bmp-analyze-warhead"}) do add(FIRST, r) end
for name, w in pairs(warheads) do
  if not w.builtin_only then
    add(w.tech, name)
    add(w.tech, "bmp-disassemble-" .. name)
  end
end
for name, l in pairs(launchables) do
  add(require("missiles")[l.missile].tech or "bmp-reverse-engineering", "bmp-prep-" .. name)
  local tel = data.raw.recipe["bmp-tel-prep-" .. name]
  for _, t in pairs(require("trucks")) do
    if tel and tel.categories[1] == t.launcher then add(t.tech, tel.name) end
  end
end

local function effects(t)
  table.sort(unlocks[t])
  local e = {}
  for _, r in pairs(unlocks[t]) do e[#e + 1] = {type = "unlock-recipe", recipe = r} end
  return e
end

data:extend({
  tech("bmp-rocket-artillery", "explosive-rocketry", {"rocketry"}, 100, {{RED, 1}, {GREEN, 1}, {MIL, 1}},
    effects("bmp-rocket-artillery"), {hidden = not ROCKETS, enabled = ROCKETS}),
  tech("bmp-heavy-rocket-artillery", "explosive-rocketry", {"bmp-rocket-artillery", "military-3", "rocket-fuel"}, 200,
    {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {MIL, 1}}, effects("bmp-heavy-rocket-artillery"), {hidden = not ROCKETS, enabled = ROCKETS}),
  -- Thermobaric barrage rockets: a serious research step, after cluster warheads.
  tech("bmp-thermobaric-rockets", "explosive-rocketry", {"bmp-rocket-artillery", "bmp-cluster-warheads", "chemical-science-pack"},
    300, {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {MIL, 1}, {"bmp-warhead-data", 1}}, effects("bmp-thermobaric-rockets"),
    {hidden = not ROCKETS, enabled = ROCKETS}),
  -- After reverse engineering, before domestic missiles: a big unguided rocket you can build yourself.
  -- Shoot and scoot with SRBMs: the truck carries its propellant in barrels.
  tech("bmp-missile-truck", "rocketry", {"bmp-reverse-engineering", "fluid-handling", "military-2"}, 150,
    {{RED, 1}, {GREEN, 1}, {MIL, 1}, {"bmp-propulsion-data", 1}}, effects("bmp-missile-truck")),
  tech("bmp-quake-rocket", "rocketry",{"bmp-heavy-rocket-artillery", "bmp-reverse-engineering", "low-density-structure"}, 300,
    {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {MIL, 1}}, effects("bmp-quake-rocket"), {hidden = not ROCKETS, enabled = ROCKETS}),
  -- Finding derelicts: build a scanner, then mining a bunker completes the recovery tech (a research trigger,
  -- so the tech screen tells players exactly what to do).
  -- Blast walls round launchers and stores: what stands just behind one takes half of a blast from that side.
  tech("bmp-blast-walls", "stone-wall", {FIRST, "gate", "concrete"}, 100, {{RED, 1}, {GREEN, 1}, {MIL, 1}},
    effects("bmp-blast-walls")),
  tech("bmp-signal-scanning", "radar", {ROCKETS and "bmp-rocket-artillery" or "rocketry"}, 50,
    {{RED, 1}, {GREEN, 1}}, effects("bmp-signal-scanning")),
  tech("bmp-foreign-supplier", "rocketry", {"bmp-signal-scanning"}, 1, {}, effects("bmp-foreign-supplier"),
    {research_trigger = {type = "mine-entity", entities = {"bmp-munitions-bunker"}}}),
  tech("bmp-reverse-engineering", "rocketry", {"bmp-foreign-supplier", "sulfur-processing"}, 20,
    {{RED, 1}, {GREEN, 1}, {"bmp-propulsion-data", 1}, {"bmp-airframe-data", 1}}, effects("bmp-reverse-engineering")),
  tech("bmp-re-engine", "engine", {"bmp-reverse-engineering"}, 25, {{RED, 1}, {GREEN, 1}, {"bmp-propulsion-data", 1}},
    effects("bmp-re-engine")),
  tech("bmp-re-airframe", "steel-processing", {"bmp-reverse-engineering"}, 25, {{RED, 1}, {GREEN, 1}, {"bmp-airframe-data", 1}},
    effects("bmp-re-airframe")),
  tech("bmp-re-warhead", "explosives", {"bmp-reverse-engineering"}, 25, {{RED, 1}, {GREEN, 1}, {"bmp-warhead-data", 1}},
    effects("bmp-re-warhead")),
  tech("bmp-re-guidance", "advanced-circuit", {"bmp-reverse-engineering", "advanced-circuit"}, 40,
    {{RED, 1}, {GREEN, 1}, {"bmp-guidance-data", 1}}, effects("bmp-re-guidance")),
  -- MRBMs: retune the scanner to hear the deep silos, then mining one completes the MRBM program (a trigger).
  tech("bmp-silo-survey", "radar", {"bmp-signal-scanning", "bmp-extended-range"}, 150, {{RED, 1}, {GREEN, 1}, {BLUE, 1}},
    {{type = "nothing", effect_description = {"bmp.tech-silo-survey"}}}),
  tech("bmp-mrbm-program", "rocket-silo", {"bmp-silo-survey"}, 1, {}, effects("bmp-mrbm-program"),
    {research_trigger = {type = "mine-entity", entities = {"bmp-missile-silo"}}}),
  tech("bmp-re-mrbm", "rocket-silo", {"bmp-mrbm-program"}, 300,
    {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {"bmp-propulsion-data", 1}, {"bmp-guidance-data", 1}}, effects("bmp-re-mrbm")),
  tech("bmp-early-warning", "radar", {"military-2", "advanced-circuit"}, 150,
    {{RED, 1}, {GREEN, 1}}, effects("bmp-early-warning")),
  tech("bmp-phased-array-radar", "radar", {"bmp-early-warning", "utility-science-pack"}, 400,
    {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {"utility-science-pack", 1}}, effects("bmp-phased-array-radar")),
  tech("bmp-extended-range", "rocket-fuel", {"bmp-re-engine", "bmp-re-airframe", "bmp-re-guidance", "bmp-re-warhead",
    "chemical-science-pack"}, 150, {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {"bmp-propulsion-data", 1}, {"bmp-airframe-data", 1}},
    effects("bmp-extended-range")),
  -- Solid propellant: after the liquid SRBMs, so a program has learnt to build engines and guidance first.
  tech("bmp-solid-propellant", "rocket-fuel", {"bmp-extended-range", "rocket-fuel", "plastics", "bmp-propulsion-1"}, 200,
    {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {"bmp-propulsion-data", 1}, {"bmp-guidance-data", 1}}, effects("bmp-solid-propellant")),
  -- Two-stage solid: MRBM reach without fueling, and a truck that can carry it.
  tech("bmp-two-stage", "rocket-silo", {"bmp-solid-propellant", "bmp-re-mrbm", "utility-science-pack"}, 400,
    {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {"utility-science-pack", 1}, {"bmp-propulsion-data", 1}, {"bmp-airframe-data", 1}},
    effects("bmp-two-stage")),
  tech("bmp-light-warheads", "explosives",{"bmp-re-warhead", "bmp-warhead-1"}, 75,
    {{RED, 1}, {GREEN, 1}, {"bmp-warhead-data", 1}}, effects("bmp-light-warheads")),
  -- Heavy HE: only the MRBMs can lift two tons.
  tech("bmp-heavy-warheads", "explosives", {"bmp-re-mrbm", "bmp-light-warheads"}, 200,
    {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {"bmp-warhead-data", 1}}, effects("bmp-heavy-warheads")),
  -- Fills that a fire or a hit won't set off: a destroyed warhead plant burns instead of going up (control.lua).
  tech("bmp-insensitive-munitions", "explosives", {"bmp-light-warheads", "chemical-science-pack"}, 300,
    {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {"bmp-warhead-data", 1}},
    {{type = "nothing", effect_description = {"bmp.tech-insensitive-munitions"}}}),
  tech("bmp-cluster-warheads", "explosive-rocketry", {"bmp-light-warheads", "military-2"}, 100,
    {{RED, 1}, {GREEN, 1}, {MIL, 1}, {"bmp-warhead-data", 1}}, effects("bmp-cluster-warheads")),
  tech("bmp-advanced-submunitions", "explosive-rocketry", {"bmp-cluster-warheads", "chemical-science-pack"}, 150,
    {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {MIL, 1}, {"bmp-warhead-data", 1}}, effects("bmp-advanced-submunitions")),
})

-- Air defense: a separate branch from military, so a defender doesn't need the missile tree.
local AD = settings.startup["bmp-air-defense"].value
local ad = {hidden = not AD, enabled = AD}
local function with(extra) for k, v in pairs(ad) do extra[k] = v end return extra end
local guidance_effect = {{type = "nothing", effect_description = {"bmp.tech-interceptor-guidance"}}}
data:extend({
  tech("bmp-flak-turret", "gun-turret", {"military-2"}, 50, {{RED, 1}, {GREEN, 1}}, effects("bmp-flak-turret"), ad),
  tech("bmp-point-defense", "radar", {"bmp-flak-turret", "advanced-circuit"}, 150, {{RED, 1}, {GREEN, 1}, {MIL, 1}},
    effects("bmp-point-defense"), ad),
  tech("bmp-interceptor-battery", "rocketry", {"bmp-point-defense", "rocketry", "concrete"}, 200,
    {{RED, 1}, {GREEN, 1}, {MIL, 1}}, effects("bmp-interceptor-battery"),
    ad),
  tech("bmp-counter-rocket-battery", "rocketry", {"bmp-interceptor-battery", "military-3"}, 250,
    {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {MIL, 1}}, effects("bmp-counter-rocket-battery"),
    ad),
  tech("bmp-sling-battery", "rocketry", {"bmp-counter-rocket-battery", "processing-unit", "low-density-structure",
    "rocket-fuel"}, 300, {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {MIL, 1}},
    effects("bmp-sling-battery"), ad),
  tech("bmp-high-altitude-battery", "rocketry", {"bmp-sling-battery", "bmp-interceptor-guidance-1", "utility-science-pack"}, 400,
    {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {MIL, 1}, {"utility-science-pack", 1}}, effects("bmp-high-altitude-battery"),
    ad),
  tech("bmp-exo-battery", "rocketry", {"bmp-high-altitude-battery", "bmp-interceptor-guidance-3", "production-science-pack"},
    600, {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {MIL, 1}, {"production-science-pack", 1}, {"utility-science-pack", 1}},
    effects("bmp-exo-battery"), ad),
  tech("bmp-interceptor-guidance-1", "rocketry", {"bmp-interceptor-battery"}, 75,
    {{RED, 1}, {GREEN, 1}, {"bmp-guidance-data", 1}}, guidance_effect,
    with({upgrade = true})),
  tech("bmp-interceptor-guidance-2", "rocketry", {"bmp-interceptor-guidance-1"}, 150,
    {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {"bmp-guidance-data", 1}}, guidance_effect,
    with({upgrade = true})),
  tech("bmp-interceptor-guidance-3", "rocketry", {"bmp-interceptor-guidance-2", "utility-science-pack"}, 250,
    {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {"utility-science-pack", 1}, {"bmp-guidance-data", 1}}, guidance_effect,
    with({upgrade = true})),
})
-- Interceptor guidance 4+ (infinite): -5% miss chance per level.
local ig4 = tech("bmp-interceptor-guidance-4", "rocketry", {"bmp-interceptor-guidance-3", "production-science-pack"}, 1,
  {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {"production-science-pack", 1}, {"utility-science-pack", 1}, {"bmp-guidance-data", 1}},
  {{type = "nothing", effect_description = {"bmp.tech-interceptor-guidance-extra"}}},
  ad)
ig4.unit.count, ig4.unit.count_formula, ig4.max_level, ig4.upgrade = nil, "2^(L-4)*500", "infinite", true
data:extend({ig4})

local icons = {propulsion ="rocket-fuel", airframe = "low-density-structure", guidance = "advanced-circuit", warhead = "explosive-rocketry"}
for s, icon in pairs(icons) do
  local pack = "bmp-" .. s .. "-data"
  local effect = {{type = "nothing", effect_description = {"bmp.tech-reliability", {"bmp.subsystem-" .. s}}}}
  data:extend({
    tech("bmp-" .. s .. "-1", icon, {"bmp-reverse-engineering"}, 50, {{RED, 1}, {GREEN, 1}, {pack, 1}}, effect, {upgrade = true}),
    tech("bmp-" .. s .. "-2", icon, {"bmp-" .. s .. "-1", "chemical-science-pack"}, 100,
      {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {pack, 1}}, effect, {upgrade = true}),
    tech("bmp-" .. s .. "-3", icon, {"bmp-" .. s .. "-2", "utility-science-pack"}, 200,
      {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {"utility-science-pack", 1}, {pack, 1}}, effect, {upgrade = true}),
  })
end

-- Reentry vehicles (missiles, not rockets): improved RVs tighten CEP and survive reentry; the maneuvering RV jinks
-- past interceptors (scripts/constants.lua MANEUVER).
local rv_effect = {{type = "nothing", effect_description = {"bmp.tech-improved-rv"}}}
data:extend({
  tech("bmp-improved-rv-1", "low-density-structure", {"bmp-airframe-2", "bmp-guidance-2"}, 200,
    {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {"bmp-airframe-data", 1}, {"bmp-guidance-data", 1}}, rv_effect, {upgrade = true}),
  tech("bmp-improved-rv-2", "low-density-structure", {"bmp-improved-rv-1", "utility-science-pack"}, 300,
    {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {"utility-science-pack", 1}, {"bmp-airframe-data", 1}, {"bmp-guidance-data", 1}},
    rv_effect, {upgrade = true}),
  tech("bmp-maneuvering-rv", "low-density-structure", {"bmp-improved-rv-2", "bmp-guidance-3"}, 500,
    {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {"utility-science-pack", 1}, {"bmp-guidance-data", 1}},
    {{type = "nothing", effect_description = {"bmp.tech-maneuvering-rv"}}}),
  -- The end of the program: an ICBM silo, then MIRVs.
  tech("bmp-icbm", "rocket-silo", {"bmp-two-stage", "bmp-improved-rv-1", "production-science-pack"}, 2000,
    {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {"production-science-pack", 1}, {"utility-science-pack", 1},
      {"bmp-propulsion-data", 1}, {"bmp-guidance-data", 1}}, effects("bmp-icbm")),
  tech("bmp-mirv", "rocket-silo", {"bmp-icbm", "bmp-maneuvering-rv"}, 800,
    {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {"production-science-pack", 1}, {"utility-science-pack", 1},
      {"bmp-warhead-data", 1}, {"bmp-guidance-data", 1}}, effects("bmp-mirv")),
})

-- Infinite research (control.lua reads the level): attack and defense both keep scaling, with costs doubling.
local PU = {{RED, 1}, {GREEN, 1}, {BLUE, 1}, {"production-science-pack", 1}, {"utility-science-pack", 1}}
local function infinite(t, formula)
  t.unit.count, t.unit.count_formula, t.max_level, t.upgrade = nil, formula, "infinite", true
  return t
end
local function with_pack(pack) local p = table.deepcopy(PU) p[#p + 1] = {pack, 1} return p end
data:extend({
  infinite(tech("bmp-missile-range-1", "rocket-fuel", {"bmp-two-stage", "production-science-pack"}, 1,
    with_pack("bmp-propulsion-data"), {{type = "nothing", effect_description = {"bmp.tech-missile-range"}}}),
    "2^(L-1)*500"),
  infinite(tech("bmp-guidance-refinement-1", "advanced-circuit", {"bmp-guidance-3", "bmp-improved-rv-2",
    "production-science-pack"}, 1, with_pack("bmp-guidance-data"),
    {{type = "nothing", effect_description = {"bmp.tech-guidance-refinement"}}}), "2^(L-1)*500"),
})

-- Tips & tricks: how the program fits together, each unlocked as the player reaches it. A scene (tips/<name>.lua) plays
-- beside a tip, run with the mod's own script so its launches, flights and sounds are the real ones.
local function scene(name)
  return {init_file = "__ballistic-missile-program__/tips/" .. name .. ".lua", mods = {"ballistic-missile-program"},
    hide_health_bars = true}
end
local function tip(name, order, trigger_tech)
  return {type = "tips-and-tricks-item", name = name, category = "bmp", order = order, indent = 1,
    dependencies = {"bmp-overview"}, trigger = {type = "research", technology = trigger_tech},
    simulation = scene(name:sub(5))}
end
data:extend({
  {type = "tips-and-tricks-item-category", name = "bmp", order = "z-bmp"},
  {type = "tips-and-tricks-item", name = "bmp-overview", category = "bmp", order = "a", is_title = true,
    starting_status = "unlocked", simulation = scene("launch")},
  tip("bmp-derelicts", "b", "bmp-signal-scanning"),
  tip("bmp-telemetry", "c", "bmp-foreign-supplier"),
  tip("bmp-fueling", "d", "bmp-reverse-engineering"),
  tip("bmp-warheads", "e", "bmp-re-warhead"),
  tip("bmp-rocket-trucks", "f", ROCKETS and "bmp-rocket-artillery" or "bmp-missile-truck"),
  tip("bmp-long-range", "g", "bmp-mrbm-program"),
  tip("bmp-early-warning", "h", "bmp-early-warning"),
  tip("bmp-triangulation", "h1", "bmp-early-warning"),
  tip("bmp-air-defense", "i", "bmp-flak-turret"),
  tip("bmp-blast-walls", "j", "bmp-blast-walls"),
  {type = "tips-and-tricks-item", name = "bmp-targeting", category = "bmp", order = "a2", indent = 1,
    dependencies = {"bmp-overview"}, trigger = {type = "research", technology = FIRST}},
})
-- (the air-defense scene shoots down a barrage: with rocket artillery off the tip is text only)
if not ROCKETS then data.raw["tips-and-tricks-item"]["bmp-air-defense"].simulation = nil end

-- Custom technology icons (tools/sprites.py), wherever one has been rendered. Levelled techs share one.
for name, t in pairs(data.raw.technology) do
  local art = require("prototypes.sprites").technology[name] or require("prototypes.sprites").technology[name:gsub("%-%d+$", "")]
  if name:find("^bmp%-") and art then
    t.icons, t.icon = nil, "__ballistic-missile-program__/graphics/technology/" .. art .. ".png"
    t.icon_size = 256
  end
end
-- The infinite upgrades show their item with vanilla's upgrade badge.
local util = require("util")
for name, badge in pairs({["bmp-missile-range"] = util.technology_icon_constant_range,
  ["bmp-guidance-refinement"] = util.technology_icon_constant_damage}) do
  for tname, t in pairs(data.raw.technology) do
    if t.icon and tname:gsub("%-%d+$", "") == name then t.icons, t.icon = badge(t.icon), nil end
  end
end
