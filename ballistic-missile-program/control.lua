local missiles = require("missiles")
local roll = require("roll")
local launchables = require("launchables")
local warheads = require("warheads")
local SPR = require("prototypes.sprites").entity -- sprite sizes, for placing missiles
local door_art = require("blast-door-art")

local SENSOR_RADIUS = 40
local STATION_RANGE = 50
local CHEST = defines.inventory.chest


-- Slot filters cycle through these, so inserters and players can only put telemetry in.
local FILTERS = {
  ["bmp-ground-station"] = {"bmp-propulsion-telemetry", "bmp-airframe-telemetry", "bmp-guidance-telemetry", "bmp-warhead-telemetry"},
  ["bmp-test-sensor"] = {"bmp-guidance-telemetry", "bmp-warhead-telemetry", "bmp-airframe-telemetry"},
}
local TRACKED = {"bmp-launch-pad", "bmp-heavy-launch-pad", "bmp-icbm-silo", "bmp-ground-station", "bmp-test-sensor",
  "bmp-re-workshop"}
local LAUNCHERS = {["bmp-launch-pad"] = true, ["bmp-heavy-launch-pad"] = true, ["bmp-icbm-silo"] = true}
-- The launch sites drawn in Wube's projection (a height draws at 0.707 of its length; the trucks are not yet).
local WUBE = {["bmp-launch-pad"] = true, ["bmp-heavy-launch-pad"] = true, ["bmp-icbm-silo"] = true}
-- Rocket trucks: TRUCK_OF maps a deployed launcher to its truck, LOADS to the rounds it fires.
local trucks = require("trucks")
local TRUCK_OF, LOADS, MINED = {}, {}, {{filter = "name", name = "bmp-launch-pad"}, {filter = "name", name = "bmp-heavy-launch-pad"},
  {filter = "name", name = "bmp-icbm-silo"}}
