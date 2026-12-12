-- A launch: what will happen (decide), the sequence on the pad or out of the silo (advance), the flight it hands
-- over to (execute), rocket salvos, and the launch report.
local constants = require("scripts.constants")
local geometry = require("scripts.geometry")
local early_warning = require("scripts.early_warning")
local flights = require("scripts.flights")
local AD = require("scripts.air_defense")
local registry = require("scripts.registry")
local rocket_trucks = require("scripts.trucks")
local pads = require("scripts.pads")
local missiles, bump, levels, tech_level = constants.missiles, constants.bump, constants.levels, constants.tech_level
local failure_scale = constants.failure_scale
local roll, warheads, REFINE = constants.roll, constants.warheads, constants.REFINE
local spawn_wreck, airdefense, truck_def = constants.spawn_wreck, constants.airdefense, constants.truck_def
local station_near, give, gps, SPR = constants.station_near, constants.give, constants.gps, constants.SPR
local L_UNDER, L_MID, launchables = constants.L_UNDER, constants.L_MID, constants.launchables
local distance, locate, ease = geometry.distance, geometry.locate, geometry.ease
local warn = early_warning.warn
local round_look, new_flight, tiles = flights.round_look, flights.new_flight, flights.tiles
local prep_flight, roar, sprite, flame_scale = flights.prep_flight, flights.roar, flights.sprite, flights.flame_scale
local draw_flame, plume_scale, flame_len = flights.draw_flame, flights.plume_scale, flights.flame_len
local launch_cloud = flights.launch_cloud
local schedule = AD.schedule
local leak, update_overlay = registry.leak, registry.update_overlay
local muzzle_of, kick, aim_of = rocket_trucks.muzzle_of, rocket_trucks.kick, rocket_trucks.aim_of
local on_target = rocket_trucks.on_target
local SITE, clear_vis, DOORS, set_doors = pads.SITE, pads.clear_vis, pads.DOORS, pads.set_doors
local SILO_RISE, IGNITE, LIQUID_HOLD, SOLID_HOLD = pads.SILO_RISE, pads.IGNITE, pads.LIQUID_HOLD, pads.SOLID_HOLD
local seat_of, MOUTH, SLICES, EMERGE, APRON = pads.seat_of, pads.MOUTH, pads.SLICES, pads.EMERGE, pads.APRON
local finish_salvo = pads.finish_salvo

