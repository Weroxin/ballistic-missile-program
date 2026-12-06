-- What a blast does where it lands: the blast walls' shield, a deployed truck's hull passing hits on to its
-- launcher, the explosion's sprites, sound, wreck and sensor telemetry, and warheads cooking off.
local constants = require("scripts.constants")
local flights = require("scripts.flights")
local rocket_trucks = require("scripts.trucks")
local trucks, exists, spawn_wreck = constants.trucks, constants.exists, constants.spawn_wreck
local SENSOR_RADIUS, powered, give = constants.SENSOR_RADIUS, constants.powered, constants.give
local warheads, missiles, LAUNCHERS = constants.warheads, constants.missiles, constants.LAUNCHERS
local round_of, stacks_of = constants.round_of, constants.stacks_of
local hear = flights.hear
local drop_hull, clear_truck_stores = rocket_trucks.drop_hull, rocket_trucks.clear_truck_stores

local TAKES = {} -- how many takes each blast (kind, class) has: prototypes don't change during a game

-- Blast walls (bmp-blast-wall, and bmp-blast-door while shut): what stands within SHIELD_REACH tiles behind one, as seen
-- from one of the mod's blasts, takes SHIELD less of its explosion and physical damage. One wall is as good as several;
-- walls don't shield each other, and a blast that wrecks buildings outright wrecks them too (entities/walls.lua).
-- Each blast's trigger comes before its damage (entities/projectiles_and_trails.lua explosion()), so the health of
-- everything shielded is noted first and every hit on it this tick is taken down by SHIELD. Vanilla's explosions
-- aren't shielded.
local SHIELD, SHIELD_REACH = 0.5, 3
local WALLS = {"bmp-blast-wall", "bmp-blast-door"}
local shielded = {tick = -1} -- unit number -> health with the shield taken into account; this tick only, never saved
local blast_radii = require("blast")
local function shield(surface, pos, charge)
  local walls = surface.find_entities_filtered({name = WALLS, position = pos, radius = blast_radii(charge).light})
  if #walls == 0 then return end
  if shielded.tick ~= game.tick then shielded = {tick = game.tick} end
  for _, w in pairs(walls) do
    if w.type ~= "gate" or w.is_closed() then -- (a door shields only while shut)
      local wp = w.position
      local wx, wy = wp.x - pos.x, wp.y - pos.y
      for _, e in pairs(surface.find_entities_filtered({position = wp, radius = SHIELD_REACH + 4})) do -- (+4: big ones' centres)
        local u = e.unit_number
        if u and not shielded[u] and e.health and e.name ~= "bmp-blast-wall" and e.name ~= "bmp-blast-door" then
          local c, box = e.position, e.bounding_box
          local dx, dy = c.x - pos.x, c.y - pos.y
          local d = math.sqrt(dx * dx + dy * dy)
          if d > 0 then
            local along, across = (wx * dx + wy * dy) / d, math.abs(wx * dy - wy * dx) / d -- the wall on the line to it
            local half = math.max(box.right_bottom.x - box.left_top.x, box.right_bottom.y - box.left_top.y) / 2
            local nx = math.max(box.left_top.x, math.min(wp.x, box.right_bottom.x)) -- its nearest edge to the wall
            local ny = math.max(box.left_top.y, math.min(wp.y, box.right_bottom.y))
            if along > 0 and along < d and across <= half + 0.5 and (nx - wp.x) ^ 2 + (ny - wp.y) ^ 2 <= SHIELD_REACH ^ 2 then
              shielded[u] = e.health
            end
          end
        end
      end
    end
  end
end

-- One damage handler for both: the shield, and a deployed truck's hull passing what hits it on to its launcher (the
-- launcher itself is out of reach of damage: add_hull below).
-- Simplification: everything that hits a shielded entity this tick is shielded, even a second blast from its open side
local DAMAGED = {{filter = "damage-type", type = "explosion"}, {filter = "damage-type", type = "physical"}}
for name in pairs(trucks) do DAMAGED[#DAMAGED + 1] = {filter = "name", name = name .. "-hull"} end
local function on_damaged(ev)
  local e, amount = ev.entity, ev.final_damage_amount
  local u = e.unit_number
  local h = shielded.tick == ev.tick and u and shielded[u]
  if h then
    -- From its health just before this hit where that is known (not knocked to 0): something unshielded, a fire, may
    -- have hurt it since the blast's trigger noted it.
    if ev.final_health > 0 then h = ev.final_health + amount end
    amount = amount * (1 - SHIELD)
    h = h - amount
    shielded[u] = h
    if h > 0 then e.health = h end -- (even from 0: the game lets a handler keep it alive)
  end
  local launcher = u and storage.hulls[u]
  if launcher and launcher.valid then
    if launcher.health > amount then
      launcher.health = launcher.health - amount
      e.health = launcher.health
    else
      launcher.destructible = true
      local p = storage.pads[launcher.unit_number]
      launcher.die(ev.force, ev.cause)
      drop_hull(p)
    end
  end
end

-- The script triggers of the mod's blasts and impacts: bmp-boom-<kg>, bmp-fx-<kind>-<class>, bmp-impact-<kind>.
local function on_trigger(e)
  local pos = e.target_position or e.source_position
  local charge = e.effect_id:match("^bmp%-boom%-(%d+)$")
  if charge then
    if pos then
      shield(game.get_surface(e.surface_index), pos, tonumber(charge))
      hear(e.surface_index, pos, tonumber(charge))
    end
    return
  end
  local fx_kind, fx_class = e.effect_id:match("^bmp%-fx%-(%a+)%-(%d+)$")
  if fx_kind then -- the blast sprites (prototypes/explosions.lua): one random take, its core (with its fire) and its dust
    -- HE up to 300 kg uses the takes simulated small (a small blast isn't a shrunk big one: more flash, less dust)
    if fx_kind == "he" and tonumber(fx_class) <= 300 and exists("bmp-fx-hesmall-1-core-" .. fx_class) then
      fx_kind = "hesmall"
    end
    local key = fx_kind .. "-" .. fx_class
    local takes = TAKES[key]
    if not takes then
      takes = 0
      while exists("bmp-fx-" .. fx_kind .. "-" .. (takes + 1) .. "-core-" .. fx_class) do takes = takes + 1 end
      TAKES[key] = takes
    end
    if not pos or takes == 0 then return end
    local surface, take = game.get_surface(e.surface_index), math.random(takes)
    for _, part in pairs({"core", "dust"}) do
      local name = "bmp-fx-" .. fx_kind .. "-" .. take .. "-" .. part .. "-" .. fx_class
      if exists(name) then surface.create_entity({name = name, position = pos}) end
    end
    return
  end
  local kind = e.effect_id:match("^bmp%-impact%-(.+)$")
  if not kind or not pos or kind == "rocket" then return end
  local surface = game.get_surface(e.surface_index)
  if kind == "debris" then
    if math.random() < 0.4 then spawn_wreck(surface, pos, "bmp-missile-debris") end
    return
  end
  if kind ~= "hit" then spawn_wreck(surface, pos) end
  for _, sensor in pairs(surface.find_entities_filtered({name = "bmp-test-sensor", position = pos, radius = SENSOR_RADIUS})) do
    if not powered(sensor) then goto unpowered end
    give(sensor, "bmp-guidance-telemetry", 2)
    give(sensor, kind == "breakup" and "bmp-airframe-telemetry" or "bmp-warhead-telemetry", 2)
    ::unpowered::
  end
end

-- Warheads cook off: a destroyed warhead plant, chest, wagon or vehicle sets off the warheads and bomblets in it (a
-- plant its loose explosives and the craft in progress too), with the warheads' own effects: the HE as one blast, the
-- HE warheads' blast nearest its weight; frag and incendiary bomblets (loose or in cluster warheads) thrown out to go
-- off as bomblets. Not all of it goes off: COOKOFF of it. Insensitive munitions mostly burn instead: a tenth goes off,
-- the rest burns (an incendiary bomblet a 100 kg). Whatever holds warheads in the blast goes up in turn. Characters
-- are left out (a player carrying one would be a bomb), and so is plain explosives outside the plant (vanilla's).
local HOLDS = {explosives = {kg = 10}, ["bmp-frag-bomblet"] = {frag = 1}, ["bmp-incendiary-bomblet"] = {incendiary = 1}}
local CLASSES = {} -- the bmp-cookoff-<kg> blasts (prototypes/entities/projectiles_and_trails.lua)
for name, w in pairs(warheads) do
  if w.kind == "he" then CLASSES[#CLASSES + 1] = w.mass end
  if w.builtin_only then -- (part of a round, never in a plant)
  elseif w.kind == "he" then HOLDS[name] = {kg = w.mass}
  elseif w.kind == "mirv" then HOLDS[name] = {kg = w.count * warheads[w.rv].mass}
  elseif w.kind == "cluster" then HOLDS[name] = {[w.sub] = w.count} end
end
for item, m in pairs(missiles) do
  if m.builtin then HOLDS[item] = {kg = warheads[m.builtin].mass * (m.salvo and 0.1 or 1)} end
end
local COOKOFF = 0.6

local function throw(s, pos, sub, n)
  for _ = 1, math.min(n, 20) do
    local a, r = math.random() * 2 * math.pi, 3 + math.random() * 10
    s.create_entity({name = "bmp-bomblet-" .. sub, position = pos, target = {x = pos.x + math.cos(a) * r,
      y = pos.y + math.sin(a) * r}, speed = r / math.random(20, 60)}) -- (they land over a second or so)
  end
end

local death_filters = {{filter = "name", name = "bmp-warhead-plant"}, {filter = "type", type = "container"},
  {filter = "type", type = "logistic-container"}, {filter = "type", type = "cargo-wagon"}, {filter = "type", type = "car"},
  {filter = "type", type = "spider-vehicle"}}
for name in pairs(LAUNCHERS) do death_filters[#death_filters + 1] = {filter = "name", name = name} end

local function on_died(ev)
  local e, n = ev.entity, {kg = 0, frag = 0, incendiary = 0}
  local plant = e.name == "bmp-warhead-plant"
  local function add(name, count)
    if name == "explosives" and not plant then return end
    for k, v in pairs(HOLDS[name] or {}) do n[k] = n[k] + v * count end
  end
  for i = 1, e.get_max_inventory_index() do
    local inv = e.get_inventory(i)
    for _, it in pairs(inv and inv.get_contents() or {}) do add(it.name, it.count) end
  end
  if LAUNCHERS[e.name] or trucks[e.name] then
    local p = storage.pads[e.unit_number] or storage.trucks[e.unit_number]
    local r = p and p.ready
    if r then
      local m = missiles[r.item]
      add(r.item, m.salvo or 1)
      if not m.builtin then add(r.warhead, 1) end
      if r.fueled then n.kg = n.kg + m.pad_mass end
    elseif LAUNCHERS[e.name] and p and e.products_finished > p.finished then
      -- Prep finished between pad polls. The fitted warhead is still in the slot.
      local recipe = e.get_recipe()
      local item = p.crafting_item or (recipe and round_of(recipe.name))
      if item then
        local m = missiles[item]
        add(item, m.salvo or 1)
        if m.liquid then n.kg = n.kg + m.pad_mass end
      end
    end
  end
  if LAUNCHERS[e.name] then
    drop_hull(storage.pads[e.unit_number])
    for _, stack in stacks_of(storage.cargo[e.unit_number]) do add(stack.name, stack.count) end
    clear_truck_stores(e.unit_number)
    for _, salvo in ipairs(storage.salvos) do
      if salvo.pad == e then add(salvo.item, salvo.left) end
    end
    for _, launch in ipairs(storage.launching) do
      if launch.pad == e and not launch.closing then
        local round = launch.plan
        add(round.warhead, 1)
        if missiles[round.item].liquid then n.kg = n.kg + missiles[round.item].pad_mass end
      end
    end
  end
  local recipe = (plant or LAUNCHERS[e.name]) and e.is_crafting() and e.get_recipe() -- (its ingredients are already taken out)
  for _, x in pairs(recipe and recipe.ingredients or {}) do
    if x.type == "item" then add(x.name, x.amount) end
  end
  if n.kg + n.frag + n.incendiary == 0 then return end
  n.kg, n.frag, n.incendiary = n.kg * COOKOFF, math.floor(n.frag * COOKOFF + 0.5), math.floor(n.incendiary * COOKOFF + 0.5)
  if e.force.technologies["bmp-insensitive-munitions"].researched then
    -- (a frag bomblet: ~85 kg, entities/projectiles_and_trails.lua FRAG)
    n.incendiary = n.incendiary + math.floor((n.kg + n.frag * 85) / 100)
    n.kg, n.frag = n.kg * 0.1, math.floor(n.frag * 0.1)
  end
  local s, pos = e.surface, e.position
  if n.kg > 0 then
    -- Capped at the biggest warhead's blast (5 t) a store; add bigger classes if that reads too small
    local class, off = nil, math.huge -- the nearest on a log scale (900 kg: the 1000 kg blast)
    for _, c in pairs(CLASSES) do
      local d = math.abs(math.log(n.kg / c))
      if d < off then class, off = c, d end
    end
    s.create_entity({name = "bmp-cookoff-" .. class, position = pos, target = {x = pos.x + 0.5, y = pos.y}, speed = 0.5})
  end
  throw(s, pos, "frag", n.frag)
  throw(s, pos, "incendiary", n.incendiary)
end

return {
  DAMAGED = DAMAGED, on_damaged = on_damaged, on_trigger = on_trigger, death_filters = death_filters,
  on_died = on_died,
}
