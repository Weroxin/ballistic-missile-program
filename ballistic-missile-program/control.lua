-- Entry point. The runtime lives in scripts/, each module requiring only those before it: constants, geometry,
-- trails, early_warning, flights, air_defense, registry, trucks, pads, launch, impacts, remote, circuit. This file sets up
-- storage and registers every event handler, remote interface and command, in the order they always were.
local door_art = require("blast-door-art")
local constants = require("scripts.constants")
local geometry = require("scripts.geometry")
local trails = require("scripts.trails")
local early_warning = require("scripts.early_warning")
local flights = require("scripts.flights")
local AD = require("scripts.air_defense")
local registry = require("scripts.registry")
local rocket_trucks = require("scripts.trucks")
local pads = require("scripts.pads")
local launching = require("scripts.launch")
local impacts = require("scripts.impacts")
local remote_ui = require("scripts.remote")
local circuit = require("scripts.circuit")
local TRACKED, TRUCK_OF, L_MID, MINED = constants.TRACKED, constants.TRUCK_OF, constants.L_MID, constants.MINED
local gps, roll, airdefense = constants.gps, constants.roll, constants.airdefense
local distance = geometry.distance
local CORE_LIFE, TRAIL_LIFE = trails.CORE_LIFE, trails.TRAIL_LIFE
local DERELICTS, maybe_derelict = early_warning.DERELICTS, early_warning.maybe_derelict
local detects, clear_marks = early_warning.detects, early_warning.clear_marks
local prep_flight = flights.prep_flight
local schedule, launch_interceptor, resolve, ad_gui = AD.schedule, AD.launch_interceptor, AD.resolve, AD.ad_gui
local register = registry.register
local truck_gui = rocket_trucks.truck_gui
local start_transition, fuel_from_hand = rocket_trucks.start_transition, rocket_trucks.fuel_from_hand
local clear_truck_stores = rocket_trucks.clear_truck_stores
local clear_vis, finish_salvo = pads.clear_vis, pads.finish_salvo
local strike, update_gui = remote_ui.strike, remote_ui.update_gui
local AIR_DEFENSE, FILTERS = constants.AIR_DEFENSE, constants.FILTERS

local function init_turret_modes()
  if storage.ad_modes_initialized then return end
  for _, surface in pairs(game.surfaces) do
    for _, gun in pairs(surface.find_entities_filtered({name = {"bmp-flak-turret", "bmp-point-defense-turret"}})) do
      AD.set_mode(gun, false)
    end
  end
  storage.ad_modes_initialized = true
end

