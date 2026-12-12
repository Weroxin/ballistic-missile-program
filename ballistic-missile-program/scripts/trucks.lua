-- Rocket trucks: the deployed truck's body and rack, aim and recoil, deploy and stow, the cargo and fuel
-- it keeps while deployed, its panel, and what mining one gives back.
local constants = require("scripts.constants")
local geometry = require("scripts.geometry")
local early_warning = require("scripts.early_warning")
local registry = require("scripts.registry")
local SPR, L_UNDER, L_MID, truck_def = constants.SPR, constants.L_UNDER, constants.L_MID, constants.truck_def
local round_range, launchables, missiles = constants.round_range, constants.launchables, constants.missiles
local TRUCK_OF, stacks_of, trucks, LOADS = constants.TRUCK_OF, constants.stacks_of, constants.trucks, constants.LOADS
local give, warheads, fits = constants.give, constants.warheads, constants.fits
local distance, bearing = geometry.distance, geometry.bearing
local warn_erected = early_warning.warn_erected
local finish_prep, register = registry.finish_prep, registry.register

-- ===== Truck launch animations (tools/blender/render.py truck_anims) =====
-- A deployed truck's body: its sheet holds `frame_count` deploy steps a heading (heading * steps + step; the first
-- = as driven, the last = deployed), shown by p.ext (0 folded .. 1 deployed). A rocket truck's turning part
-- (trucks.lua rack) is its own sheet, bmp-<kind>-rack: compass direction * states + state, where state = elevation
-- (several: 0 travel, 1 rest, then up for range; the Grad and Fajr have one) plus the elevations again once the
-- Quake's rocket has gone. p.rack is its pose now; it steps toward p.aim (a salvo's bearing and elevation) or back
-- to rest.
local function compass(o, n) return math.floor(o * n + 0.5) % n end
local function rack_sheet(e) return SPR[(e.name:gsub("%-launcher$", "-rack"))] end
local TRAVERSE, ELEVATE = 20, 30 -- ticks a step of the rack: one compass direction, one elevation

local function truck_frame(name, sheet, heading, step)
  if sheet.parts then
    local per = math.ceil(sheet.direction_count / sheet.parts)
    name, heading = name .. "-part" .. (math.floor(heading / per) + 1), heading % per
  end
  return name, heading * sheet.frame_count + step
end

