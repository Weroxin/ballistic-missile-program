-- Smoke trails: the puffs a flight leaves, and those nobody saw being made, kept as a record and made the moment a
-- view reaches where they hang.
local geometry = require("scripts.geometry")
local seen, PUFF_R = geometry.seen, geometry.PUFF_R

-- The trail (prototypes bmp-trail-<propellant>): a puff every TRAIL_SPACING tiles of the nozzle's path, so a fast
-- round leaves a continuous line, not dots; at most TRAIL_CAP a tick, so a salvo stays affordable. Each puff is born
-- thin and swells as it ages: the trail tapers from the flame back. Two tiers (trails of 6 s or more): those puffs
-- fade out over CORE_LIFE ticks, while at every LONG_EVERY-th of them a long-lived puff (bmp-trail-<kind>-long, that
-- many puffs stacked in one texture) fades in over the same ticks and hangs for the whole trail: the same density,
-- about half the smoke alive. (entities/projectiles_and_trails.lua makes the tiers and the aged copies, every
-- AGE_STEP ticks of age, from the same numbers; tools/trailsprites.py stacks LONG_EVERY puffs into the -long
-- textures.)
local TRAIL_SPACING, TRAIL_CAP = {rocket = 1.0}, 4
local TRAIL_LIFE = math.floor(settings.startup["bmp-trail-seconds"].value * 60)
local CORE_LIFE = TRAIL_LIFE >= 360 and 180 or TRAIL_LIFE
local LONG_EVERY = {rocket = 3, liquid = 4, solid = 4, icbm = 4}
local AGE_STEP = math.max(30, math.ceil(TRAIL_LIFE / 30))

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
  if not T or T.gone then -- (gone: every puff of its record made or expired, the record dropped by backfill)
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
      T.gone = true -- (its flight, still in the air, starts a new record for what it leaves unseen next)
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

return {
  TRAIL_SPACING = TRAIL_SPACING, TRAIL_LIFE = TRAIL_LIFE, CORE_LIFE = CORE_LIFE, LONG_EVERY = LONG_EVERY,
  trail = trail, backfill = backfill, vis = vis,
}
