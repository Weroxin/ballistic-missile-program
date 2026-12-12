-- Missiles and rockets in the air: their sprites and exhaust, the flight from launcher to target, the cluster
-- dispenser, and what is heard (explosions, launch roars, fly-bys).
local constants = require("scripts.constants")
local geometry = require("scripts.geometry")
local trails = require("scripts.trails")
local SPR, missiles, TRUCK_OF, WUBE = constants.SPR, constants.missiles, constants.TRUCK_OF, constants.WUBE
local warheads, L_UNDER = constants.warheads, constants.L_UNDER
local distance, locate, seen, VIEW_MARGIN = geometry.distance, geometry.locate, geometry.seen, geometry.VIEW_MARGIN
local darkness, jitter, views = geometry.darkness, geometry.jitter, geometry.views
local CORE_LIFE, TRAIL_LIFE, LONG_EVERY = trails.CORE_LIFE, trails.TRAIL_LIFE, trails.LONG_EVERY
local TRAIL_SPACING, trail, vis, backfill = trails.TRAIL_SPACING, trails.trail, trails.vis, trails.backfill

-- ===== Flight =====
-- Missiles and rockets are flown by this script, not by an engine projectile (which can only move at one speed):
-- a missile climbs straight up off its launcher, pitches over and accelerates through its boost, then coasts
-- along a ballistic arc at its cruise speed. Its sprite, a shadow on the ground, the exhaust flame and a smoke
-- trail are render objects moved every tick. On arrival an engine projectile (bmp-fly-<item>-<kind>) is set off on
-- the spot to deliver the warhead's effects. Air defense works on these flights (valid, pos, surface).
local RISE, CLIMB = 14, 150 -- a missile's vertical climb before it pitches over: tiles, ticks
local FLIGHT_MULT = settings.startup["bmp-flight-time-multiplier"].value

local function tiles(sprite) return SPR[sprite].height / 64 end
local function round_look(item, warhead)
  local key = "missile-" .. item .. (missiles[item].builtin and "" or "+" .. (warhead or ""))
  return SPR[key] and key
end
local function sprite(e, name, layer, tint)
  return rendering.draw_sprite({sprite = "bmp-" .. name, target = e, surface = e.surface, render_layer = layer, tint = tint})
end
local function flame_scale(len) return math.max(0.3, math.min(2.2, 0.8 * len / 4.2)) end -- for the light pool
-- The exhaust plume: one per propellant, drawn at the round's length in tiles (the sprite's own scale keeps the
-- approved proportion to the missile). flame_len: how long it is then, in tiles.
local function flame_of(item)
  local m = missiles[item]
  return m.salvo and "rocket" or m.projectile == "icbm" and "icbm" or m.liquid and "liquid" or "solid"
end
local function plume_scale(item, len) return len * (missiles[item].salvo and 1 or 0.6) end
local function draw_flame(item, target, surface, len, layer)
  return rendering.draw_animation({animation = "bmp-flame-" .. flame_of(item), target = target, surface = surface,
    x_scale = len, y_scale = plume_scale(item, len), render_layer = layer})
end
-- The exhaust glare: screen-aligned, half a tile across at scale 1 (sized as in the approved sheet), brighter the
-- darker it is, flickering every tick.
local function glare_scale(len) return 2 * math.max(0.44, 1.5 * flame_scale(len)) end
local function flame_len(item, len)
  local s = SPR["flame-" .. flame_of(item)]
  return s.height * s.scale / 32 * plume_scale(item, len)
end

local function kill_flight(F)
  for _, o in pairs(F.objs) do
    if o.valid then o.destroy() end
  end
  F.objs, F.valid = {}, false
end