local function init_storage()
  door_art.init()
  init_turret_modes()
  storage.power_of = storage.power_of or {}
  storage.launches = storage.launches or {}
  storage.players = storage.players or {}
  storage.renders = storage.renders or {}
  storage.pads = storage.pads or {}
  storage.tags = storage.tags or {}
  storage.salvos = storage.salvos or {}
  storage.trucks = storage.trucks or {}
  storage.cargo = storage.cargo or {}
  storage.transitions = storage.transitions or {}
  storage.posing = storage.posing or {}
  for k, t in pairs(storage.transitions) do
    if not t.dir then storage.transitions[k] = nil end -- the old timer kind (before the deploy animations)
  end
  storage.intercepts = storage.intercepts or {}
  storage.booms = storage.booms or {}
  storage.launching = storage.launching or {}
  if not storage.flights then -- flights replaced engine projectiles: drop engagements planned against those
    storage.flights, storage.intercepts = {}, {}
  end
  if not storage.intercepts_done then -- (before v2.21 one list; now by tick)
    local old = storage.intercepts
    storage.intercepts, storage.intercepts_done = {}, game.tick
    for _, ev in ipairs(old) do schedule(ev.tick, ev) end
  end
  storage.trails = storage.trails or {}
  -- A shorter bmp-trail-seconds (startup) can leave no long smoke prototypes: unseen trails keep their core puffs
  -- and drop the long ones (backfill); flights in the air pick the setting up in prep_flight.
  if CORE_LIFE >= TRAIL_LIFE then
    for _, T in ipairs(storage.trails) do T.long = nil end
  end
  for _, F in pairs(storage.flights) do -- flights in the air when the mod updated
    if F.valid and F.surface.valid then prep_flight(F) end
  end
  storage.tech_levels, storage.remote_at = {}, storage.remote_at or -60
  -- Caches rebuilt from what is on the map: launchers by tick share, early-warning radars, air-defense sites.
  storage.pad_ticks, storage.ew, storage.ad = {}, {}, {}
  for b = 0, 9 do storage.pad_ticks[b] = {} end
  for unit, p in pairs(storage.pads) do
    storage.pad_ticks[unit % 10][unit] = true
    if p.entity.valid then p.name = p.entity.name end
  end
  storage.ad_free = storage.ad_free or {}
  -- Recover every pending booking in a 3.1 save, including those before its last booked shot.
  local pending = {}
  for _, list in pairs(storage.intercepts) do
    for _, ev in ipairs(list) do
      if ev.turret and ev.turret.valid and type(storage.ad_free[ev.turret.unit_number]) == "number" then
        local unit = ev.turret.unit_number
        pending[unit] = pending[unit] or {}
        pending[unit][#pending[unit] + 1] = ev.tick
      end
    end
  end
  for unit, bookings in pairs(pending) do storage.ad_free[unit] = bookings end
  -- Air defense switched off (startup setting): shots already booked are dropped, their interceptors and energy given
  -- back (the batteries stay). MIRV separations, salvo reports and planning (which then plans nothing) stay.
  if not AIR_DEFENSE then
    for _, list in pairs(storage.intercepts) do
      for i = #list, 1, -1 do
        local ev = list[i].launch or list[i]
        if ev.turret then
          AD.refund(ev)
          table.remove(list, i)
        end
      end
    end
  end
  for _, salvo in ipairs(storage.salvos) do
    if salvo.alerted == nil and salvo.left < salvo.total then salvo.alerted = true end
  end
  storage.ad_targets = storage.ad_targets or {}
  storage.filtered = {}
  storage.shops = storage.shops or {}
  storage.ciws = storage.ciws or {}
  storage.layers = storage.layers or {} -- (3.4.1: the range layers' render objects, by player)
  storage.circuit = storage.circuit or {} -- (3.6.0: scripts/circuit.lua)
  for _, k in ipairs({"outs", "wired", "fired", "kills"}) do storage.circuit[k] = storage.circuit[k] or {} end
  for _, surface in pairs(game.surfaces) do
    for _, e in pairs(surface.find_entities_filtered({name = TRACKED})) do
      if not storage.pads[e.unit_number] then register(e) end
    end
  end
  for _, st in pairs(storage.players) do st.pads = st.pads or {} end
  storage.found = storage.found or {}
  storage.marks = storage.marks or {}
  local migrating_hulls = storage.hulls ~= nil
  storage.hulls = nil
  storage.fuel = storage.fuel or {}
  for _, p in pairs(storage.pads) do
    if p.entity.valid and TRUCK_OF[p.name] then
      if migrating_hulls or p.hull_unit or p.heading ~= p.entity.direction / 16 then
        rocket_trucks.migrate_launcher(p)
        if p.rack then p.rack.off = nil end
        if p.rackobj and p.rackobj.valid then p.rackobj.destroy() end
        clear_vis(p)
      end
      if p.rackobj and p.rackobj.valid then p.rackobj.render_layer = L_MID end -- (over the body and its outriggers)
      -- Deployed trucks take no circuit wires since 3.6.0 (stowing dropped them anyway): wires left on one go.
      for _, id in ipairs({defines.wire_connector_id.circuit_red, defines.wire_connector_id.circuit_green}) do
        local wires = p.entity.get_wire_connector(id, false)
        if wires then wires.disconnect_all() end
      end
      for _, key in ipairs({"body", "deploy_art", "ground_shadow"}) do
        if p[key] and p[key].valid then p[key].destroy() end
        p[key] = nil
      end
    end
  end
  -- Marks made before v1.7 weren't registered for on_object_destroyed; register them so they clear at once too.
  for _, m in pairs(storage.marks) do
    if not m.reg and m.entity.valid then m.reg = script.register_on_object_destroyed(m.entity) end
  end
  storage.mark_regs = {} -- the marks by registration (clear_marks)
  for _, m in pairs(storage.marks) do
    if m.reg then storage.mark_regs[m.reg] = true end
  end
  storage.labels = {}
  for _, st in pairs(storage.players) do st.ui = nil end -- (the remote's panel and rings: built afresh)
  if not storage.derelicts then
    storage.derelicts = {}
    for _, surface in pairs(game.surfaces) do
      for _, e in pairs(surface.find_entities_filtered({name = DERELICTS})) do storage.derelicts[#storage.derelicts + 1] = e end
    end
  end
  -- Existing saves: seed bunkers into chunks generated before bunkers existed.
  -- (silos came later, so older saves get only those)
  local only = storage.bunkers_seeded and not storage.silos_seeded and "bmp-missile-silo" or nil
  if not storage.bunkers_seeded or not storage.silos_seeded then
    storage.bunkers_seeded, storage.silos_seeded = true, true
    for _, surface in pairs(game.surfaces) do
      for chunk in surface.get_chunks() do
        if surface.is_chunk_generated(chunk) then maybe_derelict(surface, chunk.area, only) end
      end
    end
  end
end

-- Air-defense events, MIRV separations and salvo reports, by the tick they fall due (storage.intercepts).
local function run_scheduled(e)
  for t = storage.intercepts_done + 1, e.tick do
    local list = storage.intercepts[t]
    storage.intercepts[t], storage.intercepts_done = nil, t
    for _, ev in ipairs(list or {}) do
      if ev.plan then AD.plan(ev.plan)
      elseif ev.separate then AD.separate(ev.separate)
      elseif ev.launch then launch_interceptor(ev.launch, e.tick)
      elseif ev.report then finish_salvo(ev.report, true)
      else resolve(ev) end
    end
  end
end

script.on_event(defines.events.on_tick, function(e)
  launching.advance_launches(e)
  pads.pose_tick()
  flights.tick_flights(e)
  flights.play_booms(e)
  AD.ciws_tick(e)
  launching.salvo_tick(e)
  run_scheduled(e)
  if pads.pad_tick(e.tick) then remote_ui.refresh_remote_users() end
  circuit.tick(e.tick)
end)

-- Opening a launcher held after a propellant leak (pads.scrap_leaked) lets it prep again.
local function release(p)
  if p and p.leak_hold then
    p.leak_hold = nil
    registry.update_overlay(p)
  end
end

remote.add_interface("bmp", {
  strike = function(surface, force, target, opts)
    return strike(game.get_surface(surface), game.forces[force], target, opts)
  end,
  ready = function(unit_number)
    local p = storage.pads[unit_number]
    return p and not p.salvo and p.ready and p.ready.item or nil
  end,
  launch_count = function(force, item)
    local counts = storage.launches[game.forces[force].index]
    return counts and counts[item] or 0
  end,
  pad_state = function(unit_number) -- for tests: a launcher's remaining load, deploy extent, rack pose and aim
    local p = storage.pads[unit_number]
    return p and {ext = p.ext, rack = p.rack and {p.rack.az, p.rack.el}, aim = p.aim and {p.aim.az, p.aim.el, p.aim.left},
      left = p.ready and p.ready.left,
      heading = p.heading, moving = storage.transitions[unit_number] and storage.transitions[unit_number].dir}
  end,
  detects = function(force, surface, pos)
    local f, s = game.forces[force], game.get_surface(surface)
    return f ~= nil and s ~= nil and detects(f, s, pos)
  end,
  -- Flights nobody's view reaches aren't drawn (see "Seen or not"); game.take_screenshot is no player's view, so a
  -- test that photographs flights turns that off.
  set_culling = function(on) storage.cull_off = not on or nil end,
  -- For tests and the tips scenes: how long a launcher's ready missile has been fueled, a corroded one leaking (as
  -- the 10-minute check does at random), the launcher let go again (as opening it does), an early-warning mark on a
  -- launcher, and whether the remote may fire at a spot.
  fueled = function(unit_number, minutes)
    local p = storage.pads[unit_number]
    if p and p.ready and p.ready.fueled then p.ready.fueled = game.tick - math.floor(minutes * 3600) end
  end,
  leak = function(unit_number)
    local p = storage.pads[unit_number]
    if p and p.ready and p.ready.fueled and p.entity.valid then pads.scrap_leaked(p) return true end
  end,
  release = function(unit_number) release(storage.pads[unit_number]) end,
  mark_site = function(force, surface, pos, src) -- src: marked as a launcher (that unit) its early warning fixed
    local f, s = game.forces[force], game.get_surface(surface)
    local got = f and s and src and early_warning.fix(f, s, pos)
    if f and s and (got or not src) then
      local at = early_warning.mark_site(f, s, pos, {type = "item", name = "bmp-imported-srbm"}, "Launch site", 3 * 60 * 60,
        true, src, got or nil)
      return {x = at.x, y = at.y, r = at.r}
    end
  end,
  fix = function(force, surface, pos) -- for tests: how well a force's early warning would fix a launcher at pos
    local f, s = game.forces[force], game.get_surface(surface)
    local got = f and s and early_warning.fix(f, s, pos)
    return got and {r = got.r, ears = #got.ears} or nil
  end,
  can_target = function(force, surface, pos)
    local f, s = game.forces[force], game.get_surface(surface)
    return f ~= nil and s ~= nil and remote_ui.can_target(s, f, pos)
  end,
})

-- Opening the map swaps controllers, so re-check what the player holds afterwards too.
script.on_event({defines.events.on_player_cursor_stack_changed, defines.events.on_player_controller_changed,
  defines.events.on_player_joined_game}, function(e)
  update_gui(game.get_player(e.player_index))
end)
script.on_event(defines.events.on_selected_entity_changed, remote_ui.on_hover)
script.on_event(defines.events.on_gui_selection_state_changed, remote_ui.on_round_chosen)
script.on_event(defines.events.on_gui_value_changed, remote_ui.on_strike_size_changed)
script.on_event(defines.events.on_player_alt_selected_area, remote_ui.on_alt_selected)
script.on_event(defines.events.on_player_selected_area, remote_ui.on_selected)
script.on_event(defines.events.on_entity_damaged, impacts.on_damaged, impacts.DAMAGED)
script.on_event(defines.events.on_script_trigger_effect, impacts.on_trigger)

local build_filter = {}
for _, n in pairs(TRACKED) do build_filter[#build_filter + 1] = {filter = "name", name = n} end
build_filter[#build_filter + 1] = {filter = "name", name = "bmp-blast-door"}
-- (and the ghosts of radars, stations and sensors, whose reach the map shows to those placing more: remote.lua)
local built_filter = table.deepcopy(build_filter)
for _, n in pairs(remote_ui.REACHES) do built_filter[#built_filter + 1] = {filter = "ghost_name", name = n} end
for _, ev in pairs({"on_built_entity", "on_robot_built_entity", "on_space_platform_built_entity",
  "script_raised_built", "script_raised_revive"}) do
  script.on_event(defines.events[ev], function(e)
    local ent = e.entity
    if ent.type == "entity-ghost" then return remote_ui.refresh_coverage(ent.force) end
    AD.restore_mode(ent, e.tags)
    AD.restore_targets(ent, e.tags)
    if TRUCK_OF[ent.name] and not storage.pads[ent.unit_number] then rocket_trucks.check_position(ent) end
    if ent.name == "bmp-blast-door" then door_art.built(ent) else register(ent) end
    if ent.valid and (constants.EARLY_WARNING[ent.name] or FILTERS[ent.name]) then remote_ui.refresh_coverage(ent.force) end
  end, built_filter)
end
script.on_event(defines.events.on_player_rotated_entity, function(e) door_art.built(e.entity) end)

-- Cloned (map editor, LuaEntity.clone): tracked like a built one. A launcher keeps its round, heading, a deployed
-- truck's cargo, fuel and burning fuel, and a hold after a leak. A stowed truck keeps its loaded round.
local clone_filter = table.deepcopy(build_filter)
for _, truck in pairs(TRUCK_OF) do
  clone_filter[#clone_filter + 1] = {filter = "name", name = truck}
end
script.on_event(defines.events.on_entity_cloned, function(e)
  local from, to = e.source, e.destination
  if (TRUCK_OF[to.name] or constants.trucks[to.name]) and not rocket_trucks.footprint_clear(to, to.name, to.orientation) then
    to.destroy()
    return
  end
  if to.name == "bmp-blast-door" then return door_art.built(to) end
  local carried = storage.trucks[from.unit_number]
  if carried and to.type == "car" then
    storage.trucks[to.unit_number] = table.deepcopy(carried)
    script.register_on_object_destroyed(to)
    return
  end
  register(to)
  local was, p = storage.pads[from.unit_number], storage.pads[to.unit_number]
  if not (was and p) then return end
  p.ready, p.burning, p.leak_hold = table.deepcopy(was.ready), table.deepcopy(was.burning), was.leak_hold
  if p.ready or p.leak_hold then to.disabled_by_script = true end
  for _, stores in ipairs({storage.cargo, storage.fuel}) do
    local inv = stores[from.unit_number]
    if inv then
      local copy = game.create_inventory(#inv)
      for i = 1, #inv do copy[i].set_stack(inv[i]) end
      stores[to.unit_number] = copy
    end
  end
  if p.ready then
    registry.update_overlay(p)
    storage.remote_dirty = true
  end
end, clone_filter)

-- Teleported by another mod's script: radars and air-defense sites are registered where they stand now, and a
-- telemetry chest's power draw is made again at its new spot. A launcher looks for inserters afresh.
script.on_event(defines.events.script_raised_teleported, function(e)
  local ent = e.entity
  if TRUCK_OF[ent.name] or constants.trucks[ent.name] then
    rocket_trucks.check_position(ent, e.old_position, game.get_surface(e.old_surface_index))
  end
  if ent.name == "bmp-blast-door" then return door_art.built(ent) end -- (its end posts for its new neighbours)
  local p = storage.pads[ent.unit_number]
  if p then
    if p.heading then p.position = ent.position end
    p.ins, storage.remote_dirty = nil, true
    return
  end
  for _, sites in pairs(storage.ad) do sites[ent.unit_number] = nil end
  storage.ew[ent.unit_number] = nil
  if FILTERS[ent.name] then
    local reg = script.register_on_object_destroyed(ent)
    local power = storage.power_of[reg]
    if power and power.valid then power.destroy() end
    storage.power_of[reg] = nil
  end
  register(ent)
end, clone_filter)

for _, ev in pairs({"on_pre_player_mined_item", "on_robot_pre_mined", "on_space_platform_pre_mined"}) do
  script.on_event(defines.events[ev], rocket_trucks.on_pre_mined, MINED)
end
for _, ev in pairs({"on_player_mined_entity", "on_robot_mined_entity", "on_space_platform_mined_entity"}) do
  script.on_event(defines.events[ev], rocket_trucks.on_mined, MINED)
end

script.on_event(defines.events.on_gui_opened, function(e)
  local player = game.get_player(e.player_index)
  if e.entity then release(storage.pads[e.entity.unit_number]) end
  truck_gui(player, e.entity)
  ad_gui(player, e.entity)
end)
script.on_event(defines.events.on_gui_checked_state_changed, AD.on_checked)
script.on_event(defines.events.on_gui_switch_state_changed, function(e)
  local force = AD.on_mode_switched(e)
  if force then remote_ui.refresh_ad_layer(force) end
end)
script.on_event(defines.events.on_entity_settings_pasted, function(e)
  local force = AD.on_pasted(e)
  if force then remote_ui.refresh_ad_layer(force) end
end)
script.on_event(defines.events.on_player_setup_blueprint, AD.setup_blueprint)
script.on_event(defines.events.on_blueprint_settings_pasted, function(e)
  if AD.is_gun(e.entity.name) then
    AD.restore_mode(e.entity, e.tags)
    remote_ui.refresh_ad_layer(e.entity.force)
  end
  AD.restore_targets(e.entity, e.tags)
end)
script.on_event({defines.events.on_undo_applied, defines.events.on_redo_applied}, AD.on_undo)
script.on_event(defines.events.on_gui_click, rocket_trucks.on_gui_click)

remote.add_interface("bmp-trucks", {
  toggle = function(entity)
    if entity and entity.valid then return start_transition(entity) end
  end,
  load_fuel = function(player_index) -- for tests: the "Load fuel from hand" button on the opened deployed truck
    local player = game.get_player(player_index)
    local entity = player and player.opened
    if entity and entity.valid and entity.object_name == "LuaEntity" and TRUCK_OF[entity.name] then
      fuel_from_hand(player, entity)
      truck_gui(player, entity)
    end
  end,
})

script.on_event(defines.events.on_gui_closed, registry.on_gui_closed)
script.on_nth_tick(10, rocket_trucks.update_transitions)
script.on_nth_tick(registry.SHOP_STEP, registry.shop_tick)
script.on_event(defines.events.on_entity_died, impacts.on_died, impacts.death_filters)
script.on_nth_tick(300, function(e)
  registry.refilter(e)
  remote_ui.refresh_layers()
end)
script.on_event(defines.events.on_lua_shortcut, remote_ui.on_shortcut)
script.on_nth_tick(600, function(e)
  early_warning.expire_tags(e)
  if pads.idle_leak(e) then remote_ui.refresh_remote_users() end
end)
script.on_event(defines.events.on_player_left_game, remote_ui.on_left)
-- A player deleted from the save (not one leaving): what was kept for them goes, so a new player given the same index
-- starts clean.
script.on_event(defines.events.on_player_removed, function(e)
  local i = e.player_index
  remote_ui.on_left(e)
  storage.players[i] = nil
  if storage.alarmed then storage.alarmed[i] = nil end
  for _, due in pairs(storage.booms) do due[i] = nil end
end)
script.on_nth_tick(60, function()
  remote_ui.update_all_labels()
  AD.refresh_panels()
  circuit.update()
end)
script.on_event(defines.events.on_chunk_generated, function(e) maybe_derelict(e.surface, e.area) end)

-- Research changed: levels are worked out afresh (tech_level), and the remote redraws its range rings.
script.on_event({defines.events.on_research_finished, defines.events.on_research_reversed,
  defines.events.on_technology_effects_reset, defines.events.on_force_reset, defines.events.on_forces_merged},
  function() storage.tech_levels, storage.remote_dirty = {}, true end)

-- Two forces merging: the one kept takes over the other's launch experience, the derelicts it found and its rounds in
-- the air (the merged force's index can go to a new force, which must start clean).
script.on_event(defines.events.on_forces_merging, function(e)
  local old, new = e.source, e.destination
  for _, by in ipairs({storage.launches, storage.found}) do
    local was = by[old.index]
    if was then
      local into = by[new.index] or {}
      for k, v in pairs(was) do into[k] = type(v) == "number" and (into[k] or 0) + v or v end
      by[new.index], by[old.index] = into, nil
    end
  end
  local function own(t, key) if t[key] == old then t[key] = new end end
  for _, F in pairs(storage.flights) do
    own(F, "force")
    for _, rv in pairs(F.rvs or {}) do own(rv, "force") end
  end
  for _, s in pairs(storage.salvos) do own(s, "force") end
  for _, list in pairs(storage.intercepts) do
    for _, ev in ipairs(list) do
      local shot = ev.launch or ev
      own(shot, "attacker")
      own(shot, "defender")
      if ev.report then own(ev.report, "force") end -- (a finished salvo's report, still to come)
    end
  end
  -- early-warning marks on enemy launchers, and signal-scanner marks, kept by force index
  for _, t in pairs(storage.tags) do
    if t.site and t.site.force == old.index then t.site.force = new.index end
  end
  for _, r in pairs(storage.ew) do -- (the fixes early-warning radars send: circuit.lua)
    if r.fix and r.fix.force == old.index then r.fix.force = new.index end
  end
  for _, m in pairs(storage.marks) do
    if m.force == old.index then m.force = new.index end
  end
end)

script.on_event(defines.events.on_object_destroyed, function(e)
  local power = storage.power_of[e.registration_number]
  if power then
    if power.valid then power.destroy() end
    storage.power_of[e.registration_number] = nil
  end
  door_art.destroyed(e.registration_number)
  clear_marks(e.registration_number)
  if e.type == defines.target_type.entity and e.useful_id then
    storage.trucks[e.useful_id], storage.ad_free[e.useful_id], storage.ad_targets[e.useful_id] = nil, nil, nil
    for _, sites in pairs(storage.ad) do sites[e.useful_id] = nil end -- (a destroyed air-defense site)
    circuit.forget(e.useful_id)
  end
end)

script.on_event(defines.events.on_surface_deleted, function(e)
  storage.ad[e.surface_index] = nil
  for unit, radar in pairs(storage.ew) do
    if radar.si == e.surface_index then storage.ew[unit] = nil end
  end
  for unit, p in pairs(storage.pads) do
    if not p.entity.valid then
      clear_truck_stores(unit)
      storage.pads[unit], storage.pad_ticks[unit % 10][unit] = nil, nil
    end
  end
end)

script.on_event(defines.events.on_sector_scanned, early_warning.on_sector_scanned)

script.on_init(init_storage)
script.on_configuration_changed(init_storage)

-- Admin helper: list the nearest derelict munitions bunkers with map pins.
commands.add_command("bmp-bunkers", {"bmp.cmd-bunkers-help"}, function(cmd)
  local player = cmd.player_index and game.get_player(cmd.player_index)
  if not player then return end
  if not player.admin then return player.print({"bmp.cmd-admin-only"}) end
  local here = player.position
  local list = player.surface.find_entities_filtered({name = "bmp-munitions-bunker"})
  if #list == 0 then return player.print({"bmp.cmd-bunkers-none"}) end
  table.sort(list, function(a, b) return distance(a.position, here) < distance(b.position, here) end)
  for i = 1, math.min(5, #list) do
    player.print({"bmp.cmd-bunkers-entry", math.floor(distance(list[i].position, here)), gps(list[i].position, player.surface)})
  end
end)

commands.add_command("bmp-selftest", "Run Ballistic Missile Program self-checks.", function()
  -- (its own generator, fixed seed: the map's rolls carry on as if it never ran)
  local ok, msg = pcall(roll.selftest, game.create_random_generator(1))
  game.print((ok and "BMP selftest " or "BMP selftest FAILED: ") .. msg)
end)

-- Admin test helper: hand the air-defense turret under the cursor to a hostile "target range" force (or back), so a
-- single player can watch their own missiles being engaged. Air defense never fires on its own force's missiles.
commands.add_command("bmp-hostile", {"bmp.cmd-hostile-help"}, function(cmd)
  local player = cmd.player_index and game.get_player(cmd.player_index)
  if not player then return end
  if not player.admin then return player.print({"bmp.cmd-admin-only"}) end
  local e = player.selected
  if not (e and e.valid and airdefense[e.name]) then return player.print({"bmp.cmd-hostile-none"}) end
  local range = game.forces["bmp-target-range"] or game.create_force("bmp-target-range")
  local hostile = e.force ~= range
  e.force = hostile and range or player.force
  register(e) -- (one placed in the map editor may never have raised a build event, so air defense never knew it)
  player.print({hostile and "bmp.cmd-hostile-on" or "bmp.cmd-hostile-off", {"entity-name." .. e.name}})
  if hostile and not AD.ammo(e) then player.print({"bmp.cmd-hostile-empty", {"entity-name." .. e.name}}) end
end)
