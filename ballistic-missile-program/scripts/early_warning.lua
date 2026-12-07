-- Who notices what: radar coverage and the early-warning radars, launch and incoming alerts with their map marks,
-- and the derelicts the map generator places, with the signal scanner that finds them.
local constants = require("scripts.constants")
local geometry = require("scripts.geometry")
local missiles, gps, TRUCK_OF = constants.missiles, constants.gps, constants.TRUCK_OF
local chunk_of, distance = geometry.chunk_of, geometry.distance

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

-- site: the mark is on a launcher (seen firing or standing up), which the targeting remote may fire at for as long
-- as the mark lasts, charted or not (site_near: counter-battery fire over the horizon).
local function mark_site(force, surface, pos, icon, label, ttl, site)
  local tag = force.add_chart_tag(surface, {position = pos, icon = icon, text = label})
  if not tag then -- early warning can see the launch without charting the terrain
    rendering.draw_sprite({sprite = "item/" .. icon.name, surface = surface, target = pos,
      forces = {force}, render_mode = "chart", sprite_width = 8, sprite_height = 8, time_to_live = ttl})
  end
  if tag or site then
    storage.tags[#storage.tags + 1] = {tag = tag, expires = game.tick + ttl,
      site = site and {force = force.index, si = surface.index, x = pos.x, y = pos.y} or nil}
  end
end

-- Is pos within SITE_REACH tiles of a launcher this force's early warning has marked, its mark still up?
local SITE_REACH = 40
local function site_near(force, surface, pos)
  for _, t in pairs(storage.tags) do
    local s = t.site
    if s and s.force == force.index and s.si == surface.index and game.tick < t.expires
      and (s.x - pos.x) ^ 2 + (s.y - pos.y) ^ 2 <= SITE_REACH ^ 2 then return true end
  end
  return false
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
        mark_site(other, surface, pad.position, icon, "Launch site", 3 * 60 * 60, true)
        for _, player in pairs(other.connected_players) do player.add_custom_alert(pad, icon, msg, true) end
      end
      if sees_impact then
        local msg = {"bmp.alert-incoming", math.ceil(seconds), gps(impact, surface)}
        other.print(msg)
        if not other.is_chunk_charted(surface, chunk_of(impact)) then
          mark_site(other, surface, impact, icon, "Incoming missile", math.ceil(seconds * 60))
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
      mark_site(other, surface, launcher.position, icon, "Heavy missile launcher", 5 * 60 * 60, true)
      for _, player in pairs(other.connected_players) do player.add_custom_alert(launcher, icon, msg, true) end
    end
  end
end

-- Launch-site map tags expire after a few minutes.
local function expire_tags(e)
  for i = #storage.tags, 1, -1 do
    local t = storage.tags[i]
    if e.tick >= t.expires then
      if t.tag and t.tag.valid then t.tag.destroy() end
      table.remove(storage.tags, i)
    end
  end
end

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

-- Signal scanner: each finished sector scan points it at the nearest derelict its force hasn't found yet (silos only
-- after Silo survey): the spot is charted and pinned. If it hears nothing, it listens further out, which generates
-- that land (and any derelicts in it).
local SCAN_RANGE = 1500
local SIGNAL_FUZZ = 30 -- the derelict is somewhere within this many tiles of the marked spot
local function spot(pos) return string.format("%d,%d", pos.x, pos.y) end

local function scan(radar)
  local force, surface, here = radar.force, radar.surface, radar.position
  if surface.name ~= "nauvis" then return force.print({"bmp.scanner-off-nauvis", gps(here, surface)}) end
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
    force.print({"bmp.scanner-nothing", gps(here, surface), SCAN_RANGE})
    return
  end
  -- The beacon is faint: mark a 30-tile search circle somewhere around the derelict, uncharted, and let them look.
  local p = best.entity.position
  found[spot(p)] = true
  local a, r = math.random() * 2 * math.pi, SIGNAL_FUZZ * math.sqrt(math.random())
  local c = {x = p.x + math.cos(a) * r, y = p.y + math.sin(a) * r}
  local d = DERELICT_SPAWN[best.entity.name]
  local mark = {entity = best.entity, objs = {}, reg = script.register_on_object_destroyed(best.entity),
    force = force.index, spot = spot(p)}
  storage.mark_regs[mark.reg] = true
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
-- (Every mod's registered objects come through on_object_destroyed: one not a mark's derelict is let go at once.) A
-- derelict gone is no longer one its force has found: a new one on the same spot can be found.
local function clear_marks(reg)
  if reg and not storage.mark_regs[reg] then return end
  for i = #storage.marks, 1, -1 do
    local m = storage.marks[i]
    if not m.entity.valid or (reg and m.reg == reg) then
      for _, o in pairs(m.objs) do if o.valid then o.destroy() end end
      if m.tag and m.tag.valid then m.tag.destroy() end
      if m.reg then storage.mark_regs[m.reg] = nil end
      if m.force and storage.found[m.force] then storage.found[m.force][m.spot] = nil end
      table.remove(storage.marks, i)
    end
  end
end

local function on_sector_scanned(e)
  if e.radar.valid and e.radar.name == "bmp-signal-scanner" then
    clear_marks()
    scan(e.radar)
  end
end

return {
  detects = detects, mark_site = mark_site, site_near = site_near, warn = warn, warn_erected = warn_erected,
  expire_tags = expire_tags, DERELICTS = DERELICTS,
  maybe_derelict = maybe_derelict, clear_marks = clear_marks, on_sector_scanned = on_sector_scanned,
}