-- One missile or rocket leaving `pad`, in two steps. decide: roll what will happen (the failure, where it comes
-- down). execute: make it happen from `from` (the pad, or the top of a missile's climb): the pad failures, or the
-- projectile(s), the launch alert and the air-defense plan. held: minutes a liquid missile sat fueled.
local function decide(pad, item, warhead, quality, target, held)
  local m = missiles[item]
  local force = pad.force
  local n = bump(force, item)
  local lv = levels(force)
  -- Improved reentry vehicles (missiles only): fewer reentry breakups, and each level tightens CEP like guidance.
  lv.rv = not m.salvo and tech_level(force, "bmp-improved-rv-") or 0
  local g = settings.global
  local scale = failure_scale()
  local outcome, failed = roll.roll(m, lv, quality, n, math.random, scale)
  if outcome == "dud" and warheads[warhead].kind == "kinetic" then outcome, failed = "success", nil end -- no fuze to fail
  -- (a propulsion failure: scaled like one, so a multiplier of 0 or propulsion failures off rule it out too)
  if held and g["bmp-corrosion"].value and math.random() < roll.held_penalty(held) * scale.propulsion then
    outcome, failed = math.random() < 0.3 and "pad-explosion" or "leak", "propulsion"
  end
  if outcome == "pad-explosion" and not g["bmp-pad-explosions"].value then outcome = "fizzle" end
  local plan = {item = item, warhead = warhead, outcome = outcome, failed = failed, target = target}
  plan.on_pad = outcome == "leak" or outcome == "fizzle" or outcome == "pad-explosion"
  if not plan.on_pad then
    plan.impact, plan.kind = roll.impact(pad.position, target, outcome,
      lv.guidance + lv.rv + REFINE * tech_level(force, "bmp-guidance-refinement-"), math.random, m.cep, m.spread)
  end
  return plan
end

local function execute(pad, plan, from, alert, vi)
  local item, warhead, outcome = plan.item, plan.warhead, plan.outcome
  local m = missiles[item]
  local force, surface = pad.force, pad.surface
  if outcome == "leak" then
    leak(pad)
    return pad.position, false
  elseif outcome == "fizzle" then
    if not m.salvo then
      surface.create_entity({name = "explosion", position = pad.position})
      spawn_wreck(surface, pad.position)
    end
    return pad.position, false
  elseif outcome == "pad-explosion" then
    -- propellant blast, so it's the same regardless of warhead: its projectile goes off on the spot
    pad.surface.create_entity({name = "bmp-fly-" .. item .. "-pad", position = pad.position, source = pad,
      target = {x = pad.position.x + 0.5, y = pad.position.y}, force = pad.force, speed = 0.5})
    return pad.position, false
  end
  local impact, w = plan.impact, warheads[warhead]
  local kind = plan.kind == "hit" and "hit-" .. warhead or plan.kind
  local look = round_look(item, warhead)
  local f, ticks = new_flight(pad, item, kind, look, from, impact, vi, plan.h0)
  local first = impact
  if plan.kind == "hit" and w.kind == "mirv" then
    -- Release just after the exo crossing. Each RV coasts from the same point to its own aim.
    local back = math.min(distance(from, impact) / 2, airdefense["bmp-exo-battery"].back)
    local split = math.floor(f.start + ticks - back / f.speed) + 1
    local x, y, h = locate(f, split)
    local release, spin = {x = x, y = y}, math.random() * 2 * math.pi
    local nose = look .. "-s1"
    f.rvs, ticks = {}, math.huge
    for i = 1, w.count do
      local a = spin + 2 * math.pi * i / w.count
      local to = {x = impact.x + math.cos(a) * w.footprint, y = impact.y + math.sin(a) * w.footprint}
      local duration = math.max(1, distance(release, to) / f.speed)
      local rv = {valid = true, surface = surface, force = force, source = pad, item = item, kind = "rv-" .. w.rv,
        look = nose, len = tiles(nose), from = release, to = to, start = split, parent = f, release_height = h,
        total = duration, speed = f.speed, climb = 0, burn = 0, objs = {},
        heading = (math.atan2(to.x - x, y - to.y) / (2 * math.pi)) % 1}
      prep_flight(rv)
      f.rvs[i] = rv
      surface.request_to_generate_chunks(to, 0)
      if split - f.start + duration < ticks then ticks, first = split - f.start + duration, to end
    end
    schedule(split, {separate = f})
  end
  if alert then warn(force, pad, first, f, ticks / 60, item) end
  if ticks > 30 * 60 then
    schedule(f.start + math.ceil(ticks) - 20 * 60, {plan = f})
  else
    AD.plan(f)
  end
  return impact, f
end

local function fly(pad, item, warhead, quality, target, alert, held)
  local plan = decide(pad, item, warhead, quality, target, held)
  local from = pad.position
  if not plan.on_pad then
    -- A rocket leaves the tube mouths as the rack stands: a flash and smoke at the muzzle, the truck jolts,
    -- backblast behind the pack.
    local def, p = truck_def(pad.name), storage.pads[pad.unit_number]
    local up, a, pivot = 1.6, (p and p.heading or 0.25) * 2 * math.pi, from
    if def and def.rack and p then
      from, up, a, pivot = muzzle_of(p, def.rack)
      kick(p)
    end
    local dx, dy = math.sin(a), -math.cos(a)
    local muzzle = {from.x, from.y - up}
    plan.h0 = up
    local surface = pad.surface
    surface.play_sound({path = "bmp-rocket-whoosh", position = pad.position})
    rendering.draw_light({sprite = "utility/light_medium", target = muzzle, surface = surface, scale = 2.5, intensity = 0.9,
      color = {1, 0.8, 0.5}, time_to_live = 8})
    surface.create_trivial_smoke({name = "bmp-trail-smoke", position = muzzle})
    for _ = 1, 2 do
      local back = 1 + math.random() * 2
      surface.create_trivial_smoke({name = "bmp-launch-dark", position = {pivot.x - dx * back + math.random() - 0.5,
        pivot.y - dy * back + math.random() - 0.5}})
    end
  end
  local where, flight = execute(pad, plan, from, alert)
  return plan.outcome, plan.failed, where, flight
end

-- Telemetry to a ground station in range, and the launch report.
local function report(pad, plan, where)
  local station = station_near(pad)
  if station then
    if plan.outcome == "success" then
      for _, sub in pairs(roll.subsystems) do give(station, "bmp-" .. sub .. "-telemetry", 1) end
    else
      give(station, "bmp-" .. plan.failed .. "-telemetry", 3)
      if plan.failed ~= "propulsion" then give(station, "bmp-propulsion-telemetry", 1) end
    end
  end
  pad.force.print({"bmp.launch-report", {"item-name." .. plan.item}, {"item-name." .. plan.warhead},
    {"bmp.outcome-" .. plan.outcome}, gps(where, pad.surface), station and "" or {"bmp.telemetry-lost"}})
end

-- One tick of a launch sequence (storage.launching), up to the moment the missile leaves and its flight takes
-- over. Returns true when it is over.
local function advance(L, tick)
  local p, pad, plan = L.p, L.pad, L.plan
  if not pad.valid then -- destroyed mid-launch: its flame and glow are drawn at a map position, not on the pad
    for _, o in pairs(L.objs or {}) do
      if o.valid then o.destroy() end
    end
    return true
  end
  local site, surface, pos = SITE[pad.name], pad.surface, pad.position
  local len = tiles(L.look)
  -- What climbs out of the silo: the round's standing sprite in slices (the flight sprite's, without one).
  local rise = site.silo and (SPR[L.look .. "-standing-s1"] and L.look .. "-standing" or L.look)
  if rise then len = tiles(rise) end
  local function finish()
    for _, o in pairs(L.objs or {}) do
      if o.valid then o.destroy() end
    end
    L.objs = nil
    clear_vis(p)
    if site.silo then -- the doors shut again
      L.closing = tick
      surface.play_sound({path = "bmp-silo-doors", position = pos})
      return false
    end
    p.launching, p.finished, pad.disabled_by_script = nil, pad.products_finished, false
    return true
  end
  if L.closing then -- the silo shuts its doors again
    local left = 1 - (tick - L.closing) / (DOORS * 1.5)
    set_doors(p, ease(left))
    if left > 0 then return false end
    p.launching, p.finished, pad.disabled_by_script = nil, pad.products_finished, false
    return true
  end
  local t = tick - L.start
  local liftoff = site.silo and SILO_RISE or IGNITE + (missiles[plan.item].liquid and LIQUID_HOLD or SOLID_HOLD)
  local seat = site.silo and {0, 0} or seat_of(p)
  L.objs = L.objs or {}
  if site.silo then
    set_doors(p, ease(t / DOORS))
    -- its launch sound opens with the doors' screech; its boosters come in 1.85 s (111 ticks) later, with the motor
    if t == DOORS + IGNITE - 111 then roar(surface.index, pos, plan.item, true, 111) end
    t = t - DOORS
    if t < 0 then return false end
    seat = {0, MOUTH + 0.3 + len} -- the nose waits just under the doors
    if not L.objs[1] then
      -- Slices under, then the collar's near side over them: it hides whatever is still down the shaft.
      for i = 1, SLICES do L.objs[i] = sprite(pad, rise .. "-s" .. i, L_UNDER) end
      L.objs.front = sprite(pad, "icbm-silo-front", L_MID)
    end
  end
  local foot = {x = pos.x + seat[1], y = pos.y + seat[2]}
  local draw_foot = foot
  if site.back then
    local draw_seat = seat_of(p, true)
    draw_foot = {x = pos.x + draw_seat[1], y = pos.y + draw_seat[2]}
  end
  local vent = site.silo and {x = pos.x, y = pos.y + MOUTH} or draw_foot
  if t >= IGNITE and plan.on_pad then
    -- It never leaves: a cough of smoke, then the failure.
    if t % 3 == 0 then surface.create_trivial_smoke({name = "bmp-launch-smoke", position = vent}) end
    if t < IGNITE + 40 then return false end
    report(pad, plan, (execute(pad, plan, pos, true)))
    return finish()
  end
  local lift = 0
  if site.silo then
    -- The ICBM climbs out of the shaft, gathering speed.
    lift = (len + 0.6) * math.max(0, math.min(1, (t - liftoff) / EMERGE)) ^ 2
    local tip = seat[2] - len - lift
    for i = 1, SLICES do
      local o = L.objs[i]
      o.target = {entity = pad, offset = {0, tip + (i - 0.5) * len / SLICES}}
      -- A slice shows once the collar can hide all of it that is still below ground.
      o.visible = tip + i * len / SLICES <= APRON
    end
  end
  if t == IGNITE then
    if not site.silo then roar(surface.index, pos, plan.item) end
    surface.create_trivial_smoke({name = "bmp-ignition-puff", position = vent})
  end
  if t >= IGNITE then
    local sc = flame_scale(len)
    if not L.objs.light then
      L.objs.light = rendering.draw_light({sprite = "utility/light_medium", target = vent, surface = surface,
        scale = 5 * sc + 1.5, intensity = 0.9, color = {1, 0.75, 0.4}})
      if not site.silo then
        L.objs.flame = draw_flame(plan.item, draw_foot, surface, len, L_UNDER)
      end
    end
    if L.objs.flame then
      -- On the pad the plume is squashed against the deck: it grows as the engine comes up to thrust. In the
      -- silo the flame is down the shaft, out of sight: only its glow and the smoke show.
      local grow = math.min(1, 0.35 + (t - IGNITE) / (liftoff - IGNITE) * 0.65)
      L.objs.flame.y_scale = plume_scale(plan.item, len) * grow
      L.objs.flame.target = {draw_foot.x, draw_foot.y + flame_len(plan.item, len) * grow / 2 - 0.1}
    end
  end
  if t < liftoff + (site.silo and EMERGE or 0) then return false end
  -- Liftoff: the flight takes over from exactly where the missile stands, at the speed it has.
  launch_cloud(pad.name, plan.item, surface, site.up and {foot.x, foot.y + site.up} or pos)
  local where = execute(pad, plan, {x = foot.x, y = foot.y - lift}, true, site.silo and 2 * (len + 0.6) / EMERGE or 0)
  report(pad, plan, where)
  return finish()
