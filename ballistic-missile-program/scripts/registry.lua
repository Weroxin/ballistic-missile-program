-- The entities the script tracks (register) and each launcher's record: its status and alt-mode overlay, prep
-- completion and propellant leaks; also the telemetry chests' filters and the workshop's animation.
local constants = require("scripts.constants")
local FILTERS, CHEST, launchables = constants.FILTERS, constants.CHEST, constants.launchables
local slot_warhead, warheads, missiles = constants.slot_warhead, constants.warheads, constants.missiles
local loaded, round_icons, LAUNCHERS = constants.loaded, constants.round_icons, constants.LAUNCHERS
local EARLY_WARNING, airdefense, spawn_wreck = constants.EARLY_WARNING, constants.airdefense, constants.spawn_wreck
local round_of, roll, levels, give = constants.round_of, constants.roll, constants.levels, constants.give
local failure_scale = constants.failure_scale
local gps, station_near = constants.gps, constants.station_near

local function apply_filters(entity)
  local filters, inv = FILTERS[entity.name], entity.get_inventory(CHEST)
  for i = 1, #inv do
    local want = filters[(i - 1) % #filters + 1]
    local f = inv.get_filter(i)
    if not (f and f.name == want) then inv.set_filter(i, want) end
  end
end

-- What a launcher is doing, for its alt-mode overlay and the remote's labels.
local function status_of(p)
  local e = p.entity
  if p.launching then return {"bmp.status-launching"} end
  if p.ready then
    if (missiles[p.ready.item].salvo or 1) > 1 then
      return {p.salvo and "bmp.status-firing-rockets" or "bmp.status-ready-rockets", constants.ready_count(p.ready)}
    end
    if p.ready.fueled then return {"bmp.status-fueled", math.floor((game.tick - p.ready.fueled) / 3600)} end
    return {"bmp.status-ready"}
  end
  if p.leak_hold then return {"bmp.status-leak-hold"} end
  local recipe = e.get_recipe()
  if recipe and p.item and not launchables[p.item].warhead and not slot_warhead(e, p.item) then
    local raw = slot_warhead(e)
    if not raw then return {"bmp.status-no-warhead"} end
    return warheads[raw].icbm_only and {"bmp.status-icbm-only"} or {"bmp.status-heavy-warhead", missiles[p.item].max_warhead}
  end
  if recipe and e.is_crafting() then
    return {"bmp.status-prep", math.floor(e.crafting_progress * 100),
      math.ceil((1 - e.crafting_progress) * recipe.energy / e.crafting_speed)}
  end
  return recipe and {"bmp.status-waiting"} or {"bmp.status-no-round"}
end

-- What a launcher's window and tooltip say while the script holds it, instead of the game's "Disabled by script".
local DIODE = defines.entity_status_diode
local function hold_status(p)
  local e = p.entity
  if not e.disabled_by_script then return nil end
  if storage.transitions[e.unit_number] then return {diode = DIODE.yellow, label = {"bmp.hold-moving"}} end
  if p.ready and (missiles[p.ready.item].salvo or 1) > 1 then
    return {diode = p.salvo and DIODE.yellow or DIODE.green, label = status_of(p)}
  end
  if p.ready or p.launching then return {diode = DIODE.green, label = {"bmp.hold-ready"}} end
  if p.leak_hold then return {diode = DIODE.red, label = {"bmp.hold-leak"}} end
  if not p.item then return nil end
  local raw = slot_warhead(e)
  if not raw then return {diode = DIODE.red, label = {"bmp.hold-no-warhead"}} end
  return {diode = DIODE.red, label = warheads[raw].icbm_only and {"bmp.hold-icbm-only"}
    or {"bmp.hold-heavy-warhead", missiles[p.item].max_warhead}}
end

-- Alt-mode overlay above every launcher, seen by its own force: round, status and a progress bar
-- (blue while in prep, green when ready, orange once a fueled missile has started to corrode). The launcher's own
-- status line (hold_status) is kept in step with it.
local BAR_COLORS = {{0.3, 0.6, 1}, {0.3, 0.9, 0.3}, {1, 0.5, 0.1}}
local function update_overlay(p)
  local e, o = p.entity, p.overlay
  if not (o and o.text.valid and o.bar.valid and o.half) then
    if o then for _, obj in pairs({o.text, o.bg, o.bar}) do if obj.valid then obj.destroy() end end end
    local half = (e.selection_box.right_bottom.x - e.selection_box.left_top.x) / 2 - 0.2
    local top = e.selection_box.left_top.y - e.position.y
    if constants.TRUCK_OF[e.name] then half, top = 1.1, -1.3 end
    local common = {surface = e.surface, forces = {e.force}, only_in_alt_mode = true}
    local function with(t) for k, v in pairs(common) do t[k] = v end return t end
    o = {
      text = rendering.draw_text(with({text = "", target = {entity = e, offset = {0, top - 0.9}}, color = {1, 1, 1},
        scale = 1, alignment = "center", use_rich_text = true})),
      bg = rendering.draw_rectangle(with({color = {0, 0, 0, 0.6}, filled = true,
        left_top = {entity = e, offset = {-half, top - 0.25}}, right_bottom = {entity = e, offset = {half, top - 0.05}}})),
      bar = rendering.draw_rectangle(with({color = {0.3, 0.6, 1}, filled = true,
        left_top = {entity = e, offset = {-half, top - 0.25}}, right_bottom = {entity = e, offset = {-half, top - 0.05}}})),
      half = half, top = top, frac = 0, color = 1,
    }
    p.overlay = o
  end
  -- Only what changed is written: the round and status text, the bar's length and colour.
  local item, warhead = loaded(p)
  local icons, status = item and round_icons(item, warhead) or "", status_of(p)
  if constants.TRUCK_OF[e.name] and not (p.burning and p.burning.left > 0) then
    local fuel = storage.fuel and storage.fuel[e.unit_number]
    if not fuel or fuel.is_empty() then icons = "[img=utility/fuel_icon]" .. icons end
  end
  local key = icons .. "|" .. table.concat(status, "|")
  if o.key ~= key then o.text.text, o.key = {"", icons, " ", status}, key end
  local hold = hold_status(p)
  local hold_key = hold and table.concat(hold.label, "|") or ""
  if p.hold_key ~= hold_key then e.custom_status, p.hold_key = hold, hold_key end
  local frac = p.ready and 1 or (e.is_crafting() and e.crafting_progress or 0)
  if p.ready and p.ready.left then frac = p.ready.left / missiles[p.ready.item].salvo end
  if o.frac ~= frac then
    o.bar.right_bottom, o.frac = {entity = e, offset = {-o.half + 2 * o.half * frac, o.top - 0.05}}, frac
  end
  local corroding = p.ready and p.ready.fueled and game.tick - p.ready.fueled >= 10 * 3600
    and settings.global["bmp-corrosion"].value
  local color = corroding and 3 or p.ready and 2 or 1
  if o.color ~= color then o.bar.color, o.color = BAR_COLORS[color], color end
end

local function register(entity)
  if not (entity and entity.valid) then return end
  if LAUNCHERS[entity.name] then
    local unit = entity.unit_number
    if storage.pads[unit] then return end
    storage.pads[unit] = {entity = entity, name = entity.name, finished = entity.products_finished}
    if constants.TRUCK_OF[entity.name] then
      storage.pads[unit].heading, storage.pads[unit].position = entity.direction / 16, entity.position
    end
    storage.pad_ticks[unit % 10][unit] = true -- its share of the 10-tick round (pad_tick)
    update_overlay(storage.pads[unit])
  elseif FILTERS[entity.name] then
    storage.filtered[entity.unit_number] = entity
    apply_filters(entity)
    -- its power draw (prototypes/entities/buildings.lua bmp-telemetry-power), gone with it (on_object_destroyed). One
    -- already standing there is taken over: a station rebuilt on the spot before word of the old one's destruction
    -- came through (up to a tick later) would otherwise lose it then.
    local reg = script.register_on_object_destroyed(entity) -- (the same number every time for the same station)
    local power = entity.surface.find_entity("bmp-telemetry-power", entity.position)
    if not power then
      power = entity.surface.create_entity({name = "bmp-telemetry-power", position = entity.position, force = entity.force})
    elseif storage.power_of[reg] ~= power then -- (already its own when re-registered on a configuration change)
      for r, other in pairs(storage.power_of) do
        if other == power then storage.power_of[r] = nil end
      end
    end
    if power then storage.power_of[reg] = power end
  elseif entity.name == "bmp-re-workshop" then
    storage.shops[entity.unit_number] = storage.shops[entity.unit_number] or {entity = entity, k = 0}
  elseif EARLY_WARNING[entity.name] then -- (detects)
    local b = entity.bounding_box
    storage.ew[entity.unit_number] = {entity = entity, si = entity.surface_index, range = EARLY_WARNING[entity.name],
      x1 = b.left_top.x, y1 = b.left_top.y, x2 = b.right_bottom.x, y2 = b.right_bottom.y}
  elseif airdefense[entity.name] then -- (plan_intercepts)
    local si = entity.surface_index
    script.register_on_object_destroyed(entity)
    storage.ad[si] = storage.ad[si] or {}
    storage.ad[si][entity.unit_number] = {entity = entity, name = entity.name, x = entity.position.x, y = entity.position.y}
  end
end

-- Leaking propellant catches fire on the pad; the missile is scrapped.
local function leak(pad)
  local surface, pos = pad.surface, pad.position
  surface.create_entity({name = "explosion", position = pos})
  for _ = 1, 6 do
    surface.create_entity({name = "fire-flame", position = {pos.x + math.random(-3, 3), pos.y + math.random(-3, 3)}})
  end
  spawn_wreck(surface, pos)
end

-- Launch prep: a finished craft means one missile erected; the pad pauses until it fires. Returns true when one
-- became ready.
-- Polled, so readiness lags completion by up to 10 ticks
local function finish_prep(p, e, tick)
  if p.ready or e.products_finished <= p.finished then return false end
  p.finished = e.products_finished
  local missile, quality, quality_name = p.crafting_item, p.crafting_quality, p.crafting_quality_name
  p.crafting_item = nil
  if not missile then -- accelerated before its first crafting poll
    local recipe, q = e.get_recipe()
    missile = recipe and round_of(recipe.name)
    if not missile then return false end
    quality, quality_name = q.level, q.name
  end
  local m = missiles[missile]
  local warhead, warhead_quality = launchables[missile].warhead
  if not warhead then -- fit the slot's warhead: it leaves the slot and rides on the missile
    warhead = slot_warhead(e, missile)
    if warhead then
      local s = e.get_module_inventory()[1]
      warhead_quality = s.quality.name
      if s.count == 1 then s.clear() else s.count = s.count - 1 end
    end
  end
  local leaked = warhead and m.liquid and settings.global["bmp-fueling-leaks"].value and math.random() < roll.prep_leak(m.base.propulsion,
    levels(e.force).propulsion, quality, storage.launches[e.force.index] and storage.launches[e.force.index][missile] or 0)
    * failure_scale().propulsion
  if not warhead then -- pulled out on the very tick prep finished: hand the body back
    give(e, missile, 1, quality_name)
  elseif leaked then
    leak(e)
    e.force.print({"bmp.fueling-leak", {"item-name." .. missile}, gps(e.position, e.surface)})
    local station = station_near(e)
    if station then give(station, "bmp-propulsion-telemetry", 1) end
  else
    p.ready, e.disabled_by_script = {item = missile, warhead = warhead, quality = quality,
      quality_name = quality_name, warhead_quality = warhead_quality, fueled = m.liquid and tick or nil}, true
    return true
  end
  return false
end

-- The workshop's cycle (8 phases: the crane runs in, the arm swings over, it welds, the arc goes out and the seam
-- cools), drawn over the building at rest a step every 0.2 s while it works, its sound started with each crane run.
-- The engine plays the steps (bmp-workshop-body's frame_sequence, entities/art.lua SHOP_STEPS): the animation
-- is started so its first step falls on the tick the run starts, and the script only starts and stops it and plays
-- the sound at the top of each cycle.
local SHOP_CYCLE, SHOP_STEP = 35, 12 -- steps in a cycle (the sum of SHOP_STEPS), ticks a step
local function shop_tick(ev)
  for unit, s in pairs(storage.shops) do
    local e = s.entity
    if not e.valid then
      storage.shops[unit] = nil
    elseif e.status == defines.entity_status.working then
      if s.k == 0 or not s.start or not (s.body and s.body.valid and s.lights.valid) then -- a run starts
        if s.body and s.body.valid then s.body.destroy() end
        if s.lights and s.lights.valid then s.lights.destroy() end
        s.start = ev.tick
        s.body = rendering.draw_animation({animation = "bmp-workshop-body", target = e, surface = e.surface,
          render_layer = "higher-object-under", animation_speed = 1 / SHOP_STEP,
          animation_offset = (-ev.tick / SHOP_STEP) % SHOP_CYCLE + 0.01}) -- (+0.01: a step never lands a hair early)
        s.lights = rendering.draw_animation({animation = "bmp-workshop-lights", target = e, surface = e.surface,
          render_layer = "higher-object-above", animation_speed = 1 / 70}) -- off 70 ticks, on 70 (frames: off, on)
      end
      s.k = (ev.tick - s.start) / SHOP_STEP % SHOP_CYCLE + 1
      if s.k == 1 then e.surface.play_sound({path = "bmp-workshop-cycle", position = e.position}) end
    elseif s.k > 0 then -- stopped: back to the building at rest; the next run starts from the top
      s.k = 0
      if s.body and s.body.valid then s.body.destroy() end
      if s.lights and s.lights.valid then s.lights.destroy() end
    end
  end
end

-- Every 5 s: the telemetry chests' slot filters, set again if anything changed them.
local function refilter()
  for k, e in pairs(storage.filtered) do
    if e.valid then apply_filters(e) else storage.filtered[k] = nil end
  end
end

-- Closing a telemetry chest puts its filters back.
local function on_gui_closed(e)
  if e.entity and e.entity.valid and FILTERS[e.entity.name] then apply_filters(e.entity) end
end

return {
  status_of = status_of, update_overlay = update_overlay, register = register, leak = leak, finish_prep = finish_prep,
  SHOP_STEP = SHOP_STEP, shop_tick = shop_tick, refilter = refilter, on_gui_closed = on_gui_closed,
}
