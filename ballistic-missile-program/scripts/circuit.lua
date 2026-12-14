-- Circuit network: what launchers, early-warning radars and air-defense sites put on the wires a player connected to
-- them, and the strikes a network orders. A host with a player's wire gets one hidden constant combinator
-- (bmp-circuit-out) under it, joined to it by script wires on the colours the player wired; it carries the host's state.
-- What a network asks for is read off the host itself, and only while the signal is there: nothing a circuit sets is
-- kept. storage.circuit: outs (by host unit: {comb, host, kind, key, err}), wired (launchers with an output), fired
-- (strikes already sent per network carrying bmp-fire), kills (air-defense kill ticks, by site), seen (by network:
-- the fix it was last sent, by its tick).
local constants = require("scripts.constants")
local remote_ui = require("scripts.remote")
local EARLY_WARNING, gps, TRUCK_OF = constants.EARLY_WARNING, constants.gps, constants.TRUCK_OF
local strike, can_target = remote_ui.strike, remote_ui.can_target
local RED, GREEN = defines.wire_connector_id.circuit_red, defines.wire_connector_id.circuit_green
local PLAYER, SCRIPT = defines.wire_origin.player, defines.wire_origin.script
local function virtual(name) return {type = "virtual", name = name} end
local FIRE, X, Y = virtual("bmp-fire"), virtual("signal-X"), virtual("signal-Y")
local FIRE_ERROR = virtual("bmp-fire-error")
local KILL_HOLD = 600 -- bmp-kills counts the last 10 s

local function drop(unit)
  local c = storage.circuit
  local o = c.outs[unit]
  if o and o.comb.valid then o.comb.destroy() end
  c.outs[unit], c.wired[unit], c.kills[unit] = nil, nil, nil
end

