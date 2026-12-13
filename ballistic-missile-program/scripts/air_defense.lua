-- Air defense: which site engages which flight and when, interceptor launches and gun fire, kills and their
-- debris, and the turret panel that picks what to engage.
local constants = require("scripts.constants")
local geometry = require("scripts.geometry")
local flights = require("scripts.flights")
local soft, tech_level, INTERCEPTOR_EXTRA = constants.soft, constants.tech_level, constants.INTERCEPTOR_EXTRA
local roll, INTERCEPTOR_STEP, airdefense = constants.roll, constants.INTERCEPTOR_STEP, constants.airdefense
local INTERCEPTOR_SPEED, AIR_DEFENSE = constants.INTERCEPTOR_SPEED, constants.AIR_DEFENSE
local missiles, MANEUVER = constants.missiles, constants.MANEUVER
local bump, exists, station_near, give = constants.bump, constants.exists, constants.station_near, constants.give
local gps = constants.gps
local distance, locate = geometry.distance, geometry.locate
local kill_flight, hear = flights.kill_flight, flights.hear

local AD = {}

function AD.is_gun(name)
  return airdefense[name] and not airdefense[name].interceptor
end

-- The native targeting controls also appear in the turret window. A gun with native targets
-- or circuit-controlled targeting is doing biter defense, however those settings were changed.
function AD.biter_defense(t)
  if t.type == "entity-ghost" then return t.tags and t.tags.bmp_biter_defense == true or false end
  if not AD.is_gun(t.name) then return false end
  if not t.ignore_unprioritised_targets or next(t.priority_targets) then return true end
  local cb = t.get_control_behavior()
  return cb and (cb.set_priority_list or cb.set_ignore_unlisted_targets) or false
end

function AD.set_mode(t, biter)
  if not biter then
    local cb = t.get_control_behavior()
    if cb then
      cb.set_priority_list = false
      cb.set_ignore_unlisted_targets = false
    end
    -- priority_targets omits empty slots. Clear the occupied slots by their native index.
    local left, index = #t.priority_targets, 1
    while left > 0 do
      if t.get_priority_target(index) then
        t.set_priority_target(index, nil)
        left = left - 1
      else
        index = index + 1
      end
    end
  end
  t.ignore_unprioritised_targets = not biter
end

-- A fresh gun and an ordinary biter-defense gun have identical native settings.
-- The blueprint tag distinguishes them when a construction robot revives the ghost.
function AD.restore_mode(t, tags)
  if not AD.is_gun(t.name) then return end
  local biter = tags and tags.bmp_biter_defense == true or false
  if biter ~= AD.biter_defense(t) then AD.set_mode(t, biter) end
end

-- A site's own choice of what to engage (storage.ad_targets; a ghost keeps it in its tags), or nil.
local function targets_of(t)
  if t.type == "entity-ghost" then return t.tags and t.tags.bmp_ad_targets end
  local set = storage.ad_targets[t.unit_number]
  return set and next(set) and set or nil
end

-- Blueprints, ghosts and pasted settings carry that choice as the bmp_ad_targets tag; a site built from one takes it.
function AD.restore_targets(t, tags)
  if airdefense[t.name] and tags and tags.bmp_ad_targets then
    storage.ad_targets[t.unit_number] = table.deepcopy(tags.bmp_ad_targets)
  end
end

function AD.setup_blueprint(e)
  local bp = e.record or e.stack or game.get_player(e.player_index).blueprint_to_setup
  if not (bp and bp.valid) or (bp.object_name == "LuaItemStack" and not bp.valid_for_read)
    or not bp.is_blueprint_setup() then return end
  for i, t in pairs(e.mapping.get()) do
    if t.valid then
      local ghost = t.type == "entity-ghost"
      local name = ghost and t.ghost_name or t.name
      if AD.is_gun(name) then
        bp.set_blueprint_entity_tag(i, "bmp_biter_defense", AD.biter_defense(t))
      end
      local set = airdefense[name] and targets_of(t)
      if set then bp.set_blueprint_entity_tag(i, "bmp_ad_targets", set) end
    end
  end
end

