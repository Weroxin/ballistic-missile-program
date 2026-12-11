local M = {}

M.subsystems = {"propulsion", "airframe", "guidance", "warhead"}

-- step: what each research level multiplies the failure chance by (0.6 for missiles; interceptors use a gentler one).
function M.failure_chance(base, level, quality, launches, step)
  local learn = math.max(0.7, 1 - 0.01 * launches)
  return (1 - base) * (step or 0.6) ^ level * 0.9 ^ quality * learn
end

-- Liquid missiles: the oxidizer eats the tanks. After 10 minutes fueled, every further minute adds 2% chance of
-- a propellant failure at launch, up to 50%.
function M.held_penalty(minutes)
  return math.min(0.5, math.max(0, minutes - 10) * 0.02)
end

-- Chance that fueling itself springs a leak: 15% of the propulsion failure chance.
function M.prep_leak(base, level, quality, launches)
  return M.failure_chance(base, level, quality, launches) * 0.15
end

-- Range with a warhead of `mass` kg on a missile designed for `payload` kg: lighter goes further, heavier less
-- (roughly the rocket-equation trade, ^0.3), never below half or above 1.5x the design range.
function M.range_factor(payload, mass)
  return math.max(0.5, math.min(1.5, (payload / mass) ^ 0.3))
end

-- Warhead slot categories (module categories): a warhead is in the lightest weight class that holds it, and a
-- missile's launch prep recipe allows only the classes up to its max_warhead (plus the MIRV class for ICBMs), so a
-- launcher's slot refuses anything that body can't lift.
M.warhead_classes = {500, 1000, 2000, 5000}
function M.warhead_category(w)
  if w.kind == "mirv" then return "bmp-warhead-mirv" end
  for _, c in ipairs(M.warhead_classes) do
    if w.mass <= c then return "bmp-warhead-" .. c end
  end
  error("no warhead class holds " .. w.mass .. " kg")