-- What the host says, as the combinator's filters: launchers bmp-ready (and bmp-fire-error while their network's
-- order can't be met), early-warning radars bmp-incoming and bmp-eta while powered, plus the launch-site fix they
-- speak for (voice, see speakers), air defense bmp-engaging and bmp-kills.
local function state_of(o, tick, voice)
  local e, unit, list = o.host, o.host.unit_number, {}
  local function put(name, value)
    if value ~= 0 then list[#list + 1] = {value = {type = "virtual", name = name, quality = "normal"}, min = value} end
  end
  if o.kind == "launcher" then
    local p = storage.pads[unit]
    put("bmp-ready", p and p.ready and not p.salvo and not p.launching and not storage.transitions[unit] and 1 or 0)
    put("bmp-fire-error", o.err and 1 or 0)
  elseif o.kind == "ew" then
    if e.energy > 0 then -- (as detects: an unpowered radar hears nothing)
      local range, b, force = EARLY_WARNING[e.name], e.bounding_box, e.force
      local n, first = 0, nil
      for _, f in pairs(storage.flights) do
        if f.valid and f.si == e.surface_index and f.force.valid and f.force ~= force and not force.get_friend(f.force)
          and not force.get_cease_fire(f.force) then
          local dx = math.max(b.left_top.x - f.to.x, 0, f.to.x - b.right_bottom.x)
          local dy = math.max(b.left_top.y - f.to.y, 0, f.to.y - b.right_bottom.y)
          if dx * dx + dy * dy <= range * range then
            n = n + 1
            local at = f.start + f.total
            first = first and math.min(first, at) or at
          end
        end
      end
      put("bmp-incoming", n)
      put("bmp-eta", first and math.max(1, math.ceil((first - tick) / 60)) or 0) -- (at least 1 while one is in the air)
      local v = voice and voice[unit]
      if v then -- (bmp-fix is 0 for one pass on a fix new to the network: the gap lets a fire order held on it count again)
        put("signal-X", math.floor(v.fix.x))
        put("signal-Y", math.floor(v.fix.y))
        put("bmp-fix", v.fresh and 0 or 1)
        put("bmp-fix-radius", math.ceil(v.fix.r))
      end
    end
  else
    local booked, engaging = storage.ad_free[unit], 0
    if type(booked) == "table" then
      for _, at in ipairs(booked) do if at >= tick then engaging = engaging + 1 end end
    end
    put("bmp-engaging", engaging)
    local kills = storage.circuit.kills[unit]
    if kills then
      for i = #kills, 1, -1 do if kills[i] < tick - KILL_HOLD then table.remove(kills, i) end end
      if not kills[1] then storage.circuit.kills[unit] = nil end
      put("bmp-kills", #kills)
    end
  end
  return list
end

-- Writes the host's whole state (only when it changed), so a pass that brings one value up to date keeps the others.
local function write(o, tick, voice)
  if not o.comb.valid then return end
  local list = state_of(o, tick, voice)
  local key = {}
  for i, f in ipairs(list) do key[i] = f.value.name .. "=" .. f.min end
  key = table.concat(key, ",")
  if o.key == key then return end
  o.key = key
  local cb = o.comb.get_or_create_control_behavior()
  local section = cb.get_section(1) or cb.add_section()
  section.filters = list
end

-- Does a connector carry a wire a player put there? (Script wires, ours among them, don't count.)
local function player_wired(connector)
  for _, w in pairs(connector and connector.real_connections or {}) do
    if (w.origin or PLAYER) == PLAYER then return true end
  end
  return false
end

-- Gives a host its output while a player's wire is on it, on exactly the colours wired; takes it away after.
-- A combinator already joined to it (one copied along with it by an area clone) is taken over.
local function sync(host, kind)
  local unit = host.unit_number
  local c = storage.circuit
  local want = {[RED] = player_wired(host.get_wire_connector(RED, false)),
    [GREEN] = player_wired(host.get_wire_connector(GREEN, false))}
  local o = c.outs[unit]
  if not (want[RED] or want[GREEN]) then
    if o then drop(unit) end
    return nil
  end
  if not (o and o.comb.valid) then
    local comb
    for _, id in ipairs({RED, GREEN}) do
      for _, w in pairs(host.get_wire_connector(id, true).real_connections) do
        local other = w.target.owner
        if w.origin == SCRIPT and other.name == "bmp-circuit-out" then
          if comb and other ~= comb then other.destroy() else comb = other end
        end
      end
    end
    comb = comb or host.surface.create_entity({name = "bmp-circuit-out", position = host.position, force = host.force,
      create_build_effect_smoke = false})
    if not comb then return nil end
    comb.destructible = false
    o = {comb = comb, host = host, kind = kind}
    c.outs[unit] = o
    script.register_on_object_destroyed(host) -- (forget: the output goes with it)
  end
  if o.comb.force ~= host.force then o.comb.force = host.force end
  for id, on in pairs(want) do
    local mine, its = o.comb.get_wire_connector(id, true), host.get_wire_connector(id, true)
    local joined = mine.is_connected_to(its, SCRIPT)
    if on and not joined then mine.connect_to(its, false, SCRIPT)
    elseif joined and not on then mine.disconnect_from(its, SCRIPT) end
  end
  return o
end

-- Once a second: outputs made or removed as players wire and unwire.
-- (Polled: there is no event for a wire being added. A second's delay is all it costs.)
local function update()
  local c = storage.circuit
  for unit, p in pairs(storage.pads) do
    local o = p.entity.valid and not TRUCK_OF[p.name] and sync(p.entity, "launcher") -- (trucks take no wires)
    c.wired[unit] = o and true or nil
  end
  for _, r in pairs(storage.ew) do
    if r.entity.valid then sync(r.entity, "ew") end
  end
  for _, sites in pairs(storage.ad) do
    for _, s in pairs(sites) do
      if s.entity.valid then sync(s.entity, "ad") end
    end
  end
  for unit, o in pairs(c.outs) do
    if not o.host.valid then drop(unit) end
  end
end

-- A host destroyed (on_object_destroyed): its output goes too.
local function forget(unit)
  local o = storage.circuit.outs[unit]
  if o and not o.host.valid then drop(unit) end
end

local function read(nets, signal)
  local n = 0
  for _, net in pairs(nets) do n = n + net.get_signal(signal) end
  return n
end

-- Every tick: strikes ordered by bmp-fire. The launchers on the network(s) carrying it are one group, like the
-- remote's linked launchers: each strike goes from the closest ready one in range of signal-X, signal-Y (strike).
-- bmp-fire = how many strikes; they are counted until it drops to 0. Nothing ready yet: the order waits.
-- (Every wired launcher is looked at each tick, so a one-tick pulse counts; each network's order is read once.)
local function fire(tick)
  local c = storage.circuit
  if not next(c.wired) then
    if next(c.fired) then c.fired = {} end
    return
  end
  local groups, order, orders = {}, {}, {}
  local function order_on(net) -- (this tick's bmp-fire on a network, read once however many launchers share it)
    if not net then return 0 end
    local n = orders[net.network_id]
    if not n then n = net.get_signal(FIRE) orders[net.network_id] = n end
    return n
  end
  for unit in pairs(c.wired) do
    local o, p = c.outs[unit], storage.pads[unit]
    local e = p and p.entity
    if not (o and e and e.valid) then
      c.wired[unit] = nil
    else
      local nets = {e.get_circuit_network(RED), e.get_circuit_network(GREEN)}
      local fr, fg = order_on(nets[1]), order_on(nets[2])
      if fr + fg > 0 then
        local key = (fr ~= 0 and nets[1].network_id or 0) .. ":" .. (fg ~= 0 and nets[2].network_id or 0)
        local g = groups[key]
        if not g then -- (X and Y may come over the other colour: both are read)
          g = {count = fr + fg, pads = {}, units = {}, entity = e, first = unit, x = read(nets, X), y = read(nets, Y)}
          groups[key], order[#order + 1] = g, key
        end
        g.pads[unit], g.units[#g.units + 1] = e, unit
      end
    end
  end
  local fired, errors, struck = {}, {}, false
  for _, key in ipairs(order) do
    local g, was = groups[key], c.fired[key] or {}
    local e, done, err = g.entity, was.n or 0, nil
    local target = {x = g.x, y = g.y}
    while done < g.count do
      if not can_target(e.surface, e.force, target) then err = {"bmp.target-uncharted"} break end
      local outcome, why = strike(e.surface, e.force, target, {pads = g.pads})
      if not outcome then
        if why[1] ~= "bmp.no-pad" then err = why end -- (nothing ready yet is no error: the order waits)
        break
      end
      done, struck = done + 1, true
    end
    if done > (was.n or 0) then -- (bmp-ready drops at once: each launcher of the group written once, not per strike)
      for _, unit in ipairs(g.units) do write(c.outs[unit], tick) end
    end
    -- One message and alert per refusal, not one a tick.
    local told = err and table.concat({key, g.x, g.y, err[1]}, "|") or nil
    if told and told ~= was.told then
      local msg = {"bmp.circuit-fire-refused", gps(target, e.surface), err}
      e.force.print(msg)
      for _, player in pairs(e.force.connected_players) do player.add_custom_alert(e, FIRE_ERROR, msg, true) end
    end
    fired[key] = {n = done, told = told}
    if err then errors[g.first] = true end
  end
  c.fired = fired
  for unit in pairs(c.wired) do -- (cleared as soon as the order is met or withdrawn)
    local o = c.outs[unit]
    local err = errors[unit] or nil
    if o.err ~= err then o.err = err write(o, tick) end
  end
  if struck then remote_ui.refresh_remote_users() end
end

-- Which wired radars put their launch-site fix on the wire: radars sharing a network would add their X and Y up, so
-- each network hears one. Of the powered radars on it holding a live fix: the newest fix, ties to the lowest unit
-- number (a radar with nothing to say never silences one that has). A radar speaks only where it wins on every
-- network it is on, so a radar wired to two networks (red and green) can lose one of them to a newer fix on the
-- other. A fix stays its force's: a radar handed to another force says nothing of it. Returns, by unit, the fix each
-- speaker sends and whether it is new to its networks (one already sent there, by another radar too, is not).
local function speakers(t)
  local c = storage.circuit
  if not settings.global["bmp-circuit-fixes"].value then c.seen = nil return nil end
  local best, held = {}, {}
  for unit, o in pairs(c.outs) do
    local r = o.kind == "ew" and o.host.valid and o.host.energy > 0 and storage.ew[unit]
    local f = r and r.fix
    if f and t < f.expires and f.force == o.host.force.index then
      held[unit] = f
      for _, id in ipairs({RED, GREEN}) do
        local net = o.host.get_circuit_network(id)
        local b = net and best[net.network_id]
        if net and not (b and (b.at > f.at or b.at == f.at and b.unit < unit)) then
          best[net.network_id] = {at = f.at, unit = unit}
        end
      end
    end
  end
  local voice, seen, was = {}, {}, c.seen or {}
  for unit, f in pairs(held) do
    local host, wins, fresh, nets = c.outs[unit].host, true, false, {}
    for _, id in ipairs({RED, GREEN}) do
      local net = host.get_circuit_network(id)
      if net then
        nets[#nets + 1] = net.network_id
        if best[net.network_id].unit ~= unit then wins = false end
        if was[net.network_id] ~= f.at then fresh = true end
      end
    end
    if wins then
      voice[unit] = {fix = f, fresh = fresh}
      for _, id in ipairs(nets) do seen[id] = f.at end
    end
  end
  c.seen = seen
  return voice
end

-- Every tick: fire orders; every 10 ticks every output brought up to date (an engagement or a barrage rocket's
-- flight can be over within the second).
local function tick(t)
  fire(t)
  if t % 10 == 0 then
    local voice = speakers(t)
    for _, o in pairs(storage.circuit.outs) do
      if o.host.valid then write(o, t, voice) end
    end
  end
end

return {update = update, forget = forget, tick = tick}