-- Undo records include the gun's native blueprint settings. A restored ghost also
-- needs the mode tag for its eventual revival.
function AD.on_undo(e)
  for _, action in ipairs(e.actions) do
    local bp = action.target
    if (action.type == "removed-entity" or action.type == "built-entity")
      and bp and AD.is_gun(bp.name) and action.surface_index then
      local surface = game.get_surface(action.surface_index)
      local cb = bp.control_behavior or {}
      local biter = bp.tags and bp.tags.bmp_biter_defense
      if biter == nil then
        biter = not bp["ignore-unprioritised"] or next(bp["priority-list"] or {}) ~= nil
          or cb.set_priority_list or cb.set_ignore_unlisted_targets or false
      end
      if surface then
        local ghost = surface.find_entities_filtered({position = bp.position, ghost_name = bp.name})[1]
        if ghost then
          local tags = ghost.tags or {}
          tags.bmp_biter_defense = biter
          ghost.tags = tags
        else
          local t = surface.find_entity(bp.name, bp.position)
          if t and not t.to_be_deconstructed() then AD.restore_mode(t, {bmp_biter_defense = biter}) end
        end
      end
    end
  end
end

-- The first loaded ammo stack. An engagement fires `rounds` (airdefense.lua ammo) out of it: a gun's burst takes
-- rounds out of its magazines, not whole magazines; a battery fires one interceptor. The last rounds of a stack still
-- make a (shorter) burst.
function AD.ammo(turret)
  local inv = turret.get_inventory(defines.inventory.turret_ammo)
  for i = 1, #inv do
    if inv[i].valid_for_read then return inv[i] end
  end
end
function AD.spend(stack, rounds)
  while rounds > 0 and stack.valid_for_read do
    local n = math.min(rounds, stack.ammo)
    if n <= 0 then break end
    stack.drain_ammo(n)
    rounds = rounds - n
  end
end

function AD.chance(t, def, base, quality)
  local level, fired = 0, 0
  if def.learns then
    level = soft(tech_level(t.force, def.learns), 3, INTERCEPTOR_EXTRA)
    fired = (storage.launches[t.force.index] or {})[t.name] or 0
  end
  return math.min(1, math.min(2 * base, 0.9, 1 - roll.failure_chance(base, level, quality, fired, INTERCEPTOR_STEP))
    * settings.global["bmp-intercept-multiplier"].value)
end

function AD.available(unit, at, cooldown)
  local bookings = storage.ad_free[unit]
  if type(bookings) == "number" then -- older saves kept the end of the last cooldown
    bookings = {bookings - cooldown}
    storage.ad_free[unit] = bookings
  end
  for i = #(bookings or {}), 1, -1 do
    local booked = bookings[i]
    if booked + cooldown <= game.tick then table.remove(bookings, i)
    elseif math.abs(booked - at) < cooldown then return false end
  end
  return true
end

-- What each air-defense site shoots at: a player's choice per projectile family, else the site's default.
local FAMILIES = {"rocket", "heavy-rocket", "siege-rocket", "quake-rocket", "srbm", "mrbm", "icbm"}
local function family_enabled(turret, family)
  local set = storage.ad_targets[turret.unit_number]
  if set and set[family] ~= nil then return set[family] end
  local ignore = airdefense[turret.name].ignore
  return not (ignore and ignore[family])
end

-- A wired site (scripts/circuit.lua) holds fire on a family while its network carries a negative signal of any round of
-- that family. Only negative values count, so a launcher reading its contents onto the same wire changes nothing, and
-- nothing is kept: take the signal away and the panel's choice is back.
local RED, GREEN = defines.wire_connector_id.circuit_red, defines.wire_connector_id.circuit_green
local function held_by_circuit(turret, family)
  if not (storage.circuit and storage.circuit.outs[turret.unit_number]) then return false end
  local sum = {}
  for _, id in ipairs({RED, GREEN}) do
    local net = turret.get_circuit_network(id)
    for _, s in pairs(net and net.signals or {}) do
      local name = s.signal.name
      if (s.signal.type or "item") == "item" and missiles[name] then sum[name] = (sum[name] or 0) + s.count end
    end
  end
  for name, n in pairs(sum) do
    if n < 0 and missiles[name].projectile == family then return true end
  end
  return false