for name, t in pairs(trucks) do
  TRUCK_OF[t.launcher], LOADS[t.launcher], LAUNCHERS[t.launcher] = name, {}, true
  TRACKED[#TRACKED + 1] = t.launcher
  MINED[#MINED + 1], MINED[#MINED + 2] = {filter = "name", name = name}, {filter = "name", name = t.launcher}
end
for name, m in pairs(missiles) do
  if m.launcher then LOADS[m.launcher][name] = true end
end
-- Trucks firing a whole family (the missile trucks) load any of its rounds plus propellant barrels; solid-only
-- trucks take no liquid rounds and no barrels.
for _, t in pairs(trucks) do
  if t.fires then
    for name, l in pairs(launchables) do
      local m = missiles[l.missile]
      if m.projectile == t.fires and not (t.solid_only and m.liquid) then LOADS[t.launcher][name] = true end
    end
    if not t.solid_only then
      LOADS[t.launcher]["bmp-missile-fuel-barrel"], LOADS[t.launcher]["bmp-oxidizer-barrel"] = true, true
    end
    for name, w in pairs(warheads) do
      if not w.builtin_only then LOADS[t.launcher][name] = true end -- fitted to domestic bodies from the slot
    end
  end
end
local function truck_def(name) return trucks[name] or trucks[TRUCK_OF[name]] end
if not settings.startup["bmp-rocket-artillery"].value then -- (their deploy and rack sheets aren't loaded: entities.lua)
  for _, t in pairs(trucks) do
    if t.rack then SPR[t.launcher], SPR[(t.launcher:gsub("%-launcher$", "-rack"))] = nil, nil end
  end
end

-- Which round a prep recipe loads: bmp-prep-<round> on pads and rocket trucks, bmp-tel-prep-<round> on the missile truck.
local function round_of(recipe_name)
  return recipe_name:match("^bmp%-tel%-prep%-(.+)$") or recipe_name:match("^bmp%-prep%-(.+)$")
end

local airdefense = require("airdefense")
local AIR_DEFENSE = settings.startup["bmp-air-defense"].value
local AD_NAMES, AD_REACH = {}, 0
for name, d in pairs(airdefense) do AD_NAMES[#AD_NAMES + 1], AD_REACH = name, math.max(AD_REACH, d.radius) end
-- Early-warning radars: how far each notices a launch or impact (detects).
local EARLY_WARNING = {["bmp-early-warning-radar"] = 600, ["bmp-early-warning-aesa"] = 1500}
for name in pairs(EARLY_WARNING) do TRACKED[#TRACKED + 1] = name end
for _, name in pairs(AD_NAMES) do TRACKED[#TRACKED + 1] = name end
local MAX_ENGAGERS = 2 -- sites that may shoot at one projectile (the second only if the first misses)
local INTERCEPTOR_SPEED = 1.5 -- tiles per tick
local INTERCEPTOR_STEP = 0.75 -- each interceptor guidance level cuts the miss chance by 25%
local MANEUVER = 0.8 -- kill chances against missiles with a maneuvering RV
local MAX_RING = 5000 -- reaches beyond this (ICBMs) draw no outer range ring
local IDLE_LEAK = 1 - 0.98 ^ (1 / 6) -- per 10 s check, so ~2% a minute once a fueled missile has corroded

-- Levels researched in a prefix-1, prefix-2, ... line. An infinite tech (the last of a line) is never "researched":
-- its `level` is the one in progress, so the levels done are level - 1. Kept per force and line in storage (so every
-- peer has the same) until research changes (the research events below).
local function tech_level(force, prefix)
  local known = storage.tech_levels[force.index]
  if not known then known = {} storage.tech_levels[force.index] = known end
  if known[prefix] then return known[prefix] end
  local l = 0
  while true do
    local tech = force.technologies[prefix .. (l + 1)]
    if not tech then break end
    if not tech.researched then l = math.max(l, tech.level - 1) break end
    l = l + 1
  end
  known[prefix] = l
  return l
end

-- Infinite levels past a line's finite ones are worth less each: `ratio` of a full level.
local function soft(level, finite, ratio)
  return level <= finite and level or finite + (level - finite) * ratio
end
-- Interceptor guidance 4+: -5% miss chance per level (the finite levels are -25%).
local INTERCEPTOR_EXTRA = math.log(0.95) / math.log(0.75)
-- Guidance refinement (infinite): CEP x0.95 per level, as a fraction of a guidance level (x0.7).
local REFINE = math.log(0.95) / math.log(0.7)
local RANGE_STEP = 0.05 -- Missile range research (infinite): +5% per level, missiles only

local function levels(force)
  local t = {}
  for _, s in pairs(roll.subsystems) do t[s] = tech_level(force, "bmp-" .. s .. "-") end
  return t
end

-- Counts one more launch of `key` by `force`; returns how many came before.
local function bump(force, key)
  storage.launches[force.index] = storage.launches[force.index] or {}
  local n = storage.launches[force.index][key] or 0
  storage.launches[force.index][key] = n + 1
  return n
end

local function give(entity, name, count, quality)
  local n = entity.insert({name = name, count = count, quality = quality})
  if n < count then
    entity.surface.spill_item_stack({position = entity.position, stack = {name = name, count = count - n, quality = quality}})
  end
end

local function gps(pos, surface)
  return string.format("[gps=%d,%d,%s]", pos.x, pos.y, surface.name)
end

local function distance(a, b)
  return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

local function spawn_wreck(surface, pos, name)
  name = name or "bmp-missile-wreck"
  local p = surface.find_non_colliding_position(name, pos, 10, 0.5)
  if p then surface.create_entity({name = name, position = p, force = "neutral"}) end
end

-- A round is a body (or rocket) item plus its warhead: builtin, or fitted from the launcher's warhead slot.
-- Range scales with a fitted warhead's mass against the body's design payload, and with the force's missile range
-- research (not rockets), up to the body's hard cap (ICBM 42000).
local function round_range(item, warhead, force)
  local m = missiles[item]
  local mult = not m.builtin and warhead and roll.range_factor(m.payload, warheads[warhead].mass) or 1
  if force and not m.salvo then mult = mult * (1 + RANGE_STEP * tech_level(force, "bmp-missile-range-")) end
  return m.min_range, math.floor(math.min(m.range * mult, m.max_range or math.huge))
end

-- Can this body carry that warhead? Small solid motors (max_warhead, kg) can't lift the heavy ones, and only an
-- ICBM carries a MIRV bus.
local function fits(item, warhead)
  local m, w = item and missiles[item], warheads[warhead]
  if not m then return true end
  if w.icbm_only and m.projectile ~= "icbm" then return false end
  return not m.max_warhead or (w.mass or 0) <= m.max_warhead
end

-- The warhead in a launcher's warhead slot, if it has one (with item: only if that body can carry it).
local function slot_warhead(e, item)
  local inv = e.get_module_inventory()
  local s = inv and #inv > 0 and inv[1]
  local w = s and s.valid_for_read and s.name or nil
  if w and item and not fits(item, w) then return nil end
  return w
end

-- What a launcher holds or is preparing: the item and the warhead it will carry (nil if a body still needs one).
local function loaded(p)
  if p.ready then return p.ready.item, p.ready.warhead end
  if not p.item then return nil end
  return p.item, launchables[p.item].warhead or slot_warhead(p.entity, p.item)
end

local function round_key(item, warhead) return item .. "|" .. (warhead or "") end

-- Rich-text icons for a round: the body, plus its warhead when it's a fitted one.
local function round_icons(item, warhead)
  return "[item=" .. item .. "]" .. (warhead and not missiles[item].builtin and "[item=" .. warhead .. "]" or "")
end

local function player_state(index)
  storage.players[index] = storage.players[index] or {pads = {}}
  return storage.players[index]
end

local function apply_filters(entity)
  local filters, inv = FILTERS[entity.name], entity.get_inventory(CHEST)
  for i = 1, #inv do
    local want = filters[(i - 1) % #filters + 1]
    local f = inv.get_filter(i)
    if not (f and f.name == want) then inv.set_filter(i, want) end
  end
  inv.set_bar()
end

-- What a launcher is doing, for its alt-mode overlay and the remote's labels.
local function status_of(p)
  local e = p.entity
  if p.launching then return {"bmp.status-launching"} end
  if p.ready then
    if p.ready.fueled then return {"bmp.status-fueled", math.floor((game.tick - p.ready.fueled) / 3600)} end
    return {"bmp.status-ready"}
  end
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

-- Alt-mode overlay above every launcher, seen by its own force: round, status and a progress bar
-- (blue while in prep, green when ready, orange once a fueled missile has started to corrode).
local BAR_COLORS = {{0.3, 0.6, 1}, {0.3, 0.9, 0.3}, {1, 0.5, 0.1}}
local function update_overlay(p)
  local e, o = p.entity, p.overlay
  if not (o and o.text.valid and o.bar.valid and o.half) then
    if o then for _, obj in pairs({o.text, o.bg, o.bar}) do if obj.valid then obj.destroy() end end end
    local half = (e.selection_box.right_bottom.x - e.selection_box.left_top.x) / 2 - 0.2
    local top = e.selection_box.left_top.y - e.position.y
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
  local key = icons .. "|" .. table.concat(status, "|")
  if o.key ~= key then o.text.text, o.key = {"", icons, " ", status}, key end
  local frac = p.ready and 1 or (e.is_crafting() and e.crafting_progress or 0)
  if o.frac ~= frac then
    o.bar.right_bottom, o.frac = {entity = e, offset = {-o.half + 2 * o.half * frac, o.top - 0.05}}, frac
  end
  local corroding = p.ready and p.ready.fueled and game.tick - p.ready.fueled >= 10 * 3600
  local color = corroding and 3 or p.ready and 2 or 1
  if o.color ~= color then o.bar.color, o.color = BAR_COLORS[color], color end
end

local function register(entity)
  if not (entity and entity.valid) then return end
  if LAUNCHERS[entity.name] then
    local unit = entity.unit_number
    storage.pads[unit] = {entity = entity, name = entity.name, finished = entity.products_finished}
    storage.pad_ticks[unit % 10][unit] = true -- its share of the 10-tick round (pad_tick)
    update_overlay(storage.pads[unit])
  elseif FILTERS[entity.name] then
    storage.filtered[entity.unit_number] = entity
    apply_filters(entity)
    -- its power draw (entities.lua bmp-telemetry-power), gone with it (on_object_destroyed)
    if not entity.surface.find_entity("bmp-telemetry-power", entity.position) then
      local power = entity.surface.create_entity({name = "bmp-telemetry-power", position = entity.position, force = entity.force})
      if power then storage.power_of[script.register_on_object_destroyed(entity)] = power end
    end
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

local function pads_for(surface, force, linked)
  local pads = {}
  for k, p in pairs(storage.pads) do
    local e = p.entity -- (a dead one is pruned by pad_tick, which drops its hull too)
    if e.valid and e.surface == surface and e.force == force and (not next(linked or {}) or linked[k]) then
      pads[#pads + 1] = p
    end
  end
  return pads
end

-- Does a round fit the remote's choice? sel.round = round_key(item, warhead), or nil for any round.
local function matches(sel, item, warhead)
  return not sel.round or sel.round == round_key(item, warhead)
end

-- Closest ready pad (holding a matching round) that can reach the target. On failure: nil plus a locale error.
local function bearing(from, to) return (math.atan2(to.x - from.x, from.y - to.y) / (2 * math.pi)) % 1 end
-- Degrees the target lies outside a rocket truck's arc, or nil.
local function off_arc(p, target)
  local R = truck_def(p.entity.name)
  R = R and R.rack
  if not R then return nil end
  local off = math.abs(((bearing(p.entity.position, target) - (p.heading or 0.25) + 0.5) % 1 - 0.5) * 360)
  return off > R.arc and R.arc or nil
end
local function find_pad(surface, force, target, opts)
  local best, nearest, arc
  for _, p in pairs(pads_for(surface, force, opts.pads)) do
    local r = p.ready
    if r and matches(opts, r.item, r.warhead) and not storage.transitions[p.entity.unit_number] then
      local min, max = round_range(r.item, r.warhead, force)
      local d = distance(p.entity.position, target)
      if d >= min and d <= max then
        local off = off_arc(p, target)
        if off then arc = off
        elseif not best or d < best.d then best = {pad = p, d = d} end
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

local FLIGHT_MULT = settings.startup["bmp-flight-time-multiplier"].value

-- ===== Flight =====
-- Missiles and rockets are flown by this script, not by an engine projectile (which can only move at one speed):
-- a missile climbs straight up off its launcher, pitches over and accelerates through its boost, then coasts
-- along a ballistic arc at its cruise speed. Its sprite, a shadow on the ground, the exhaust flame and a smoke
-- trail are render objects moved every tick. On arrival an engine projectile (bmp-fly-<item>-<kind>) is set off on
-- the spot to deliver the warhead's effects. Air defense works on these flights (valid, pos, surface).
-- Draw layers, bottom to top, so nothing depends on creation order.
local L_UNDER, L_MID, L_TOP = "higher-object-under", "higher-object-above", "wires"
local RISE, CLIMB = 14, 150 -- a missile's vertical climb before it pitches over: tiles, ticks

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

-- Where a flight is at a tick: the point on the ground under it, its height, and how far along it is (0..1).
local function locate(F, tick)
  local t = tick - F.start
  if F.release_height then
    if t < 0 then return locate(F.parent, tick) end
    local s = math.min(1, t / F.total)
    return F.from.x + (F.to.x - F.from.x) * s, F.from.y + (F.to.y - F.from.y) * s, F.release_height * (1 - s), s
  end
  if t < F.climb then
    return F.from.x, F.from.y, F.half + F.vi * t + 0.5 * F.acc * t * t, 0
  end
  -- Downrange speed builds from nothing through the boost, then holds. Meanwhile the climb carries on upward and
  -- dies away (F.tau), so the path bends over gradually: a gravity turn, not a corner.
  local u = t - F.climb
  local s = math.min(1, u < F.boost and 0.5 * F.sc / F.boost * u * u or F.sc * (u - F.boost / 2))
  local carry = F.vend * F.tau * (1 - math.exp(-u / F.tau))
  return F.from.x + (F.to.x - F.from.x) * s, F.from.y + (F.to.y - F.from.y) * s,
    (F.rise + F.half + carry) * (1 - s) + 4 * F.apex * s * (1 - s), s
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

-- Prototype lookups that can't change during a game, remembered (explosion takes and cold launches).
local EXISTS = {}
local function exists(name)
  local v = EXISTS[name]
  if v == nil then v = prototypes.entity[name] ~= nil EXISTS[name] = v end
  return v
end

-- Leave the exhaust at the launcher, below the airborne missile and its flame.
local launch_fx = require("prototypes.launchfx").effects
-- A launch cloud (prototypes/launchfx.lua). launcher "interceptor": an interceptor leaving its canister, the pads'
-- solid-round cloud drawn small at `size`: the same launch smoke as the pads, just smaller.
local function launch_cloud(launcher, item, surface, ground, size)
  local m = missiles[item] or {}
  local site = launcher == "interceptor" and "solid" or launcher == "bmp-icbm-silo" and "silo"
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

-- ===== Seen or not =====
-- A flight costs render writes and trail smoke every tick, so only what someone can see is drawn. A player sees
-- their view: player.position and surface (these follow the remote view (M) and the editor, not the character),
-- as big as the display at the player's zoom, plus a margin for the glare streak, the light pool and a puff's full
-- size. A flight nobody sees still flies (its path is a function of the tick: air defense, arrival and sounds don't
-- change) and is drawn again the tick a view reaches it. The trail puffs it would have left are kept as a record
-- (storage.trails) and made, as old as they would be by then (prototypes bmp-trail-*-a<n>), the tick a view reaches
-- where they would hang, for as long as they would live.
local VIEW_MARGIN = 40 -- tiles around a flight: glare streak (up to ~27 to either side), light pool, flame
local PUFF_R = 8 -- tiles: a trail puff at full size
local VIEWS = {tick = -1} -- this tick's views (views)
local function views(tick)
  if VIEWS.tick ~= tick then
    VIEWS.tick, VIEWS.list = tick, {}
    for _, player in pairs(game.connected_players) do
      local pos, res, z = player.position, player.display_resolution, player.zoom
      local hw, hh = res.width / (64 * z), res.height / (64 * z)
      VIEWS.list[#VIEWS.list + 1] = {player.surface_index, pos.x - hw, pos.y - hh, pos.x + hw, pos.y + hh}
    end
  end
  return VIEWS.list
end
-- Does a view on surface si come within m tiles of the box x1..x2, y1..y2? (Always, with culling switched off.)
local function seen(vs, si, x1, y1, x2, y2, m)
  if storage.cull_off then return true end
  for i = 1, #vs do
    local v = vs[i]
    if v[1] == si and x2 + m >= v[2] and x1 - m <= v[4] and y2 + m >= v[3] and y1 - m <= v[5] then return true end
  end
  return false
end
-- How dark it is on a surface: read once a tick.
local DARK = {tick = -1}
local function darkness(surface, tick)
  if DARK.tick ~= tick then DARK.tick, DARK.by = tick, {} end
  local d = DARK.by[surface.index]
  if not d then d = surface.darkness DARK.by[surface.index] = d end
  return d
end

-- Starts a flight from `from` (the ground point under the round) to `to`. vi: its upward speed already (an ICBM
-- leaving its silo). Returns the flight and its duration in ticks.
local prep_flight -- below
-- A cluster warhead's dispenser opens as the round comes down through `up` tiles over its target (the burst
-- must be seen before the bomblets land): the burst where the round is, then the bomblets fall out of it
-- and land round the aim point one after another, the first `fall` ticks after the burst, the last `ripple` after
-- that. Air defense engages the round short of where it opens (plan_intercepts).
local DISPENSER = {up = 14, fall = 60, ripple = 90}
local function open_dispenser(F, x, y)
  local s, to = F.surface, F.to
  local force, source = F.force.valid and F.force or "neutral", F.source.valid and F.source or nil
  -- what happens at the aim point itself (prototypes/entities.lua hit_effects: the script trigger, the chart marker)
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

-- The trail (prototypes bmp-trail-<propellant>): a puff every TRAIL_SPACING tiles of the nozzle's path, so a fast
-- round leaves a continuous line, not dots; at most TRAIL_CAP a tick, so a salvo stays affordable. Each puff is born
-- thin and swells as it ages: the trail tapers from the flame back. Two tiers (trails of 6 s or more): those puffs
-- fade out over CORE_LIFE ticks, while at every LONG_EVERY-th of them a long-lived puff (bmp-trail-<kind>-long, that
-- many puffs stacked in one texture) fades in over the same ticks and hangs for the whole trail: the same density,
-- about half the smoke alive. (prototypes/entities.lua makes the tiers and the aged copies, every AGE_STEP ticks of
-- age, from the same numbers; tools/trailsprites.py stacks LONG_EVERY puffs into the -long textures.)
local TRAIL_SPACING, TRAIL_CAP = {rocket = 1.0}, 4
local TRAIL_LIFE = math.floor(settings.startup["bmp-trail-seconds"].value * 60)
local CORE_LIFE = TRAIL_LIFE >= 360 and 180 or TRAIL_LIFE
local LONG_EVERY = {rocket = 3, liquid = 4, solid = 4, icbm = 4}
local AGE_STEP = math.max(30, math.ceil(TRAIL_LIFE / 30))

-- What every tick of a flight needs, worked out once (also for flights from older saves).
function prep_flight(F)
  local kind = flame_of(F.item)
  local tiers = CORE_LIFE < TRAIL_LIFE
  F.si = F.surface.index
  F.trail, F.long = "bmp-trail-" .. kind, tiers and "bmp-trail-" .. kind .. "-long" or nil
  F.every, F.step = LONG_EVERY[kind], TRAIL_SPACING[kind] or 0.8
  F.fl, F.gs = flame_len(F.item, F.len), glare_scale(F.len)
  F.rate = F.salvo and 0.5 or math.max(0.006, 0.9 / (F.total - F.climb)) -- short flights must turn faster
  F.burn = F.burn or F.climb + F.boost
  F.np, F.v = F.np or 0, F.v or {}
  if F.shown == nil then F.shown = next(F.objs) ~= nil end -- (an older save's flight is drawn already)
end
-- 0..1, fixed for a tick and a seed: flicker that leaves the game's random rolls alone.
local function jitter(tick, seed)
  local v = math.sin(tick * 12.9898 + seed * 78.233) * 43758.5453
  return v - math.floor(v)
end

-- A puff where someone can see it is made now (with a long-lived one at every LONG_EVERY-th); one nobody sees yet
-- goes in the flight's trail record, in chunks of up to 10 ticks: {first tick, last tick, box, then tick, x, y,
-- long (1/0) per puff}.
local function puff(F, x, y, tick, vs)
  F.np = F.np + 1
  local long = F.long and F.np % F.every == 0
  if seen(vs, F.si, x, y, x, y, PUFF_R) then
    F.surface.create_trivial_smoke({name = F.trail, position = {x, y}})
    if long then F.surface.create_trivial_smoke({name = F.long, position = {x, y}}) end
    return
  end
  local T = F.tr
  if not T then
    T = {si = F.si, surface = F.surface, trail = F.trail, long = F.long, chunks = {}, x1 = x, y1 = y, x2 = x, y2 = y}
    F.tr = T
    storage.trails[#storage.trails + 1] = T
  end
  local c = T.chunks[#T.chunks]
  if not c or tick - c.t >= 10 then
    c = {t = tick, last = tick, x1 = x, y1 = y, x2 = x, y2 = y, p = {}}
    T.chunks[#T.chunks + 1] = c
  end
  local p = c.p
  p[#p + 1], p[#p + 2], p[#p + 3], p[#p + 4] = tick, x, y, long and 1 or 0
  c.last = tick
  if x < c.x1 then c.x1 = x elseif x > c.x2 then c.x2 = x end
  if y < c.y1 then c.y1 = y elseif y > c.y2 then c.y2 = y end
  if x < T.x1 then T.x1 = x elseif x > T.x2 then T.x2 = x end
  if y < T.y1 then T.y1 = y elseif y > T.y2 then T.y2 = y end
end

local function trail(F, nx, ny, tick, vs)
  local last = F.trail_at
  if not last then
    F.trail_at = {nx, ny}
    return puff(F, nx, ny, tick, vs)
  end
  local dx, dy = nx - last[1], ny - last[2]
  local d = math.sqrt(dx * dx + dy * dy)
  local step = math.max(F.step, d / TRAIL_CAP) -- capped: the same few puffs spread over the whole stretch, no gap
  local n = math.floor(d / step)
  if n == 0 then return end
  for i = 1, math.min(n, TRAIL_CAP) do -- the newest puffs, nearest the nozzle
    local f = 1 - (i - 1) * step / d
    puff(F, last[1] + dx * f, last[2] + dy * f, tick, vs)
  end
  F.trail_at = {nx, ny}
end

-- Each tick: puffs nobody saw being made, now that a view has come to where they hang, are made as old as they are,
-- where they were born (a puff drifts only a few tiles in its life: measured, 2026-11-21); records whose last puff
-- would be gone are dropped.
local function backfill(tick, vs)
  local trails = storage.trails
  for i = #trails, 1, -1 do
    local T = trails[i]
    local chunks = T.chunks
    while chunks[1] and tick - chunks[1].last >= TRAIL_LIFE do table.remove(chunks, 1) end
    if not (chunks[1] and T.surface.valid) then
      table.remove(trails, i)
    else
      if seen(vs, T.si, T.x1, T.y1, T.x2, T.y2, PUFF_R) then
        for j = #chunks, 1, -1 do
          local c = chunks[j]
          if seen(vs, T.si, c.x1, c.y1, c.x2, c.y2, PUFF_R) then
            local p = c.p
            for k = 1, #p, 4 do
              local age = tick - p[k]
              local n = math.floor(age / AGE_STEP + 0.5) -- the nearest aged copy
              local at = {p[k + 1], p[k + 2]}
              if n * AGE_STEP < CORE_LIFE then
                T.surface.create_trivial_smoke({name = T.trail .. (n > 0 and "-a" .. n or ""), position = at})
              end
              if p[k + 3] == 1 and T.long and n * AGE_STEP < TRAIL_LIFE then
                T.surface.create_trivial_smoke({name = T.long .. (n > 0 and "-a" .. n or ""), position = at})
              end
            end
            table.remove(chunks, j)
          end
        end
      end
    end
  end
end

-- Shows or hides one of a flight's render objects, writing only a change.
local function vis(F, key, want)
  if F.v[key] ~= want and F.objs[key] and F.objs[key].valid then
    F.v[key] = want
    F.objs[key].visible = want
  end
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

-- One tick of a flight. Returns true when it is over.
local function update_flight(F, tick, vs)
  if not F.valid then return true end
  if not F.surface.valid then kill_flight(F) return true end -- its surface was deleted under it
  local gx, gy, h, s = locate(F, tick)
  local x, y = gx, gy - h
  -- It points along its path, turning no faster than about 2 degrees a tick.
  local prev, o = F.pos, F.o
  if prev and (x ~= prev.x or y ~= prev.y) then
    local want = (math.atan2(x - prev.x, prev.y - y) / (2 * math.pi)) % 1
    local turn = (want - (o or want) + 0.5) % 1 - 0.5
    o = ((o or want) + math.max(-F.rate, math.min(F.rate, turn))) % 1
  end
  o = o or (F.salvo and F.heading or 0)
  F.pos, F.o = {x = x, y = y}, o
  if F.open and tick - F.start >= F.open and s < 1
    and F.surface.is_chunk_generated({math.floor(F.to.x / 32), math.floor(F.to.y / 32)}) then
    open_dispenser(F, x, y)
    return true
  end
  if s >= 1 then
    -- Arrival: set off the round's engine projectile on the spot for its effects. Its chunk was asked for at
    -- launch; if the map generator hasn't got to it yet, the round waits for it (a few ticks at most) rather than
    -- blocking the game on every chunk anyone has asked for.
    local surface, to = F.surface, F.to
    local chunk = {math.floor(to.x / 32), math.floor(to.y / 32)}
    if not surface.is_chunk_generated(chunk) then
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
  local a, nx, ny = o * 2 * math.pi, 0, 0
  local f = F.k and math.sqrt(math.sin(a) ^ 2 + (F.k * math.cos(a)) ^ 2) or 1 -- foreshortened while it climbs
  local plume = F.shaft and math.min(F.fl, math.max(0, h - F.half)) or F.fl
  local lit = plume > 0.08
  if burning then
    nx, ny = x - math.sin(a) * F.len / 2 * f, y + math.cos(a) * F.len / 2 * f
    if lit then
      local back = F.salvo and 0 or plume
      trail(F, nx - math.sin(a) * back, ny + math.cos(a) * back, tick, vs)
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
  if F.ow ~= o then objs.missile.orientation, objs.missile.y_scale, F.ow = o, f, o end
  vis(F, "missile", true)
  -- The shadow slides east as the round climbs (the sun is in the west) and is lost once it is high up.
  if h < 50 then objs.shadow.target = {sx, sy} end
  vis(F, "shadow", h < 50)
  if s > 0 and not F.so then objs.shadow.orientation, F.so = F.heading, true end
  if burning then
    local back = F.len / 2 * f + plume / 2
    objs.flame.target = {x - math.sin(a) * back, y + math.cos(a) * back}
    if F.fo ~= o then objs.flame.orientation, F.fo = o, o end
    if lit and F.fy ~= plume then
      objs.flame.y_scale, F.fy = plume_scale(F.item, F.len) * plume / F.fl, plume
    end
    vis(F, "flame", lit)
    objs.light.target = {nx, ny}
    vis(F, "light", true)
    if objs.glare then -- (flights from older saves have none)
      objs.glare.target = {nx - math.sin(a) * F.fl * 0.12, ny + math.cos(a) * F.fl * 0.12}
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

local function chunk_of(pos)
  return {math.floor(pos.x / 32), math.floor(pos.y / 32)}
end

-- Any other non-friendly force with radar coverage of the launch site or the impact point is warned.
-- A force notices a launch or impact at pos with radar coverage there, or a powered early-warning radar in range:
-- 600 tiles for the lattice set, 1500 for the phased array.
-- (The radars are kept as they are built, storage.ew: within range = its box comes within range of pos.)
local function detects(force, surface, pos)
  if force.is_chunk_visible(surface, chunk_of(pos)) then return true end
  local si = surface.index
  for unit, r in pairs(storage.ew) do
    if not r.entity.valid then
      storage.ew[unit] = nil
    elseif r.si == si then
      local dx, dy = math.max(r.x1 - pos.x, 0, pos.x - r.x2), math.max(r.y1 - pos.y, 0, pos.y - r.y2)
      if dx * dx + dy * dy <= r.range * r.range and r.entity.force == force and r.entity.energy > 0 then return true end
    end
  end
  return false
end

local AD = {}
function AD.mark_site(force, surface, pos, icon, label, ttl)
  local tag = force.add_chart_tag(surface, {position = pos, icon = icon, text = label})
  if tag then
    storage.tags[#storage.tags + 1] = {tag = tag, expires = game.tick + ttl}
  else -- early warning can see the launch without charting the terrain
    rendering.draw_sprite({sprite = "item/" .. icon.name, surface = surface, target = pos,
      forces = {force}, render_mode = "chart", sprite_width = 8, sprite_height = 8, time_to_live = ttl})
  end
end
local function warn(force, pad, impact, projectile, seconds, item)
  if not settings.global["bmp-launch-alerts"].value then return end
  local surface, icon = pad.surface, {type = "item", name = item}
  -- An ICBM's launch plume and climb are seen from everywhere: every enemy always gets both alerts.
  local always = missiles[item].projectile == "icbm"
  for _, other in pairs(game.forces) do
    if other ~= force and #other.players > 0 and not other.get_friend(force) and not other.get_cease_fire(force) then
      local sees_launch = always or detects(other, surface, pad.position)
      local sees_impact = projectile and projectile.valid and (always or detects(other, surface, impact))
      if sees_launch then
        local msg = {"bmp.alert-launch", gps(pad.position, surface)}
        other.print(msg)
        AD.mark_site(other, surface, pad.position, icon, "Launch site", 3 * 60 * 60)
        for _, player in pairs(other.connected_players) do player.add_custom_alert(pad, icon, msg, true) end
      end
      if sees_impact then
        local msg = {"bmp.alert-incoming", math.ceil(seconds), gps(impact, surface)}
        other.print(msg)
        if not other.is_chunk_charted(surface, chunk_of(impact)) then
          AD.mark_site(other, surface, impact, icon, "Incoming missile", math.ceil(seconds * 60))
        end
        for _, player in pairs(other.connected_players) do
          local marker = surface.create_entity({name = "highlight-box", position = impact, render_player_index = player.index,
            bounding_box = {{impact.x - 0.5, impact.y - 0.5}, {impact.x + 0.5, impact.y + 0.5}},
            time_to_live = math.ceil(seconds * 60)})
          if marker then player.add_custom_alert(marker, icon, msg, true) end
        end
        storage.alarmed = storage.alarmed or {} -- the air raid siren, at most every 10 s (a salvo is one alarm)
        for _, player in pairs(other.connected_players) do
          if (storage.alarmed[player.index] or -600) + 600 <= game.tick then
            storage.alarmed[player.index] = game.tick
            player.play_sound({path = "bmp-alarm-incoming"})
          end
        end
      end
    end
  end
end

-- A heavy missile truck standing up is a big, hot target: enemies that can see the spot (radar coverage or an
-- early-warning radar in range) are told, with a map marker, before it can fire.
local function warn_erected(launcher)
  if not settings.global["bmp-launch-alerts"].value then return end
  local surface, icon = launcher.surface, {type = "item", name = TRUCK_OF[launcher.name]}
  for _, other in pairs(game.forces) do
    if other ~= launcher.force and #other.players > 0 and not other.get_friend(launcher.force)
      and not other.get_cease_fire(launcher.force) and detects(other, surface, launcher.position) then
      local msg = {"bmp.alert-erected", gps(launcher.position, surface)}
      other.print(msg)
      AD.mark_site(other, surface, launcher.position, icon, "Heavy missile launcher", 5 * 60 * 60)
      for _, player in pairs(other.connected_players) do player.add_custom_alert(launcher, icon, msg, true) end
    end
  end
end

-- Station and sensor record telemetry only while their power draw has energy.
local function powered(entity)
  local power = entity.surface.find_entity("bmp-telemetry-power", entity.position)
  return power and power.energy > 0
end

local function station_near(pad)
  for _, station in pairs(pad.surface.find_entities_filtered({name = "bmp-ground-station", force = pad.force,
    position = pad.position, radius = STATION_RANGE})) do
    if powered(station) then return station end
  end
end

function AD.ammo(turret, n)
  local inv = turret.get_inventory(defines.inventory.turret_ammo)
  for i = 1, #inv do
    if inv[i].valid_for_read and inv[i].count >= n then return inv[i] end
  end
end

function AD.chance(t, def, base, quality)
  local level, fired = 0, 0
  if def.learns then
    level = soft(tech_level(t.force, def.learns), 3, INTERCEPTOR_EXTRA)
    fired = (storage.launches[t.force.index] or {})[t.name] or 0
  end
  return math.min(2 * base, 0.9, 1 - roll.failure_chance(base, level, quality, fired, INTERCEPTOR_STEP))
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
local function engages(turret, family)
  local set = storage.ad_targets[turret.unit_number]
  if set and set[family] ~= nil then return set[family] end
  local ignore = airdefense[turret.name].ignore
  return not (ignore and ignore[family])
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
-- there an interceptor met it ~20 tiles out ("why are the ranges of the interceptors so short?"). Returns launch
-- tick, burst tick, burst position (screen), or nothing when it can't catch it before `arrive`.
local LAUNCH_REACH = 2
function AD.meet(f, t, radius, arrive)
  radius = radius * LAUNCH_REACH
  -- not before the threat pitches over (its vertical climb, f.climb): no boost-phase kills over the launcher's own
  -- pad, whose debris fell on it (prerelease item 3: the logic test's pad, 90 tiles from the enemy battery)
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

local launch_interceptor
local function plan_intercepts(f, phase)
  if not (AIR_DEFENSE and f.valid and f.surface.valid and f.force.valid) then return false end
  local here = storage.ad[f.si]
  if not here then return false end
  local m, d = missiles[f.item], math.max(distance(f.from, f.to), 1)
  local evade = not f.salvo and phase ~= "bus" and f.force.technologies["bmp-maneuvering-rv"].researched and MANEUVER or 1
  local sites = {}
  for unit, site in pairs(here) do
    local t, def = site.entity, airdefense[site.name]
    local base, exo = def.chance[m.projectile], site.name == "bmp-exo-battery"
    if not t.valid then
      here[unit], storage.ad_free[unit], storage.ad_targets[unit] = nil, nil, nil
    elseif base and (phase ~= "bus" or exo) and (phase ~= "rv" or not exo)
      and distance(t.position, f.to) <= def.radius and engages(t, m.projectile) and f.force.is_enemy(t.force)
      and (not def.energy or t.energy >= def.energy) then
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
        local stack = AD.ammo(t, def.ammo)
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
    if i > MAX_ENGAGERS then break end
    local t, stack = s.turret, s.stack
    local def = airdefense[t.name]
    if stack.count == def.ammo then stack.clear() else stack.count = stack.count - def.ammo end
    local bookings = storage.ad_free[s.unit] or {}
    bookings[#bookings + 1], storage.ad_free[s.unit] = s.at, bookings
    if def.energy then t.energy = t.energy - def.energy end
    if def.learns then bump(t.force, t.name) end
    local hit = math.random() >= 1 - s.chance
    local ev = {tick = s.at, turret = t, name = t.name, defender = t.force, attacker = f.force, projectile = f,
      family = m.projectile, burst = s.burst, hit = hit, item = f.item, salvo = f.salvo, launched = false}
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

local hear -- defined further down
-- Each battery's canister mouth: height on screen and distance out along the line of fire (tiles), from the models
-- (tools/drafts/battery-variants, interceptor-battery: cradle height and elevation; a height of z draws 0.71 z up).
local COVER_MOUTH = {interceptor = {2.1, 0.9}, ["counter-rocket"] = {2.0, 0.6}, sling = {2.3, 0.85},
  ["high-altitude"] = {2.6, 0.95}, exo = {2.7, 0.85}}
function launch_interceptor(ev, tick)
  local t = ev.turret
  ev.launched = false
  if not (t.valid and ev.projectile.valid) then return end
  aim(t, ev.burst)
  -- It leaves its canister in a burst of smoke.
  local heavy = t.name == "bmp-high-altitude-battery" or t.name == "bmp-exo-battery"
  t.surface.play_sound({path = heavy and "bmp-interceptor-launch-heavy" or "bmp-interceptor-launch", position = t.position})
  rendering.draw_light({sprite = "utility/light_medium", target = {t.position.x, t.position.y - 2}, surface = t.surface,
    scale = 3, intensity = 0.9, color = {1, 0.8, 0.5}, time_to_live = 10})
  launch_cloud("interceptor", nil, t.surface, t.position, heavy and 0.17 or 0.12) -- (the heavy batteries' a little bigger)
  -- its front cover blown off, tumbling away down the line of fire (bmp-cover-<kind>, entities.lua)
  local kind = t.name:match("^bmp%-(.+)%-battery$")
  local mouth = COVER_MOUTH[kind]
  if mouth then t.surface.play_sound({path = "bmp-cover-pop", position = t.position}) end
  if mouth and prototypes.particle["bmp-cover-" .. kind] then
    local dx, dy = ev.burst.x - t.position.x, ev.burst.y - t.position.y
    local d = math.max(math.sqrt(dx * dx + dy * dy), 0.01)
    dx, dy = dx / d, dy / d
    t.surface.create_particle({name = "bmp-cover-" .. kind,
      position = {t.position.x + dx * mouth[2], t.position.y + dy * mouth[2]}, height = mouth[1],
      movement = {dx * 0.05 + (math.random() - 0.5) * 0.03, dy * 0.05 + (math.random() - 0.5) * 0.03},
      vertical_speed = 0.06 + math.random() * 0.04, frame_speed = 0.5 + math.random() * 0.5})
  end
  local fly = "bmp-fly-" .. (airdefense[t.name].interceptor or "")
  local duration, target = math.max(1, ev.tick - tick), ev.burst
  if not ev.hit then -- keep its course past the crossing; the projectile puffs at its own destination
    local extra = 45 / duration
    target = {x = target.x + (target.x - t.position.x) * extra, y = target.y + (target.y - t.position.y) * extra}
  end
  ev.launched = t.surface.create_entity({name = exists(fly) and fly or "bmp-interceptor", position = t.position,
    target = target, force = t.force, source = t, speed = math.max(0.001, distance(t.position, ev.burst) / duration)}) ~= nil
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
local DEBRIS = {srbm = {"bmp-falling-debris", 5, "big-explosion"}, rocket = {"bmp-burning-debris", 1, "medium-explosion"}}
local function resolve(ev)
  local p = ev.projectile
  if not p.valid then return end
  if airdefense[ev.name].interceptor then
    if ev.launched == false then return end
  elseif not ev.turret.valid then return end
  local pos = p.pos or ev.burst
  shoot(ev, pos)
  if airdefense[ev.name].learns and ev.turret.valid then
    local station = station_near(ev.turret)
    if station then give(station, "bmp-guidance-telemetry", ev.hit and 1 or 2) end
  end
  if not (ev.hit and p.valid) then return end
  local surface = p.surface
  if p.volley then p.volley.down = (p.volley.down or 0) + 1 end
  for _, rv in pairs(ev.bus or {p}) do
    if rv.valid then kill_flight(rv) end -- a MIRV bus takes all its RVs with it
  end
  local d = DEBRIS[ev.family] or DEBRIS.srbm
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

-- Leaking propellant catches fire on the pad; the missile is scrapped.
local function leak(pad)
  local surface, pos = pad.surface, pad.position
  surface.create_entity({name = "explosion", position = pos})
  for _ = 1, 6 do
    surface.create_entity({name = "fire-flame", position = {pos.x + math.random(-3, 3), pos.y + math.random(-3, 3)}})
  end
  spawn_wreck(surface, pos)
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
function hear(surface_index, pos, charge, air)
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
local SLICES = 29 -- an ICBM is drawn in slices so it can rise out of the shaft piece by piece (entities.lua SILO_SLICES)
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
local function ease(x) x = math.max(0, math.min(1, x)) return x * x * (3 - 2 * x) end
-- ===== Truck launch animations (tools/blender/render.py truck_anims) =====
-- A deployed truck's body: its sheet holds `frame_count` deploy steps a heading (heading * steps + step; the first
-- = as driven, the last = deployed), shown by p.ext (0 folded .. 1 deployed). A rocket truck's turning part
-- (trucks.lua rack) is its own sheet, bmp-<kind>-rack: compass direction * states + state, where state = elevation
-- (several: 0 travel, 1 rest, then up for range; the Grad and Fajr have one) plus the elevations again once the
-- Quake's rocket has gone. p.rack is its pose now; it steps toward p.aim (a salvo's bearing and elevation) or back
-- to rest.
local function compass(o, n) return math.floor(o * n + 0.5) % n end
-- Deployment retains its 32 gameplay headings. A driving car can draw intermediate headings.
local function snap_heading(launcher, heading)
  local B = SPR[launcher]
  if not B then return heading end
  local headings = B.overlay and math.min(32, B.direction_count) or B.direction_count
  return compass(heading, headings) / headings
end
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
    -- One layer up, like the missile trucks' erectors, so something standing right in front of the truck
    -- can be overdrawn by the rack; exact occlusion needs per-heading rack sprites sorted with the body.
    p.rackobj = rendering.draw_animation({animation = anim, target = {entity = e, offset = r.off}, surface = e.surface,
      animation_speed = 0, render_layer = L_UNDER})
    r.anim, r.frame = anim, nil
  end
  if r.anim ~= anim then p.rackobj.animation, r.anim = anim, anim end
  if r.frame ~= frame then p.rackobj.animation_offset, r.frame = frame, frame end
  if kicked then p.rackobj.target = {entity = e, offset = r.off} end
end

-- Where a salvo points the rack: the target's bearing (the Quake's fixed rail: the truck's heading) and, where it
-- has elevations (the Quake), one for the range: 15 deg at the round's minimum up to 55 at its maximum.
local function aim_of(p, item, target)
  local e = p.entity
  local R, RS = truck_def(e.name).rack, rack_sheet(e)
  if not (R and RS) then return nil end
  local n = RS.direction_count
  local min, max = round_range(item, launchables[item].warhead, e.force)
  local f = math.max(0, math.min(1, (distance(e.position, target) - min) / math.max(1, max - min)))
  return {az = compass(R.arc < 90 and (p.heading or 0.25) or bearing(e.position, target), n),
    el = #R.elevs > 1 and 1 + math.floor(f * (#R.elevs - 2) + 0.5) or 0, left = missiles[item].salvo}
end
local function on_target(p)
  local r = p.rack
  return not (r and p.aim) or (r.az == p.aim.az and r.el == p.aim.el)
end
-- Where a rocket leaves the rack as it stands: the tube mouths (ground point, height) and the rack's bearing, in
-- radians; and the pivot's ground point, for the backblast.
local function muzzle_of(p, R)
  local e, r, RS = p.entity, p.rack, rack_sheet(p.entity)
  local h = (p.heading or 0.25) * 2 * math.pi
  local az = r and r.az / RS.direction_count * 2 * math.pi or h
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
    -- on this 10-tick round: at 6 steps a second the swing looked jittery (players' report, 2026-11-30).
    storage.posing[e.unit_number] = (g > 0.15 and g < 0.95) or nil
    prep_pose(p, look, g)
  else
    clear_vis(p)
  end
end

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
  local outcome, failed = roll.roll(m, lv, quality, n, math.random)
  if outcome == "dud" and warheads[warhead].kind == "kinetic" then outcome, failed = "success", nil end -- no fuze to fail
  if held and math.random() < roll.held_penalty(held) then
    outcome, failed = math.random() < 0.3 and "pad-explosion" or "leak", "propulsion"
  end
  local plan = {item = item, warhead = warhead, outcome = outcome, failed = failed, target = target}
  plan.on_pad = outcome == "leak" or outcome == "fizzle" or outcome == "pad-explosion"
  if not plan.on_pad then
    plan.impact, plan.kind = roll.impact(pad.position, target, outcome,
      lv.guidance + lv.rv + REFINE * tech_level(force, "bmp-guidance-refinement-"), math.random, m.cep, m.spread)
  end
  return plan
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

local function launch(c, target)
  local p = c.pad
  local pad, item, warhead, quality = p.entity, p.ready.item, p.ready.warhead, p.ready.quality
  local held = p.ready.fueled and (game.tick - p.ready.fueled) / 3600
  local m = missiles[item]

  -- Rocket salvos ripple out over several seconds; on_tick fires them.
  if m.salvo then
    p.ready, p.finished, pad.disabled_by_script = nil, pad.products_finished, false
    update_overlay(p)
    p.aim = aim_of(p, item, target) -- the rack turns and raises first (on_tick waits for it)
    storage.salvos[#storage.salvos + 1] = {pad = pad, surface = pad.surface, force = pad.force, item = item, quality = quality, target = target,
      alerted = false, left = m.salvo, total = m.salvo, interval = m.salvo_seconds * 60 / m.salvo, next = game.tick, ok = 0,
      aiming = p.aim ~= nil}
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

-- Salvo finished (or the launcher was lost). Unguided rockets teach very little about missiles:
-- at most one telemetry item per salvo, one time in four.
local function finish_salvo(s, reporting)
  if not reporting then
    local p = s.pad.valid and storage.pads[s.pad.unit_number]
    if p then p.aim = nil end -- the rack goes back to rest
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
  s.force.print({"bmp.salvo-report", {"item-name." .. s.item}, s.ok, fired, s.total,
    (s.down or 0) > 0 and {"bmp.salvo-intercepted", s.down} or "",
    where, s.telemetry})
end

local pad_tick -- the launchers' share of each tick (further down)
script.on_event(defines.events.on_tick, function(e)
  local launching = storage.launching
  for i = #launching, 1, -1 do
    if advance(launching[i], e.tick) then table.remove(launching, i) end
  end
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
  local flights = storage.flights
  if flights[1] or storage.trails[1] then
    local vs = views(e.tick)
    for i = #flights, 1, -1 do
      if update_flight(flights[i], e.tick, vs) then table.remove(flights, i) end
    end
    if storage.trails[1] then backfill(e.tick, vs) end
  end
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
  for unit, c in pairs(storage.ciws) do
    local t = c.turret
    if not t.valid then
      storage.ciws[unit] = nil
    elseif e.tick - c.last > 60 then -- a second after the last engagement the barrels run down
      t.surface.play_sound({path = "bmp-ciws-spindown", position = t.position})
      storage.ciws[unit] = nil
    elseif e.tick >= c.loop then
      t.surface.play_sound({path = "bmp-ciws-loop-" .. (c.k or 1), position = t.position})
      c.loop = c.loop + (c.period or 117)
    end
  end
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
      if p and p.aim then p.aim.left = s.left end
      if s.left == 0 then
        finish_salvo(s)
        table.remove(salvos, i)
      end
    end
  end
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
  pad_tick(e.tick)
end)

-- Returns the outcome, or nil plus a locale error.
local function strike(surface, force, target, opts)
  local c, err = find_pad(surface, force, target, opts or {})
  if not c then return nil, err end
  return launch(c, target)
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

local function update_gui(player)
  if player.gui.left.bmp_remote then player.gui.left.bmp_remote.destroy() end
  storage.labels[player.index] = nil
  clear_renders(player.index)
  local stack = player.cursor_stack
  if not (stack and stack.valid_for_read and stack.name == "bmp-missile-remote") then return end

  local st = player_state(player.index)
  local linked = 0
  for k, pad in pairs(st.pads) do
    if pad.valid then linked = linked + 1 else st.pads[k] = nil end
  end
  local pads = pads_for(player.surface, player.force, st.pads)

  -- One list: the rounds your launchers actually hold or are preparing (missile + its warhead), with counts. The
  -- choice sticks until changed, even when none are ready right now (it shows 0 ready).
  local rounds, preparing = {}, 0
  local function tally(key, item, warhead, ready)
    rounds[key] = rounds[key] or {item = item, warhead = warhead, ready = 0, prep = 0}
    if ready then rounds[key].ready = rounds[key].ready + 1 elseif ready == false then rounds[key].prep = rounds[key].prep + 1 end
  end
  local entries = {}
  for _, p in pairs(pads) do
    local item, warhead = loaded(p)
    if not p.ready then preparing = preparing + 1 end
    if item then
      local key = round_key(item, warhead)
      tally(key, item, warhead, p.ready ~= nil)
      if matches(st, item, warhead) then
        local min, max = round_range(item, warhead, player.force)
        entries[#entries + 1] = {p = p, pos = p.entity.position, min = min, max = max, item = item, warhead = warhead,
          a = p.ready and 1 or 0.35}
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
      "  [color=0.7,0.7,0.7]", {"bmp.gui-count", r.ready, r.prep}, ", ", {"bmp.tt-range-value", min, max}, "[/color]"}
    if k == st.round then index = #items end
  end

  -- Range rings for every launcher that would fire the choice, in the world and on the map. Launchers with the same
  -- reach are merged (only the outer edge of their combined coverage), each reach gets its own colour so short-range
  -- rockets stay visible next to MRBMs, and only a single chosen launcher gets the tinted fill. Ready launchers are
  -- bright, those in prep faint. One small label per launcher shows its round and status, refreshed every second.
  local PALETTE = {{1, 0.3, 0.1}, {0.2, 0.8, 1}, {1, 0.85, 0.2}, {0.9, 0.35, 1}, {0.4, 1, 0.4}, {1, 1, 1}}
  local groups, hues = {}, {}
  for _, en in pairs(entries) do
    local g = en.min .. ":" .. en.max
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
        if st.round and #entries == 1 and not whole_map then
          draw("circle", {color = {0.25 * a, 0.06 * a, 0.02 * a, 0.12 * a}, radius = en.max, filled = true, target = en.pos})
          draw("circle", {color = {0.2 * a, 0.18 * a, 0.02 * a, 0.2 * a}, radius = en.min, filled = true, target = en.pos})
        end
        local edges = {{en.min, {hue[1] * 0.6 * a, hue[2] * 0.6 * a, hue[3] * 0.6 * a, 0.7 * a}, chart and 2 or 5, "min"}}
        if not whole_map then
          table.insert(edges, 1, {en.max, {hue[1] * 0.9 * a, hue[2] * 0.9 * a, hue[3] * 0.9 * a, 0.9 * a}, chart and 3 or 8, "max"})
        end
        for _, edge in pairs(edges) do
          local r, color, width, segs = edge[1], edge[2], edge[3], shapes[h][i][edge[4]]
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
  update_labels(player.index)

  local frame = player.gui.left.add({type = "frame", name = "bmp_remote", direction = "vertical", caption = {"bmp.gui-title"}})
  frame.add({type = "drop-down", name = "bmp_round", items = items, selected_index = index,
    tags = {keys = keys, rounds = rounds}})
  frame.add({type = "label", caption = linked > 0 and {"bmp.gui-linked", linked} or {"bmp.gui-any-pad"}})
  if preparing > 0 then frame.add({type = "label", caption = {"bmp.gui-preparing", preparing}}) end
  frame.add({type = "label", caption = {"bmp.gui-hint"}})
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

remote.add_interface("bmp", {
  strike = function(surface, force, target, opts)
    return strike(game.get_surface(surface), game.forces[force], target, opts)
  end,
  ready = function(unit_number)
    local p = storage.pads[unit_number]
    return p and p.ready and p.ready.item
  end,
  pad_state = function(unit_number) -- for tests: a launcher's deploy extent, rack pose and aim
    local p = storage.pads[unit_number]
    return p and {ext = p.ext, rack = p.rack and {p.rack.az, p.rack.el}, aim = p.aim and {p.aim.az, p.aim.el, p.aim.left},
      heading = p.heading, moving = storage.transitions[unit_number] and storage.transitions[unit_number].dir}
  end,
  detects = function(force, surface, pos) return detects(game.forces[force], game.get_surface(surface), pos) end,
  -- Flights nobody's view reaches aren't drawn (see "Seen or not"); game.take_screenshot is no player's view, so a
  -- test that photographs flights turns that off.
  set_culling = function(on) storage.cull_off = not on or nil end,
})

-- Opening the map swaps controllers, so re-check what the player holds afterwards too.
script.on_event({defines.events.on_player_cursor_stack_changed, defines.events.on_player_controller_changed,
  defines.events.on_player_joined_game}, function(e)
  update_gui(game.get_player(e.player_index))
end)

script.on_event(defines.events.on_gui_selection_state_changed, function(e)
  if e.element.name ~= "bmp_round" then return end
  local st, tags = player_state(e.player_index), e.element.tags
  st.round = tags.keys[e.element.selected_index - 1]
  local r = st.round and tags.rounds[st.round]
  st.chosen = r and {item = r.item, warhead = r.warhead} -- kept so the choice survives its last round firing
  update_gui(game.get_player(e.player_index))
end)

script.on_event(defines.events.on_player_alt_selected_area, function(e)
  if e.item ~= "bmp-missile-remote" then return end
  local player = game.get_player(e.player_index)
  local st = player_state(e.player_index)
  st.pads = {}
  for _, pad in pairs(e.entities) do st.pads[pad.unit_number] = pad end
  player.create_local_flying_text({create_at_cursor = true,
    text = next(st.pads) and {"bmp.gui-linked", table_size(st.pads)} or {"bmp.gui-any-pad"}})
  update_gui(player)
end)

script.on_event(defines.events.on_player_selected_area, function(e)
  if e.item ~= "bmp-missile-remote" then return end
  local a = e.area
  local player = game.get_player(e.player_index)
  local target = {x = (a.left_top.x + a.right_bottom.x) / 2, y = (a.left_top.y + a.right_bottom.y) / 2}
  if not player.force.is_chunk_charted(e.surface, {math.floor(target.x / 32), math.floor(target.y / 32)}) then
    return player.print({"bmp.target-uncharted"})
  end
  local outcome, err = strike(e.surface, player.force, target, player_state(e.player_index))
  if not outcome then player.print(err) end
  refresh_remote_users()
end)

do
local TAKES = {} -- how many takes each blast (kind, class) has: prototypes don't change during a game

-- Blast walls (bmp-blast-wall, and bmp-blast-door while shut): what stands within SHIELD_REACH tiles behind one, as seen
-- from one of the mod's blasts, takes SHIELD less of its explosion and physical damage. One wall is as good as several;
-- walls don't shield each other, and a blast that wrecks buildings outright wrecks them too (prototypes/entities.lua).
-- Each blast's trigger comes before its damage (prototypes/entities.lua explosion()), so the health of everything
-- shielded is noted first and every hit on it this tick is taken down by SHIELD. Vanilla's explosions aren't shielded.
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
function AD.drop_hull(p)
  if p and p.hull_unit then
    storage.hulls[p.hull_unit] = nil
    if p.hull.valid then p.hull.destroy() end
    p.hull, p.hull_unit = nil, nil
  end
end

-- One damage handler for both: the shield, and a deployed truck's hull passing what hits it on to its launcher (the
-- launcher itself is out of reach of damage: add_hull below).
-- Simplification: everything that hits a shielded entity this tick is shielded, even a second blast from its open side
local DAMAGED = {{filter = "damage-type", type = "explosion"}, {filter = "damage-type", type = "physical"}}
for name in pairs(trucks) do DAMAGED[#DAMAGED + 1] = {filter = "name", name = name .. "-hull"} end
script.on_event(defines.events.on_entity_damaged, function(ev)
  local e, amount = ev.entity, ev.final_damage_amount
  local u = e.unit_number
  local h = shielded.tick == ev.tick and u and shielded[u]
  if h then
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
      AD.drop_hull(p)
    end
  end
end, DAMAGED)

script.on_event(defines.events.on_script_trigger_effect, function(e)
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
end)
end

local build_filter = {}
for _, n in pairs(TRACKED) do build_filter[#build_filter + 1] = {filter = "name", name = n} end
build_filter[#build_filter + 1] = {filter = "name", name = "bmp-blast-door"}
for _, ev in pairs({"on_built_entity", "on_robot_built_entity", "on_space_platform_built_entity",
  "script_raised_built", "script_raised_revive"}) do
  script.on_event(defines.events[ev], function(e)
    if e.entity.name == "bmp-blast-door" then door_art.built(e.entity) else register(e.entity) end
  end, build_filter)
end
script.on_event(defines.events.on_player_rotated_entity, function(e) door_art.built(e.entity) end)

-- A deployed truck's body: an invisible vehicle on its heading (prototype <truck>-hull) that blocks like the truck
-- and is what the player points at. The launcher itself is out of reach of damage: hits on the hull are its.
local function add_hull(p)
  local e = p.entity
  local hull = e.surface.create_entity({name = TRUCK_OF[e.name] .. "-hull", position = e.position, force = e.force, quality = e.quality})
  if not (hull and hull.valid) then return false end
  hull.orientation, hull.health, e.destructible = p.heading or 0.25, e.health, false
  p.hull, p.hull_unit, storage.hulls[hull.unit_number] = hull, hull.unit_number, e
  return true
end

-- (hits on a hull: the on_entity_damaged handler with the blast walls' shield, above)

-- Iterate occupied slots without flattening item tags, durability or nested inventories.
local function stacks_of(inv)
  local i = 0
  return function()
    while inv and i < #inv do
      i = i + 1
      if inv[i].valid_for_read then return i, inv[i] end
    end
  end
end

function AD.clear_truck_stores(unit)
  if storage.cargo[unit] then storage.cargo[unit].destroy() end
  if storage.fuel[unit] then storage.fuel[unit].destroy() end
  storage.cargo[unit], storage.fuel[unit] = nil, nil
end

-- The source may be a live stack. Keep its metadata when only part of it fits.
function AD.move_stack(stack, dest)
  local n = dest.insert(stack)
  if n > 0 then stack.count = stack.count - n end
  return n
end

-- Mining a pad or rocket truck gives back what's erected or loaded, plus a deployed truck's cargo.
local function ready_count(item)
  return missiles[launchables[item].missile].salvo or 1
end
for _, ev in pairs({"on_pre_player_mined_item", "on_robot_pre_mined", "on_space_platform_pre_mined"}) do
  script.on_event(defines.events[ev], function(e)
    local p = storage.pads[e.entity.unit_number]
    if p then AD.finish_prep(p, e.entity, e.tick) end
  end, MINED)
end
for _, ev in pairs({"on_player_mined_entity", "on_robot_mined_entity", "on_space_platform_mined_entity"}) do
  script.on_event(defines.events[ev], function(e)
    local unit = e.entity.unit_number
    local p = storage.pads[unit] or storage.trucks[unit]
    if p and p.ready then
      local function refund(name, count, quality)
        local stack = {name = name, count = count, quality = quality}
        stack.count = count - e.buffer.insert(stack)
        if stack.count > 0 then e.entity.surface.spill_item_stack({position = e.entity.position, stack = stack}) end
      end
      refund(p.ready.item, ready_count(p.ready.item), p.ready.quality_name)
      if not missiles[p.ready.item].builtin then refund(p.ready.warhead, 1, p.ready.warhead_quality) end
    end
    for _, stores in ipairs({storage.cargo, storage.fuel}) do
      for _, stack in stacks_of(stores[unit]) do
        AD.move_stack(stack, e.buffer)
        if stack.valid_for_read then
          e.entity.surface.spill_item_stack({position = e.entity.position, stack = stack})
        end
      end
    end
    AD.clear_truck_stores(unit)
    AD.drop_hull(storage.pads[unit])
    storage.trucks[unit], storage.transitions[unit] = nil, nil
  end, MINED)
end

-- Rocket trucks: deploy (car -> stationary launcher) and stow (back), each taking the truck's deploy time.
-- The chosen reload (heavy truck: 12 heavy or 4 siege rockets) and a loaded salvo ride along.
local function complete_deploy(truck)
  local surface, pos, force, quality = truck.surface, truck.position, truck.force, truck.quality
  local unit, name = truck.unit_number, trucks[truck.name].launcher
  local heading = snap_heading(name, truck.orientation)
  -- Check both new footprints while ignoring the truck being replaced.
  local function clear(proto, orientation)
    local box, mask = proto.collision_box, proto.collision_mask.layers
    local area = {left_top = {pos.x + box.left_top.x, pos.y + box.left_top.y},
      right_bottom = {pos.x + box.right_bottom.x, pos.y + box.right_bottom.y}, orientation = orientation}
    if surface.count_tiles_filtered({area = area, collision_mask = mask, limit = 1}) > 0 then return false end
    for _, e in pairs(surface.find_entities_filtered({area = area, collision_mask = mask})) do
      if e ~= truck then return false end
    end
    return true
  end
  if not clear(prototypes.entity[name], 0) or not clear(prototypes.entity[truck.name .. "-hull"], heading) then return end
  local state, health = storage.trucks[unit], truck.get_health_ratio()
  local launcher = surface.create_entity({name = name, position = pos, force = force, quality = quality,
    recipe = state and state.recipe, raise_built = true})
  if not (launcher and launcher.valid) then return end
  local p = storage.pads[launcher.unit_number]
  if not (truck.valid and p) then launcher.destroy() return end
  if state and state.recipe and state.recipe_quality ~= "normal" then
    launcher.set_recipe(state.recipe, state.recipe_quality)
  end
  launcher.health = launcher.max_health * health
  p.heading = heading
  if not add_hull(p) then launcher.destroy() return end
  local trunk, tank = truck.get_inventory(defines.inventory.car_trunk), truck.get_inventory(defines.inventory.fuel)
  local cargo, fuel = game.create_inventory(#trunk), game.create_inventory(#tank)
  for i, stack in stacks_of(trunk) do
    if LOADS[name][stack.name] then AD.move_stack(stack, launcher) end
    if stack.valid_for_read then cargo[i].swap_stack(stack) end
  end
  for i, stack in stacks_of(tank) do fuel[i].swap_stack(stack) end
  storage.cargo[launcher.unit_number], storage.fuel[launcher.unit_number] = cargo, fuel
  if state and state.ready then p.ready, launcher.disabled_by_script = state.ready, true end
  if truck.get_driver() then truck.set_driver(nil) end
  if truck.get_passenger() then truck.set_passenger(nil) end
  storage.trucks[unit] = nil
  truck.destroy()
  return launcher, p
end

local function complete_stow(launcher)
  local surface, pos, unit = launcher.surface, launcher.position, launcher.unit_number
  local p, name = storage.pads[unit], TRUCK_OF[launcher.name]
  local truck = surface.create_entity({name = name, position = pos, force = launcher.force,
    quality = launcher.quality, raise_built = true})
  if not (truck and truck.valid) then
    p.ext, launcher.disabled_by_script = 1, p.ready ~= nil
    return
  end
  if p.heading then truck.orientation = p.heading end
  truck.health = truck.max_health * launcher.get_health_ratio()
  local tank, trunk = truck.get_inventory(defines.inventory.fuel), truck.get_inventory(defines.inventory.car_trunk)
  local function pack(inv, primary, secondary)
    for _, stack in stacks_of(inv) do
      AD.move_stack(stack, primary)
      if stack.valid_for_read and secondary then AD.move_stack(stack, secondary) end
      if stack.valid_for_read then surface.spill_item_stack({position = pos, stack = stack}) end
    end
  end
  AD.finish_prep(p, launcher, game.tick)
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
  storage.trucks[truck.unit_number] = {ready = p.ready, recipe = recipe and recipe.name, recipe_quality = quality and quality.name}
  script.register_on_object_destroyed(truck)
  AD.drop_hull(p)
  AD.clear_truck_stores(unit)
  storage.pads[unit] = nil
  launcher.destroy()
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
  if hand and hand.valid_for_read and AD.move_stack(hand, inv) == 0 then player.print(full) end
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

function AD.refresh(frame, entity)
  local def = airdefense[entity.name]
  local stack = AD.ammo(entity, def.ammo)
  for family, base in pairs(def.chance) do
    local chance = AD.chance(entity, def, base, stack and stack.quality.level or 0)
    local caption = {"bmp.ad-target", {"bmp.family-" .. family}, math.floor(chance * 100 + 0.5)}
    if family == "srbm" or family == "mrbm" or family == "icbm" then
      caption[1], caption[4] = "bmp.ad-target-rv", math.floor(chance * MANEUVER * 100 + 0.5)
    end
    frame["bmp_ad_" .. family].caption = caption
  end
end

-- Air-defense panel beside the turret window: tick which projectiles to engage, with the loaded ammunition's kill chance.
local function ad_gui(player, entity)
  if player.gui.relative.bmp_ad then player.gui.relative.bmp_ad.destroy() end
  if not (entity and entity.valid and airdefense[entity.name]) then return end
  local frame = player.gui.relative.add({type = "frame", name = "bmp_ad", direction = "vertical", caption = {"bmp.ad-title"},
    anchor = {gui = defines.relative_gui_type.turret_gui, position = defines.relative_gui_position.right, name = entity.name}})
  local def = airdefense[entity.name]
  for _, fam in ipairs(FAMILIES) do
    if def.chance[fam] then
      frame.add({type = "checkbox", name = "bmp_ad_" .. fam, state = engages(entity, fam), tags = {family = fam}})
    end
  end
  AD.refresh(frame, entity)
  frame.add({type = "label", caption = {"bmp.ad-hint"}})
end

script.on_event(defines.events.on_gui_opened, function(e)
  local player = game.get_player(e.player_index)
  local launcher = e.entity and storage.hulls[e.entity.unit_number]
  if launcher then -- a deployed truck's body opens its launcher
    if launcher.valid then player.opened = launcher end
    return
  end
  truck_gui(player, e.entity)
  ad_gui(player, e.entity)
end)

script.on_event(defines.events.on_gui_checked_state_changed, function(e)
  local family = e.element.tags.family
  local entity = game.get_player(e.player_index).opened
  if family and entity and entity.valid and entity.object_name == "LuaEntity" and airdefense[entity.name] then
    set_target(entity, family, e.element.state)
  end
end)

script.on_event(defines.events.on_entity_settings_pasted, function(e)
  if airdefense[e.source.name] and e.destination.name == e.source.name then
    local set = storage.ad_targets[e.source.unit_number]
    storage.ad_targets[e.destination.unit_number] = set and table.deepcopy(set) or nil
  end
end)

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
  if p and (p.launching or p.aim) then return {"bmp.truck-busy"} end -- not while a missile lifts off or a salvo fires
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

script.on_event(defines.events.on_gui_click, function(e)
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
    if stack and stack.valid_for_read then AD.move_stack(stack, player) end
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
end)

remote.add_interface("bmp-trucks", {
  toggle = function(entity) return start_transition(entity) end,
  load_fuel = function(player_index) -- for tests: the "Load fuel from hand" button on the opened deployed truck
    local player = game.get_player(player_index)
    local entity = player.opened
    if entity and entity.valid and entity.object_name == "LuaEntity" and TRUCK_OF[entity.name] then
      fuel_from_hand(player, entity)
      truck_gui(player, entity)
    end
  end,
})

do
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
-- Inserters can't fill module slots, so a launcher waiting for a warhead takes one from any inserter stuck trying
-- to drop a warhead into it. (The inserters around it are looked up once a second, p.ins.)
local function warhead_from_inserters(p, e, item, tick)
  local b = p.box or e.selection_box
  p.box = b
  if not p.ins or tick >= p.ins_at then
    p.ins, p.ins_at = e.surface.find_entities_filtered({type = "inserter", force = e.force,
      area = {{b.left_top.x - 3, b.left_top.y - 3}, {b.right_bottom.x + 3, b.right_bottom.y + 3}}}), tick + 60
  end
  local function accepts(ins, stack)
    if not (warheads[stack.name] and fits(item, stack.name)) then return false end
    if not ins.use_filters then return true end
    local allow = ins.inserter_filter_mode == "whitelist"
    for i = 1, ins.filter_slot_count do
      local f = ins.get_filter(i)
      if type(f) == "string" then f = {name = f, quality = "normal"} end
      if f and (not f.name or f.name == stack.name) then
        if not f.quality then return allow end
        local a, b, op = stack.quality.level, prototypes.quality[f.quality].level, f.comparator or "="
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
    local d = usable and ins.active and (not ins.prototype.electric_energy_source_prototype or ins.energy > 0)
      and ins.drop_position
    if d and d.x >= b.left_top.x and d.x <= b.right_bottom.x and d.y >= b.left_top.y and d.y <= b.right_bottom.y then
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

-- p.fed: nothing went in last time (the launcher is full) and neither the cargo nor the chosen round has changed
-- since: try again a second later. (Prep can't use the room before the round in prep has fired anyway.)
local function feed_from_cargo(p, unit, tick)
  local e = p.entity
  local cargo = storage.cargo[unit]
  if not cargo then cargo = game.create_inventory(truck_def(e.name).slots) storage.cargo[unit] = cargo end
  local out = e.get_inventory(defines.inventory.crafter_output)
  if out and not out.is_empty() then
    for _, stack in stacks_of(out) do
      AD.move_stack(stack, cargo)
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
      if AD.move_stack(stack, slot or e) > 0 then moved = true end
    end
  end
  p.fed = not moved and {at = tick + 60, item = p.item} or nil
end

script.on_event(defines.events.on_gui_closed, function(e)
  if e.entity and e.entity.valid and FILTERS[e.entity.name] then apply_filters(e.entity) end
end)

-- Launch prep: a finished craft means one missile erected; the pad pauses until it fires. Returns true when one
-- became ready.
-- Polled, so readiness lags completion by up to 10 ticks
local ROUND = {} -- prep recipe -> the round it loads (round_of), or false
function AD.finish_prep(p, e, tick)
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
  local leaked = warhead and m.liquid and math.random() < roll.prep_leak(m.base.propulsion,
    levels(e.force).propulsion, quality, storage.launches[e.force.index] and storage.launches[e.force.index][missile] or 0)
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

local function prep(p, e, unit, tick)
  if AD.finish_prep(p, e, tick) then return true end
  if TRUCK_OF[p.name] then feed_from_cargo(p, unit, tick) end
  local recipe, quality = e.get_recipe()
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
  if needs and not w then
    warhead_from_inserters(p, e, p.item, tick)
    w = slot_warhead(e)
  end
  local hold = needs and not (w and fits(p.item, w)) or false
  if e.disabled_by_script ~= hold then e.disabled_by_script = hold end
  -- Resolve this craft before reading a possibly different recipe on the next poll.
  p.crafting_item = e.is_crafting() and p.item or nil
  if p.crafting_item then p.crafting_quality, p.crafting_quality_name = p.quality, p.quality_name end
  return false
end

-- Each launcher is looked after every 10 ticks, a tenth of them each tick (storage.pad_ticks by unit_number % 10):
-- prep, its pose, the hull's health, and once a second (unit_number % 60) its alt-mode overlay.
function pad_tick(tick)
  local bucket, changed = storage.pad_ticks[tick % 10], false
  for unit in pairs(bucket) do
    local p = storage.pads[unit]
    local e = p and p.entity
    if not p then
      bucket[unit] = nil
    elseif not e.valid then -- destroyed (mining is handled when it happens): its hull and what it held go with it
      AD.drop_hull(p)
      AD.clear_truck_stores(unit)
      storage.pads[unit], bucket[unit] = nil, nil
    else
      if not p.ready and not p.launching and not storage.transitions[unit] and prep(p, e, unit, tick) then changed = true end
      show(p)
      if p.hull and not p.hull.valid then
        AD.drop_hull(p)
        e.destructible = true
      elseif p.hull and p.hull.health ~= e.health then -- a repair to either counts for both
        local h = math.max(p.hull.health, e.health)
        p.hull.health, e.health = h, h
      end
      if tick % 60 == unit % 60 then update_overlay(p) end
    end
  end
  if changed or (storage.remote_dirty and tick - storage.remote_at >= 60) then refresh_remote_users() end
end

script.on_nth_tick(10, update_transitions)
end


-- The workshop's cycle (8 phases: the crane runs in, the arm swings over, it welds, the arc goes out and the seam
-- cools), drawn over the building at rest a step every 0.2 s while it works, its sound started with each crane run.
-- The engine plays the steps (bmp-workshop-body's frame_sequence, prototypes/entities.lua SHOP_STEPS): the animation
-- is started so its first step falls on the tick the run starts, and the script only starts and stops it and plays
-- the sound at the top of each cycle.
do
local SHOP_CYCLE, SHOP_STEP = 35, 12 -- steps in a cycle (the sum of SHOP_STEPS), ticks a step
script.on_nth_tick(SHOP_STEP, function(ev)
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
end)
end

-- Warheads cook off: a destroyed warhead plant, chest, wagon or vehicle sets off the warheads and bomblets in it (a
-- plant its loose explosives and the craft in progress too), with the warheads' own effects: the HE as one blast, the
-- HE warheads' blast nearest its weight; frag and incendiary bomblets (loose or in cluster warheads) thrown out to go
-- off as bomblets. Not all of it goes off: COOKOFF of it. Insensitive munitions mostly burn instead: a tenth goes off,
-- the rest burns (an incendiary bomblet a 100 kg). Whatever holds warheads in the blast goes up in turn. Characters
-- are left out (a player carrying one would be a bomb), and so is plain explosives outside the plant (vanilla's).
do
local HOLDS = {explosives = {kg = 10}, ["bmp-frag-bomblet"] = {frag = 1}, ["bmp-incendiary-bomblet"] = {incendiary = 1}}
local CLASSES = {} -- the bmp-cookoff-<kg> blasts (prototypes/entities.lua)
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

script.on_event(defines.events.on_entity_died, function(ev)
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
    AD.drop_hull(storage.pads[e.unit_number])
    for _, stack in stacks_of(storage.cargo[e.unit_number]) do add(stack.name, stack.count) end
    AD.clear_truck_stores(e.unit_number)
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
    n.incendiary = n.incendiary + math.floor((n.kg + n.frag * 85) / 100) -- (a frag bomblet: ~85 kg, entities.lua FRAG)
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
end, death_filters)
end

script.on_nth_tick(300, function()
  for k, e in pairs(storage.filtered) do
    if e.valid then apply_filters(e) else storage.filtered[k] = nil end
  end
end)

-- Launch-site map tags expire after a few minutes. Liquid missiles left fueled get one warning when the
-- oxidizer starts to bite.
script.on_nth_tick(600, function(e)
  for i = #storage.tags, 1, -1 do
    local t = storage.tags[i]
    if e.tick >= t.expires then
      if t.tag.valid then t.tag.destroy() end
      table.remove(storage.tags, i)
    end
  end
  -- Past 10 minutes a fueled missile can also spring a leak just sitting there: about 2% a minute.
  local changed = false
  for _, p in pairs(storage.pads) do
    local r, pad = p.ready, p.entity
    if r and r.fueled and pad.valid and not p.launching and not storage.transitions[pad.unit_number]
      and e.tick - r.fueled >= 10 * 3600 then
      if not r.warned then
        r.warned = true
        pad.force.print({"bmp.fuel-warning", prototypes.item[r.item].localised_name, gps(pad.position, pad.surface)})
      elseif math.random() < IDLE_LEAK then
        leak(pad)
        pad.force.print({"bmp.idle-leak", prototypes.item[r.item].localised_name, gps(pad.position, pad.surface)})
        local station = station_near(pad)
        if station then give(station, "bmp-propulsion-telemetry", 1) end
        p.ready, p.finished, pad.disabled_by_script, changed = nil, pad.products_finished, false, true
        update_overlay(p)
      end
    end
  end
  if changed then refresh_remote_users() end
end)

script.on_event(defines.events.on_player_left_game, function(e)
  storage.labels[e.player_index] = nil
  clear_renders(e.player_index)
end)

-- Once a second: the labels of anyone holding the remote. (Launcher overlays: pad_tick.)
script.on_nth_tick(60, function()
  for index in pairs(storage.labels) do update_labels(index) end
  for _, player in pairs(game.connected_players) do
    local frame, entity = player.gui.relative.bmp_ad, player.opened
    if frame and entity and entity.valid and entity.object_name == "LuaEntity" and airdefense[entity.name] then
      AD.refresh(frame, entity)
    end
  end
end)

-- Derelicts placed as the map generates: munitions bunkers about 1 per 100 chunks beyond 250 tiles from the origin
-- (~9 within 600 tiles); missile silos about 1 per 333 chunks beyond 800 tiles at the default frequency. Each has a map
-- setting. tag/icon: what the signal scanner pins (chart tags take plain text, not locale).
local DERELICT_SPAWN = {
  ["bmp-munitions-bunker"] = {min = 250, chance = 0.01, setting = "bmp-bunker-frequency", tag = "Munitions bunker",
    icon = "bmp-imported-srbm"},
  ["bmp-missile-silo"] = {min = 800, chance = 0.0015, setting = "bmp-silo-frequency", tag = "Missile silo",
    icon = "bmp-derelict-mrbm", tech = "bmp-silo-survey"},
}
local DERELICTS = {"bmp-munitions-bunker", "bmp-missile-silo"}

local function maybe_derelict(surface, area, only)
  if surface.name ~= "nauvis" then return end
  local c = {x = (area.left_top.x + area.right_bottom.x) / 2, y = (area.left_top.y + area.right_bottom.y) / 2}
  for name, d in pairs(DERELICT_SPAWN) do
    if (not only or only == name) and c.x ^ 2 + c.y ^ 2 >= d.min ^ 2
      and math.random() < d.chance * settings.global[d.setting].value then
      local pos = surface.find_non_colliding_position(name, {c.x + math.random(-12, 12), c.y + math.random(-12, 12)}, 16, 1)
      local e = pos and surface.create_entity({name = name, position = pos, force = "neutral"})
      if e then storage.derelicts[#storage.derelicts + 1] = e end
    end
  end
end

script.on_event(defines.events.on_chunk_generated, function(e) maybe_derelict(e.surface, e.area) end)

-- Research changed: levels are worked out afresh (tech_level).
script.on_event({defines.events.on_research_finished, defines.events.on_research_reversed,
  defines.events.on_technology_effects_reset, defines.events.on_force_reset, defines.events.on_forces_merged},
  function() storage.tech_levels = {} end)

-- Signal scanner: each finished sector scan points it at the nearest derelict its force hasn't found yet (silos only
-- after Silo survey): the spot is charted and pinned. If it hears nothing, it listens further out, which generates
-- that land (and any derelicts in it).
local SCAN_RANGE = 1500
local SIGNAL_FUZZ = 30 -- the derelict is somewhere within this many tiles of the marked spot
local function spot(pos) return string.format("%d,%d", pos.x, pos.y) end

local function scan(radar)
  local force, surface, here = radar.force, radar.surface, radar.position
  if surface.name ~= "nauvis" then return end
  storage.found[force.index] = storage.found[force.index] or {}
  local found, best = storage.found[force.index], nil
  for i = #storage.derelicts, 1, -1 do
    local d = storage.derelicts[i]
    if not d.valid then
      table.remove(storage.derelicts, i)
    elseif d.surface == surface and not found[spot(d.position)]
      and (not DERELICT_SPAWN[d.name].tech or force.technologies[DERELICT_SPAWN[d.name].tech].researched) then
      local dist = distance(d.position, here)
      if dist <= SCAN_RANGE and not (best and best.dist <= dist) then best = {entity = d, dist = dist} end
    end
  end
  if not best then
    local a, r = math.random() * 2 * math.pi, 300 + math.random() * (SCAN_RANGE - 300)
    surface.request_to_generate_chunks({here.x + math.cos(a) * r, here.y + math.sin(a) * r}, 3)
    return
  end
  -- The beacon is faint: mark a 30-tile search circle somewhere around the derelict, uncharted, and let them look.
  local p = best.entity.position
  found[spot(p)] = true
  local a, r = math.random() * 2 * math.pi, SIGNAL_FUZZ * math.sqrt(math.random())
  local c = {x = p.x + math.cos(a) * r, y = p.y + math.sin(a) * r}
  local d = DERELICT_SPAWN[best.entity.name]
  local mark = {entity = best.entity, objs = {}, reg = script.register_on_object_destroyed(best.entity)}
  mark.tag = force.add_chart_tag(surface, {position = c, icon = {type = "item", name = d.icon}, text = "Signal: " .. d.tag})
  for _, m in pairs({{"chart", 48}, {"game", 6}}) do
    mark.objs[#mark.objs + 1] = rendering.draw_circle({color = {1, 0.75, 0.3, 0.8}, radius = SIGNAL_FUZZ, width = m[2],
      target = c, surface = surface, forces = {force}, render_mode = m[1]})
  end
  storage.marks[#storage.marks + 1] = mark
  force.print({"bmp.scanner-found", {"entity-name." .. best.entity.name}, math.floor(distance(c, here) / 10) * 10,
    SIGNAL_FUZZ, gps(c, surface)})
end

-- Signal marks go away the moment their derelict is mined or destroyed (on_object_destroyed), with a sweep
-- on each scan as a backstop for marks made before that existed.
local function clear_marks(reg)
  for i = #storage.marks, 1, -1 do
    local m = storage.marks[i]
    if not m.entity.valid or (reg and m.reg == reg) then
      for _, o in pairs(m.objs) do if o.valid then o.destroy() end end
      if m.tag and m.tag.valid then m.tag.destroy() end
      table.remove(storage.marks, i)
    end
  end
end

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
  end
end)

script.on_event(defines.events.on_surface_deleted, function(e)
  storage.ad[e.surface_index] = nil
  for unit, radar in pairs(storage.ew) do
    if radar.si == e.surface_index then storage.ew[unit] = nil end
  end
  for unit, p in pairs(storage.pads) do
    if not p.entity.valid then
      AD.drop_hull(p)
      AD.clear_truck_stores(unit)
      storage.pads[unit], storage.pad_ticks[unit % 10][unit] = nil, nil
    end
  end
end)

script.on_event(defines.events.on_sector_scanned, function(e)
  if e.radar.valid and e.radar.name == "bmp-signal-scanner" then
    clear_marks()
    scan(e.radar)
  end
end)

local function init_storage()
  door_art.init()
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
  for _, salvo in ipairs(storage.salvos) do
    if salvo.alerted == nil and salvo.left < salvo.total then salvo.alerted = true end
  end
  storage.ad_targets = storage.ad_targets or {}
  storage.filtered = {}
  storage.shops = storage.shops or {}
  storage.ciws = storage.ciws or {}
  for _, surface in pairs(game.surfaces) do
    for _, e in pairs(surface.find_entities_filtered({name = TRACKED})) do
      if not storage.pads[e.unit_number] then register(e) end
    end
  end
  for _, st in pairs(storage.players) do st.pads = st.pads or {} end
  storage.found = storage.found or {}
  storage.marks = storage.marks or {}
  storage.hulls = storage.hulls or {}
  storage.fuel = storage.fuel or {}
  for _, p in pairs(storage.pads) do
    if p.entity.valid and TRUCK_OF[p.name] then
      -- deployed before v2.21: on the nearest heading its sheet has, so the erector and hull match the body
      local h = p.heading and snap_heading(p.name, p.heading)
      if h and h ~= p.heading then
        p.heading = h
        if p.rack then p.rack.off = nil end
        if p.rackobj and p.rackobj.valid then p.rackobj.destroy() end -- redrawn where the rack now sits
        if p.hull and p.hull.valid then p.hull.orientation = h end
        clear_vis(p)
      end
      if not (p.hull and p.hull.valid) then add_hull(p) end -- deployed before hulls existed
      if p.rackobj and p.rackobj.valid then p.rackobj.render_layer = L_UNDER end -- (v2.21: over the body)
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
  storage.labels = {}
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
  local ok, msg = pcall(roll.selftest, math.random)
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
  if hostile and not AD.ammo(e, airdefense[e.name].ammo) then player.print({"bmp.cmd-hostile-empty", {"entity-name." .. e.name}}) end
end)
