local function items(t)
  local r = {}
  for name, amount in pairs(t) do r[#r + 1] = {type = "item", name = name, amount = amount} end
  return r
end

local function recipe(name, ingredients, results, extra)
  local r = {type = "recipe", name = name, enabled = false, energy_required = 5,
    ingredients = items(ingredients), results = results or {{type = "item", name = name, amount = 1}}}
  for k, v in pairs(extra or {}) do r[k] = v end
  if r.category then r.categories, r.category = {r.category}, nil end
  return r
end

-- Propellant per liquid missile, loaded during launch prep.
local FUEL = {["bmp-missile-fuel"] = 50, ["bmp-oxidizer"] = 100}
local function fluid(name, amount) return {type = "fluid", name = name, amount = amount} end

require("__recycler__/recycling") -- (defines generate_recycling_recipe_icons_from_item)

local function chance(name, probability, amount)
  return {type = "item", name = name, amount = amount or 1, independent_probability = probability}
end
local function pack(subsystem, amount) return {type = "item", name = "bmp-" .. subsystem .. "-data", amount = amount} end

data:extend({
  recipe("bmp-launch-pad", {["steel-plate"] = 40, ["stone-brick"] = 50, ["electronic-circuit"] = 20, ["pipe"] = 10}, nil, {energy_required = 10}),
  recipe("bmp-test-sensor", {["radar"] = 1, ["steel-plate"] = 10, ["electronic-circuit"] = 10}),
  recipe("bmp-ground-station", {["radar"] = 1, ["electronic-circuit"] = 10, ["copper-cable"] = 20}),
  recipe("bmp-signal-scanner", {["radar"] = 1, ["electronic-circuit"] = 15, ["copper-cable"] = 30, ["steel-plate"] = 10},
    nil, {energy_required = 10}),
  recipe("bmp-re-workshop", {["assembling-machine-2"] = 1, ["steel-plate"] = 20, ["electronic-circuit"] = 20}),
  recipe("bmp-telemetry-lab", {["lab"] = 1, ["electronic-circuit"] = 10, ["copper-cable"] = 20}),
  recipe("bmp-teardown-workshop", {["assembling-machine-1"] = 1, ["steel-plate"] = 10, ["iron-gear-wheel"] = 10}),
  recipe("bmp-warhead-plant", {["steel-plate"] = 40, ["stone-brick"] = 50, ["pipe"] = 20, ["electronic-circuit"] = 15},
    nil, {energy_required = 10}),
  recipe("bmp-barrage-truck", {["car"] = 1, ["steel-plate"] = 30, ["engine-unit"] = 10, ["pipe"] = 40,
    ["electronic-circuit"] = 10}, nil, {energy_required = 20}),
  -- A salvo of 40 is 200 explosives, 160 steel, 160 solid fuel and 40 circuits: ammo logistics are the limit.
  recipe("bmp-barrage-rocket", {["explosives"] = 5, ["steel-plate"] = 4, ["solid-fuel"] = 4, ["electronic-circuit"] = 1}, {{type = "item",
    name = "bmp-barrage-rocket", amount = 1}}, {category = "advanced-crafting", energy_required = 8}),
  -- The fuel-air charge costs rocket fuel and a bigger burster charge on top of a normal barrage rocket.
  recipe("bmp-thermobaric-rocket", {["explosives"] = 6, ["steel-plate"] = 4, ["solid-fuel"] = 4, ["rocket-fuel"] = 1,
    ["electronic-circuit"] = 1}, nil, {category = "advanced-crafting", energy_required = 10}),
  recipe("bmp-missile-truck", {["car"] = 1, ["steel-plate"] = 80, ["engine-unit"] = 20, ["pipe"] = 40,
    ["electronic-circuit"] = 30}, nil, {energy_required = 30}),
  recipe("bmp-heavy-truck",{["car"] = 1, ["steel-plate"] = 60, ["engine-unit"] = 20, ["pipe"] = 60,
    ["advanced-circuit"] = 20}, nil, {energy_required = 30}),
  recipe("bmp-heavy-rocket", {["explosives"] = 15, ["steel-plate"] = 10, ["rocket-fuel"] = 2, ["advanced-circuit"] = 1},
    nil, {category = "advanced-crafting", energy_required = 15}),
  recipe("bmp-siege-rocket", {["explosives"] = 30, ["steel-plate"] = 20, ["rocket-fuel"] = 4, ["advanced-circuit"] = 2},
    nil, {category = "advanced-crafting", energy_required = 25}),
  -- The Quake rocket: no missile parts, about half what a Vanguard SRBM and its 500 kg warhead cost.
  recipe("bmp-quake-truck", {["car"] = 1, ["steel-plate"] = 100, ["engine-unit"] = 30, ["low-density-structure"] = 20,
    ["advanced-circuit"] = 30}, nil, {energy_required = 40}),
  recipe("bmp-quake-rocket", {["explosives"] = 40, ["steel-plate"] = 20, ["rocket-fuel"] = 10, ["low-density-structure"] = 2,
    ["advanced-circuit"] = 4}, nil, {category = "advanced-crafting", energy_required = 40}),

  -- Blast walls: precast concrete with steel in it, a lot heavier than a stone wall.
  recipe("bmp-blast-wall", {["concrete"] = 10, ["steel-plate"] = 4}, nil, {energy_required = 2}),
  recipe("bmp-blast-door", {["bmp-blast-wall"] = 2, ["steel-plate"] = 10, ["electronic-circuit"] = 4}, nil, {energy_required = 4}),

  -- Air defense. Flak is cheap and needs no oil; the point-defense turret burns ordinary bullet magazines.
  recipe("bmp-flak-turret", {["gun-turret"] = 1, ["steel-plate"] = 10, ["electronic-circuit"] = 5}, nil, {energy_required = 10}),
  recipe("bmp-flak-shells", {["iron-plate"] = 3, ["copper-plate"] = 2}, nil, {energy_required = 2}),
  recipe("bmp-point-defense-turret", {["gun-turret"] = 2, ["radar"] = 1, ["steel-plate"] = 20, ["advanced-circuit"] = 10},
    nil, {energy_required = 15}),
  recipe("bmp-interceptor-battery", {["radar"] = 2, ["steel-plate"] = 50, ["advanced-circuit"] = 20, ["concrete"] = 50},
    nil, {energy_required = 20}),
  recipe("bmp-interceptor-missile", {["explosives"] = 2, ["steel-plate"] = 5, ["advanced-circuit"] = 5, ["solid-fuel"] = 5},
    nil, {category = "advanced-crafting", energy_required = 15}),
  -- Counter-rocket interceptors come two to a craft, each about a third of a barrage rocket, so shooting down rockets
  -- pays even at the untrained 50% kill chance; the upper tiers cost far more.
  recipe("bmp-counter-rocket-battery", {["radar"] = 2, ["steel-plate"] = 40, ["advanced-circuit"] = 30, ["concrete"] = 40},
    nil, {energy_required = 20}),
  recipe("bmp-counter-rocket-interceptor", {["explosives"] = 2, ["steel-plate"] = 2, ["advanced-circuit"] = 1, ["solid-fuel"] = 2},
    {{type = "item", name = "bmp-counter-rocket-interceptor", amount = 2}}, {category = "advanced-crafting", energy_required = 8}),
  recipe("bmp-sling-battery", {["radar"] = 2, ["steel-plate"] = 60, ["processing-unit"] = 10, ["concrete"] = 60},
    nil, {energy_required = 30}),
  recipe("bmp-sling-interceptor", {["explosives"] = 2, ["steel-plate"] = 5, ["processing-unit"] = 2, ["rocket-fuel"] = 2,
    ["low-density-structure"] = 1}, nil, {category = "advanced-crafting", energy_required = 20}),
  recipe("bmp-high-altitude-battery", {["radar"] = 3, ["steel-plate"] = 80, ["processing-unit"] = 20,
    ["low-density-structure"] = 20, ["refined-concrete"] = 50}, nil, {energy_required = 40}),
  recipe("bmp-high-altitude-interceptor", {["explosives"] = 2, ["low-density-structure"] = 3, ["processing-unit"] = 3,
    ["rocket-fuel"] = 5}, nil, {category = "advanced-crafting", energy_required = 30}),

  -- Propellants (chemical plant): kerosene-like fuel from petroleum gas, fuming nitric acid-like oxidizer.
  {type = "recipe", name = "bmp-missile-fuel", enabled = false, energy_required = 3, categories = {"chemistry"},
    ingredients = {fluid("petroleum-gas", 60), {type = "item", name = "coal", amount = 1}},
    results = {fluid("bmp-missile-fuel", 50)}, subgroup = "fluid-recipes", order = "z-bmp-a"},
  {type = "recipe", name = "bmp-oxidizer", enabled = false, energy_required = 3, categories = {"chemistry"},
    ingredients = {fluid("sulfuric-acid", 50), fluid("water", 50)},
    results = {fluid("bmp-oxidizer", 50)}, subgroup = "fluid-recipes", order = "z-bmp-b"},

  -- A derelict carries what its makers knew (data packs straight from the teardown); a part you build yourself teaches
  -- little more than flying it does (the studies below), so data packs can't be printed in an assembler line.
  recipe("bmp-teardown-imported-srbm", {["bmp-imported-srbm"] = 1}, {
    chance("bmp-engine-assembly", 0.8), chance("bmp-guidance-unit", 0.5), chance("bmp-airframe-section", 0.9),
    chance("bmp-warhead-casing", 0.7), {type = "item", name = "steel-plate", amount = 10},
    pack("propulsion", 4), pack("airframe", 4), pack("guidance", 2), pack("warhead", 2),
  }, {category = "bmp-teardown", energy_required = 30, auto_recycle = false, subgroup = "bmp-teardown", order = "a",
    icons = data.raw.item["bmp-imported-srbm"].icons}),
  recipe("bmp-teardown-aged-imported-srbm", {["bmp-aged-imported-srbm"] = 1}, {
    chance("bmp-engine-assembly", 0.6), chance("bmp-guidance-unit", 0.3), chance("bmp-airframe-section", 0.8),
    chance("bmp-warhead-casing", 0.5), {type = "item", name = "steel-plate", amount = 8},
    pack("propulsion", 3), pack("airframe", 3), pack("guidance", 1), pack("warhead", 1),
  }, {category = "bmp-teardown", energy_required = 30, auto_recycle = false, subgroup = "bmp-teardown", order = "b",
    icons = data.raw.item["bmp-aged-imported-srbm"].icons}),
  recipe("bmp-teardown-wreckage", {["bmp-missile-wreckage"] = 1}, {
    {type = "item", name = "steel-plate", amount = 3},
    chance("bmp-propulsion-data", 0.3), chance("bmp-airframe-data", 0.3),
    chance("bmp-guidance-data", 0.3), chance("bmp-warhead-data", 0.3),
  }, {category = "bmp-teardown", energy_required = 10, auto_recycle = false, subgroup = "bmp-teardown", order = "c",
    icons = data.raw.item["bmp-missile-wreckage"].icons}),

  -- MRBMs: tear the derelict down for its big engine (the part worth copying), then study or reuse it.
  recipe("bmp-teardown-derelict-mrbm", {["bmp-derelict-mrbm"] = 1}, {
    chance("bmp-mrbm-engine", 0.8), chance("bmp-guidance-unit", 0.5, 2), chance("bmp-airframe-section", 0.9, 3),
    chance("bmp-warhead-casing", 0.7), {type = "item", name = "steel-plate", amount = 30},
    pack("propulsion", 16), pack("airframe", 6), pack("guidance", 6), pack("warhead", 2),
  }, {category = "bmp-teardown", energy_required = 60, auto_recycle = false, subgroup = "bmp-teardown", order = "a2",
    icons = data.raw.item["bmp-derelict-mrbm"].icons}),
  recipe("bmp-teardown-corroded-mrbm", {["bmp-corroded-mrbm"] = 1}, {
    chance("bmp-mrbm-engine", 0.6), chance("bmp-guidance-unit", 0.3, 2), chance("bmp-airframe-section", 0.8, 3),
    chance("bmp-warhead-casing", 0.5), {type = "item", name = "steel-plate", amount = 25},
    pack("propulsion", 12), pack("airframe", 4), pack("guidance", 4), pack("warhead", 1),
  }, {category = "bmp-teardown", energy_required = 60, auto_recycle = false, subgroup = "bmp-teardown", order = "b2",
    icons = data.raw.item["bmp-corroded-mrbm"].icons}),
  recipe("bmp-study-mrbm-engine", {["bmp-mrbm-engine"] = 1}, {pack("propulsion", 8)},
    {category = "bmp-teardown", energy_required = 40, auto_recycle = false, subgroup = "bmp-teardown", order = "d-mrbm",
      icons = data.raw.item["bmp-mrbm-engine"].icons}),
  recipe("bmp-mrbm-engine", {["bmp-engine-assembly"] = 2, ["steel-plate"] = 30, ["pipe"] = 20, ["advanced-circuit"] = 10,
    ["low-density-structure"] = 5}, nil, {category = "advanced-crafting", energy_required = 40}),
  recipe("bmp-copy-3-mrbm", {["bmp-mrbm-engine"] = 1, ["bmp-guidance-unit"] = 2, ["bmp-airframe-section"] = 3,
    ["low-density-structure"] = 10}, nil, {category = "bmp-workshop", energy_required = 60}),
  recipe("bmp-heavy-launch-pad", {["steel-plate"] = 120, ["concrete"] = 100, ["advanced-circuit"] = 40, ["pipe"] = 30},
    nil, {energy_required = 30}),
  recipe("bmp-early-warning-radar", {["radar"] = 4, ["advanced-circuit"] = 30, ["steel-plate"] = 50, ["copper-cable"] = 100},
    nil, {energy_required = 30}),
  recipe("bmp-early-warning-aesa", {["bmp-early-warning-radar"] = 1, ["processing-unit"] = 40, ["low-density-structure"] = 20,
    ["steel-plate"] = 100}, nil, {energy_required = 60}),

  recipe("bmp-copy-1-srbm", {["bmp-engine-assembly"] = 1, ["bmp-guidance-unit"] = 1, ["bmp-airframe-section"] = 1,
    ["solid-fuel"] = 10}, nil, {category = "bmp-workshop", energy_required = 30}),
  recipe("bmp-copy-2-er-srbm", {["bmp-engine-assembly"] = 1, ["bmp-guidance-unit"] = 1, ["bmp-airframe-section"] = 2,
    ["steel-plate"] = 20, ["solid-fuel"] = 10}, nil, {category = "bmp-workshop", energy_required = 45}),

  -- Solid motor: a cast composite grain (rocket fuel in a plastic binder, sulfur standing in for the oxidizer salt)
  -- in a steel case. Costly, but it needs no propellant plant and keeps forever.
  recipe("bmp-solid-motor", {["rocket-fuel"] = 10, ["plastic-bar"] = 10, ["sulfur"] = 10, ["steel-plate"] = 15}, nil,
    {category = "advanced-crafting", energy_required = 30}),
  recipe("bmp-vanguard-srbm", {["bmp-solid-motor"] = 1, ["bmp-guidance-unit"] = 1, ["bmp-airframe-section"] = 1},
    nil, {category = "bmp-workshop", energy_required = 30}),

  recipe("bmp-kiln-mrbm", {["bmp-solid-motor"] = 3, ["bmp-guidance-unit"] = 2, ["bmp-airframe-section"] = 3,
    ["low-density-structure"] = 10}, nil, {category = "bmp-workshop", energy_required = 60}),
  recipe("bmp-heavy-missile-truck", {["car"] = 1, ["steel-plate"] = 150, ["engine-unit"] = 40, ["low-density-structure"] = 20,
    ["processing-unit"] = 10}, nil, {energy_required = 60}),

  -- The ICBM program: a huge fixed silo and a missile that costs about a dozen SRBMs.
  recipe("bmp-icbm-silo", {["steel-plate"] = 500, ["refined-concrete"] = 400, ["processing-unit"] = 100,
    ["low-density-structure"] = 100, ["pipe"] = 50}, nil, {energy_required = 120}),
  recipe("bmp-horizon-icbm", {["bmp-solid-motor"] = 8, ["bmp-guidance-unit"] = 4, ["bmp-airframe-section"] = 6,
    ["low-density-structure"] = 40, ["processing-unit"] = 20}, nil, {category = "bmp-workshop", energy_required = 120}),
  recipe("bmp-exo-battery", {["radar"] = 4, ["steel-plate"] = 120, ["processing-unit"] = 40, ["low-density-structure"] = 40,
    ["refined-concrete"] = 100}, nil, {energy_required = 60}),
  -- Hit-to-kill: no explosives, all guidance and propellant.
  recipe("bmp-exo-interceptor", {["processing-unit"] = 8, ["low-density-structure"] = 6, ["rocket-fuel"] = 10}, nil,
    {category = "advanced-crafting", energy_required = 45}),

  -- Each bomblet has its own fuze.
  recipe("bmp-frag-bomblet", {["explosives"] = 4, ["steel-plate"] = 2, ["electronic-circuit"] = 1}, nil, {energy_required = 4}),
  recipe("bmp-incendiary-bomblet", {["solid-fuel"] = 3, ["sulfur"] = 2, ["electronic-circuit"] = 1}, nil, {energy_required = 4}),

  recipe("bmp-engine-assembly", {["engine-unit"] = 5, ["steel-plate"] = 10, ["pipe"] = 10}, nil, {category = "advanced-crafting", energy_required = 20}),
  recipe("bmp-guidance-unit", {["advanced-circuit"] = 10, ["electronic-circuit"] = 10, ["iron-gear-wheel"] = 5}, nil, {category = "advanced-crafting", energy_required = 20}),
  recipe("bmp-airframe-section", {["steel-plate"] = 20, ["iron-plate"] = 20}, nil, {category = "advanced-crafting", energy_required = 15}),
  recipe("bmp-warhead-casing", {["steel-plate"] = 10, ["electronic-circuit"] = 2}, nil, {category = "advanced-crafting", energy_required = 10}),
})

local studies = {
  ["bmp-engine-assembly"] = "propulsion", ["bmp-guidance-unit"] = "guidance",
  ["bmp-airframe-section"] = "airframe", ["bmp-warhead-casing"] = "warhead",
}
for _, s in pairs({"propulsion", "airframe", "guidance", "warhead"}) do
  data:extend({recipe("bmp-analyze-" .. s, {["bmp-" .. s .. "-telemetry"] = 1}, {{type = "item", name = "bmp-" .. s .. "-data", amount = s == "guidance" and 2 or 1}},
    {category = "bmp-telemetry", energy_required = 15, auto_recycle = false, subgroup = "bmp-teardown", order = "0-" .. s,
      icons = data.raw.item["bmp-" .. s .. "-telemetry"].icons})})
end

for part, s in pairs(studies) do
  data:extend({recipe("bmp-study-" .. s, {[part] = 1}, {pack(s, 2)},
    {category = "bmp-teardown", energy_required = 20, auto_recycle = false, subgroup = "bmp-teardown", order = "d-" .. s,
      icons = data.raw.item[part].icons})})
end

-- Warheads can't be merged into a bigger one, but disassembly recovers the casing and most of the fill.
for name, w in pairs(require("warheads")) do
  local ingredients, recovered
  if w.builtin_only then
    goto continue
  elseif w.kind == "kinetic" then
    ingredients = {["steel-plate"] = w.steel, ["stone-brick"] = 20}
    recovered = {{type = "item", name = "steel-plate", amount = math.floor(w.steel * 0.8)}}
  elseif w.kind == "mirv" then
    ingredients = {[w.rv] = w.count}
    recovered = {{type = "item", name = w.rv, amount = w.count}}
  elseif w.kind == "he" then
    ingredients = {["bmp-warhead-casing"] = w.casings, ["explosives"] = w.explosives, ["steel-plate"] = w.steel}
    recovered = {{type = "item", name = "bmp-warhead-casing", amount = w.casings},
      {type = "item", name = "explosives", amount = math.floor(w.explosives * 0.8)}}
  else
    ingredients = {["bmp-warhead-casing"] = 1, ["bmp-" .. w.sub .. "-bomblet"] = w.count, ["electronic-circuit"] = 5}
    recovered = {{type = "item", name = "bmp-warhead-casing", amount = 1},
      {type = "item", name = "bmp-" .. w.sub .. "-bomblet", amount = w.count}}
  end
  for item, amount in pairs(w.parts or {}) do ingredients[item] = amount end -- fuzing and guidance electronics
  -- Live warheads are filled and emptied in the warhead plant; inert ballast is plain metalwork.
  local where = w.kind == "kinetic" and "advanced-crafting" or "bmp-warhead-plant"
  -- Heavier warheads take longer to fill: 15 s for 250 kg, 30 s for a ton, 110 s for five.
  local row = w.kind == "cluster" and "bmp-warheads-cluster" or "bmp-warheads"
  local make = recipe(name, ingredients, nil, {category = where, energy_required = 10 + w.mass / 50, subgroup = row,
    order = w.order})
  -- (taking apart wears the game's recycling look, so it can't be mistaken for building one)
  local undo = recipe("bmp-disassemble-" .. name, {[name] = 1}, recovered, {category = where, energy_required = 15,
    auto_recycle = false, subgroup = row .. "-undo", order = w.order,
    icons = generate_recycling_recipe_icons_from_item(data.raw.module[name]),
    localised_name = {"bmp.disassemble-recipe", {"item-name." .. name}}})
  -- Melt-pour: steam melts the charge to pour it into the casing, and steams it back out to empty one.
  if w.kind == "he" then
    for _, r in pairs({make, undo}) do r.ingredients[#r.ingredients + 1] = fluid("steam", w.explosives * 5) end
  end
  data:extend({make, undo})
  ::continue::
end

-- One launch prep recipe per missile body or rocket. Domestic bodies take their warhead from the launcher's
-- warhead slot, so there's no recipe per warhead to pick through. PREP: the startup setting on every prep and reload.
local PREP = settings.startup["bmp-prep-time-multiplier"].value
for name, l in pairs(require("launchables")) do
  local round = data.raw.item[name]
  -- Pads erect one missile (20 s, 60 s with fueling); a deployed rocket truck reloads a whole salvo of rockets.
  local m = require("missiles")[l.missile]
  local salvo = m.salvo
  local prep = recipe("bmp-prep-" .. name, {[name] = salvo or 1},
    {{type = "item", name = name, amount = 1, independent_probability = 0}},
    {category = m.launcher or (m.silo and "bmp-icbm-prep") or (m.heavy and "bmp-heavy-launch-prep" or "bmp-launch-prep"),
      energy_required = (m.reload or m.prep or (m.liquid and 60 or 20) * (m.heavy and 3 or 1)) * PREP,
      auto_recycle = false, subgroup = round.subgroup, order = round.order, icons = round.icons, hide_from_player_crafting = true,
      localised_name = {salvo and "bmp.reload-recipe" or "bmp.prep-recipe", round.localised_name or {"item-name." .. name}}})
  -- The warhead slot takes only the weight classes this body can lift (the truck preps below copy this).
  if not m.builtin then prep.allowed_module_categories = require("roll").slot_categories(m) end
  if m.liquid then
    for f, amount in pairs(FUEL) do prep.ingredients[#prep.ingredients + 1] = fluid(f, amount * (m.heavy and 3 or 1)) end
  end
  data:extend({prep})

  -- Trucks that fire a whole family carry propellant in barrels (50 per barrel) and keep the empties.
  -- Solid missiles need no propellant and erect in a third of the time.
  for _, t in pairs(require("trucks")) do
    if t.fires == m.projectile and not (t.solid_only and m.liquid) then
      local tel = table.deepcopy(prep)
      tel.name, tel.categories, tel.energy_required = "bmp-tel-prep-" .. name, {t.launcher}, (m.liquid and t.prep or t.prep / 3) * PREP
      tel.ingredients = {{type = "item", name = name, amount = 1}}
      for f, amount in pairs(m.liquid and FUEL or {}) do
        tel.ingredients[#tel.ingredients + 1] = {type = "item", name = f .. "-barrel", amount = amount / 50}
        tel.results[#tel.results + 1] = {type = "item", name = "barrel", amount = amount / 50}
      end
      data:extend({tel})
    end
  end
end