end

local function engages(turret, family)
  return not AD.biter_defense(turret) and family_enabled(turret, family) and not held_by_circuit(turret, family)
end

local function set_target(turret, family, on)
  storage.ad_targets[turret.unit_number] = storage.ad_targets[turret.unit_number] or {}
  storage.ad_targets[turret.unit_number][family] = on
end

-- Air-defense events (interceptor launches, engagements) by the tick they happen (storage.intercepts[tick]): at
-- `tick`, or the first tick not yet handled.
local function schedule(tick, ev)
  tick = math.max(tick, storage.intercepts_done + 1)
  local list = storage.intercepts[tick]
  if not list then list = {} storage.intercepts[tick] = list end
  list[#list + 1] = ev
end

-- The impact is inside the defended radius. Count back from the bus crossing to allow the full flight to it.
function AD.launch_tick(t, at, burst)
  local lead = math.max(45, math.ceil(distance(t.position, burst) / INTERCEPTOR_SPEED))
  local launch = at - lead
  if launch >= game.tick then return launch end
end

-- Interceptor batteries fire as soon as the threat's ground track enters their range, and meet it where an interceptor flying INTERCEPTOR_SPEED
-- from there catches it, never less than 45 ticks in the air. Their range is LAUNCH_REACH x the radius they cover
-- (which impacts they defend stays the radius): a missile crosses the radius itself in under a second, so launched
-- there an interceptor met it only ~20 tiles out. At 2 x an SRBM
-- coming down near the attacker-facing edge, or an MRBM, crossed it too late to be caught: 3 leaves no such gap.
-- Returns launch tick, burst tick, burst position (screen), or nothing when it can't catch it before `arrive`.
local LAUNCH_REACH = 3
function AD.meet(f, t, radius, arrive)
  radius = radius * LAUNCH_REACH
  -- not before the threat pitches over (its vertical climb, f.climb): no boost-phase kills over the launcher's own
  -- pad, whose debris fell on it (a pad 90 tiles from an enemy battery)
  local now = math.max(game.tick, f.start + (f.climb or 0))
  local function inside(tick)
    local x, y = locate(f, tick)
    return (x - t.position.x)^2 + (y - t.position.y)^2 <= radius^2
  end
  local launch = now
  if not inside(now) then
    local lo, hi = now, arrive
    while lo < hi do
      local mid = math.floor((lo + hi) / 2)
      if inside(mid) then hi = mid else lo = mid + 1 end
    end
    launch = lo
  end
  for at = launch + 45, arrive - 1 do
    local x, y, h = locate(f, at)
    local burst = {x = x, y = y - h}
    if distance(t.position, burst) <= INTERCEPTOR_SPEED * (at - launch) then return launch, at, burst end
  end
end

-- A turret switched off by a circuit condition or a script books no shots; one switched off, handed to another force,
-- moved to another surface or no longer hostile to the attacker by the time a booked shot is due doesn't fire it.
local function switched_off(t) return t.disabled_by_control_behavior or t.disabled_by_script end
local function can_fire(t, ev)
  return not switched_off(t) and not AD.biter_defense(t) and t.force == ev.defender and ev.projectile.si == t.surface_index
    and (not ev.attacker.valid or t.force.is_enemy(ev.attacker))
end

-- A booked shot that doesn't go gives back what booking it took: the interceptor and the energy (a gun's few rounds
-- stay spent). ev.paid: nil for shots booked before 3.4.1.
local function refund(ev)
  local t, paid = ev.turret, ev.paid
  if not (paid and t.valid) then return end
  ev.paid = nil
  if paid.item then give(t, paid.item, 1, paid.quality) end -- (spilled if its slots were refilled meanwhile)
  if paid.energy then t.energy = t.energy + paid.energy end
end

AD.refund = refund

