local warheads = require("warheads")

local function icon(path, tint)
  return {{icon = "__base__/graphics/icons/" .. path .. ".png", tint = tint}}
end

data:extend({
  {type = "item-subgroup", name = "bmp-missiles", group = "combat", order = "z-a"},
  {type = "item-subgroup", name = "bmp-rounds", group = "combat", order = "z-b"},
  {type = "item-subgroup", name = "bmp-warheads", group = "combat", order = "z-c"},
  -- (the warhead plant's recipe picker: a row each for HE + MIRV and clusters, built, then taken apart)
  {type = "item-subgroup", name = "bmp-warheads-cluster", group = "combat", order = "z-c1"},
  {type = "item-subgroup", name = "bmp-warheads-undo", group = "combat", order = "z-c2"},
  {type = "item-subgroup", name = "bmp-warheads-cluster-undo", group = "combat", order = "z-c3"},
  {type = "item-subgroup", name = "bmp-parts", group = "intermediate-products", order = "z-a"},
  {type = "item-subgroup", name = "bmp-teardown", group = "intermediate-products", order = "z-b"},
})

local buildings = {
  {"bmp-launch-pad", icon("artillery-turret"), "a"},
  {"bmp-ground-station", icon("radar", {0.7, 0.8, 1}), "a2"},
  {"bmp-signal-scanner", icon("radar", {1, 0.75, 0.45}), "a1"},
  {"bmp-heavy-launch-pad", icon("artillery-turret", {0.8, 0.7, 0.9}), "a0"},
  {"bmp-icbm-silo", icon("rocket-silo", {0.85, 0.8, 0.7}), "a00", 1},
  {"bmp-early-warning-radar", icon("radar", {1, 0.5, 0.5}), "a3"},
  {"bmp-early-warning-aesa", icon("radar", {0.55, 0.6, 1}), "a4"},
  {"bmp-test-sensor", icon("radar", {0.8, 1, 0.8}), "b"},
  {"bmp-re-workshop", icon("assembling-machine-3", {0.7, 0.8, 1}), "d"},
  {"bmp-telemetry-lab", icon("lab", {0.7, 0.8, 1}), "c"},
  {"bmp-teardown-workshop", icon("assembling-machine-3", {1, 0.8, 0.6}), "c2"},
  {"bmp-warhead-plant", icon("chemical-plant", {1, 0.6, 0.5}), "d2"},
}
local trucks = require("trucks")
local LAUNCHER_NAMES = {"bmp-launch-pad", "bmp-heavy-launch-pad", "bmp-icbm-silo"} -- what the remote's shift-drag can link
for name, t in pairs(trucks) do
  buildings[#buildings + 1] = {name, icon("car", t.tint), string.format("0-%03d", t.deploy), 1}
  LAUNCHER_NAMES[#LAUNCHER_NAMES + 1] = t.launcher
end
for _, b in pairs(buildings) do
  data:extend({{type = "item", name = b[1], icons = b[2], subgroup = "bmp-missiles", order = b[3],
    stack_size = b[4] or 10, place_result = b[1]}})
end

data:extend({
  {type = "item", name = "bmp-blast-wall", icons = icon("wall", {0.55, 0.55, 0.6}), subgroup = "defensive-structure",
    order = "a[wall]-c[bmp-blast-wall]", place_result = "bmp-blast-wall", stack_size = 100},
  {type = "item", name = "bmp-blast-door", icons = icon("gate", {0.55, 0.55, 0.6}), subgroup = "defensive-structure",
    order = "a[wall]-d[bmp-blast-door]", place_result = "bmp-blast-door", stack_size = 50},
})

-- Air defense: gun turrets, interceptor batteries and their ammo, all from airdefense.lua.
data:extend({
  {type = "item-subgroup", name = "bmp-air-defense", group = "combat", order = "z-0"},
  {type = "ammo-category", name = "bmp-flak"},
})
for name, d in pairs(require("airdefense")) do
  local icons = d.interceptor and {{icon = "__space-age__/graphics/icons/rocket-turret.png", tint = d.tint}}
    or icon("gun-turret", d.tint)
  data:extend({{type = "item", name = name, icons = icons, subgroup = "bmp-air-defense", order = d.order,
    stack_size = name == "bmp-flak-turret" and 20 or 10, place_result = name}})
  if d.interceptor then
    data:extend({
      {type = "ammo-category", name = d.category},
      {type = "ammo", name = d.interceptor, icons = icon("rocket", d.tint), subgroup = "bmp-air-defense",
        order = "z-" .. d.order, stack_size = 10, ammo_category = d.category, ammo_type = {action = {type = "direct",
          action_delivery = {type = "projectile", projectile = "bmp-interceptor", starting_speed = 1}}}},
    })
  end
end
local flak = table.deepcopy(data.raw.ammo["firearm-magazine"].ammo_type)
local function as_array(value)
  return value and (value.type and {value} or value) or {}
end
for _, action in pairs(as_array(flak.action)) do
  for _, delivery in pairs(as_array(action.action_delivery)) do
    for _, e in pairs(as_array(delivery.target_effects)) do
      if e.type == "damage" then e.damage.amount = 6 end
    end
  end
end
data:extend({
  {type = "ammo", name = "bmp-flak-shells", icons = icon("explosive-cannon-shell", {0.75, 0.8, 0.5}), subgroup = "bmp-air-defense",
    order = "y", stack_size = 100, magazine_size = 10, ammo_category = "bmp-flak", ammo_type = flak},
})

local missile_tints = {["bmp-imported-srbm"] = nil, ["bmp-aged-imported-srbm"] = {0.75, 0.55, 0.4}, ["bmp-copy-1-srbm"] = {0.6, 0.9, 0.6},
  ["bmp-copy-2-er-srbm"] = {0.55, 0.75, 0.95}, ["bmp-copy-3-mrbm"] = {0.95, 0.75, 0.55}, ["bmp-vanguard-srbm"] = {0.9, 0.9, 0.75},
  ["bmp-kiln-mrbm"] = {0.8, 0.6, 0.45}}

data:extend({
  {
    type = "item", name = "bmp-imported-srbm", icons = icon("rocket"), subgroup = "bmp-rounds", order = "a",
    stack_size = 1, spoil_ticks = 3 * 60 * 60 * 60, spoil_result = "bmp-aged-imported-srbm",
  },
  {type = "item", name = "bmp-aged-imported-srbm", icons = icon("rocket", missile_tints["bmp-aged-imported-srbm"]),
    subgroup = "bmp-rounds", order = "b", stack_size = 1},
  {type = "item", name = "bmp-copy-1-srbm", icons = icon("rocket", missile_tints["bmp-copy-1-srbm"]),
    subgroup = "bmp-missiles", order = "m", stack_size = 1},
  {type = "item", name = "bmp-copy-2-er-srbm", icons = icon("rocket", missile_tints["bmp-copy-2-er-srbm"]),
    subgroup = "bmp-missiles", order = "n", stack_size = 1},
  {type = "item", name = "bmp-vanguard-srbm", icons = icon("rocket", missile_tints["bmp-vanguard-srbm"]),
    subgroup = "bmp-missiles", order = "n2", stack_size = 1},
  {type = "item", name = "bmp-kiln-mrbm", icons = icon("rocket", missile_tints["bmp-kiln-mrbm"]),
    subgroup = "bmp-missiles", order = "o2", stack_size = 1},
  {type = "item", name = "bmp-horizon-icbm", icons = icon("rocket", {0.95, 0.95, 0.9}), subgroup = "bmp-missiles",
    order = "p", stack_size = 1},
  {type = "item", name = "bmp-solid-motor", icons = icon("rocket-fuel", {0.85, 0.8, 0.65}), subgroup = "bmp-parts",
    order = "a1", stack_size = 10},
  {type = "item", name = "bmp-derelict-mrbm", icons = icon("rocket", {0.85, 0.7, 0.85}), subgroup = "bmp-rounds", order = "c",
    stack_size = 1, spoil_ticks = 3 * 60 * 60 * 60, spoil_result = "bmp-corroded-mrbm"},
  {type = "item", name = "bmp-corroded-mrbm", icons = icon("rocket", {0.7, 0.5, 0.5}), subgroup = "bmp-rounds", order = "d",
    stack_size = 1},
  {type = "item", name = "bmp-copy-3-mrbm", icons = icon("rocket", missile_tints["bmp-copy-3-mrbm"]),
    subgroup = "bmp-missiles", order = "o", stack_size = 1},
  {type = "item", name = "bmp-mrbm-engine", icons = icon("engine-unit", {0.9, 0.55, 0.8}), subgroup = "bmp-parts",
    order = "a0", stack_size = 10},
  {type = "item", name = "bmp-barrage-rocket", icons = icon("explosive-rocket", {0.85, 0.85, 0.7}),
    subgroup = "bmp-rounds", order = "0", stack_size = 40},
  {type = "item", name = "bmp-heavy-rocket", icons = icon("explosive-rocket", {0.6, 0.7, 0.5}),
    subgroup = "bmp-rounds", order = "0b", stack_size = 24},
  {type = "item", name = "bmp-siege-rocket", icons = icon("explosive-rocket", {0.75, 0.55, 0.4}),
    subgroup = "bmp-rounds", order = "0c", stack_size = 8},
  {type = "item", name = "bmp-quake-rocket", icons = icon("rocket", {0.65, 0.65, 0.7}),
    subgroup = "bmp-rounds", order = "0d", stack_size = 1},
  {
    type = "selection-tool", name = "bmp-missile-remote", icons = icon("artillery-targeting-remote", {1, 0.5, 0.5}),
    -- Spawned from the shortcut bar like the artillery remote, so it works in map view.
    subgroup = "bmp-missiles", order = "z", stack_size = 1, auto_recycle = false,
    flags = {"only-in-cursor", "not-stackable", "spawnable"},
    select = {border_color = {1, 0.2, 0.2}, cursor_box_type = "not-allowed", mode = {"nothing"}},
    alt_select = {border_color = {0.3, 0.8, 1}, cursor_box_type = "entity", mode = {"any-entity", "same-force"},
      entity_filters = LAUNCHER_NAMES},
  },
  {type = "item", name = "bmp-missile-wreckage", icons = icon("crash-site-spaceship-wreck-small-1"),
    subgroup = "bmp-parts", order = "z", stack_size = 50},
  {type = "item", name = "bmp-frag-bomblet", icons = icon("grenade"), subgroup = "bmp-parts", order = "b1", stack_size = 50},
  {type = "item", name = "bmp-incendiary-bomblet", icons = icon("grenade", {1, 0.5, 0.2}), subgroup = "bmp-parts",
    order = "b2", stack_size = 50},
})

-- Warheads go in a launcher's warhead slot: module-type items of their own category, with no effect, that fit
-- nothing else (data-final-fixes.lua keeps them out of every other machine and beacon).
local tints = {he = {1, 0.6, 0.6}, frag = {0.9, 0.9, 0.6}, incendiary = {1, 0.5, 0.2}, thermobaric = {1, 0.75, 0.3},
  mirv = {0.7, 0.8, 1}}
local looks = {kinetic = "steel-plate", he = "explosives", cluster = "cluster-grenade", thermobaric = "explosives",
  mirv = "cluster-grenade"}
local kind_order = {kinetic = "a", he = "b", cluster = "c", thermobaric = "d", mirv = "e"}
for _, c in pairs(require("roll").slot_categories()) do data:extend({{type = "module-category", name = c}}) end
for name, w in pairs(warheads) do
  w.icons = icon(looks[w.kind], tints[w.sub or w.kind])
  w.order = kind_order[w.kind] .. (w.sub or "") .. string.format("%04d", w.mass or w.count)
  if not w.builtin_only then
    data:extend({{type = "module", name = name, icons = w.icons, subgroup = "bmp-warheads", order = w.order, stack_size = 5,
      category = require("roll").warhead_category(w), tier = 1, effect = {}}})
  end
end
data:extend({{type = "item", name = "bmp-thermobaric-rocket", icons = icon("explosive-rocket", {1, 0.7, 0.35}),
  subgroup = "bmp-rounds", order = "0a", stack_size = 40}})

data:extend({{
  type = "shortcut", name = "bmp-give-missile-remote", order = "e[bmp-missile-remote]", action = "spawn-item",
  item_to_spawn = "bmp-missile-remote", unavailable_until_unlocked = true,
  technology_to_unlock = settings.startup["bmp-rocket-artillery"].value and "bmp-rocket-artillery" or "bmp-foreign-supplier",
  -- (tools/shortcut.py: a missile diving onto a reticle, drawn like vanilla's glyphs)
  icon = "__ballistic-missile-program__/graphics/shortcut/bmp-missile-remote-x56.png", icon_size = 56,
  small_icon = "__ballistic-missile-program__/graphics/shortcut/bmp-missile-remote-x24.png", small_icon_size = 24,
}})
-- Range-layer toggles beside it (scripts/remote.lua layers): each shows one kind of reach for all of the force's, on
-- the map and in the world, while it is on. (Glyphs: tools/shortcut.py.)
local FIRST = settings.startup["bmp-rocket-artillery"].value and "bmp-rocket-artillery" or "bmp-foreign-supplier"
for i, l in ipairs({{"ew", "bmp-early-warning"}, {"launchers", FIRST}, {"telemetry", FIRST}, {"air-defense", "bmp-flak-turret"}}) do
  if l[1] ~= "air-defense" or settings.startup["bmp-air-defense"].value then
    local glyph = "__ballistic-missile-program__/graphics/shortcut/bmp-show-" .. l[1]
    data:extend({{type = "shortcut", name = "bmp-show-" .. l[1], order = "e[bmp-missile-remote]-" .. i, action = "lua",
      toggleable = true, unavailable_until_unlocked = true, technology_to_unlock = l[2],
      icon = glyph .. "-x56.png", icon_size = 56, small_icon = glyph .. "-x24.png", small_icon_size = 24}})
  end
end

-- Circuit signals (scripts/circuit.lua). Icons: tools/signal_icons.py (64 px with their mipmaps, like vanilla's).
data:extend({{type = "item-subgroup", name = "bmp-signals", group = "signals", order = "zz"}})
for i, name in ipairs({"bmp-ready", "bmp-fire", "bmp-fire-error", "bmp-incoming", "bmp-eta", "bmp-engaging", "bmp-kills",
  "bmp-fix", "bmp-fix-radius"}) do
  data:extend({{type = "virtual-signal", name = name, icon = "__ballistic-missile-program__/graphics/signal/" .. name .. ".png",
    subgroup = "bmp-signals", order = string.format("%02d", i)}})
end

-- Tooltips: range and effect for every round, body and warhead.
local missiles, blast = require("missiles"), require("blast")
-- Stats in every missile, rocket and warhead tooltip: what it weighs, what it does, what carries it and how far.
local roll = require("roll")
local function field(name, value, order) return {name = {"bmp.tt-" .. name}, value = value, order = order} end
local function n(x) return tostring(math.floor(x + 0.5)) end
local function blast_value(mass, key)
  local b = blast(mass)
  return {key or "bmp.tt-blast-value", n(b.severe), n(b.heavy), n(b.light)}
end
-- Effect lines for a warhead (order 20+).
local function warhead_fields(w)
  local f = {field("weight", {"bmp.tt-weight-value", n(w.mass)}, 19)}
  if w.kind == "he" then
    f[#f + 1] = field("blast", blast_value(w.mass), 20)
  elseif w.kind == "thermobaric" then
    f[#f + 1] = field("blast", blast_value(w.mass * w.blast_mult, "bmp.tt-thermobaric-value"), 20)
  elseif w.kind == "kinetic" then
    -- (prototypes/entities/projectiles_and_trails.lua kinetic: what it wrecks, its radius scaled like a blast's)
    local r = (1.5 + w.mass / 400) * settings.startup["bmp-blast-radius-multiplier"].value
    f[#f + 1] = field("impact", {"bmp.tt-impact-value", n(r + 1.5)}, 20)
  elseif w.kind == "mirv" then
    f[#f + 1] = field("mirv", {"bmp.tt-mirv-value", tostring(w.count), {"item-name." .. w.rv}, n(w.footprint)}, 20)
    f[#f + 1] = field("blast", blast_value(warheads[w.rv].mass, "bmp.tt-blast-each"), 21)
  else
    f[#f + 1] = field("submunitions", {"bmp.tt-sub-value", tostring(w.count), {"item-name.bmp-" .. w.sub .. "-bomblet"},
      n(3 + w.count * 0.8)}, 20)
    f[#f + 1] = field("bomblet", {"bmp.tt-bomblet-" .. w.sub}, 21)
  end
  return f
end
-- Prep time in seconds, as in recipes.lua's launch prep recipes.
local function prep_seconds(m)
  return (m.reload or m.prep or (m.liquid and 60 or 20) * (m.heavy and 3 or 1)) * settings.startup["bmp-prep-time-multiplier"].value
end
local function launch_site(m)
  if m.launcher then return {"entity-name." .. m.launcher} end
  if m.silo then return {"entity-name.bmp-icbm-silo"} end
  local truck
  for t, def in pairs(trucks) do
    if def.fires == m.projectile and not (def.solid_only and m.liquid) then truck = t end
  end
  local pad = {"entity-name." .. (m.heavy and "bmp-heavy-launch-pad" or "bmp-launch-pad")}
  return truck and {"bmp.tt-or", pad, {"entity-name." .. truck}} or pad
end
local function missile_fields(m, range, warhead_line)
  local arc = math.max(m.salvo and 10 or 180, range / m.speed) * settings.startup["bmp-flight-time-multiplier"].value
  local f = {
    field("range", {"bmp.tt-range-value", n(m.min_range), tostring(math.floor(range))}, 10), -- (as round_range)
    warhead_line,
    -- Rockets scatter in an ellipse (roll.lua impact, m.spread along/across): its median miss is about
    -- 0.562 sigma_long + 0.617 sigma_short.
    field("cep", {"bmp.tt-cep-value", n(range * (m.spread and 0.562 * m.spread[1] + 0.617 * m.spread[2] or m.cep or 0.05))}, 30),
    field("prep", {m.salvo and "bmp.tt-reload-value" or "bmp.tt-prep-value", n(prep_seconds(m))}, 31),
    field("propellant", {m.liquid and "bmp.tt-liquid" or "bmp.tt-solid"}, 32),
    field("launch-site", launch_site(m), 33),
    field("speed", {"bmp.tt-speed-value", string.format("%.1f", (arc + (m.salvo and 0 or 150)) / 60)}, 34),
  }
  if m.salvo then f[#f + 1] = field("salvo", {"bmp.tt-salvo-value", tostring(m.salvo), tostring(m.salvo_seconds)}, 5) end
  if not m.salvo then -- (an engine failing on the launcher: missiles.lua pad_mass, as a blast)
    f[#f + 1] = field("pad-blast", blast_value(m.pad_mass), 35)
  end
  return f
end
for name, m in pairs(missiles) do
  local f
  if m.builtin then
    local w = warheads[m.builtin]
    f = missile_fields(m, m.range, field("warhead", {"item-name." .. m.builtin}, 15))
    for _, x in pairs(warhead_fields(w)) do f[#f + 1] = x end
  else
    f = missile_fields(m, m.range, field("warhead", {"bmp.tt-warhead-slot-max", n(m.max_warhead), n(m.payload)}, 15))
  end
  data.raw.item[name].custom_tooltip_fields = f
end
-- Warheads also list every body that can lift them, with the range it gets there.
for name, w in pairs(warheads) do
  if not w.builtin_only then
    local bodies = {}
    for body, m in pairs(missiles) do
      if not m.builtin and w.mass <= m.max_warhead and (not w.icbm_only or m.projectile == "icbm") then
        bodies[#bodies + 1] = {body, math.min(m.range * roll.range_factor(m.payload, w.mass), m.max_range or math.huge)}
      end
    end
    table.sort(bodies, function(a, b) return a[2] < b[2] end)
    local fits = {""}
    for i, b in ipairs(bodies) do
      -- (whole tiles, rounded down as targeting does: constants.lua round_range)
      if i <= 8 then fits[#fits + 1] = {"", i > 1 and ", " or "", {"item-name." .. b[1]}, " ", tostring(math.floor(b[2]))} end
    end
    local f = warhead_fields(w)
    f[#f + 1] = field("fits", {"bmp.tt-fits-value", fits}, 25)
    data.raw.module[name].custom_tooltip_fields = f
  end
end

local parts = {
  {"bmp-engine-assembly", icon("engine-unit", {1, 0.7, 0.5})},
  {"bmp-guidance-unit", icon("advanced-circuit", {0.6, 0.8, 1})},
  {"bmp-airframe-section", icon("low-density-structure", {0.8, 0.8, 0.8})},
  {"bmp-warhead-casing", icon("explosives", {1, 0.6, 0.6})},
}
for i, p in pairs(parts) do
  data:extend({{type = "item", name = p[1], icons = p[2], subgroup = "bmp-parts", order = "a" .. i, stack_size = 20}})
end

local packs = {
  propulsion = {1, 0.55, 0.3},
  airframe = {0.75, 0.75, 0.75},
  guidance = {0.4, 0.7, 1},
  warhead = {1, 0.3, 0.3},
}
local n = 0
for s, tint in pairs(packs) do
  n = n + 1
  data:extend({
    {
      type = "tool", name = "bmp-" .. s .. "-data", icons = icon("utility-science-pack", tint),
      subgroup = "science-pack", order = "z-bmp-" .. n, stack_size = 200, durability = 1,
    },
    {
      type = "item", name = "bmp-" .. s .. "-telemetry", icons = icon("processing-unit", tint),
      subgroup = "bmp-parts", order = "t" .. n, stack_size = 500,
    },
  })
end

-- Liquid propellants for Scud-style missiles: fuel and a corrosive oxidizer. Barrels are generated by base.
data:extend({
  {type = "fluid", name = "bmp-missile-fuel", icons = {{icon = "__base__/graphics/icons/fluid/light-oil.png", icon_size = 64, tint = {1, 0.85, 0.45}}}, subgroup = "fluid",
    order = "z-bmp-a", default_temperature = 15, base_color = {0.75, 0.6, 0.25}, flow_color = {1, 0.85, 0.45}},
  {type = "fluid", name = "bmp-oxidizer", icons = {{icon = "__base__/graphics/icons/fluid/sulfuric-acid.png", icon_size = 64, tint = {1, 0.45, 0.25}}}, subgroup = "fluid",
    order = "z-bmp-b", default_temperature = 15, base_color = {0.7, 0.25, 0.1}, flow_color = {1, 0.45, 0.25}},
})

-- Custom icons (tools/sprites.py) replace the tinted vanilla placeholders wherever one has been rendered.
for _, kind in pairs({"item", "module", "ammo", "tool", "selection-tool", "fluid"}) do
  for name, p in pairs(data.raw[kind] or {}) do
    if require("prototypes.sprites").icons[name] then
      p.icon, p.icons = nil, {{icon = "__ballistic-missile-program__/graphics/icons/" .. name .. ".png", icon_size = 64}}
    end
  end
end