-- A round passing within 40 tiles of a player is heard going over, loudest as it passes: rockets (one in three of
-- a salvo), SRBMs, MRBMs coming over supersonic. ICBMs are too high. Scheduled like the booms (storage.booms).
local FLYBY = {rocket = {"bmp-flyby-rocket", 6}, srbm = {"bmp-flyby-missile", 10}, mrbm = {"bmp-flyby-supersonic", 7}}
local function flyby(F, m)
  local kind = FLYBY[m.salvo and "rocket" or m.projectile]
  if not kind or (m.salvo and math.random() > 0.33) then return end
  local dx, dy = F.to.x - F.from.x, F.to.y - F.from.y
  local len2 = math.max(dx * dx + dy * dy, 1)
  for _, player in pairs(game.connected_players) do
    if player.surface == F.surface then
      local p = player.position
      -- Not beside the launch: there it is still climbing and the launch roar is what you hear (a player a step
      -- downrange of the pad used to hear it "fly over" 15 % out). Near the target it comes in over you.
      local raw = ((p.x - F.from.x) * dx + (p.y - F.from.y) * dy) / len2
      local s = math.min(0.85, raw)
      local over = {x = F.from.x + dx * s, y = F.from.y + dy * s}
      local d = distance(p, over)
      if d < 40 and raw >= 0.15 and distance(p, F.from) > 90 then
        -- when the round is at s: through the boost s grows with the square of time, then evenly
        local u = s <= F.sc * F.boost / 2 and math.sqrt(2 * s * F.boost / F.sc) or s / F.sc + F.boost / 2
        local at = math.max(game.tick + 1, math.floor(F.start + F.climb + u - kind[2] * 30))
        storage.booms[at] = storage.booms[at] or {}
        local list = storage.booms[at][player.index] or {}
        storage.booms[at][player.index] = list
        list[#list + 1] = {path = kind[1], volume = 1 - d / 40, pos = over, surface = F.surface.index}
      end
    end
  end
end

-- Leave the exhaust at the launcher, below the airborne missile and its flame.
local launch_fx = require("prototypes.launchfx").effects
-- A launch cloud (prototypes/launchfx.lua).
local function launch_cloud(launcher, item, surface, ground, size)
  local m = missiles[item] or {}
  local site = launcher == "bmp-icbm-silo" and "silo"
    or (TRUCK_OF[launcher] and "truck-" or "") .. (m.liquid and "liquid" or "solid")
  local key = "launch-" .. site
  local e = launch_fx[key]
  if not e then return end
  size = size or (m.liquid and 1 or 0.8)
  -- (the cloud keeps its own shape, no squash; dust-coloured and OPAQUE, full alpha: the sprite's own alpha is all
  -- the see-through it gets)
  local dust = m.liquid and {0.86, 0.79, 0.70, 1} or {0.89, 0.81, 0.71, 1}
  rendering.draw_animation({animation = "bmp-launchfx-" .. key, target = ground, surface = surface,
    -- (above the silo doors, drawn on "wires", and everything on the ground; below the flight on "air-object")
    x_scale = 0.48 * size, y_scale = 0.48 * size, tint = dust, render_layer = "wires-above",
    animation_offset = -game.tick * e.fps / 60 / e.step,
    time_to_live = math.ceil(e.body.frame_count * 60 * e.step / e.fps)})
end

-- Starts a flight from `from` (the ground point under the round) to `to`. vi: its upward speed already (an ICBM
-- leaving its silo). Returns the flight and its duration in ticks.
local prep_flight -- below
-- A cluster warhead's dispenser opens as the round comes down through `up` tiles over its target (the burst
-- must be seen before the bomblets land): the burst where the round is, then the bomblets fall out of it
-- and land round the aim point one after another, the first `fall` ticks after the burst, the last `ripple` after
-- that. Air defense engages the round short of where it opens (plan_intercepts).
local DISPENSER = {up = 14, fall = 60, ripple = 90}
-- A round lands once the map generator has made its target chunk. A tips & tricks simulation never generates chunks:
-- there the ground its scene laid is enough.
local function ground_ready(surface, to)
  if surface.is_chunk_generated({math.floor(to.x / 32), math.floor(to.y / 32)}) then return true end
  return script.level.is_simulation and surface.get_tile(to.x, to.y).name ~= "out-of-map" or false