local launch_interceptor
local function plan_intercepts(f, phase)
  if not (AIR_DEFENSE and f.valid and f.surface.valid and f.force.valid) then return false end
  local here = storage.ad[f.si]
  if not here then return false end
  local m, d = missiles[f.item], math.max(distance(f.from, f.to), 1)
  -- (a MIRV bus carries maneuvering RVs too: the same odds in every phase, so an ICBM is no easier to stop than an MRBM)
  local evade = not f.salvo and f.force.technologies["bmp-maneuvering-rv"].researched and MANEUVER or 1
  local sites = {}
  for unit, site in pairs(here) do
    local t, def = site.entity, airdefense[site.name]
    local base, exo = def.chance[m.projectile], site.name == "bmp-exo-battery"
    if not t.valid then
      here[unit], storage.ad_free[unit], storage.ad_targets[unit] = nil, nil, nil
    elseif base and (phase ~= "bus" or exo) and (phase ~= "rv" or not exo) and t.surface_index == f.si
      and distance(t.position, f.to) <= def.radius and engages(t, m.projectile) and f.force.is_enemy(t.force)
      and (not def.energy or t.energy >= def.energy) and not switched_off(t) then
      local arrive = math.floor(f.start + (f.open or f.total))
      local launch, at, burst
      if def.interceptor and phase ~= "bus" then
        launch, at, burst = AD.meet(f, t, def.radius, arrive)
      else -- guns, and the exo battery against a MIRV bus (before it splits): a fixed distance short of the impact
        local back = math.min(d * 0.5, def.back or 12)
        at = math.floor(arrive - back / f.speed)
        local x, y, h = locate(f, at)
        burst = {x = x, y = y - h}
        launch = def.interceptor and AD.launch_tick(t, at, burst)
      end
      if at and at > game.tick and AD.available(unit, at, def.cooldown) then
        local stack = AD.ammo(t)
        if stack and (not def.interceptor or launch) then
          sites[#sites + 1] = {turret = t, unit = unit, at = at, burst = burst, launch = launch, stack = stack,
            chance = AD.chance(t, def, base, stack.quality.level) * evade}
        end
      end
    end
  end
  table.sort(sites, function(a, b)
    if a.chance ~= b.chance then return a.chance > b.chance end
    return a.unit < b.unit
  end)
  for i, s in ipairs(sites) do
    if i > settings.global["bmp-max-engagers"].value then break end
    local t, stack = s.turret, s.stack
    local def = airdefense[t.name]
    local paid = {item = def.interceptor and stack.name or nil, quality = stack.quality.name, energy = def.energy}
    AD.spend(stack, def.ammo)
    local bookings = storage.ad_free[s.unit] or {}
    bookings[#bookings + 1], storage.ad_free[s.unit] = s.at, bookings
    if def.energy then t.energy = t.energy - def.energy end
    local hit = math.random() >= 1 - s.chance
    local ev = {tick = s.at, turret = t, name = t.name, defender = t.force, attacker = f.force, projectile = f,
      family = m.projectile, burst = s.burst, hit = hit, item = f.item, salvo = f.salvo, launched = false, paid = paid}
    if s.launch then
      if s.launch == game.tick then launch_interceptor(ev, game.tick) else schedule(s.launch, {launch = ev}) end
    end
    schedule(s.at, ev)
    if hit then return true end
  end
  return false
end

local function aim(turret, pos)
  turret.orientation = (math.atan2(pos.x - turret.position.x, turret.position.y - pos.y) / (2 * math.pi)) % 1
end

function launch_interceptor(ev, tick)
  local t = ev.turret
  ev.launched = false
  if not (t.valid and ev.projectile.valid and can_fire(t, ev)) then return refund(ev) end
  aim(t, ev.burst)
  -- It leaves its canister with a flash, the cover's pop and ground smoke (the game's artillery smoke, under the
  -- battery: bmp-interceptor-launch-smoke, entities/turrets_and_batteries.lua).
  local heavy = t.name == "bmp-high-altitude-battery" or t.name == "bmp-exo-battery"
  t.surface.play_sound({path = heavy and "bmp-interceptor-launch-heavy" or "bmp-interceptor-launch", position = t.position})
  t.surface.play_sound({path = "bmp-cover-pop", position = t.position})
  rendering.draw_light({sprite = "utility/light_medium", target = {t.position.x, t.position.y - 2}, surface = t.surface,
    scale = 3, intensity = 0.9, color = {1, 0.8, 0.5}, time_to_live = 10})
  t.surface.create_entity({name = heavy and "bmp-interceptor-launch-smoke-heavy" or "bmp-interceptor-launch-smoke",
    position = t.position})
  local fly = "bmp-fly-" .. (airdefense[t.name].interceptor or "")
  local duration, target = math.max(1, ev.tick - tick), ev.burst
  if not ev.hit then -- keep its course past the crossing; the projectile puffs at its own destination
    local extra = 45 / duration
    target = {x = target.x + (target.x - t.position.x) * extra, y = target.y + (target.y - t.position.y) * extra}
  end
  ev.launched = t.surface.create_entity({name = exists(fly) and fly or "bmp-interceptor", position = t.position,
    target = target, force = t.force, source = t, speed = math.max(0.001, distance(t.position, ev.burst) / duration)}) ~= nil
  ev.paid = nil
  if airdefense[t.name].learns then bump(t.force, t.name) end -- (firing experience: only shots that went)