end
function M.slot_categories(m) -- m = a missile, or nil for every class
  local t = {}
  for _, c in ipairs(M.warhead_classes) do
    if not m or c <= m.max_warhead then t[#t + 1] = "bmp-warhead-" .. c end
  end
  if not m or m.projectile == "icbm" then t[#t + 1] = "bmp-warhead-mirv" end
  return t
end

-- First failing subsystem decides the outcome. scale: a factor on each subsystem's failure chance (the map settings).
function M.roll(missile, levels, quality, launches, rand, scale)
  for _, s in ipairs(M.subsystems) do
    if rand() < M.failure_chance(missile.base[s], levels[s] or 0, quality, launches) * (scale and scale[s] or 1) then
      local r = rand()
      if s == "propulsion" then
        -- cumulative shares: fizzle, then pad explosion, rest early cutoff (rockets rarely blow up in the tube; a
        -- missile's engine failure is a pad explosion one time in eight)
        local split = missile.propulsion_split or {0.55, 0.675}
        return r < split[1] and "fizzle" or r < split[2] and "pad-explosion" or "cutoff", s
      elseif s == "airframe" then
        -- Two-stage missiles: 40% of airframe failures are a failed stage separation.
        if missile.stages then
          if r < 0.4 then return "stage-separation", s end
          r = (r - 0.4) / 0.6
        end
        -- reentry_share: stretched long-range airframes come apart on the way down more than in boost.
        -- Each improved-RV level (levels.rv) saves 35% of reentry breakups; the flight then carries on.
        if r < 1 - (missile.reentry_share or 0.4) then return "breakup", s end
        if rand() >= 0.35 * (levels.rv or 0) then return "reentry-breakup", s end
      elseif s == "guidance" then
        return r < 0.6 and "heading-error" or "gyro-drift", s
      else
        return "dud", s
      end
    end
  end
  return "success"
end

-- Returns impact position and projectile kind ("hit" | "dud" | "breakup").
-- cep_frac: circular error probable as a fraction of range. spread = {along, across}: per-axis sigma as a fraction of
-- range, an elliptical pattern for unguided rockets instead of the circular CEP.
function M.impact(from, to, outcome, guidance_level, rand, cep_frac, spread)
  local dx, dy = to.x - from.x, to.y - from.y
  local dist, ang = math.sqrt(dx * dx + dy * dy), math.atan2(dy, dx)
  local kind = "hit"
  if outcome == "cutoff" then
    dist = dist * (0.2 + 0.6 * rand())
  elseif outcome == "breakup" then
    dist, kind = dist * (0.1 + 0.4 * rand()), "breakup"
  elseif outcome == "stage-separation" then
    -- the upper stage never lights: it tumbles in around 40% of the way
    dist, kind = dist * (0.3 + 0.2 * rand()), "breakup"
  elseif outcome == "reentry-breakup" then
    kind = "breakup"
  elseif outcome == "heading-error" then
    ang = ang + (rand() < 0.5 and -1 or 1) * math.rad(10 + 35 * rand())
  elseif outcome == "dud" then
    kind = "dud"
  end
  local x, y = from.x + math.cos(ang) * dist, from.y + math.sin(ang) * dist
  if outcome == "gyro-drift" then
    local a, d = rand() * 2 * math.pi, dist * (0.05 + 0.1 * rand())
    x, y = x + math.cos(a) * d, y + math.sin(a) * d
  end
  if spread then
    -- Unguided rockets scatter in an ellipse stretched along the line of fire (range errors beat deflection errors).
    local g = 0.7 ^ guidance_level
    local function normal() return math.sqrt(-2 * math.log(1 - rand())) * math.cos(2 * math.pi * rand()) end
    local along, across = normal() * dist * spread[1] * g, normal() * dist * spread[2] * g
    return {x = x + math.cos(ang) * along - math.sin(ang) * across, y = y + math.sin(ang) * along + math.cos(ang) * across}, kind
  end
  local sigma = dist * (cep_frac or 0.05) * 0.7 ^ guidance_level / 1.1774 -- CEP -> Rayleigh sigma
  local r, a = sigma * math.sqrt(-2 * math.log(1 - rand())), rand() * 2 * math.pi
  return {x = x + math.cos(a) * r, y = y + math.sin(a) * r}, kind
end

function M.selftest(rand)
  local m = {base = {propulsion = 0.8, airframe = 0.9, guidance = 0.7, warhead = 0.9}}
  local n, ok = 20000, 0
  for _ = 1, n do
    if M.roll(m, {}, 0, 0, rand) == "success" then ok = ok + 1 end
  end
  local expected = 0.8 * 0.9 * 0.7 * 0.9
  local off = {propulsion = 0, airframe = 0, guidance = 0, warhead = 0}
  for _ = 1, 200 do assert(M.roll(m, {}, 0, 0, rand, off) == "success", "failures scaled to 0 never happen") end
  assert(math.abs(ok / n - expected) < 0.02, "success rate " .. ok / n .. " vs " .. expected)
  assert(M.failure_chance(0.5, 2, 0, 0) < M.failure_chance(0.5, 1, 0, 0), "research must help")
  assert(M.failure_chance(0.5, 0, 5, 0) < M.failure_chance(0.5, 0, 0, 0), "quality must help")
  local from, to = {x = 0, y = 0}, {x = 300, y = 0}
  local p = M.impact(from, to, "cutoff", 0, rand)
  assert(p.x < 300, "cutoff must fall short")
  local miss = 0
  for _ = 1, 2000 do
    local q = M.impact(from, to, "success", 0, rand)
    if (q.x - 300) ^ 2 + q.y ^ 2 > 15 ^ 2 then miss = miss + 1 end
  end
  assert(math.abs(miss / 2000 - 0.5) < 0.05, "CEP must contain ~50%, got " .. 1 - miss / 2000)
  local er, reentry, airframe = {base = {propulsion = 1, airframe = 0.5, guidance = 1, warhead = 1}, reentry_share = 0.7}, 0, 0
  for _ = 1, 4000 do
    local o = M.roll(er, {}, 0, 0, rand)
    if o == "reentry-breakup" then reentry = reentry + 1 end
    if o == "breakup" or o == "reentry-breakup" then airframe = airframe + 1 end
  end
  assert(math.abs(reentry / airframe - 0.7) < 0.05, "reentry share " .. reentry / airframe)
  local two, sep = {base = {propulsion = 1, airframe = 0.5, guidance = 1, warhead = 1}, stages = 2}, 0
  for _ = 1, 4000 do if M.roll(two, {}, 0, 0, rand) == "stage-separation" then sep = sep + 1 end end
  assert(math.abs(sep / 2000 - 0.4) < 0.05, "stage separation share " .. sep / 2000)
  local saved = 0
  for _ = 1, 4000 do if M.roll(er, {rv = 2}, 0, 0, rand) == "reentry-breakup" then saved = saved + 1 end end
  assert(math.abs(saved / reentry - 0.3) < 0.06, "two improved-RV levels keep ~30% of reentry breakups, got " .. saved / reentry)
  assert(M.range_factor(500, 500) == 1 and M.range_factor(500, 1000) < 0.85 and M.range_factor(500, 250) > 1.2
    and M.range_factor(250, 10000) == 0.5 and M.range_factor(5000, 20) == 1.5, "range scales with warhead mass, clamped")
  assert(M.warhead_category({mass = 250}) == "bmp-warhead-500" and M.warhead_category({mass = 800}) == "bmp-warhead-1000"
    and M.warhead_category({kind = "mirv", mass = 3300}) == "bmp-warhead-mirv", "warhead weight classes")
  assert(#M.slot_categories({max_warhead = 500}) == 1 and #M.slot_categories({max_warhead = 2000}) == 3
    and #M.slot_categories({max_warhead = 5000, projectile = "icbm"}) == 5, "slot classes up to the body's limit")
  local short = M.impact(from, to, "stage-separation", 0, rand)
  assert(short.x > 60 and short.x < 180, "stage separation falls short at ~40%, got " .. short.x)
  local top = 1 - M.failure_chance(0.5, 3, 0, 100, 0.75) -- fully researched, experienced high-altitude battery
  assert(top > 0.8 and top < 0.9, "best interceptor vs a lone SRBM should be ~85%, got " .. top)
  assert(M.held_penalty(5) == 0 and M.held_penalty(10) == 0, "no penalty in the first 10 minutes")
  assert(math.abs(M.held_penalty(20) - 0.2) < 1e-9 and M.held_penalty(120) == 0.5, "penalty grows 2%/min, capped at 50%")
  assert(M.prep_leak(0.85, 0, 0, 0) < 0.04 and M.prep_leak(0.85, 2, 0, 0) < M.prep_leak(0.85, 0, 0, 0), "leaks rare, research helps")
  return string.format("ok: success %.3f (expected %.3f)", ok / n, expected)
end

return M