end
local function open_dispenser(F, x, y)
  local s, to = F.surface, F.to
  local force, source = F.force.valid and F.force or "neutral", F.source.valid and F.source or nil
  -- what happens at the aim point itself (entities/projectiles_and_trails.lua hit_effects: the script trigger, the
  -- chart marker)
  s.create_entity({name = "bmp-fly-" .. F.item .. "-" .. F.kind, position = {to.x - 0.25, to.y},
    target = {to.x + 0.25, to.y}, force = force, source = source, speed = 0.5})
  s.create_entity({name = "bmp-fx-airburst", position = {x, y}})
  local spread = 3 + F.count * 0.8 -- (as the aim point's chart marker)
  for i = 1, F.count do
    local a, r = math.random() * 2 * math.pi, spread * (0.4 + 0.6 * math.random())
    local tx, ty = to.x + math.cos(a) * r, to.y + math.sin(a) * r
    local ticks = DISPENSER.fall + DISPENSER.ripple * (i - 1) / math.max(1, F.count - 1)
    s.create_entity({name = "bmp-bomblet-" .. F.sub, position = {x, y}, target = {tx, ty}, force = force,
      source = source, speed = math.max(0.05, math.sqrt((tx - x) ^ 2 + (ty - y) ^ 2) / ticks)})
  end
  kill_flight(F)
end

local function new_flight(pad, item, kind, look, from, to, vi, h0)
  local m = missiles[item]
  local len = tiles(look)
  local D = math.max(distance(from, to), 1)
  -- Pitch-over to impact at the round's average speed; a missile's arc never takes less than 3 seconds, however
  -- close the target.
  local T = math.max(m.salvo and 10 or 180, D / m.speed) * FLIGHT_MULT
  local F = {valid = true, surface = pad.surface, force = pad.force, source = pad, item = item, kind = kind, look = look,
    from = {x = from.x, y = from.y}, to = {x = to.x, y = to.y}, start = game.tick, len = len, salvo = m.salvo}
  -- Off a pad or out of the silo the round stood upright in Wube's projection: k = how much shorter it draws
  -- pointing straight up (it is back to full length flying level).
  F.k = pad.valid and WUBE[pad.name] and 0.707 or nil
  if m.salvo then
    -- Rockets leave their tubes already pointing downrange, and burn out quickly.
    F.climb, F.rise, F.half, F.vi, F.acc = 0, h0 or 0, 0, 0, 0 -- h0: the tube mouth's height
    F.apex, F.boost = D * 0.2, math.min(T * 0.8, math.max(20, T * 0.3))
  else
    F.climb, F.rise, F.half, F.vi = CLIMB, RISE, len / 2 * (F.k or 1), vi or 0.08
    if F.vi * CLIMB > RISE then F.rise = F.vi * CLIMB end
    F.acc = 2 * (F.rise - F.vi * CLIMB) / CLIMB ^ 2
    F.apex = math.max(math.min(D * 0.25, 45), (F.rise + F.half) / 2 + 3)
    F.boost = math.min(T * 0.8, math.max(90, T * 0.35))
  end
  F.vend, F.tau = F.vi + F.acc * F.climb, 100 -- upward speed at pitch-over, and how long it lingers (ticks)
  F.shaft = (vi or 0) > 0 -- out of a silo: only the part of the plume above the shaft mouth shows
  F.sc = 1 / (T - F.boost / 2) -- cruise, so the whole arc takes T
  F.total, F.speed = F.climb + T, F.sc * D
  -- The engine burns (flame, glare, trail) until a little before the target, so it reads in
  -- flight; only the boost above shapes the path.
  F.burn = F.total - (m.salvo and math.max(6, T * 0.1) or math.max(60, T * 0.06))
  F.heading = (math.atan2(to.x - from.x, from.y - to.y) / (2 * math.pi)) % 1
  F.objs = {} -- drawn once someone can see it (draw_flight)
  prep_flight(F)
  local w = kind:sub(1, 4) == "hit-" and warheads[kind:sub(5)]
  if w and w.kind == "cluster" then -- the tick (from launch) it comes down through DISPENSER.up, late in its fall
    local t = F.total
    while t > F.total / 2 and select(3, locate(F, F.start + t)) < DISPENSER.up do t = t - 1 end
    F.open, F.sub, F.count = math.min(F.total, t + 1), w.sub, w.count
  end
  pad.surface.request_to_generate_chunks(to, 0) -- ready by the time it comes down (see update_flight)
  storage.flights[#storage.flights + 1] = F
  flyby(F, m)
  return F, F.total
end

-- What every tick of a flight needs, worked out once (also for flights from older saves).
function prep_flight(F)
  local kind = flame_of(F.item)
  local tiers = CORE_LIFE < TRAIL_LIFE
  F.si = F.surface.index
  F.trail, F.long = "bmp-trail-" .. kind, tiers and "bmp-trail-" .. kind .. "-long" or nil
  F.every, F.step = LONG_EVERY[kind], TRAIL_SPACING[kind] or 0.8
  F.fl, F.gs = flame_len(F.item, F.len), glare_scale(F.len)
  F.rate = F.salvo and 0.5
  F.burn = F.burn or F.climb + F.boost
  F.np, F.v = F.np or 0, F.v or {}
  if F.shown == nil then F.shown = next(F.objs) ~= nil end -- (an older save's flight is drawn already)
end

-- Its render objects, made the first time someone can see it (the flame, light and glare only while it burns).
local function draw_flight(F, burning)
  local o, s, from = F.objs, F.surface, F.from
  if not (o.missile and o.missile.valid and o.shadow and o.shadow.valid) then
    if o.missile and o.missile.valid then o.missile.destroy() end
    if o.shadow and o.shadow.valid then o.shadow.destroy() end
    o.shadow = rendering.draw_sprite({sprite = "bmp-" .. F.look, target = from, surface = s, render_layer = L_UNDER,
      tint = {0, 0, 0, 0.4}, orientation = 0.25})
    o.missile = rendering.draw_sprite({sprite = "bmp-" .. F.look, target = from, surface = s, render_layer = "air-object"})
    F.v.missile, F.v.shadow, F.ow, F.so = true, true, nil, nil
  end
  if burning and not (o.flame and o.flame.valid and o.light and o.light.valid and o.glare and o.glare.valid) then
    for _, key in ipairs({"flame", "light", "glare"}) do
      if o[key] and o[key].valid then o[key].destroy() end
    end
    o.flame = draw_flame(F.item, from, s, F.len, "air-object")
    -- Up and away, the glare carries the brightness: the pool of light it throws on the ground is dimmer and tighter.
    o.light = rendering.draw_light({sprite = "utility/light_medium", target = from, surface = s,
      scale = (5 * flame_scale(F.len) + 1.5) * 0.5, intensity = 0.4, color = {1, 0.75, 0.4}})
    o.glare = rendering.draw_sprite({sprite = "bmp-glare", target = from, surface = s, render_layer = "air-entity-info-icon"})
    F.v.flame, F.v.light, F.v.glare, F.gk, F.fo, F.fy = true, true, true, nil, nil, nil
  end
end

-- The facing, apparent length and projected nose direction. The exhaust uses the same two components as the body.
local function flight_pose(F, tick, x, y, h, s)
  local o = F.o
  if F.salvo then
    -- A rocket points along its path, turning no faster than its rate.
    local prev = F.pos
    if prev and (x ~= prev.x or y ~= prev.y) then
      local want = (math.atan2(x - prev.x, prev.y - y) / (2 * math.pi)) % 1
      local turn = (want - (o or want) + 0.5) % 1 - 0.5
      o = ((o or want) + math.max(-F.rate, math.min(F.rate, turn))) % 1
    end
    o = o or F.heading
    local a = o * 2 * math.pi
    local ax, ay = math.sin(a), -math.cos(a)
    local f = F.k and math.sqrt(ax * ax + (F.k * ay) ^ 2) or 1
    return o, f, ax * f, ay * f
  end

  local k = F.k or 1
  if tick - F.start < F.climb then return 0, k, 0, -k end
  local dx, dy = F.to.x - F.from.x, F.to.y - F.from.y
  local dh
  if F.release_height then
    dh = -F.release_height
  else
    -- Ground motion is along one bearing. Differencing progress also works far from the map origin.
    local last_h, last_s = F.render_h, F.render_s
    if last_s == nil then last_h, last_s = select(3, locate(F, tick - 1)) end
    F.render_h, F.render_s = h, s
    dx, dy, dh = dx * (s - last_s), dy * (s - last_s), h - last_h
  end
  local sy = dy - k * dh
  local projected = math.sqrt(dx * dx + sy * sy)
  if projected == 0 then return o or 0, 0, 0, 0 end
  local length = math.max(projected, math.sqrt(dx * dx + dy * dy + dh * dh))
  return (math.atan2(dx, -sy) / (2 * math.pi)) % 1, projected / length, dx / length, sy / length
end

-- Within one body width of end-on, blend in a copy of the paintwork compressed to the missile's diameter.
-- It keeps its facing as the side view and the edge of the plume fade away.
local function end_view(F, x, y, f)
  local art, objs = SPR[F.look], F.objs
  local width = art.width / art.height
  if f >= width then
    if objs.end_view then
      if objs.end_view.valid then objs.end_view.destroy() end
      objs.end_view, F.v.end_view = nil, nil
      local white = {1, 1, 1, 1}
      objs.missile.color = white
      if objs.flame and objs.flame.valid then objs.flame.color = white end
    end
    return
  end
  local t = f / width
  t = t * t * (3 - 2 * t)
  local side, cap = math.min(1, 2 * t), math.min(1, 2 * (1 - t))
  if not (objs.end_view and objs.end_view.valid) then
    objs.end_view = rendering.draw_sprite({sprite = "bmp-" .. F.look, target = {x, y}, surface = F.surface,
      y_scale = width, render_layer = "smoke"})
  end
  objs.end_view.target = {x, y}
  objs.end_view.color = {cap, cap, cap, cap}
  local tint = {side, side, side, side}
  objs.missile.color = tint
  if objs.flame and objs.flame.valid then objs.flame.color = tint end
  vis(F, "end_view", true)
end

-- One tick of a flight. Returns true when it is over.
local function update_flight(F, tick, vs)
  if not F.valid then return true end
  if not F.surface.valid then kill_flight(F) return true end -- its surface was deleted under it
  local gx, gy, h, s = locate(F, tick)
  local x, y = gx, gy - h
  local o, f, ax, ay = flight_pose(F, tick, x, y, h, s)
  F.pos, F.o = {x = x, y = y}, o
  if F.open and tick - F.start >= F.open and s < 1 and ground_ready(F.surface, F.to) then
    open_dispenser(F, x, y)
    return true
  end
  if s >= 1 then
    -- Arrival: set off the round's engine projectile on the spot for its effects. Its chunk was asked for at
    -- launch; if the map generator hasn't got to it yet, the round waits for it (a few ticks at most) rather than
    -- blocking the game on every chunk anyone has asked for.
    local surface, to = F.surface, F.to
    local chunk = {math.floor(to.x / 32), math.floor(to.y / 32)}
    if not ground_ready(surface, to) then
      F.wait = (F.wait or 0) + 1
      if F.wait <= 120 then
        if F.wait == 1 then surface.request_to_generate_chunks(to, 0) end
        return false
      end
      surface.force_generate_chunk_requests() -- last resort after 2 s; generates every pending request
      if not surface.is_chunk_generated(chunk) then kill_flight(F) return true end -- outside a bounded map
    end
    if F.open then open_dispenser(F, x, y) return true end -- (a cluster whose target chunk came late)
    surface.create_entity({name = "bmp-fly-" .. F.item .. "-" .. F.kind, position = {to.x - 0.25, to.y},
      target = {to.x + 0.25, to.y}, force = F.force.valid and F.force or "neutral",
      source = F.source.valid and F.source or nil, speed = 0.5})
    kill_flight(F)
    return true
  end
  local objs, burning = F.objs, tick - F.start < F.burn
  local nx, ny
  local plume = F.shaft and math.min(F.fl, math.max(0, h - F.half)) or F.fl
  local lit = plume > 0.08
  if burning then
    nx, ny = x - ax * F.len / 2, y - ay * F.len / 2
    if lit then
      local back = F.salvo and 0 or plume
      trail(F, nx - ax * back, ny - ay * back, tick, vs)
    end
  elseif objs.flame then -- burnout
    for _, key in pairs({"flame", "light", "glare"}) do
      if objs[key] and objs[key].valid then objs[key].destroy() end
      objs[key], F.v[key] = nil, nil
    end
  end
  -- Seen: the missile, and its shadow sliding along the ground while it is low enough to cast one.
  local sx, sy = gx + math.min(h, 50) * 0.7, gy + 0.3
  if not seen(vs, F.si, x, y, h < 50 and sx or x, h < 50 and sy or y, VIEW_MARGIN + F.len) then
    if F.shown then
      F.shown = false
      for key in pairs(objs) do vis(F, key, false) end
    end
    return false
  end
  draw_flight(F, burning)
  F.shown = true
  objs.missile.target = {x, y}
  if F.ow ~= o or F.fw ~= f then objs.missile.orientation, objs.missile.y_scale, F.ow, F.fw = o, f, o, f end
  if not F.salvo then end_view(F, x, y, f) end
  vis(F, "missile", true)
  -- The shadow slides east as the round climbs (the sun is in the west) and is lost once it is high up.
  if h < 50 then objs.shadow.target = {sx, sy} end
  vis(F, "shadow", h < 50)
  if s > 0 and not F.so then objs.shadow.orientation, F.so = F.heading, true end
  if burning then
    objs.flame.target = {nx - ax * plume / 2, ny - ay * plume / 2}
    if F.fo ~= o then objs.flame.orientation, F.fo = o, o end
    if lit and F.fy ~= plume * f then -- (the plume foreshortened with the missile)
      objs.flame.y_scale, F.fy = plume_scale(F.item, F.len) * plume / F.fl * f, plume * f
    end
    vis(F, "flame", lit)
    objs.light.target = {nx, ny}
    vis(F, "light", true)
    if objs.glare then -- (flights from older saves have none)
      local inset = F.salvo and F.fl * 0.12 / f or plume * 0.12
      objs.glare.target = {nx - ax * inset, ny - ay * inset}
      -- brighter the darker it is; it flickers every other tick
      if not F.gk or (tick - F.start) % 2 == 0 then
        local seed = F.start * 7 + F.to.x
        local k = (0.45 + 0.55 * math.min(1, darkness(F.surface, tick) / 0.85)) * (0.82 + 0.18 * jitter(tick, seed))
        local gs = F.gs * (0.92 + 0.16 * jitter(tick, seed + 0.5))
        objs.glare.x_scale, objs.glare.y_scale, objs.glare.color, F.gk = gs, gs, {k, k, k, k}, k
      end
      vis(F, "glare", lit)
    end
  end
  return false
end

-- Every flight in the air, a tick each, then the trail puffs a view has just reached (backfill).
local function tick_flights(e)
  local flights = storage.flights
  if flights[1] or storage.trails[1] then
    local vs = views(e.tick)
    for i = #flights, 1, -1 do
      if update_flight(flights[i], e.tick, vs) then table.remove(flights, i) end
    end
    if storage.trails[1] then backfill(e.tick, vs) end
  end
end

-- Explosions are heard, not just seen: sound travels at 343 m/s (1 tile = 1 m, so 5.7 tiles a tick) and each
-- player gets the boom when it reaches them. Up close it's a sharp crack and blast, a few hundred tiles off a
-- rounded boom with echoes, far away a deep rumble. s = charge^(1/3) sets how loud it is and how far it carries
-- (1000 kg: ~4000 tiles). At most 3 booms per player per tick, so cluster bomblets don't stack into noise.
local SOUND_SPEED = 343 / 60
local function toward(from, to) -- a point 6 tiles from the listener towards the blast, for stereo direction
  local d = distance(from, to)
  local k = math.min(d, 6) / math.max(d, 0.001)
  return {x = from.x + (to.x - from.x) * k, y = from.y + (to.y - from.y) * k}
end
local function hear(surface_index, pos, charge, air)
  local s = math.max(1, charge) ^ (1 / 3)
  local reach = 400 * s
  for _, player in pairs(game.connected_players) do
    local d = player.surface_index == surface_index and distance(player.position, pos)
    if d and d < reach then
      local kind = d < 6 * s + 20 and (s >= 12 and "near-huge" or s >= 5 and "near-large" or "near-small")
        or d < 40 * s and "mid" or "far"
      local volume = math.min(1, 0.45 + s / 15) * (1 + d / (20 * s)) ^ -0.8 * (1 - d / reach)
      local at = game.tick + math.max(1, math.floor(d / SOUND_SPEED))
      storage.booms[at] = storage.booms[at] or {}
      local list = storage.booms[at][player.index] or {}
      storage.booms[at][player.index] = list
      if #list < 3 then
        list[#list + 1] = {path = "bmp-boom-" .. kind, volume = volume, pos = pos, surface = surface_index}
        -- A missile arrives faster than its own sound: the double crack of its shock wave comes with the blast.
        if charge >= 240 and d < 60 * s then
          list[#list + 1] = {path = "bmp-sonic-crack", volume = math.min(1, volume * 1.2), pos = pos, surface = surface_index}
        end
      end
      if not air and kind:sub(1, 4) == "near" then -- the earth and rock it threw up come down a moment later
        local later = at + 30 + math.random(20)
        storage.booms[later] = storage.booms[later] or {}
        local fall = storage.booms[later][player.index] or {}
        storage.booms[later][player.index] = fall
        if #fall < 3 then fall[#fall + 1] = {path = "bmp-debris", volume = volume, pos = pos, surface = surface_index} end
      end
    end
  end
end

-- The launch roar, heard like the explosions: later and duller the further away you are. Beside the pad it is the
-- crackling roar of the motor (muffled at first out of a silo), far off a long low roll.
-- lead: ticks early (the silo's sound opens with its doors, 111 ticks before the motor lights): far off, where the
-- doors aren't heard, the roar comes that much later.
local function roar(surface_index, pos, item, silo, lead)
  local m = missiles[item]
  local family = m.projectile
  local near = silo and "bmp-launch-silo" or not m.liquid and "bmp-launch-solid" or family == "mrbm" and "bmp-launch-mrbm"
    or "bmp-launch-near"
  local size = family == "icbm" and 1.8 or family == "mrbm" and 1.35 or 1
  local reach = 700 * size
  for _, player in pairs(game.connected_players) do
    local d = player.surface_index == surface_index and distance(player.position, pos)
    if d and d < reach then
      local at = game.tick + math.max(1, math.floor(d / SOUND_SPEED)) + (d < 90 * size and 0 or lead or 0)
      storage.booms[at] = storage.booms[at] or {}
      local list = storage.booms[at][player.index] or {}
      storage.booms[at][player.index] = list
      list[#list + 1] = {path = d < 90 * size and near or "bmp-launch-far",
        volume = math.min(1, 0.55 + 0.25 * size) * (1 + d / (60 * size)) ^ -0.9 * (1 - d / reach), pos = pos,
        surface = surface_index}
    end
  end
end

-- The sounds due this tick (storage.booms), each from the direction it comes from.
local function play_booms(e)
  local due = storage.booms[e.tick]
  if due then
    storage.booms[e.tick] = nil
    for index, list in pairs(due) do
      local player = game.get_player(index)
      if player and player.connected then
        for _, b in pairs(list) do
          if player.surface_index == b.surface then
            player.play_sound({path = b.path, position = toward(player.position, b.pos), volume_modifier = b.volume})
          end
        end
      end
    end
  end
end

return {
  tiles = tiles, round_look = round_look, sprite = sprite, flame_scale = flame_scale, plume_scale = plume_scale,
  draw_flame = draw_flame, flame_len = flame_len, kill_flight = kill_flight, launch_cloud = launch_cloud,
  prep_flight = prep_flight, new_flight = new_flight, tick_flights = tick_flights, hear = hear, roar = roar,
  play_booms = play_booms,
}