end

-- (tiles, as the turret sheets draw them: sprites.lua's head shift, the barrel tips measured on the 64-direction sheets)
AD.MUZZLE = {["bmp-flak-turret"] = {0.89, 1.24, 0.99, 0.13}, ["bmp-point-defense-turret"] = {1.2, 0.99, 0.95, 0.26}}
-- Tracers and flak bursts for the gun turrets; the interceptor's own projectile is its shot.
local function shoot(ev, pos)
  local t = ev.turret
  if not t.valid then return end
  aim(t, pos)
  local shot = airdefense[ev.name].shot
  if shot == "interceptor" then return end
  if shot == "flak" then
    t.surface.play_sound({path = "bmp-flak-burst", position = t.position})
  else -- point defense spins up, then fires (a 2 s loop, on_tick) for as long as engagements keep coming
    local c = storage.ciws[t.unit_number]
    if not c then -- one of its firing loops for the whole engagement; its spin-up ends where that loop starts
      local k = math.random(4)
      t.surface.play_sound({path = "bmp-ciws-spinup-" .. k, position = t.position})
      c = {turret = t, k = k, period = ({117, 141, 120, 51})[k], loop = game.tick + 33} -- (ticks: tools/sfxship.py CIWS)
      storage.ciws[t.unit_number] = c
    end
    c.last = game.tick
  end
  -- Tracers leave the barrel tips, not the middle of the base. AD.MUZZLE: the head's pivot
  -- height, the barrels' reach east-west and north-south, and how far above the pivot they sit when level.
  local m = AD.MUZZLE[t.name]
  local dx, dy = pos.x - t.position.x, pos.y - t.position.y
  local len = math.max(1e-6, math.sqrt(dx * dx + dy * dy))
  local ux, uy = dx / len, dy / len
  local from = m and {entity = t, offset = {ux * m[2], uy * m[3] - m[1] - m[4] * (1 - math.abs(uy))}} or t
  for _ = 1, shot == "flak" and 2 or 4 do
    rendering.draw_line({color = {1, 0.85, 0.4, 0.8}, width = 2, from = from, surface = t.surface, time_to_live = 8,
      to = {pos.x + math.random() * 2 - 1, pos.y + math.random() * 2 - 1}})
  end
  for _ = 1, shot == "flak" and 4 or 1 do
    t.surface.create_entity({name = "explosion", position = {pos.x + math.random() * 5 - 2.5, pos.y + math.random() * 5 - 2.5}})
  end
end

-- A kill destroys the projectile in mid-air: an air burst, and debris that still comes down on whatever is below.
local DEBRIS = {srbm = {"bmp-falling-debris", 5, "bmp-fx-airkill"}, rocket = {"bmp-burning-debris", 1, "bmp-fx-airkill-small"}}
local function resolve(ev)
  local p = ev.projectile
  local gun = not airdefense[ev.name].interceptor
  if not p.valid then return gun and refund(ev) end
  if not gun then
    if ev.launched == false then return end
  elseif not (ev.turret.valid and can_fire(ev.turret, ev)) then return refund(ev) end
  local pos = p.pos or ev.burst
  shoot(ev, pos)
  if airdefense[ev.name].learns and ev.turret.valid then
    local station = station_near(ev.turret)
    if station then give(station, "bmp-guidance-telemetry", ev.hit and 1 or 2) end
  end
  if not (ev.hit and p.valid) then return end
  local kills = ev.turret.valid and storage.circuit and storage.circuit.outs[ev.turret.unit_number] and storage.circuit.kills
  if kills then -- (a wired site's bmp-kills: scripts/circuit.lua)
    local unit = ev.turret.unit_number
    kills[unit] = kills[unit] or {}
    kills[unit][#kills[unit] + 1] = game.tick
  end
  local surface = p.surface
  if p.volley then p.volley.down = (p.volley.down or 0) + 1 end
  for _, rv in pairs(ev.bus or {p}) do
    if rv.valid then kill_flight(rv) end -- a MIRV bus takes all its RVs with it
  end
  local d = DEBRIS[ev.family] or (ev.salvo and DEBRIS.rocket) or DEBRIS.srbm -- (heavy, siege, Quake: rockets too)
  surface.create_entity({name = d[3], position = pos})
  hear(surface.index, pos, ev.salvo and 10 or 60, true) -- the air burst, heard like any other explosion
  for _ = 1, d[2] do
    surface.create_entity({name = d[1], position = pos, speed = 0.3,
      target = {pos.x + math.random(-6, 6), pos.y + math.random(-6, 6)}})
  end
  if not ev.salvo then
    local name, where = prototypes.item[ev.item].localised_name, gps(pos, surface)
    if ev.attacker.valid then ev.attacker.print({"bmp.intercepted-own", name, where}) end
    if ev.defender.valid then ev.defender.print({"bmp.intercepted", {"entity-name." .. ev.name}, name, where}) end
  end
end

-- Terminal shots can be booked while the bus is still in flight. If an exo shot is due to kill
-- it, wait to spend terminal ammo unless the bus actually survives to separation.
function AD.plan(f)
  if not f.valid then return end
  if f.rvs then
    if plan_intercepts(f, "bus") then return end
    for _, rv in ipairs(f.rvs) do plan_intercepts(rv, "rv") end
    f.terminal_planned = true
  else
    plan_intercepts(f)
  end
end

function AD.separate(f)
  if not (f.valid and f.surface.valid) then return end
  for _, rv in ipairs(f.rvs) do
    rv.o, rv.parent = f.o, nil
    if not f.terminal_planned then plan_intercepts(rv, "rv") end
    storage.flights[#storage.flights + 1] = rv
  end
  kill_flight(f)
end

function AD.refresh(frame, entity)
  local def = airdefense[entity.name]
  local biter = AD.biter_defense(entity)
  if frame.bmp_ad_mode then frame.bmp_ad_mode.switch_state = biter and "right" or "left" end
  local stack = AD.ammo(entity)
  for family, base in pairs(def.chance) do
    local box = frame["bmp_ad_" .. family]
    local held = held_by_circuit(entity, family)
    box.visible, box.enabled = not biter, not held
    box.state = family_enabled(entity, family) and not held
    box.tooltip = held and {"bmp.ad-held-by-circuit"} or ""
    local chance = AD.chance(entity, def, base, stack and stack.quality.level or 0)
    local caption = {"bmp.ad-target", {"bmp.family-" .. family}, math.floor(chance * 100 + 0.5)}
    if family == "srbm" or family == "mrbm" or family == "icbm" then
      caption[1], caption[4] = "bmp.ad-target-rv", math.floor(chance * MANEUVER * 100 + 0.5)
    end
    box.caption = caption
  end
end

-- Air-defense panel beside the turret window: tick which projectiles to engage, with the loaded ammunition's kill chance.
local function ad_gui(player, entity)
  if player.gui.relative.bmp_ad then player.gui.relative.bmp_ad.destroy() end
  if not (entity and entity.valid and airdefense[entity.name]) then return end
  local frame = player.gui.relative.add({type = "frame", name = "bmp_ad", direction = "vertical", caption = {"bmp.ad-title"},
    anchor = {gui = defines.relative_gui_type.turret_gui, position = defines.relative_gui_position.right, name = entity.name}})
  local def = airdefense[entity.name]
  if AD.is_gun(entity.name) then
    frame.add({type = "switch", name = "bmp_ad_mode", left_label_caption = {"bmp.ad-missile-mode"},
      right_label_caption = {"bmp.ad-biter-mode"}, left_label_tooltip = {"bmp.ad-missile-mode-tip"},
      right_label_tooltip = {"bmp.ad-biter-mode-tip"}})
  end
  for _, fam in ipairs(FAMILIES) do
    if def.chance[fam] then
      frame.add({type = "checkbox", name = "bmp_ad_" .. fam, state = family_enabled(entity, fam), tags = {family = fam}})
    end
  end
  AD.refresh(frame, entity)
  frame.add({type = "label", caption = {"bmp.ad-hint"}})
end

-- The panel's tick boxes (ad_gui).
local function on_checked(e)
  local family = e.element.tags.family
  local entity = game.get_player(e.player_index).opened
  if family and entity and entity.valid and entity.object_name == "LuaEntity" and airdefense[entity.name]
    and not AD.biter_defense(entity) then
    set_target(entity, family, e.element.state)
  end
end

function AD.on_mode_switched(e)
  local player = game.get_player(e.player_index)
  local t = player.opened
  if e.element.name == "bmp_ad_mode" and t and t.valid and t.object_name == "LuaEntity" and AD.is_gun(t.name) then
    AD.set_mode(t, e.element.switch_state == "right")
    AD.refresh(player.gui.relative.bmp_ad, t)
    return t.force
  end
end

-- Pasting settings copies what to engage.
local function on_pasted(e)
  local from, to = e.source, e.destination
  local from_ghost, to_ghost = from.type == "entity-ghost", to.type == "entity-ghost"
  local name = from_ghost and from.ghost_name or from.name
  if not airdefense[name] or name ~= (to_ghost and to.ghost_name or to.name) then return end
  local set = targets_of(from)
  if not to_ghost then
    storage.ad_targets[to.unit_number] = set and table.deepcopy(set) or nil
    if from_ghost and AD.is_gun(name) then AD.restore_mode(to, from.tags) end
  else
    local tags = to.tags or {}
    tags.bmp_ad_targets = set and table.deepcopy(set) or nil
    if AD.is_gun(name) then tags.bmp_biter_defense = AD.biter_defense(from) end
    to.tags = tags
  end
  if AD.is_gun(name) then return to.force end
end

-- Point defense (shoot): each turret's firing loop again every period; the barrels run down after the last engagement.
local function ciws_tick(e)
  for unit, c in pairs(storage.ciws) do
    local t = c.turret
    if not t.valid or AD.biter_defense(t) then
      storage.ciws[unit] = nil
    elseif e.tick - c.last > 60 then -- a second after the last engagement the barrels run down
      t.surface.play_sound({path = "bmp-ciws-spindown", position = t.position})
      storage.ciws[unit] = nil
    elseif e.tick >= c.loop then
      t.surface.play_sound({path = "bmp-ciws-loop-" .. (c.k or 1), position = t.position})
      c.loop = c.loop + (c.period or 117)
    end
  end
end

-- Once a second: the kill chances in any open air-defense panel.
local function refresh_panels()
  for _, player in pairs(game.connected_players) do
    local frame, entity = player.gui.relative.bmp_ad, player.opened
    if frame and entity and entity.valid and entity.object_name == "LuaEntity" and airdefense[entity.name] then
      if AD.is_gun(entity.name) and not frame.bmp_ad_mode then ad_gui(player, entity)
      else AD.refresh(frame, entity) end
    end
  end
end

AD.schedule = schedule
AD.launch_interceptor = launch_interceptor
AD.resolve = resolve
AD.ad_gui = ad_gui
AD.ciws_tick = ciws_tick
AD.on_checked = on_checked
AD.on_pasted = on_pasted
AD.refresh_panels = refresh_panels
return AD
