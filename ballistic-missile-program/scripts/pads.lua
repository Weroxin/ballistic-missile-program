-- Launchers between launches: the missile on its erector and the silo doors, launch prep (warheads from inserters,
-- the trucks' cargo), each launcher's share of the tick, idle leaks and salvo reports.
local constants = require("scripts.constants")
local geometry = require("scripts.geometry")
local flights = require("scripts.flights")
local AD = require("scripts.air_defense")
local registry = require("scripts.registry")
local rocket_trucks = require("scripts.trucks")
local SPR, L_UNDER, L_MID, L_TOP = constants.SPR, constants.L_UNDER, constants.L_MID, constants.L_TOP
local TRUCK_OF, truck_def, loaded = constants.TRUCK_OF, constants.truck_def, constants.loaded
local missiles, station_near, give, roll = constants.missiles, constants.station_near, constants.give, constants.roll
local failure_scale = constants.failure_scale
local gps, warheads, fits, stacks_of = constants.gps, constants.warheads, constants.fits, constants.stacks_of
local round_of, launchables, slot_warhead = constants.round_of, constants.launchables, constants.slot_warhead
local IDLE_LEAK = constants.IDLE_LEAK
local ease = geometry.ease
local sprite, tiles, round_look = flights.sprite, flights.tiles, flights.round_look
local schedule = AD.schedule
local finish_prep, update_overlay, leak = registry.finish_prep, registry.update_overlay, registry.leak
local draw_truck, feed_from_cargo = rocket_trucks.draw_truck, rocket_trucks.feed_from_cargo
local clear_truck_stores = rocket_trucks.clear_truck_stores

-- ===== Missiles on their launchers =====
-- Every round has its own sprite, nose up, with its warhead's paint on the nose (prototypes/sprites.lua). The same
-- sprite lies on the erector arm, is raised during launch prep, stands ready, lifts off and flies.
-- seat: where a standing missile's foot is (tiles from the entity centre, on screen: height is -y): on the launch
-- table's top (tools/blender/art/sites.py: screen (x, -0.707 (y + z)) of the table). arm: its erector.
-- vents: where propellant vapour drifts off during prep.
local SITE = {
  ["bmp-launch-pad"] = {seat = {0.2, -0.36}, arm = "erector-srbm", vents = {{-0.25, -1.45}, {0.75, -1.45}}},
  ["bmp-heavy-launch-pad"] = {seat = {0.3, -0.53}, arm = "erector-mrbm", vents = {{-0.3, -2.55}, {1.5, -2.55}}},
  -- A deployed truck stands on the heading it was parked at (p.heading). Its launch table is swung out behind
  -- the rear axle, `back` tiles from the centre and `up` above the ground. The missile rides higher than that, in
  -- cradles on the truck's back: it swings about a hinge `hinge` tiles up its length from the foot, so lying down
  -- it rests in the cradles and upright its foot comes down onto the table.
  ["bmp-missile-launcher"] = {back = 3.3, up = 0.87, hinge = 0.77, arm = "erector-srbm"},
  ["bmp-heavy-missile-launcher"] = {back = 4.6, up = 0.87, hinge = 0.86, arm = "erector-mrbm"},
  ["bmp-icbm-silo"] = {silo = true, vents = {{-1.8, 2.5}, {1.8, 2.5}}}, -- (its twin exhaust uptakes)
}
-- silo: the shaft mouth's centre (screen, from the entity centre), the collar's near foot (a rising slice shows once
-- its bottom is above it: the collar hides the rest), door travel
local MOUTH, APRON, SLIDE = -0.44, 1.75, 1.8
-- An ICBM is drawn in slices so it can rise out of the shaft piece by piece (entities/projectiles_and_trails.lua
-- SILO_SLICES).
local SLICES = 29
-- The silo keeps its own door and rise sequence. Pads and trucks release as soon as the motor is up to thrust.
local IGNITE, SOLID_HOLD, LIQUID_HOLD = 45, 24, 54
local DOORS, SILO_RISE, EMERGE = 90, 150, 150

-- Where a launcher's missile stands, and which way it lies before it is raised (as an orientation: 0.25 = east on
-- the pads, a truck's own heading on a truck).
local function seat_of(p, for_drawing)
  local site = SITE[p.entity.name]
  if site.seat then return site.seat, 0.25, 0, 0.707 end
  local h = p.heading or 0.25
  local a = h * 2 * math.pi
  local sheet = SPR[p.entity.name]
  local k = for_drawing and sheet and sheet.overlay and 0.7071 or 1
  return {-math.sin(a) * site.back, math.cos(a) * site.back - site.up * k}, h, site.hinge, k
end
-- Puts a nose-up sprite `len` tiles long so that, upright, its foot is at `seat`; it is swung `up` (0 = lying
-- along `lie`, 1 = upright) about a hinge `hinge` tiles up its length from the foot (0 = about the foot itself),
-- in the vertical plane through `lie`. In this projection a length along the ground and the same length upright
-- look alike, and both north-south and up run along the screen's y: raised east or west it is a plain rotation on
-- screen, but over a truck facing south it shortens (pointing at the viewer) and stands up again, never swinging
-- out sideways onto the ground. k: how long a height draws (Wube's projection on the pads: 0.707; the trucks: 1).
local function pose(obj, e, seat, len, up, lie, hinge, k)
  local a, t, q, kv = (lie or 0.25) * 2 * math.pi, up * math.pi / 2, hinge or 0, k or 1
  local dx, dy = math.cos(t) * math.sin(a), -math.cos(t) * math.cos(a) - math.sin(t) * kv -- its axis on screen
  obj.orientation = (math.atan2(dx, -dy) / (2 * math.pi)) % 1
  obj.y_scale = math.max(0.05, math.sqrt(dx * dx + dy * dy))
  obj.target = {entity = e, offset = {seat[1] + dx * (len / 2 - q), seat[2] - q * kv + dy * (len / 2 - q)}}
end
-- A truck's missile casts its shadow along itself: lying on the deck it lies along the truck, upright it falls
-- east (the sun is in the west), as on the pads.
local function pose_shadow(obj, e, seat, len, up, lie)
  local a, t = lie * 2 * math.pi, up * math.pi / 2
  local dx, dy = math.cos(t) * math.sin(a) + math.sin(t), -math.cos(t) * math.cos(a)
  obj.orientation = (math.atan2(dx, -dy) / (2 * math.pi)) % 1
  obj.y_scale = math.max(0.05, math.sqrt(dx * dx + dy * dy))
  obj.target = {entity = e, offset = {seat[1] + 0.1 + dx * len / 2, seat[2] + 0.45 + dy * len / 2}}
end
local function clear_vis(p)
  for _, o in pairs(p.vis and p.vis.objs or {}) do
    if o.valid then o.destroy() end
  end
  p.vis = nil
end
-- Shows a launcher's missile and erector arm in a pose, with the missile's shadow lying east across the deck. Upright
-- on a pad it is the round's standing sprite (rendered upright in the game's projection, its foot at the seat) and
-- that sprite's own shadow; lying and being raised, the flight sprite turned about its foot.
local function stage(p, look, up, arm_up)
  if not look then return end
  local e, site = p.entity, SITE[p.name or p.entity.name]
  local stand = up >= 1 and site.seat and SPR[look .. "-standing"] and look .. "-standing" or nil
  local v = p.vis
  if not (v and v.look == look and v.stand == stand and v.objs.missile.valid) then
    clear_vis(p)
    v = {look = look, stand = stand, objs = {}}
    v.objs.shadow = stand and sprite(e, stand .. "-shadow", L_UNDER, {0, 0, 0, 0.5}) or sprite(e, look, L_UNDER, {0, 0, 0, 0.4})
    v.objs.arm = sprite(e, site.arm, L_UNDER)
    v.objs.missile = sprite(e, stand or look, L_MID)
    p.vis = v
  end
  if v.up == up and v.arm_up == arm_up then return end -- (standing ready: nothing moves)
  v.up, v.arm_up = up, arm_up
  local len = tiles(look)
  local seat, lie, hinge, k = seat_of(p, true)
  if stand then
    v.objs.missile.target, v.objs.shadow.target = {entity = e, offset = seat}, {entity = e, offset = seat}
  else
    if site.back then pose_shadow(v.objs.shadow, e, seat, len, up, lie)
    else pose(v.objs.shadow, e, {seat[1] + 0.1, seat[2] + 0.45}, len, 0) end
    pose(v.objs.missile, e, seat, len, up, lie, hinge, k)
  end
  -- Lying down, the arm is under the missile; upright, behind it.
  pose(v.objs.arm, e, {seat[1], seat[2] + 0.14 * (1 - arm_up)}, tiles(site.arm), arm_up, lie, hinge, k)
end
local function set_doors(p, open)
  local e, d = p.entity, p.doors
  if not (d and d.l.valid and d.r.valid) then
    d = {l = sprite(e, "silo-door-l", L_TOP), r = sprite(e, "silo-door-r", L_TOP)}
    p.doors = d
  end
  if d.open == open then return end
  d.open = open
  d.l.target, d.r.target = {entity = e, offset = {-SLIDE * open, 0}}, {entity = e, offset = {SLIDE * open, 0}}
end

-- Prep's pose from its progress g: the missile is raised from 15% to 70%, the arm folds back down from 80% to 95%.
local function prep_pose(p, look, g)
  local up = ease((g - 0.15) / 0.55)
  stage(p, look, up, g < 0.8 and up or ease(1 - (g - 0.8) / 0.15))
end

-- Every 10 ticks, for a launcher that isn't mid-launch: the missile lies on its arm at the start of prep, is raised
-- through the middle of it, and the arm folds back down before it's ready. Fueling and silos vent vapour.
local function show(p)
  local e, name = p.entity, p.name
  local site = SITE[name]
  if TRUCK_OF[name] then draw_truck(p) end -- the deployed truck itself, on the heading it was parked at
  if (p.ext or 1) < 1 or truck_def(name) and truck_def(name).rack then -- folded / rack frames
    if p.vis then clear_vis(p) end
    return
  end
  if not site or p.launching then return end
  local item, warhead = loaded(p)
  local prepping = not p.ready and item and e.is_crafting()
  if prepping and site.vents and (site.silo or missiles[item].liquid) and math.random() < 0.6 then
    local v = site.vents[math.random(#site.vents)]
    e.surface.create_trivial_smoke({name = "bmp-vapour", position = {e.position.x + v[1], e.position.y + v[2]}})
  end
  if site.silo then return set_doors(p, 0) end
  local look = item and round_look(item, warhead)
  if p.ready and look then
    stage(p, look, 1, 0)
  elseif prepping and look then
    local g = e.crafting_progress
    -- While the missile is being raised or the arm folds down, on_tick poses it every tick (prep_pose), not just
    -- on this 10-tick round: at 6 steps a second the swing looked jittery.
    storage.posing[e.unit_number] = (g > 0.15 and g < 0.95) or nil
    prep_pose(p, look, g)
  else
    clear_vis(p)
  end
end

-- Salvo finished (or the launcher was lost). Unguided rockets teach very little about missiles:
-- at most one telemetry item per salvo, one time in four.
local function finish_salvo(s, reporting)
  if not reporting then
    local p = s.pad.valid and storage.pads[s.pad.unit_number]
    if p then
      p.aim, p.salvo = nil, nil
      if s.from_rack then
        s.remaining = p.ready and constants.ready_count(p.ready) or 0
        update_overlay(p)
        storage.remote_dirty = true
      end
    end
    local station = s.pad.valid and station_near(s.pad)
    if station and math.random() < 0.25 then
      give(station, "bmp-" .. roll.subsystems[math.random(#roll.subsystems)] .. "-telemetry", 1)
    end
    s.telemetry = station and "" or {"bmp.telemetry-lost"}
    if s.report_at and s.report_at > game.tick then
      schedule(s.report_at, {report = s})
      return
    end
  end
  if not s.force.valid then return end
  local fired = s.total - s.left
  local where = s.surface.valid and gps(s.target, s.surface) or string.format("(%d, %d)", s.target.x, s.target.y)
  s.force.print({s.from_rack and "bmp.rocket-strike-report" or "bmp.salvo-report", {"item-name." .. s.item}, s.ok, fired, s.total,
    (s.down or 0) > 0 and {"bmp.salvo-intercepted", s.down} or "",
    where, s.telemetry, s.remaining and {"bmp.salvo-remaining", s.remaining} or ""})
end

local function pose_tick()
  for unit in pairs(storage.posing) do -- missiles being raised (or arms folding) move every tick, smoothly
    local p = storage.pads[unit]
    local e2 = p and p.entity
    if e2 and e2.valid and not p.ready and not p.launching and e2.is_crafting() then
      local item, warhead = loaded(p)
      local look = item and round_look(item, warhead)
      if look then prep_pose(p, look, e2.crafting_progress) else storage.posing[unit] = nil end
    else
      storage.posing[unit] = nil
    end
  end
end

-- Inserters can't fill module slots, so a launcher waiting for a warhead takes one from any inserter stuck trying
-- to drop a warhead into it: the one in its hand, or one from the chest or warhead plant it picks up from (not a
-- belt). (The inserters around it are looked up once a second, p.ins.) A filter with no quality, or a quality with
-- no comparison, takes better warheads too: only an explicit comparison (such as "= normal") holds them back.
local function warhead_from_inserters(p, e, item, tick)
  if not p.ins or tick >= p.ins_at then
    local box = e.prototype.selection_box
    local reach = math.max(box.right_bottom.x, box.right_bottom.y) + 4
    local pos = e.position
    p.ins, p.ins_at = e.surface.find_entities_filtered({type = "inserter", force = e.force,
      area = {{pos.x - reach, pos.y - reach}, {pos.x + reach, pos.y + reach}}}), tick + 60
  end
  local function accepts(ins, stack)
    if not (warheads[stack.name] and fits(item, stack.name)) then return false end
    if not ins.use_filters then return true end
    local allow = ins.inserter_filter_mode == "whitelist"
    for i = 1, ins.filter_slot_count do
      local f = ins.get_filter(i)
      if type(f) == "string" then f = {name = f} end
      if f and (not f.name or f.name == stack.name) then
        if not f.quality then return allow end
        local q = type(f.quality) == "string" and prototypes.quality[f.quality] or f.quality
        local a, b, op = stack.quality.level, q.level, f.comparator or "≥"
        if op == "=" and a == b or op == ">" and a > b or op == "<" and a < b
          or op == "≥" and a >= b or op == "≤" and a <= b or op == "≠" and a ~= b then return allow end
      end
    end
    return not allow
  end
  for _, ins in pairs(p.ins) do
    local status = ins.valid and ins.status
    local st = defines.entity_status
    local usable = status == st.working or status == st.normal or status == st.waiting_for_source_items
      or status == st.waiting_for_space_in_destination or status == st.low_power
    if usable and ins.active and (not ins.prototype.electric_energy_source_prototype or ins.energy > 0)
      and (ins.drop_target == e or e.surface.find_entity(e.name, ins.drop_position) == e) then
      local function fit(stack)
        if stack.valid_for_read and accepts(ins, stack)
          and e.get_module_inventory().insert({name = stack.name, count = 1, quality = stack.quality.name}) > 0 then
          stack.count = stack.count - 1
          return true
        end
      end
      local hand = ins.held_stack
      if hand.valid_for_read then
        if fit(hand) then return end
      else -- the engine won't pick up a module for the pad's ingredient inventory
        local src = ins.pickup_target
        for _, stack in stacks_of(src and src.valid and src.get_output_inventory()) do
          if fit(stack) then return end
        end
      end
    end
  end
end

local ROUND = {} -- prep recipe -> the round it loads (round_of), or false
local function prep(p, e, unit, tick)
  if finish_prep(p, e, tick) then return true end
  if TRUCK_OF[p.name] then feed_from_cargo(p, unit, tick) end
  local recipe, quality = e.get_recipe()
  local was = p.item
  if recipe then
    local round = ROUND[recipe.name]
    if round == nil then round = round_of(recipe.name) or false ROUND[recipe.name] = round end
    p.item, p.quality, p.quality_name = round or nil, quality.level, quality.name
  else
    p.item = nil
  end
  -- A domestic body can't start (or carry on) prep without a warhead in the slot.
  local needs = p.item and not launchables[p.item].warhead
  local w = needs and slot_warhead(e)
  if p.item ~= was or (w or nil) ~= p.slot then -- (the remote's list and labels show the new round and its range)
    p.slot, storage.remote_dirty = w or nil, true
  end
  if needs and not w then
    warhead_from_inserters(p, e, p.item, tick)
    w = slot_warhead(e)
  end
  local hold = p.leak_hold or needs and not (w and fits(p.item, w)) or false
  if e.disabled_by_script ~= hold then e.disabled_by_script = hold end
  -- Resolve this craft before reading a possibly different recipe on the next poll.
  p.crafting_item = e.is_crafting() and p.item or nil
  if p.crafting_item then p.crafting_quality, p.crafting_quality_name = p.quality, p.quality_name end
  return false
end

-- Each launcher is looked after every 10 ticks, a tenth of them each tick (storage.pad_ticks by unit_number % 10):
-- prep, its pose, and once a second its alt-mode overlay.
-- Returns true when the remote's users should see a change (control.lua refreshes them).
local function pad_tick(tick)
  local bucket, changed = storage.pad_ticks[tick % 10], false
  for unit in pairs(bucket) do
    local p = storage.pads[unit]
    local e = p and p.entity
    if not p then
      bucket[unit] = nil
    elseif not e.valid then -- Mining handles the inventory before the entity disappears.
      clear_truck_stores(unit)
      storage.pads[unit], bucket[unit], changed = nil, nil, true -- (the remote's rings and labels lose it)
    else
      if p.heading then
        local pos = e.position
        if p.position and (pos.x ~= p.position.x or pos.y ~= p.position.y) then
          rocket_trucks.check_position(e, p.position, e.surface)
          p.ins, storage.remote_dirty = nil, true
          pos = e.position
        end
        p.position = pos
      end
      if not p.ready and not p.launching and not storage.transitions[unit] and prep(p, e, unit, tick) then changed = true end
      show(p)
      if tick % 60 == unit % 60 then update_overlay(p) end
    end
  end
  return changed or (storage.remote_dirty and tick - storage.remote_at >= 60)
end

-- A fueled missile that corroded through is scrapped in a fire on its launcher, which is then held (its window and
-- alt-mode overlay say so) until someone opens it: fed by inserters or truck cargo it would otherwise prep, fuel and
-- leak its stock away unseen, one every few minutes.
local function scrap_leaked(p)
  local r, pad = p.ready, p.entity
  leak(pad)
  local msg = {"bmp.idle-leak", prototypes.item[r.item].localised_name, gps(pad.position, pad.surface)}
  pad.force.print(msg)
  for _, player in pairs(pad.force.connected_players) do
    player.add_custom_alert(pad, {type = "item", name = r.item}, msg, true)
  end
  pad.force.play_sound({path = "utility/alert_destroyed"})
  local station = station_near(pad)
  if station then give(station, "bmp-propulsion-telemetry", 1) end
  p.ready, p.finished, p.leak_hold = nil, pad.products_finished, true
  update_overlay(p)
end

-- Liquid missiles left fueled get one warning when the oxidizer starts to bite. Returns true when one leaked.
local function idle_leak(e)
  -- Past 10 minutes a fueled missile can also spring a leak just sitting there: about 2% a minute.
  if not settings.global["bmp-corrosion"].value then return false end
  local changed = false
  for _, p in pairs(storage.pads) do
    local r, pad = p.ready, p.entity
    if r and r.fueled and pad.valid and not p.launching and not storage.transitions[pad.unit_number]
      and e.tick - r.fueled >= 10 * 3600 then
      if not r.warned then
        r.warned = true
        pad.force.print({"bmp.fuel-warning", prototypes.item[r.item].localised_name, gps(pad.position, pad.surface)})
      elseif math.random() < IDLE_LEAK * failure_scale().propulsion then -- (scaled like a propulsion failure)
        scrap_leaked(p)
        changed = true
      end
    end
  end
  return changed
end

return {
  SITE = SITE, MOUTH = MOUTH, APRON = APRON, SLICES = SLICES, IGNITE = IGNITE, SOLID_HOLD = SOLID_HOLD,
  LIQUID_HOLD = LIQUID_HOLD, DOORS = DOORS, SILO_RISE = SILO_RISE, EMERGE = EMERGE, seat_of = seat_of,
  clear_vis = clear_vis, set_doors = set_doors, finish_salvo = finish_salvo, pose_tick = pose_tick,
  pad_tick = pad_tick, idle_leak = idle_leak, scrap_leaked = scrap_leaked,
}
