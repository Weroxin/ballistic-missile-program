-- Positions and views: distances and bearings, where a flight is at a tick (locate), and what the players can see
-- this tick (views, seen), so only what someone sees is drawn.

local function distance(a, b)
  return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end
local function bearing(from, to) return (math.atan2(to.x - from.x, from.y - to.y) / (2 * math.pi)) % 1 end
local function chunk_of(pos)
  return {math.floor(pos.x / 32), math.floor(pos.y / 32)}
end
local function ease(x) x = math.max(0, math.min(1, x)) return x * x * (3 - 2 * x) end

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

-- 0..1, fixed for a tick and a seed: flicker that leaves the game's random rolls alone.
local function jitter(tick, seed)
  local v = math.sin(tick * 12.9898 + seed * 78.233) * 43758.5453
  return v - math.floor(v)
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

return {
  distance = distance, bearing = bearing, chunk_of = chunk_of, ease = ease, locate = locate, jitter = jitter,
  VIEW_MARGIN = VIEW_MARGIN, PUFF_R = PUFF_R, views = views, seen = seen, darkness = darkness,
}