end

local function launch(c, target, rockets_per_strike)
  local p = c.pad
  local pad, item, warhead, quality = p.entity, p.ready.item, p.ready.warhead, p.ready.quality
  local held = p.ready.fueled and (game.tick - p.ready.fueled) / 3600
  local m = missiles[item]

  -- Rocket salvos ripple out over several seconds; on_tick fires them.
  if m.salvo then
    local quality_name = p.ready.quality_name
    local count = constants.ready_count(p.ready)
    local from_rack = m.salvo > 1
    if not from_rack then
      p.ready, p.finished, pad.disabled_by_script = nil, pad.products_finished, false
    elseif type(rockets_per_strike) == "number" then
      count = math.min(count, math.max(1, math.floor(rockets_per_strike)))
    end
    p.aim = aim_of(p, item, target, count)
    p.salvo = true
    update_overlay(p)
    storage.remote_dirty = true
    storage.salvos[#storage.salvos + 1] = {pad = pad, surface = pad.surface, force = pad.force, item = item, quality = quality, target = target,
      alerted = false, left = count, total = count, from_rack = from_rack, interval = m.salvo_seconds * 60 / m.salvo, next = game.tick, ok = 0,
      aiming = p.aim ~= nil, quality_name = quality_name}
    return "salvo"
  end

  -- A missile: what will happen is rolled now, and plays out as a launch sequence (advance). The launcher stays
  -- busy until the missile has gone.
  local plan = decide(pad, item, warhead, quality, target, held)
  p.ready, p.launching = nil, true
  update_overlay(p)
  local look = round_look(item, warhead)
  if SITE[pad.name] and look then
    storage.launching[#storage.launching + 1] = {p = p, pad = pad, plan = plan, start = game.tick, look = look}
  else
    p.launching, p.finished, pad.disabled_by_script = nil, pad.products_finished, false
    report(pad, plan, (execute(pad, plan, pad.position, true)))
  end
  return plan.outcome
end

-- Launch sequences under way (storage.launching), a tick each.
local function advance_launches(e)
  local launching = storage.launching
  for i = #launching, 1, -1 do
    if advance(launching[i], e.tick) then table.remove(launching, i) end
  end
end

-- Rocket salvos (storage.salvos): once the rack is on target, a rocket every interval.
local function salvo_tick(e)
  local salvos = storage.salvos
  for i = #salvos, 1, -1 do
    local s = salvos[i]
    if not s.pad.valid then
      finish_salvo(s)
      table.remove(salvos, i)
    elseif s.aiming then
      if on_target(storage.pads[s.pad.unit_number] or {}) then s.aiming, s.next = nil, e.tick + 30 end
    elseif e.tick >= s.next then
      local outcome, _, _, flight = fly(s.pad, s.item, launchables[s.item].warhead, s.quality, s.target, not s.alerted)
      if outcome == "success" then s.ok = s.ok + 1 end
      if flight then
        s.alerted, flight.volley = true, s
        s.report_at = math.max(s.report_at or 0, flight.start + math.ceil(flight.total))
      end
      s.left, s.next = s.left - 1, s.next + s.interval
      local p = storage.pads[s.pad.unit_number]
      -- Older salvos and the single-shot rail hold their unfired rounds in the salvo itself.
      if s.from_rack then
        p.ready.left = constants.ready_count(p.ready) - 1
        if p.ready.left == 0 then
          p.ready, p.finished, s.pad.disabled_by_script = nil, s.pad.products_finished, false
        end
        storage.remote_dirty = true
      end
      if p and p.aim then p.aim.left = s.left end
      if s.left == 0 then
        finish_salvo(s)
        table.remove(salvos, i)
      end
    end
  end
end

return {
  launch = launch, advance_launches = advance_launches, salvo_tick = salvo_tick,
}
