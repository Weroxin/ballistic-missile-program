-- The missile remote: which launcher fires at a target (strike), the range rings and labels, its panel, and the
-- selections that link launchers or fire.
local constants = require("scripts.constants")
local geometry = require("scripts.geometry")
local early_warning = require("scripts.early_warning")
local AD = require("scripts.air_defense")
local registry = require("scripts.registry")
local launching = require("scripts.launch")
local round_key, truck_def, round_range = constants.round_key, constants.truck_def, constants.round_range
local round_icons, MAX_RING, loaded = constants.round_icons, constants.MAX_RING, constants.loaded
local missiles, STATION_RANGE, SENSOR_RADIUS = constants.missiles, constants.STATION_RANGE, constants.SENSOR_RADIUS
local EARLY_WARNING, airdefense = constants.EARLY_WARNING, constants.airdefense
local bearing, distance = geometry.bearing, geometry.distance
local status_of = registry.status_of
local launch = launching.launch
local site_near = early_warning.site_near
local MAX_SALVO = 1
for _, m in pairs(missiles) do MAX_SALVO = math.max(MAX_SALVO, m.salvo or 1) end

local function player_state(index)
  storage.players[index] = storage.players[index] or {pads = {}}
  return storage.players[index]
end

-- The force's launchers on a surface: only the linked ones when there are links (looked up by unit, not by going
-- through every launcher: a circuit fire order waiting for a ready launcher asks every tick).
local function pads_for(surface, force, linked)
  local pads = {}
  local function take(p)
    local e = p and p.entity -- Dead launchers are pruned by pad_tick.
    if e and e.valid and e.surface == surface and e.force == force then pads[#pads + 1] = p end
  end
  if next(linked or {}) then
    for k in pairs(linked) do take(storage.pads[k]) end
  else
    for _, p in pairs(storage.pads) do take(p) end
  end
  return pads
end

-- Does a round fit the remote's choice? sel.round = round_key(item, warhead), or nil for any round.
local function matches(sel, item, warhead)
  return not sel.round or sel.round == round_key(item, warhead)
end

-- Degrees the target lies outside a rocket truck's arc, or nil.
local function off_arc(p, target)
  local R = truck_def(p.entity.name)
  R = R and R.rack
  if not R then return nil end
  local off = math.abs(((bearing(p.entity.position, target) - (p.heading or 0.25) + 0.5) % 1 - 0.5) * 360)
  return off > R.arc and R.arc or nil
end
-- Closest ready pad (holding a matching round) that can reach the target. On failure: nil plus a locale error.
local function find_pad(surface, force, target, opts)
  local best, nearest, arc
  for _, p in pairs(pads_for(surface, force, opts.pads)) do
    local r = p.ready
    if r and not p.salvo and matches(opts, r.item, r.warhead) and not storage.transitions[p.entity.unit_number] then
      local min, max = round_range(r.item, r.warhead, force)
      local d = distance(p.entity.position, target)
      if d >= min and d <= max then
        local off = off_arc(p, target)
        if off then arc = off
        -- (equally close: the lowest unit number, whatever order the launchers were visited in)
        elseif not best or d < best.d or d == best.d and p.entity.unit_number < best.unit then
          best = {pad = p, d = d, unit = p.entity.unit_number}
        end
      elseif not nearest or d < nearest.d then
        nearest = {d = d, min = min, max = max}
      end
    end
  end
  if best then return best end
  if arc then return nil, {"bmp.out-of-arc", arc} end
  if nearest then return nil, {"bmp.out-of-range", math.floor(nearest.d), nearest.min, math.floor(nearest.max)} end
  return nil, {"bmp.no-pad"}
end

-- The remote fires at charted ground, or at a launcher its force's early warning has marked, charted or not
-- (counter-battery fire over the horizon: early_warning.site_near).
local function can_target(surface, force, target)
  return force.is_chunk_charted(surface, {math.floor(target.x / 32), math.floor(target.y / 32)})
    or site_near(force, surface, target)
end

-- Returns the outcome, or nil plus a locale error.
local function strike(surface, force, target, opts)
  local c, err = find_pad(surface, force, target, opts or {})
  if not c then return nil, err end
  return launch(c, target, opts and opts.rockets_per_strike)
end

local function clear_renders(index)
  for _, obj in pairs(storage.renders[index] or {}) do
    if obj.valid then obj.destroy() end
  end
  storage.renders[index] = nil
end

-- Remote labels: "[round] status  range", kept live while the remote is held.
local function update_labels(index)
  for _, l in pairs(storage.labels[index] or {}) do
    if l.obj.valid and l.pad.entity.valid then
      local min, max = round_range(l.item, l.warhead, l.pad.entity.force)
      l.obj.text = {"", round_icons(l.item, l.warhead), " ", status_of(l.pad), "  ", {"bmp.tt-range-value", min, max}}
    end
  end
end

-- Which parts of each launcher's range edges show in a group of same-reach launchers (the rest lies inside another
-- one's coverage, min < d < max): per launcher {max = ..., min = ...}, each true (the whole circle) or the visible
-- segments {from, to}. Launchers don't move, so a layout is worked out once (RINGS, by positions and reach): a
-- launcher becoming ready or not only changes colours. Squared distances, and only neighbours that can reach the edge.
local RINGS = {n = 0, by = {}}
local function ring_edges(group)
  local key = {group[1].min .. ":" .. group[1].max}
  for i, en in ipairs(group) do key[i + 1] = en.pos.x .. "," .. en.pos.y end
  key = table.concat(key, ";")
  if RINGS.by[key] then return RINGS.by[key] end
  local out = {}
  for i, en in ipairs(group) do
    out[i] = {}
    for _, which in pairs({"min", "max"}) do
      local r = en[which]
      if which == "min" or en.max <= MAX_RING then
        local near = {}
        for j, o in ipairs(group) do
          if j ~= i then
            local d = distance(en.pos, o.pos)
            if math.abs(d - r) < o.max and d + r > o.min then near[#near + 1] = {o.pos.x, o.pos.y, o.min ^ 2, o.max ^ 2} end
          end
        end
        local k = math.max(48, math.min(180, math.floor(r / 3)))
        local pts, open, all = {}, {}, true
        for s = 0, k do
          local ang = s / k * 2 * math.pi
          local x, y = en.pos.x + math.cos(ang) * r, en.pos.y + math.sin(ang) * r
          local covered = false
          for _, n in ipairs(near) do
            local d2 = (x - n[1]) ^ 2 + (y - n[2]) ^ 2
            if d2 > n[3] and d2 < n[4] then covered = true break end
          end
          pts[s], open[s] = {x = x, y = y}, not covered
          all = all and not covered
        end
        local segs = all or {}
        if not all then
          for s = 0, k - 1 do
            if open[s] and open[s + 1] then segs[#segs + 1] = {pts[s], pts[s + 1]} end
          end
        end
        out[i][which] = segs
      end
    end
  end
  if RINGS.n >= 32 then RINGS.n, RINGS.by = 0, {} end
  RINGS.by[key], RINGS.n = out, RINGS.n + 1
  return out
end

-- A rocket truck fires only within its rack's arc either side of its heading (trucks.lua rack.arc), so its reach is
-- drawn as that cone, not a ring: the arc at radius r, and with `sides` the cone's two straight edges.
local function cone(en, r, sides)
  local h, arc, segs = (en.p.heading or 0.25) * 2 * math.pi, math.rad(en.arc), {}
  local function at(a, d) return {x = en.pos.x + math.sin(a) * d, y = en.pos.y - math.cos(a) * d} end
  local k = math.max(2, math.ceil(en.arc / 4))
  for s = 1, k do segs[s] = {at(h - arc + 2 * arc * (s - 1) / k, r), at(h - arc + 2 * arc * s / k, r)} end
  if sides then
    for _, a in ipairs({h - arc, h + arc}) do segs[#segs + 1] = {at(a, en.min), at(a, en.max)} end
  end
  return segs
end

-- Holding a radar shows what the force's early-warning radars hear (600 / 1500 tiles); holding a ground station, test
-- sensor or launcher shows what its ground stations record (launchers within 50 tiles) and its test sensors (impacts
-- within 40). Each layer alone, built or still ghosts, on the ground and on the map; pointing at one of them shows its
-- own (`only`). The game tells
-- a script nothing of where the cursor is, and on the zoomed-out map nothing can be pointed at, so one being placed
-- shows its reach there once its ghost is down (in the world: radius_visualisation_specification).
local COVERAGE = {["bmp-early-warning-radar"] = "ew", ["bmp-early-warning-aesa"] = "ew", ["bmp-ground-station"] = "telemetry",
  ["bmp-test-sensor"] = "telemetry", ["bmp-launch-pad"] = "telemetry", ["bmp-heavy-launch-pad"] = "telemetry",
  ["bmp-icbm-silo"] = "telemetry"}
local LAYER = {ew = {"bmp-early-warning-radar", "bmp-early-warning-aesa"}, telemetry = {"bmp-ground-station", "bmp-test-sensor"}}
local REACHES = {"bmp-early-warning-radar", "bmp-early-warning-aesa", "bmp-ground-station", "bmp-test-sensor"}
local function reach_of(e)
  local name = e.type == "entity-ghost" and e.ghost_name or e.name
  return EARLY_WARNING[name] or name == "bmp-ground-station" and STATION_RANGE or name == "bmp-test-sensor"
    and SENSOR_RADIUS or nil
end
local function coverage_color(e)
  return EARLY_WARNING[e.type == "entity-ghost" and e.ghost_name or e.name] and {0.5, 0.15, 0.12, 0.5} or {0.17, 0.3, 0.42, 0.5}
end
local function draw_coverage(player, only, layer)
  local renders, si, force = {}, player.surface_index, player.force
  if only then
    for _, mode in pairs({"game", "chart"}) do
      renders[#renders + 1] = rendering.draw_circle({color = coverage_color(only), radius = reach_of(only),
        width = mode == "chart" and 48 or 6, target = only,
        surface = only.surface, players = {player}, render_mode = mode})
    end
    storage.renders[player.index] = renders
    return
  end
  local function ring(e, r, color)
    for _, mode in pairs({"game", "chart"}) do
      renders[#renders + 1] = rendering.draw_circle({color = color, radius = r, width = mode == "chart" and 48 or 6,
        target = e, surface = e.surface, players = {player}, render_mode = mode})
    end
  end
  for _, r in pairs(layer == "ew" and storage.ew or {}) do
    if r.entity.valid and r.si == si and r.entity.force == force then ring(r.entity, r.range, {0.5, 0.15, 0.12, 0.5}) end
  end
  for _, e in pairs(layer == "telemetry" and storage.filtered or {}) do
    if e.valid and e.surface_index == si and e.force == force then
      ring(e, e.name == "bmp-ground-station" and STATION_RANGE or SENSOR_RADIUS, {0.17, 0.3, 0.42, 0.5})
    end
  end
  for _, g in pairs(player.surface.find_entities_filtered({ghost_name = LAYER[layer], force = force})) do
    ring(g, reach_of(g), coverage_color(g))
  end
  storage.renders[player.index] = renders
end

-- A radar, station or sensor (or its ghost) placed: the rings of everyone on its force holding one are drawn again.
local function refresh_coverage(force)
  for _, player in pairs(force.connected_players) do
    local stack, ghost = player.cursor_stack, player.cursor_ghost
    local held = stack and stack.valid_for_read and stack.name or ghost and (ghost.name.name or ghost.name)
    if COVERAGE[held] then
      clear_renders(player.index)
      draw_coverage(player, nil, COVERAGE[held])
    end
  end
end

-- Range rings for every launcher that would fire the choice, in the world and on the map (update_gui). Launchers with
-- the same reach are merged (only the outer edge of their combined coverage), each reach gets its own colour so
-- short-range rockets stay visible next to MRBMs, and only a single chosen launcher gets the tinted fill. Ready
-- launchers are bright, those in prep faint. One small label per launcher shows its round and status (update_labels).
local function draw_rings(player, st, entries)
  clear_renders(player.index)
  local PALETTE = {{1, 0.3, 0.1}, {0.2, 0.8, 1}, {1, 0.85, 0.2}, {0.9, 0.35, 1}, {0.4, 1, 0.4}, {1, 1, 1}}
  local groups, hues = {}, {}
  for _, en in pairs(entries) do -- (a truck's cone is its own group: it covers no ring)
    local g = en.min .. ":" .. en.max .. (en.arc and ":" .. en.p.entity.unit_number or "")
    if not groups[g] then groups[g], hues[#hues + 1] = {}, g end
    groups[g][#groups[g] + 1] = en
  end
  table.sort(hues, function(a, b) return groups[a][1].max < groups[b][1].max end)
  local renders, labels = {}, {}
  local shapes = {} -- each group's visible edges, worked out once for both modes (ring_edges)
  for h, g in pairs(hues) do shapes[h] = ring_edges(groups[g]) end
  for _, mode in pairs({"game", "chart"}) do
    local chart = mode == "chart"
    local base = {surface = player.surface, players = {player}, render_mode = mode}
    local function draw(kind, t)
      for k, v in pairs(base) do t[k] = v end
      renders[#renders + 1] = kind == "line" and rendering.draw_line(t) or rendering.draw_circle(t)
    end
    for h, g in pairs(hues) do
      local group, hue = groups[g], PALETTE[(h - 1) % #PALETTE + 1]
      for i, en in pairs(group) do
        local a = en.a
        -- An ICBM's reach is the whole map: only its minimum range is drawn.
        local whole_map = en.max > MAX_RING
        if st.round and #entries == 1 and not whole_map and not en.arc then
          draw("circle", {color = {0.25 * a, 0.06 * a, 0.02 * a, 0.12 * a}, radius = en.max, filled = true, target = en.pos})
          draw("circle", {color = {0.2 * a, 0.18 * a, 0.02 * a, 0.2 * a}, radius = en.min, filled = true, target = en.pos})
        end
        local edges = {{en.min, {hue[1] * 0.6 * a, hue[2] * 0.6 * a, hue[3] * 0.6 * a, 0.7 * a}, chart and 2 or 5, "min"}}
        if not whole_map then
          table.insert(edges, 1, {en.max, {hue[1] * 0.9 * a, hue[2] * 0.9 * a, hue[3] * 0.9 * a, 0.9 * a}, chart and 3 or 8, "max"})
        end
        for _, edge in pairs(edges) do
          local r, color, width, segs = edge[1], edge[2], edge[3], shapes[h][i][edge[4]]
          if en.arc then segs = cone(en, r, edge[4] == "max") end
          if segs == true then
            draw("circle", {color = color, radius = r, width = width, target = en.pos})
          else
            for _, sg in ipairs(segs) do draw("line", {color = color, width = width, from = sg[1], to = sg[2]}) end
          end
        end
        local label = rendering.draw_text({text = "", target = {entity = en.p.entity, offset = {0, 2}}, surface = player.surface,
          players = {player}, color = {1, 1, 1, a}, scale = chart and 1.5 or 1.2, alignment = "center",
          use_rich_text = true, render_mode = mode})
        renders[#renders + 1] = label
        labels[#labels + 1] = {obj = label, pad = en.p, item = en.item, warhead = en.warhead}
      end
    end
  end
  storage.renders[player.index], storage.labels[player.index] = renders, labels
end

-- The remote's panel, rings and labels, kept up to date for as long as it is held. The panel is built when the
-- remote is taken up; after that only what changed is written to it (a round's line in the list, a count), so an
-- open round list or a slider being dragged is never reset, and the slider's value is only ever the player's own. The
-- rings and labels are drawn again only when what they show changes (launchers, their reach, ready or not, the
-- choice). st.ui: what was last shown. Anything else in hand: a radar's, station's or sensor's reach, or nothing.
local function update_gui(player)
  local st = player_state(player.index)
  local stack, ghost = player.cursor_stack, player.cursor_ghost
  if not (stack and stack.valid_for_read and stack.name == "bmp-missile-remote") then
    if player.gui.left.bmp_remote then player.gui.left.bmp_remote.destroy() end
    storage.labels[player.index], st.ui = nil, nil
    clear_renders(player.index)
    local held = stack and stack.valid_for_read and stack.name or ghost and (ghost.name.name or ghost.name)
    if COVERAGE[held] then return draw_coverage(player, nil, COVERAGE[held]) end
    local sel = player.selected
    if not held and sel and sel.force == player.force and reach_of(sel) then return draw_coverage(player, sel) end
    return
  end

  local linked = 0
  for k, pad in pairs(st.pads) do
    if pad.valid then linked = linked + 1 else st.pads[k] = nil end
  end
  local pads = pads_for(player.surface, player.force, st.pads)

  -- One list: the rounds your launchers actually hold or are preparing (missile + its warhead), with counts. The
  -- choice sticks until changed, even when none are ready right now (it shows 0 ready).
  local rounds, preparing = {}, 0
  local function tally(key, item, warhead)
    rounds[key] = rounds[key] or {item = item, warhead = warhead, ready = 0, prep = 0, left = 0}
    return rounds[key]
  end
  local entries = {}
  for _, p in pairs(pads) do
    local item, warhead = loaded(p)
    if not p.ready then preparing = preparing + 1 end
    if item then
      local key = round_key(item, warhead)
      local r = tally(key, item, warhead)
      if p.ready then -- (a launcher mid-salvo can't take a strike: it counts again once its salvo is over)
        if not p.salvo then r.ready, r.left = r.ready + 1, r.left + constants.ready_count(p.ready) end
      else
        r.prep = r.prep + 1
      end
      if matches(st, item, warhead) then
        local min, max = round_range(item, warhead, player.force)
        local def = truck_def(p.entity.name)
        local arc = def and def.rack and def.rack.arc < 180 and def.rack.arc or nil
        entries[#entries + 1] = {p = p, pos = p.entity.position, min = min, max = max, item = item, warhead = warhead,
          a = p.ready and not p.salvo and 1 or 0.35, arc = arc}
      end
    end
  end
  if st.round and st.chosen then tally(st.round, st.chosen.item, st.chosen.warhead) end
  local keys = {}
  for k in pairs(rounds) do keys[#keys + 1] = k end
  table.sort(keys)
  local items, index = {{"bmp.gui-any-round"}}, 1
  for _, k in pairs(keys) do
    local r = rounds[k]
    local min, max = round_range(r.item, r.warhead, player.force)
    items[#items + 1] = {"", round_icons(r.item, r.warhead), " ", prototypes.item[r.item].localised_name,
      r.warhead and not missiles[r.item].builtin and {"", ", ", prototypes.item[r.warhead].localised_name} or "",
      "  [color=0.7,0.7,0.7]", {"bmp.gui-count", r.ready, r.prep},
      (missiles[r.item].salvo or 1) > 1 and {"bmp.gui-rockets-left", r.left} or "",
      ", ", {"bmp.tt-range-value", min, max}, "[/color]"}
    if k == st.round then index = #items end
  end

  -- The rings: drawn again only when what they show changed (or what was drawn is gone).
  local sig = {}
  for i, en in ipairs(entries) do
    sig[i] = table.concat({en.p.entity.unit_number, en.pos.x, en.pos.y, en.min, en.max, en.a, en.arc or "",
      en.p.heading or ""}, ":")
  end
  table.sort(sig)
  sig = player.surface_index .. "|" .. (st.round or "") .. "|" .. table.concat(sig, ";")
  local frame, ui = player.gui.left.bmp_remote, st.ui
  if frame and not ui then frame.destroy() frame = nil end -- (one from before the update: built afresh)
  ui = ui or {}
  local drawn = storage.renders[player.index]
  if ui.rings ~= sig or not drawn or (drawn[1] and not drawn[1].valid) then
    draw_rings(player, st, entries)
    ui.rings = sig
  end
  update_labels(player.index)

  -- The panel: built once, then written only where it changed.
  if not frame then
    frame = player.gui.left.add({type = "frame", name = "bmp_remote", direction = "vertical", caption = {"bmp.gui-title"}})
    frame.add({type = "drop-down", name = "bmp_round"})
    frame.add({type = "label", name = "bmp_linked"})
    frame.add({type = "label", name = "bmp_preparing"})
    frame.add({type = "label", caption = {"bmp.gui-hint"}})
  end
  local list = frame.bmp_round
  local texts = {"any"} -- (what each line of the list says, as a key)
  for i, k in ipairs(keys) do
    local r = rounds[k]
    texts[i + 1] = table.concat({k, r.ready, r.prep, r.left, round_range(r.item, r.warhead, player.force)}, ":")
  end
  local rows = table.concat(keys, "|")
  if ui.rows ~= rows then -- other rounds: the list is set anew (its lines before the choice: one at a time, in order)
    list.items = items
    list.selected_index = index
    list.tags = {keys = keys, rounds = rounds}
    ui.rows, ui.texts = rows, texts
  else
    for i, t in ipairs(texts) do
      if ui.texts[i] ~= t then list.set_item(i, items[i]) ui.texts[i] = t end
    end
    if list.selected_index ~= index then list.selected_index = index end
  end
  -- The strike size only matters to salvo launchers (rocket trucks): shown when the choice includes one.
  local salvo = false -- (a saved choice alone doesn't count: a salvo launcher holding it must be in the pool)
  for _, en in pairs(entries) do salvo = salvo or (missiles[en.item].salvo or 1) > 1 end
  local row = frame.bmp_strike_row
  if salvo and not row then
    row = frame.add({type = "flow", name = "bmp_strike_row", direction = "horizontal", index = 2})
    row.add({type = "label", caption = {"bmp.gui-rockets-per-strike"}})
    row.add({type = "slider", name = "bmp_strike_size", minimum_value = 1, maximum_value = MAX_SALVO,
      value = st.rockets_per_strike or MAX_SALVO, value_step = 1, discrete_values = true})
    row.add({type = "label", name = "bmp_strike_value", caption = st.rockets_per_strike or {"bmp.gui-all"}})
  elseif row and not salvo then
    row.destroy()
  end
  if ui.linked ~= linked then
    frame.bmp_linked.caption, ui.linked = linked > 0 and {"bmp.gui-linked", linked} or {"bmp.gui-any-pad"}, linked
  end
  if ui.preparing ~= preparing then
    local label = frame.bmp_preparing
    label.caption, label.visible, ui.preparing = {"bmp.gui-preparing", preparing}, preparing > 0, preparing
  end
  st.ui = ui
end

-- Rebuilds the remote's list and rings for everyone holding it: at once, then at most once a second (a burst of
-- launchers coming ready marks it dirty; pad_tick catches up).
local function refresh_remote_users()
  if game.tick - storage.remote_at < 60 then storage.remote_dirty = true return end
  storage.remote_at, storage.remote_dirty = game.tick, nil
  for _, player in pairs(game.connected_players) do
    if player.gui.left.bmp_remote then update_gui(player) end
  end
end

local function on_strike_size_changed(e)
  local el = e.element
  if not el.valid or el.name ~= "bmp_strike_size" then return end
  local count = el.slider_value
  local st = player_state(e.player_index)
  st.rockets_per_strike = count < MAX_SALVO and count or nil
  el.parent.bmp_strike_value.caption = st.rockets_per_strike or {"bmp.gui-all"}
end

-- The panel's round list (update_gui).
local function on_round_chosen(e)
  if e.element.name ~= "bmp_round" then return end
  local st, tags = player_state(e.player_index), e.element.tags
  st.round = tags.keys[e.element.selected_index - 1]
  local r = st.round and tags.rounds[st.round]
  st.chosen = r and {item = r.item, warhead = r.warhead} -- kept so the choice survives its last round firing
  update_gui(game.get_player(e.player_index))
end

-- Alt-selecting launchers links them to the remote (none: any launcher).
local function on_alt_selected(e)
  if e.item ~= "bmp-missile-remote" then return end
  local player = game.get_player(e.player_index)
  local st = player_state(e.player_index)
  st.pads = {}
  for _, pad in pairs(e.entities) do st.pads[pad.unit_number] = pad end
  player.create_local_flying_text({create_at_cursor = true,
    text = next(st.pads) and {"bmp.gui-linked", table_size(st.pads)} or {"bmp.gui-any-pad"}})
  update_gui(player)
end

-- Selecting a spot fires the closest ready launcher at it.
local function on_selected(e)
  if e.item ~= "bmp-missile-remote" then return end
  local a = e.area
  local player = game.get_player(e.player_index)
  local target = {x = (a.left_top.x + a.right_bottom.x) / 2, y = (a.left_top.y + a.right_bottom.y) / 2}
  if not can_target(e.surface, player.force, target) then return player.print({"bmp.target-uncharted"}) end
  local st = player_state(e.player_index)
  for k, pad in pairs(st.pads) do -- (a linked launcher mined or stowed since: not a link that blocks the others)
    if not pad.valid then st.pads[k] = nil end
  end
  local outcome, err = strike(e.surface, player.force, target, st)
  if not outcome then player.print(err) end
  refresh_remote_users()
end

-- Pointing at something else: a radar's, station's or sensor's reach (update_gui), unless the remote or a radar,
-- station or sensor (or its ghost) is in hand: those rings don't depend on what is pointed at.
local function on_hover(e)
  local player = game.get_player(e.player_index)
  if not player then return end
  local stack, ghost = player.cursor_stack, player.cursor_ghost
  local held = stack and stack.valid_for_read and stack.name or ghost and (ghost.name.name or ghost.name)
  if held == "bmp-missile-remote" or COVERAGE[held] then return end
  update_gui(player)
end

-- ===== Range layers =====
-- Shortcut-bar toggles (prototypes/items.lua bmp-show-<layer>), each showing one kind of reach for everything of the
-- player's force, on the map and in the world, while it is on: what the early-warning radars hear, how far each
-- launcher's round reaches (a rocket truck's as its cone), what the ground stations and test sensors record, what each
-- air-defense site defends.
local LAYER_OF = {["bmp-show-ew"] = "ew", ["bmp-show-launchers"] = "launchers", ["bmp-show-telemetry"] = "telemetry",
  ["bmp-show-air-defense"] = "air-defense"}
local LAYER_COLOR = {ew = {0.5, 0.15, 0.12, 0.5}, launchers = {0.6, 0.42, 0.06, 0.6}, telemetry = {0.17, 0.3, 0.42, 0.5},
  ["air-defense"] = {0.15, 0.42, 0.15, 0.5}}
local function each_layer_site(force, layer, visit)
  if layer == "ew" then
    for _, r in pairs(storage.ew) do
      if r.entity.valid and r.entity.force == force then visit(r.entity, r.range) end
    end
  elseif layer == "telemetry" then
    for _, e in pairs(storage.filtered) do
      if e.valid and e.force == force then visit(e, e.name == "bmp-ground-station" and STATION_RANGE or SENSOR_RADIUS) end
    end
  elseif layer == "air-defense" then
    for _, sites in pairs(storage.ad) do
      for _, site in pairs(sites) do
        local t = site.entity
        if t.valid and t.force == force and not AD.biter_defense(t) then visit(t, airdefense[site.name].radius) end
      end
    end
  else
    for _, p in pairs(storage.pads) do
      local e = p.entity
      local item, warhead
      if e.valid and e.force == force then item, warhead = loaded(p) end
      if item then
        local min, max = round_range(item, warhead, force)
        local a = p.ready and not p.salvo and 1 or 0.5
        local def = truck_def(e.name)
        local arc = def and def.rack and def.rack.arc < 180 and def.rack.arc or nil
        visit(e, min, max, a, arc, p)
      end
    end
  end
end

local function clear_layer(objs)
  for _, o in ipairs(objs) do if o.valid then o.destroy() end end
end

-- These are the inputs to the drawing. In particular a turret's native targeting can change without a build
-- or GUI event. Check once per active force and layer at refresh time, including changes made by other scripts.
local function layer_key(force, layer)
  local entries = {}
  each_layer_site(force, layer, function(e, min, max, a, arc, p)
    local pos = arc and e.position
    entries[#entries + 1] = table.concat({e.unit_number, e.surface_index, min, max or "", a or "",
      arc or "", pos and pos.x or "", pos and pos.y or "", arc and (p.heading or 0.25) or ""}, ",")
  end)
  table.sort(entries)
  return table.concat(entries, "|")
end

local function draw_layer(player, layer)
  local objs, color = {}, LAYER_COLOR[layer]
  each_layer_site(player.force, layer, function(e, min, max, a, arc, p)
    local c = a and {color[1] * a, color[2] * a, color[3] * a, color[4] * a} or color
    local function each_mode(f) for _, mode in ipairs({"game", "chart"}) do f(mode, mode == "chart" and 48 or 6) end end
    local function ring(r)
      each_mode(function(mode, width)
        objs[#objs + 1] = rendering.draw_circle({color = c, radius = r, width = width, target = e,
          surface = e.surface, players = {player}, render_mode = mode})
      end)
    end
    if arc then
      local en = {p = p, pos = e.position, min = min, max = max, arc = arc}
      for _, r in ipairs({min, max}) do
        for _, sg in ipairs(cone(en, r, r == max)) do
          each_mode(function(mode, width)
            objs[#objs + 1] = rendering.draw_line({color = c, width = width, from = sg[1], to = sg[2],
              surface = e.surface, players = {player}, render_mode = mode})
          end)
        end
      end
    else
      ring(min)
      if max and max <= MAX_RING then ring(max) end
    end
  end)
  return objs
end

local function update_layer(player, name, layer, keys)
  local drawn = storage.layers[player.index]
  local old = drawn and drawn[layer]
  if prototypes.shortcut[name] and player.is_shortcut_toggled(name) then
    local key = keys[layer] or layer_key(player.force, layer)
    keys[layer] = key
    if old and old.key == key and old.surface == player.surface_index then return end
    if old then clear_layer(old) end
    drawn = drawn or {}
    local objs = draw_layer(player, layer)
    objs.key, objs.surface = key, player.surface_index
    drawn[layer], storage.layers[player.index] = objs, drawn
  elseif old then
    clear_layer(old)
    drawn[layer] = nil
    if not next(drawn) then storage.layers[player.index] = nil end
  end
end

local function on_shortcut(e)
  if not LAYER_OF[e.prototype_name] then return end
  local player = game.get_player(e.player_index)
  player.set_shortcut_toggled(e.prototype_name, not player.is_shortcut_toggled(e.prototype_name))
  update_layer(player, e.prototype_name, LAYER_OF[e.prototype_name], {})
end
local function refresh_layers() -- (also brings back a returning player's layers, left on when they went)
  local forces = {}
  for _, player in pairs(game.connected_players) do
    local fi = player.force.index
    forces[fi] = forces[fi] or {}
    for name, layer in pairs(LAYER_OF) do update_layer(player, name, layer, forces[fi]) end
  end
end

local function refresh_ad_layer(force)
  local keys = {}
  for _, player in pairs(force.connected_players) do
    update_layer(player, "bmp-show-air-defense", "air-defense", keys)
  end
end

-- A player leaving takes their rings and labels along.
local function on_left(e)
  storage.labels[e.player_index] = nil
  if storage.players[e.player_index] then storage.players[e.player_index].ui = nil end
  clear_renders(e.player_index)
  for _, objs in pairs(storage.layers[e.player_index] or {}) do clear_layer(objs) end
  storage.layers[e.player_index] = nil
end

-- Once a second: the labels of anyone holding the remote. (Launcher overlays: pad_tick.)
local function update_all_labels()
  for index in pairs(storage.labels) do update_labels(index) end
end

return {
  strike = strike, can_target = can_target, update_gui = update_gui, refresh_remote_users = refresh_remote_users,
  on_hover = on_hover, refresh_coverage = refresh_coverage, REACHES = REACHES, on_shortcut = on_shortcut,
  refresh_layers = refresh_layers, refresh_ad_layer = refresh_ad_layer,
  on_round_chosen = on_round_chosen, on_alt_selected = on_alt_selected, on_selected = on_selected, on_left = on_left,
  update_all_labels = update_all_labels, on_strike_size_changed = on_strike_size_changed,
}