local function draw_truck(p)
  local e, B = p.entity, SPR[p.entity.name]
  if not B then return end
  local heading = p.heading or 0.25
  local h, name = compass(heading, B.direction_count), "bmp-" .. e.name
  local drive = B.overlay and SPR[B.overlay]
  local first = B.step0 and SPR[B.step0]
  local step = math.floor((p.ext or 1) * (B.frame_count - (first and 0 or 1)) + 0.5)
  local anim, frame = truck_frame(name, B, h, step - (first and 1 or 0))
  if drive then
    if not (p.deploy_art and p.deploy_art.valid) then
      p.deploy_art = rendering.draw_animation({animation = anim, target = e, surface = e.surface,
        animation_speed = 0, render_layer = L_UNDER})
    elseif p.deploy_art.animation ~= anim then
      p.deploy_art.animation = anim
    end
    if p.deploy_art.animation_offset ~= frame then p.deploy_art.animation_offset = frame end
    if not (p.ground_shadow and p.ground_shadow.valid) then
      p.ground_shadow = rendering.draw_animation({animation = "bmp-" .. B.overlay .. "-ground-shadow", target = e,
        surface = e.surface, animation_speed = 0, animation_offset = h, render_layer = "lower-object"})
    end
    anim, frame = "bmp-" .. B.overlay .. "-drive", h * drive.frame_count
  elseif first and step == 0 then
    anim, frame = "bmp-" .. B.step0 .. "-drive", h * first.frame_count
  end
  if not (p.body and p.body.valid) then
    p.body = rendering.draw_animation({animation = anim, target = e, surface = e.surface, animation_speed = 0,
      render_layer = "object"})
    p.body_frame, p.body_anim = nil, anim
  end
  if p.body_anim ~= anim then p.body.animation, p.body_anim, p.body_frame = anim, anim, nil end
  if p.body_frame ~= frame then p.body.animation_offset, p.body_frame = frame, frame end
  local kicked = p.kicked
  if kicked then
    p.body.target, p.kicked = e, nil
    if p.deploy_art and p.deploy_art.valid then p.deploy_art.target = e end
  end
  local R, RS = truck_def(e.name).rack, rack_sheet(e)
  if not (R and RS) then return end
  local n, home = RS.direction_count, compass(heading, RS.direction_count)
  local r = p.rack or {az = home, el = 0, naz = 0, nel = 0}
  p.rack = r
  local az, el = home, #R.elevs > 1 and (p.ext or 1) >= 1 and 1 or 0 -- one elevation: it only traverses
  if p.aim then az, el = p.aim.az, p.aim.el end
  local tick = game.tick
  if r.az ~= az and tick >= r.naz then -- the short way round
    r.az, r.naz = (r.az + ((az - r.az) % n <= n / 2 and 1 or -1)) % n, tick + TRAVERSE
  end
  if r.el ~= el and tick >= r.nel then
    r.el, r.nel = r.el + (el > r.el and 1 or -1), tick + ELEVATE
  end
  local shown = p.ready or (p.aim and p.aim.left > 0) or e.is_crafting()
  local anim, frame = truck_frame("bmp-" .. e.name:gsub("%-launcher$", "-rack"), RS, r.az,
    r.el + ((R.loaded and not shown) and #R.elevs or 0))
  local a = heading * 2 * math.pi
  r.off = r.off or {math.sin(a) * R.at, -math.cos(a) * R.at} -- (the heading never changes while deployed)
  if not (p.rackobj and p.rackobj.valid) then
    -- The rack sits on the truck, so it is drawn over the body in every heading. (In the body's own layer the engine
    -- sorts by position: a rack centred behind the truck's centre, i.e. facing anywhere from east through south to
    -- west, went under the body, its deck box covering the pack as if it stood on the ground behind the truck.)
    -- On the layer above the deployed outriggers too (deploy_art: on that same layer, sorted by position, the far
    -- leg stood on the pack). Something standing right in front of the truck can be overdrawn by the rack; exact
    -- occlusion needs per-heading rack sprites sorted with the body.
    p.rackobj = rendering.draw_animation({animation = anim, target = {entity = e, offset = r.off}, surface = e.surface,
      animation_speed = 0, render_layer = L_MID})
    r.anim, r.frame = anim, nil
  end
  if r.anim ~= anim then p.rackobj.animation, r.anim = anim, anim end
  if r.frame ~= frame then p.rackobj.animation_offset, r.frame = frame, frame end
  if kicked then p.rackobj.target = {entity = e, offset = r.off} end
end

-- Where a salvo points the rack: the target's bearing (the Quake's fixed rail: the truck's heading) and, where it
-- has elevations (the Quake), one for the range: 15 deg at the round's minimum up to 55 at its maximum.
local function aim_of(p, item, target, count)
  local e = p.entity
  local R, RS = truck_def(e.name).rack, rack_sheet(e)
  if not (R and RS) then return nil end
  local n = RS.direction_count
  local min, max = round_range(item, launchables[item].warhead, e.force)
  local f = math.max(0, math.min(1, (distance(e.position, target) - min) / math.max(1, max - min)))
  return {az = compass(R.arc < 90 and (p.heading or 0.25) or bearing(e.position, target), n),
    el = #R.elevs > 1 and 1 + math.floor(f * (#R.elevs - 2) + 0.5) or 0, left = count}
end
local function on_target(p)
  local r = p.rack
  -- (no rack sheet: rocket artillery's art switched off in a save with this truck deployed; the rack can't turn)
  return not (r and p.aim and rack_sheet(p.entity)) or (r.az == p.aim.az and r.el == p.aim.el)
end
-- Where a rocket leaves the rack as it stands: the tube mouths (ground point, height) and the rack's bearing, in
-- radians; and the pivot's ground point, for the backblast.
local function muzzle_of(p, R)
  local e, r, RS = p.entity, p.rack, rack_sheet(p.entity)
  local h = (p.heading or 0.25) * 2 * math.pi
  local az = r and RS and r.az / RS.direction_count * 2 * math.pi or h
  local el = math.rad(R.elevs[math.min(#R.elevs, (r and r.el or 1) + 1)])
  local pivot = {x = e.position.x + math.sin(h) * R.at + math.sin(az) * R.pivot,
    y = e.position.y - math.cos(h) * R.at - math.cos(az) * R.pivot}
  local ground = R.len * math.cos(el) - R.perp * math.sin(el)
  return {x = pivot.x + math.sin(az) * ground, y = pivot.y - math.cos(az) * ground},
    R.h + R.len * math.sin(el) + R.perp * math.cos(el), az, pivot
end
-- Recoil: body and rack jolt for a moment (draw_truck puts them back).
local function kick(p)
  local function j() return (math.random() - 0.5) * 0.08 end
  if p.body and p.body.valid then
    local target = {entity = p.entity, offset = {j(), j()}}
    p.body.target = target
    if p.deploy_art and p.deploy_art.valid then p.deploy_art.target = target end
  end
  if p.rackobj and p.rackobj.valid and p.rack and p.rack.off then
    p.rackobj.target = {entity = p.entity, offset = {p.rack.off[1] + j(), p.rack.off[2] + j()}}
  end
  p.kicked = true
end

-- A swap can ignore the entity being replaced, but must include the corners at the new heading.
local function footprint_clear(source, name, heading, pos, surface)
  pos, surface = pos or source.position, surface or source.surface
  local proto = prototypes.entity[name]
  local box, mask = proto.collision_box, proto.collision_mask.layers
  local area = {left_top = {pos.x + box.left_top.x, pos.y + box.left_top.y},
    right_bottom = {pos.x + box.right_bottom.x, pos.y + box.right_bottom.y}, orientation = heading}
  if surface.count_tiles_filtered({area = area, collision_mask = mask, limit = 1}) > 0 then return false end
  for _, e in pairs(surface.find_entities_filtered({area = area, collision_mask = mask})) do
    if e ~= source then return false end
  end
  return true
end

local function check_position(e, old_position, old_surface)
  local heading = trucks[e.name] and e.orientation or e.direction / 16
  if footprint_clear(e, e.name, heading) then return end
  if old_position and old_surface and footprint_clear(e, e.name, heading, old_position, old_surface)
    and e.teleport(old_position, old_surface ~= e.surface and old_surface or nil) then return end
  local surface, centre = e.surface, e.position
  for r = 1, 64 do
    for i = -r, r - 1 do
      for _, off in ipairs({{i, -r}, {r, i}, {-i, r}, {-r, -i}}) do
        local pos = {x = centre.x + off[1], y = centre.y + off[2]}
        if footprint_clear(e, e.name, heading, pos) and e.teleport(pos) then return end
      end
    end
  end
  -- Nothing clear within 64 tiles (built in all round): it stays where it is, overlapping, rather than stop the game.
  -- It still works, and stowed it can be driven out.
  e.force.print({"bmp.truck-no-room", {"entity-name." .. e.name}, constants.gps(centre, surface)})
end

local function migrate_launcher(p)
  local e = p.entity
  p.hull, p.hull_unit, p.ins, p.box = nil, nil, nil, nil
  e.destructible = true
  local dir = compass(p.heading or 0.25, 16)
  if footprint_clear(e, e.name, dir / 16) then e.direction = dir end
  -- Existing rectangular assemblers can keep their native direction. Preserve their inventory, wiring and unit number.
  p.heading = e.direction / 16
  check_position(e)
  p.position = e.position
end

local function clear_truck_stores(unit)
  if storage.cargo[unit] then storage.cargo[unit].destroy() end
  if storage.fuel[unit] then storage.fuel[unit].destroy() end
  storage.cargo[unit], storage.fuel[unit] = nil, nil
end

-- The source may be a live stack. Keep its metadata when only part of it fits.
local function move_stack(stack, dest)
  local n = dest.insert(stack)
  if n > 0 then stack.count = stack.count - n end
  return n
end

-- A prep finished since the last poll is ready before the launcher is mined (and given back).
local function on_pre_mined(e)
  local p = storage.pads[e.entity.unit_number]
  if p then finish_prep(p, e.entity, e.tick) end
end
-- Mining returns the loaded rounds and the deployed truck's cargo.
local function on_mined(e)
  local unit = e.entity.unit_number
  local p = storage.pads[unit] or storage.trucks[unit]
  local function refund(name, count, quality)
    local stack = {name = name, count = count, quality = quality}
    stack.count = count - e.buffer.insert(stack)
    if stack.count > 0 then e.entity.surface.spill_item_stack({position = e.entity.position, stack = stack}) end
  end
  if p and p.ready then
    refund(p.ready.item, constants.ready_count(p.ready), p.ready.quality_name)
    if not missiles[p.ready.item].builtin then refund(p.ready.warhead, 1, p.ready.warhead_quality) end
  end
  -- Older salvos and the Quake carry unfired rockets outside the ready record.
  for _, s in ipairs(storage.salvos) do
    if s.pad == e.entity and not s.from_rack and s.left > 0 then refund(s.item, s.left, s.quality_name) end
  end
  if storage.pads[unit] then storage.remote_dirty = true end -- (the remote's rings and labels lose it)
  for _, stores in ipairs({storage.cargo, storage.fuel}) do
    for _, stack in stacks_of(stores[unit]) do
      move_stack(stack, e.buffer)
      if stack.valid_for_read then
        e.entity.surface.spill_item_stack({position = e.entity.position, stack = stack})
      end
    end
  end
  clear_truck_stores(unit)
  storage.trucks[unit], storage.transitions[unit] = nil, nil
end

-- Rocket trucks: deploy (car -> stationary launcher) and stow (back), each taking the truck's deploy time.
-- The chosen reload (heavy truck: 12 heavy or 4 siege rockets) and a loaded salvo ride along.
local function complete_deploy(truck)
  local surface, pos, force, quality = truck.surface, truck.position, truck.force, truck.quality
  local unit, name = truck.unit_number, trucks[truck.name].launcher
  local dir = compass(truck.orientation, 16)
  if not footprint_clear(truck, name, dir / 16) then return end
  local state, health = storage.trucks[unit], truck.get_health_ratio()
  local launcher = surface.create_entity({name = name, position = pos, force = force, quality = quality,
    recipe = state and state.recipe, direction = dir})
  if not (launcher and launcher.valid) then return end
  local driver, passenger = truck.get_driver(), truck.get_passenger()
  if driver then truck.set_driver(nil) end
  if passenger then truck.set_passenger(nil) end
  local function leave(occupant)
    if not occupant then return true end
    local character = occupant
    if occupant.object_name == "LuaPlayer" then character = occupant.character end
    if not character then return true end
    local exit = surface.find_non_colliding_position(character.name, pos, 16, 0.25)
    return exit and character.teleport(exit)
  end
  if not (leave(driver) and leave(passenger)) then
    launcher.destroy()
    if driver then truck.set_driver(driver) end
    if passenger then truck.set_passenger(passenger) end
    return
  end
  if state and state.recipe and state.recipe_quality ~= "normal" then
    launcher.set_recipe(state.recipe, state.recipe_quality)
  end
  launcher.health = launcher.max_health * health
  register(launcher)
  local p = storage.pads[launcher.unit_number]
  local trunk, tank = truck.get_inventory(defines.inventory.car_trunk), truck.get_inventory(defines.inventory.fuel)
  local cargo, fuel = game.create_inventory(#trunk), game.create_inventory(#tank)
  for i, stack in stacks_of(trunk) do
    if LOADS[name][stack.name] then move_stack(stack, launcher) end
    if stack.valid_for_read then cargo[i].swap_stack(stack) end
  end
  for i, stack in stacks_of(tank) do fuel[i].swap_stack(stack) end
  storage.cargo[launcher.unit_number], storage.fuel[launcher.unit_number] = cargo, fuel
  if state and state.ready then
    p.ready, launcher.disabled_by_script = state.ready, true
    storage.remote_dirty = true
  end
  -- The fuel item burning in its engine has left the tank: kept with what is left of it, for the stow.
  local burner = truck.burner
  local now = burner and burner.currently_burning
  if now then
    p.burning = {name = now.name.name or now.name, quality = now.quality.name or now.quality,
      left = burner.remaining_burning_fuel}
  end
  storage.trucks[unit] = nil
  truck.destroy()
  script.raise_script_built({entity = launcher})
  if not launcher.valid then return end
  return launcher, p
end

local function complete_stow(launcher)
  local surface, pos, unit = launcher.surface, launcher.position, launcher.unit_number
  local p, name = storage.pads[unit], TRUCK_OF[launcher.name]
  -- (its build event is raised once the swap is done: another mod's handler could otherwise remove the launcher
  -- half way through)
  local truck = footprint_clear(launcher, name, p.heading) and
    surface.create_entity({name = name, position = pos, force = launcher.force, quality = launcher.quality, direction = launcher.direction})
  if not (truck and truck.valid) then
    p.ext, launcher.disabled_by_script = 1, p.ready ~= nil
    return
  end
  if p.heading then truck.orientation = p.heading end
  truck.health = truck.max_health * launcher.get_health_ratio()
  local tank, trunk = truck.get_inventory(defines.inventory.fuel), truck.get_inventory(defines.inventory.car_trunk)
  local function pack(inv, primary, secondary)
    for _, stack in stacks_of(inv) do
      move_stack(stack, primary)
      if stack.valid_for_read and secondary then move_stack(stack, secondary) end
      if stack.valid_for_read then surface.spill_item_stack({position = pos, stack = stack}) end
    end
  end
  finish_prep(p, launcher, game.tick)
  pack(storage.fuel[unit], tank, trunk)
  pack(storage.cargo[unit], trunk)
  pack(launcher.get_inventory(defines.inventory.crafter_input), trunk)
  pack(launcher.get_inventory(defines.inventory.crafter_output), trunk)
  pack(launcher.get_module_inventory(), trunk)
  local recipe, quality = launcher.get_recipe()
  if recipe and launcher.crafting_progress > 0 then -- disabled during stow, even with a reload in progress
    for _, ing in pairs(recipe.ingredients) do
      if ing.type == "item" then give(truck, ing.name, ing.amount, quality.name) end
    end
  end
  local b = p.burning
  if b and truck.burner and prototypes.item[b.name] and prototypes.quality[b.quality] then
    truck.burner.currently_burning = {name = b.name, quality = b.quality}
    truck.burner.remaining_burning_fuel = b.left -- (after: setting the item fills it)
  end
  storage.trucks[truck.unit_number] = {ready = p.ready, recipe = recipe and recipe.name, recipe_quality = quality and quality.name}
  script.register_on_object_destroyed(truck)
  clear_truck_stores(unit)
  storage.pads[unit], storage.remote_dirty = nil, true -- (the remote's rings and labels lose it)
  launcher.destroy()
  script.raise_script_built({entity = truck})
end

local function burner_of(launcher) return prototypes.entity[TRUCK_OF[launcher.name]].burner_prototype end
local function fuel_slots(launcher) return burner_of(launcher).fuel_inventory_size end
-- Does the truck's engine burn this item? (2.1.20 replaced LuaItemPrototype::fuel_category with fuel_categories, a
-- list that is nil for an item that isn't fuel.)
local function burns(item, burner)
  for _, c in pairs(item.fuel_categories or {}) do
    if burner.fuel_categories[c] then return true end
  end
  return false
end

-- Load from the cursor up to the room left aboard.
local function load_hand(player, inv, full)
  local hand = player.cursor_stack
  if hand and hand.valid_for_read and move_stack(hand, inv) == 0 then player.print(full) end
end

-- "Load fuel from hand": only what the truck's engine burns goes in its tank.
local function fuel_from_hand(player, entity)
  local unit = entity.unit_number
  if not storage.pads[unit] then register(entity) end
  storage.fuel[unit] = storage.fuel[unit] or game.create_inventory(fuel_slots(entity))
  local hand = player.cursor_stack
  local item = hand and hand.valid_for_read and prototypes.item[hand.name]
  if item and not burns(item, burner_of(entity)) then return player.print({"bmp.not-fuel"}) end
  load_hand(player, storage.fuel[unit], {"bmp.fuel-full"})
end

local function truck_gui(player, entity)
  if player.gui.relative.bmp_truck then player.gui.relative.bmp_truck.destroy() end
  if not (entity and entity.valid and (trucks[entity.name] or TRUCK_OF[entity.name])) then return end
  local car = trucks[entity.name] ~= nil
  local seconds = truck_def(entity.name).deploy
  local frame = player.gui.relative.add({type = "frame", name = "bmp_truck", direction = "vertical", caption = {"bmp.truck-title"},
    anchor = {gui = car and defines.relative_gui_type.car_gui or defines.relative_gui_type.assembling_machine_gui,
      position = defines.relative_gui_position.right, name = entity.name}})
  local busy = storage.transitions[entity.unit_number]
  if busy then -- halfway through, it can go back to how it was
    frame.add({type = "button", name = "bmp_truck_cancel", caption = busy.dir > 0 and {"bmp.cancel-deploy"} or {"bmp.cancel-stow"}})
  else
    frame.add({type = "button", name = "bmp_truck_toggle", caption = car and {"bmp.deploy"} or {"bmp.stow"}})
  end
  frame.add({type = "label", caption = busy and {"bmp.truck-busy"} or car and {"bmp.deploy-hint", seconds} or {"bmp.stow-hint", seconds}})
  -- Deployed, the truck's trunk lives on as cargo: click a stack to take it, or load what's in your hand.
  if not car then
    local cargo = storage.cargo[entity.unit_number]
    frame.add({type = "label", caption = {"bmp.cargo-title", cargo and #cargo - cargo.count_empty_stacks() or 0, truck_def(entity.name).slots},
      style = "caption_label"})
    local grid = frame.add({type = "table", column_count = 4})
    for i, s in stacks_of(cargo) do
      grid.add({type = "sprite-button", name = "bmp_cargo_" .. i, sprite = "item/" .. s.name, number = s.count,
        style = "slot_button", tags = {cargo = i}, tooltip = {"bmp.cargo-take"}})
    end
    frame.add({type = "button", name = "bmp_cargo_load", caption = {"bmp.cargo-load"}, tooltip = {"bmp.cargo-load-tip"}})
    -- Its fuel tank, apart from the cargo: back into the truck when it stows.
    local fuel = storage.fuel[entity.unit_number]
    frame.add({type = "label", caption = {"bmp.fuel-title", fuel and #fuel - fuel.count_empty_stacks() or 0, fuel_slots(entity)}, style = "caption_label"})
    local tank = frame.add({type = "table", column_count = 4})
    for i, s in stacks_of(fuel) do
      tank.add({type = "sprite-button", sprite = "item/" .. s.name, number = s.count, style = "slot_button", tags = {fuel = i},
        tooltip = {"bmp.cargo-take"}})
    end
    frame.add({type = "button", name = "bmp_fuel_load", caption = {"bmp.fuel-load"}, tooltip = {"bmp.fuel-load-tip"}})
  end
end

-- Returns nil, or a locale error when the truck can't start deploying/stowing.
local function start_transition(entity)
  local def = truck_def(entity.name)
  if not def then return end
  local t = storage.transitions[entity.unit_number]
  if t then -- halfway through: it plays back from where it is (the Cancel button)
    t.dir = -t.dir
    entity.surface.play_sound({path = "bmp-hydraulics", position = entity.position})
    return
  end
  if trucks[entity.name] and entity.speed ~= 0 then return {"bmp.truck-moving"} end
  local p = storage.pads[entity.unit_number]
  if p and (p.launching or p.aim or p.salvo) then return {"bmp.truck-busy"} end -- not while a missile lifts off or a salvo fires
  entity.surface.play_sound({path = "bmp-hydraulics", position = entity.position})
  local dir = -1
  if trucks[entity.name] then -- it becomes its launcher now, folded (a car's own sprite can't be hidden), and unfolds
    entity, p = complete_deploy(entity)
    if not entity then return {"cant-build-reason.cant-build-here"} end
    dir = 1
    if p then p.ext = 0 end
  end
  entity.disabled_by_script = true
  storage.transitions[entity.unit_number] = {entity = entity, dir = dir, pump = game.tick + 200} -- (pump: update_transitions)
end

local function on_gui_click(e)
  local el = e.element
  if not (el.name == "bmp_truck_toggle" or el.name == "bmp_truck_cancel" or el.name == "bmp_cargo_load"
    or el.name == "bmp_fuel_load" or el.tags.cargo or el.tags.fuel) then return end
  local player = game.get_player(e.player_index)
  local entity = player.opened
  if not (entity and entity.valid and entity.object_name == "LuaEntity") then return end
  if el.name == "bmp_truck_toggle" then
    local err = start_transition(entity)
    if err then return player.print(err) end
    player.opened = nil
    return
  end
  if el.name == "bmp_truck_cancel" then
    start_transition(entity)
    return truck_gui(player, entity)
  end
  if not TRUCK_OF[entity.name] then return end
  local unit = entity.unit_number
  local i = el.tags.cargo or el.tags.fuel
  if i then -- take a stack
    local list = (el.tags.fuel and storage.fuel or storage.cargo)[unit]
    local stack = list and i <= #list and list[i]
    if stack and stack.valid_for_read then move_stack(stack, player) end
  elseif el.name == "bmp_fuel_load" then
    fuel_from_hand(player, entity)
  else
    if not storage.pads[unit] then register(entity) end
    local slots = truck_def(entity.name).slots
    local list = storage.cargo[unit] or game.create_inventory(slots)
    storage.cargo[unit] = list
    if #list > slots then -- barrels can overflow the trunk while deployed
      list.sort_and_merge()
      if #list - list.count_empty_stacks() > slots then return player.print({"bmp.cargo-full"}) end
      list.resize(slots)
    end
    load_hand(player, list, {"bmp.cargo-full"})
  end
  if storage.pads[unit] then storage.pads[unit].fed = nil end -- the cargo changed: feed_from_cargo tries again
  truck_gui(player, entity)
end

-- Every 10 ticks: a deploying (dir 1) or stowing (dir -1) launcher's p.ext moves on; the deploy frames follow it.
-- The countdown under the truck is one text, rewritten when its number changes.
local function update_transitions()
  for unit, t in pairs(storage.transitions) do
    local e = t.entity
    local p = e.valid and storage.pads[unit]
    local def = p and truck_def(p.name or e.name)
    if def then p.ext = math.max(0, math.min(1, (p.ext or 1) + t.dir * 10 / (def.deploy * 60))) end
    if not def then -- gone (its countdown went with it)
      storage.transitions[unit] = nil
    elseif p.ext >= 1 and t.dir > 0 then
      storage.transitions[unit] = nil
      if t.text and t.text.valid then t.text.destroy() end
      e.disabled_by_script = p.ready ~= nil
      local pos = e.position
      for _ = 1, 6 do -- the jacks bite: dust, and the feet settle with a thump
        e.surface.create_trivial_smoke({name = "bmp-dust-cloud", position = {pos.x + math.random() * 4 - 2, pos.y + math.random() * 3 - 1}})
      end
      e.surface.play_sound({path = "bmp-hydraulics-end", position = pos})
      if def.conspicuous then warn_erected(e) end
    elseif p.ext <= 0 and t.dir < 0 then
      storage.transitions[unit] = nil
      e.surface.play_sound({path = "bmp-hydraulics-end", position = e.position})
      if t.text and t.text.valid then t.text.destroy() end
      complete_stow(e)
    else
      -- The pump runs for the rest of the move: its 3.7 s loop again every 220 ticks, from the end of the start's
      -- sound, while at least half a loop is left (a deploy takes 30 s to 3 min, far longer
      -- than one take of the sound)
      if game.tick >= (t.pump or 0) and def.deploy * 60 * (t.dir > 0 and 1 - p.ext or p.ext) > 110 then
        e.surface.play_sound({path = "bmp-hydraulics-loop", position = e.position})
        t.pump = game.tick + 220
      end
      local text = {t.dir > 0 and "bmp.deploying" or "bmp.stowing", math.ceil(def.deploy * (t.dir > 0 and 1 - p.ext or p.ext))}
      local key = text[1] .. text[2]
      if not (t.text and t.text.valid) then
        t.text, t.key = rendering.draw_text({text = text, target = {entity = e, offset = {0, 2}}, surface = e.surface,
          color = {1, 0.8, 0.3}, alignment = "center", scale = 1.3}), key
      elseif t.key ~= key then
        t.text.text, t.key = text, key
      end
    end
  end
end

-- A deployed truck tops its launcher back up from the rockets it carries.
-- Empty propellant barrels go back aboard so they don't clog the launcher.
-- p.fed: nothing went in last time (the launcher is full) and neither the cargo nor the chosen round has changed
-- since: try again a second later. (Prep can't use the room before the round in prep has fired anyway.)
local function feed_from_cargo(p, unit, tick)
  local e = p.entity
  local cargo = storage.cargo[unit]
  if not cargo then cargo = game.create_inventory(truck_def(e.name).slots) storage.cargo[unit] = cargo end
  local out = e.get_inventory(defines.inventory.crafter_output)
  if out and not out.is_empty() then
    for _, stack in stacks_of(out) do
      move_stack(stack, cargo)
      if stack.valid_for_read and #cargo < 65535 then
        cargo.resize(#cargo + 1)
        cargo[#cargo].transfer_stack(stack)
      end
    end
    p.fed = nil
  end
  if cargo.is_empty() or (p.fed and p.fed.item == p.item and tick < p.fed.at) then return end
  local moved = false
  for _, stack in stacks_of(cargo) do
    -- Warheads go in the warhead slot, and only once the chosen body can carry them.
    if LOADS[p.name][stack.name] and (not warheads[stack.name] or p.item and fits(p.item, stack.name)) then
      local slot = warheads[stack.name] and e.get_module_inventory()
      if move_stack(stack, slot or e) > 0 then moved = true end
    end
  end
  p.fed = not moved and {at = tick + 60, item = p.item} or nil
end

return {
  footprint_clear = footprint_clear, check_position = check_position, migrate_launcher = migrate_launcher,
  draw_truck = draw_truck, aim_of = aim_of, on_target = on_target, muzzle_of = muzzle_of,
  kick = kick, clear_truck_stores = clear_truck_stores,
  on_pre_mined = on_pre_mined, on_mined = on_mined, fuel_from_hand = fuel_from_hand, truck_gui = truck_gui,
  start_transition = start_transition, on_gui_click = on_gui_click, update_transitions = update_transitions,
  feed_from_cargo = feed_from_cargo,
}
