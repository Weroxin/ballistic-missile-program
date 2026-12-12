-- What a round does: blast and impact effects, the sounds control.lua plays, bomblets and debris, a projectile per
-- round and outcome, warhead cook-offs. Then what control.lua draws in flight: sprites, plumes, launch smoke, trails.
local common = require("prototypes.entities.common")
local util, takes, own_icon, warheads, S = common.util, common.takes, common.own_icon, common.warheads, common.S
local missiles = common.missiles

local blast = require("blast")

local DAMAGE_MULT = settings.startup["bmp-blast-damage-multiplier"].value
-- mask: only what carries these trigger target types, e.g. {"ground-unit"}: people, vehicles and biters, not buildings.
local function area(radius, damages, mask)
  local e = {}
  for _, d in pairs(damages) do e[#e + 1] = {type = "damage", damage = {amount = d[1] * DAMAGE_MULT, type = d[2]}} end
  return {type = "nested-result", action = {type = "area", radius = radius, trigger_target_mask = mask,
    action_delivery = {type = "instant", target_effects = e}}}
end

local function direct(effects)
  return {type = "direct", action_delivery = {type = "instant", target_effects = effects}}
end

local function scatter(projectile, count, distance)
  return {type = "nested-result", action = {type = "cluster", cluster_count = count, distance = distance,
    distance_deviation = distance * 0.6, action_delivery = {type = "projectile", projectile = projectile,
      starting_speed = 0.3, starting_speed_deviation = 0.3}}}
end

-- Dust kicked up by an impact; it lingers and drifts with the wind.
local function smoke(name, tint, duration, end_scale)
  local s = table.deepcopy(data.raw["trivial-smoke"]["artillery-smoke"])
  s.name, s.duration, s.fade_away_duration = name, duration, duration / 2
  s.start_scale, s.end_scale, s.spread_duration = 0.8, end_scale, duration / 3
  s.affected_by_wind, s.movement_slow_down_factor, s.render_layer = true, 0.97, "smoke"
  s.cyclic = true -- otherwise it vanishes when the animation ends (~2 s), whatever the duration
  s.animation.tint = tint
  return s
end
data:extend({
  smoke("bmp-dust-cloud", {0.62, 0.5, 0.36, 1}, 60 * 12, 5),
})

-- Sound travels at 343 m/s (1 tile = 1 m), so warhead explosions are silent where they happen: control.lua plays
-- the boom to each player when the sound reaches them, picked by distance and charge size (bmp-boom-<mass> trigger).
-- The sounds control.lua plays (takes(), above): name = number of takes.
local SOUNDS = {["boom-near-small"] = 2, ["boom-near-large"] = 4, ["boom-near-huge"] = 5, ["boom-mid"] = 4, ["boom-far"] = 4,
  ["launch-near"] = 4, ["launch-far"] = 4, ["launch-silo"] = 2, ["launch-solid"] = 4, ["launch-mrbm"] = 2,
  ["rocket-whoosh"] = 2, ["interceptor-launch"] = 2, ["interceptor-launch-heavy"] = 4, ["flyby-missile"] = 3,
  ["flyby-rocket"] = 3, ["flyby-supersonic"] = 2, ["flak-burst"] = 8, ["hydraulics"] = 2, ["hydraulics-end"] = 2,
  ["sonic-crack"] = 2, ["debris"] = 4, ["silo-doors"] = 0, ["ciws-spindown"] = 0, ["cover-pop"] = 8}
-- (steady: the workshop cycle, the deploy pump and the point defense's firing loops and their spin-ups, which
-- control.lua times to their length; the incoming-missile alarm, an air raid siren)
local STEADY = {["workshop-cycle"] = 2, ["hydraulics-loop"] = 2, ["alarm-incoming"] = 4}
for k = 1, 4 do STEADY["ciws-loop-" .. k], STEADY["ciws-spinup-" .. k] = 0, 0 end
for name, count in pairs(SOUNDS) do
  data:extend({util.merge({{type = "sound", name = "bmp-" .. name, category = "explosion"}, takes(name, count)})})
end
for name, count in pairs(STEADY) do
  data:extend({util.merge({{type = "sound", name = "bmp-" .. name, category = name == "workshop-cycle" and "game-effect"
    or name == "alarm-incoming" and "alert" or "explosion"}, takes(name, count, true)})})
end
local function boom(mass) return {type = "script", effect_id = "bmp-boom-" .. math.floor(mass)} end

local function dust(radius, count, speed)
  return {type = "create-trivial-smoke", smoke_name = "bmp-dust-cloud", initial_height = 0, speed_from_center = speed,
    speed_from_center_deviation = speed * 0.5, offset_deviation = {{-radius, -radius}, {radius, radius}},
    max_radius = radius, repeat_count = count}
end

-- The flash of the blast on the player's screen (camera-effect brightens the view: the vanilla nuke uses 6, a
-- whiteout, which would hide the fireball of any lesser charge).
local function shake(strength)
  return {type = "camera-effect", duration = 8, ease_in_duration = 2, ease_out_duration = 30, strength = strength / 3,
    full_strength_max_distance = 60, max_distance = 400}
end

-- Crater, blast rings, fireball and smoke for a charge of `mass` kg.
-- Small charges (rocket warheads, fired 40 at a time) get lighter effects to keep salvos cheap to simulate.
local FXP = require("prototypes.explosions")

-- Crater, blast rings, fireball and smoke for a charge of `mass` kg. kind: "he" or "thermobaric" (fx_mass: the
-- fuel-air charge itself, while `mass` is the HE it blasts like). With the sim sprites (prototypes/explosions.lua)
-- the look is theirs. severe: the severe ring's damage (warheads.lua), three parts explosion to one physical.
-- Small charges (rocket warheads, fired 40 at a time) get lighter effects to keep salvos cheap to simulate.
local function explosion(mass, extra, kind, fx_mass, severe)
  local b = blast(mass)
  severe = severe or 4000
  local small = mass < 100
  local function od(r) return {{-r, -r}, {r, r}} end
  local e = {
    boom(mass), -- (first: control.lua notes what blast walls shield before the damage lands)
    {type = "destroy-cliffs", radius = b.crater},
    {type = "destroy-decoratives", radius = b.severe, include_soft_decoratives = true, include_decals = true},
    area(b.severe, {{severe * 0.75, "explosion"}, {severe * 0.25, "physical"}}),
    area(b.heavy, {{230, "explosion"}}),
    area(b.light, {{60, "explosion"}}),
    scatter("bmp-burning-debris", small and 2 or math.max(4, math.floor(mass ^ (1 / 3))), b.severe * 0.8),
  }
  if settings.startup["bmp-blast-flash"].value then e[#e + 1] = shake(math.min(8, mass ^ (1 / 3) * 0.6)) end
  e[#e + 1] = {type = "show-explosion-on-chart", scale = b.severe / 32}
  local look = FXP.effects(fx_mass or mass, kind or "he", mass)
  for _, x in pairs(look) do e[#e + 1] = x end
  if not small then
    e[#e + 1] = {type = "create-entity", entity_name = "nuclear-smouldering-smoke-source", repeat_count = 3,
      offset_deviation = od(b.crater), tile_collision_mask = {layers = {water_tile = true}}}
  end
  for _, x in pairs(extra or {}) do e[#e + 1] = x end
  return e
end

local function grenade(name, effects, look)
  for _, x in pairs(look or {}) do effects[#effects + 1] = x end
  local p = table.deepcopy(data.raw.projectile.grenade)
  p.name, p.action, p.final_action = name, direct(effects), nil
  if name:find("^bmp%-bomblet%-") then p.acceleration = 0 end -- (control.lua times their fall from the burst)
  -- A bomblet falls as its own item render (the 64 px icon, ~0.45 tiles long) instead of vanilla's grenade.
  local item = "bmp-" .. (name:match("^bmp%-bomblet%-(%a+)$") or "") .. "-bomblet"
  if own_icon(item) then
    local pic = {filename = "__ballistic-missile-program__/graphics/icons/" .. item .. ".png", size = 64, scale = 0.25}
    p.animation, p.shadow = pic, util.merge({pic, {draw_as_shadow = true}})
  end
  return p
end

-- A frag bomblet carries its share of the warhead (300-800 kg in 3-10 bomblets: ~85 kg each). Fragments make it
-- deadly to people, vehicles and biters over a wide area, but against buildings it is weaker than the same weight of
-- unitary HE: only what it lands next to is wrecked.
local FRAG = blast(85)  -- crater 2.2, severe 11.9, heavy 19.8 tiles
data:extend({
  grenade("bmp-bomblet-frag", {
    boom(85), -- (first, as in explosion())
    area(FRAG.crater * 2, {{800, "explosion"}}),
    area(FRAG.severe * 0.6, {{250, "physical"}}),
    area(FRAG.severe, {{400, "physical"}}, {"ground-unit"}),
    area(FRAG.heavy, {{80, "physical"}}, {"ground-unit"}),
  }, FXP.frag_bomblet()),
  -- An incendiary bomblet has no blast to speak of: it throws burning fill over ~6 tiles, sets people, vehicles and
  -- biters within 9 alight (the flamethrower's burning sticker) and leaves the ground burning. Fire gets past the
  -- physical and explosion armour that soaks up frag on the biggest biters; spawners and worms resist it.
  grenade("bmp-bomblet-incendiary", {
    area(6, {{300, "fire"}}),
    {type = "nested-result", action = {type = "area", radius = 9, trigger_target_mask = {"ground-unit"},
      action_delivery = {type = "instant", target_effects = {{type = "create-sticker", sticker = "fire-sticker"}}}}},
    {type = "create-fire", entity_name = "fire-flame", initial_ground_flame_count = 10},
    scatter("bmp-burning-debris", 5, 6),
    boom(5),
  }, FXP.incendiary_bomblet()),
  -- Burning propellant and airframe fragments.
  grenade("bmp-burning-debris", {
    area(2.5, {{80, "physical"}, {60, "explosion"}}),
    {type = "create-fire", entity_name = "fire-flame", initial_ground_flame_count = 3},
    {type = "create-entity", entity_name = "explosion"},
  }),
  grenade("bmp-falling-debris", {
    {type = "script", effect_id = "bmp-impact-debris"},
    area(3, {{200, "physical"}, {100, "explosion"}}),
    {type = "create-fire", entity_name = "fire-flame", initial_ground_flame_count = 4},
    {type = "create-entity", entity_name = "medium-explosion"},
    {type = "create-entity", entity_name = "small-scorchmark-tintable", check_buildability = true},
  }),
})

-- An unexploded missile still hits at several times the speed of sound: crater, shockwave, dust, wreck.
local function kinetic(mass, effect_id)
  local r = (1.5 + mass / 400) * settings.startup["bmp-blast-radius-multiplier"].value -- (as blast.lua's radii)
  local k = math.min(1, (mass / 500) ^ (1 / 3))
  local e = {
    boom(mass * 0.12), -- (first, as in explosion())
    {type = "script", effect_id = effect_id},
    {type = "set-tile", tile_name = "nuclear-ground", radius = r, apply_projection = true,
      tile_collision_mask = {layers = {water_tile = true, empty_space = true}}},
    {type = "destroy-cliffs", radius = r},
    area(r + 1.5, {{2000 * k, "physical"}}),
    area(r * 3, {{200 * k, "physical"}}),
    -- (the boom up top: half a ton at ~1 km/s carries the energy of roughly 60 kg of TNT)
    -- no fire: the rendered ejecta and dust of an inert impact (EmberGen, prototypes/explosions.lua kinetic takes)
    FXP.kinetic(mass),
    {type = "create-entity", entity_name = "big-scorchmark-tintable", check_buildability = true},
    dust(r * 2.5, 25, 0.15),
    scatter("bmp-falling-debris", 3, 8),
    {type = "show-explosion-on-chart", scale = r / 32},
  }
  if settings.startup["bmp-blast-flash"].value then e[#e + 1] = shake(3) end
  return e
end

-- Rocket impacts use their own id: no sensor telemetry, no wrecks (rockets teach little about missiles).
local function impact_id(m, kind)
  return m.salvo and "bmp-impact-rocket" or "bmp-impact-" .. kind
end

local function hit_effects(w, m)
  local id = impact_id(m, "hit")
  if w.kind == "he" then
    return direct(explosion(w.mass, {{type = "script", effect_id = id}}, nil, nil, w.severe))
  elseif w.kind == "thermobaric" then
    -- Fuel-air: the blast of several times its weight in HE, a fire-damage pulse through the cloud, and burning ground.
    local r = blast(w.mass * w.blast_mult).heavy
    return direct(explosion(w.mass * w.blast_mult, {
      {type = "script", effect_id = id},
      area(r, {{120, "fire"}}),
      {type = "create-fire", entity_name = "fire-flame", initial_ground_flame_count = 6},
      scatter("bmp-burning-debris", 4, r * 0.6),
    }, settings.startup["bmp-rocket-artillery"].value and "thermobaric" or nil, w.mass, w.severe)) -- (only rockets carry it)
  elseif w.kind == "kinetic" then
    return direct(kinetic(w.mass, id))
  end
  -- A cluster: control.lua opens the dispenser high over the aim point a little before the round gets there (the
  -- burst where the round is, the bomblets falling out of it in a ripple); this is what happens at the aim point then.
  local spread = 3 + w.count * 0.8
  local e = {
    {type = "script", effect_id = id},
    {type = "show-explosion-on-chart", scale = spread / 32},
  }
  if settings.startup["bmp-blast-flash"].value then e[#e + 1] = shake(2) end
  return direct(e)
end

-- Failures, sized per family. Pad explosion: the propellant going up at once. Breakup: the airframe and
-- leftover propellant come down as a fireball plus burning fragments. Dud: still hits at supersonic speed.
local function failure_effects(m)
  return {
    pad = explosion(m.pad_mass),
    breakup = explosion(m.breakup_mass, {
      {type = "script", effect_id = impact_id(m, "breakup")},
      m.salvo and scatter("bmp-burning-debris", 2, 5) or scatter("bmp-falling-debris", 8, 25),
    }),
    dud = kinetic(m.salvo and math.max(60, warheads[m.builtin].mass) or 500, impact_id(m, "dud")),
  }
end

-- look: the sprite it wears (nose up; the engine turns it along the flight path).
local function projectile(name, action, look, final)
  local p = table.deepcopy(data.raw["artillery-projectile"]["artillery-projectile"])
  p.name, p.action, p.localised_name = name, action, {"entity-name.bmp-missile-projectile"}
  p.picture, p.shadow = S[look], nil -- (it lives one tick, at the impact: a shadow would never be seen)
  if not final then p.final_action = nil end
  return p
end

-- Projectiles are per round, so each flies in its own paint: bmp-fly-<item>-<kind>. Failures (pad, breakup, dud)
-- once per item; a hit per warhead the item can carry, wearing that warhead's nose paint; and for a MIRV bus,
-- "rv-<warhead>": its reentry vehicles, which land as their own warhead.
for item, m in pairs(missiles) do
  local function look(w) return "missile-" .. item .. (m.builtin and "" or "+" .. w) end
  for kind, effects in pairs(failure_effects(m)) do
    data:extend({projectile("bmp-fly-" .. item .. "-" .. kind, direct(effects), look("bmp-warhead-he-500"))})
  end
  for name, w in pairs(warheads) do
    local fits = m.builtin == name
      or not m.builtin and not w.builtin_only and w.mass <= m.max_warhead and (not w.icbm_only or m.projectile == "icbm")
    if fits and w.kind == "mirv" then
      data:extend({projectile("bmp-fly-" .. item .. "-rv-" .. w.rv, hit_effects(warheads[w.rv], m), look(name), true)})
    elseif fits then
      data:extend({projectile("bmp-fly-" .. item .. "-hit-" .. name, hit_effects(w, m), look(name), true)})
    end
  end
end

-- A warhead plant's cook-off (control.lua): the HE it holds goes up as one blast, the HE warheads' own blast at
-- the nearest weight (bmp-cookoff-<kg>: the rockets' small ones too); its bomblets go off as bomblets.
for name, w in pairs(warheads) do
  if w.kind == "he" then
    local p = grenade("bmp-cookoff-" .. w.mass, explosion(w.mass, nil, nil, nil, w.severe))
    p.localised_name = {"item-name." .. name}
    data:extend({p})
  end
end

-- Sprites control.lua draws itself: every round (lying on the erector, raised, in flight; and standing, with its
-- shadow), the erector arms, the ICBM silo's two door halves, and the silo collar's near side that stands in front
-- of a rising ICBM.
for name, def in pairs(S) do
  if (name:find("^missile%-") or name:find("^erector%-") or name:find("^silo%-door") or name:find("%-front$") or name == "glare")
    and (not name:find("%-shadow$") or name:find("%-standing%-shadow$")) and not name:find("%-standing%-s%d+$") then
    local sprite = table.deepcopy(def)
    sprite.type, sprite.name = "sprite", "bmp-" .. name
    data:extend({sprite})
  end
end
-- An ICBM climbing out of the silo is drawn in SILO_SLICES strips of its standing picture (pads.lua SLICES, keep
-- them equal), each shown once the collar can hide what of it is still in the shaft: sprites.py cuts 4, which popped
-- in a quarter of the missile at a time with dark shaft between; 29 strips of 17 px are a quarter
-- tile each.
local SILO_SLICES = 29
for name, def in pairs(S) do
  if name:find("%-standing$") and S[name .. "-s1"] then
    local h = math.floor(def.height / SILO_SLICES)
    for i = 1, SILO_SLICES do
      data:extend({{type = "sprite", name = "bmp-" .. name .. "-s" .. i, filename = def.filename, x = 0, y = (i - 1) * h,
        width = def.width, height = i < SILO_SLICES and h or def.height - (SILO_SLICES - 1) * h, scale = def.scale}})
    end
  end
end

-- The exhaust plume per propellant (tools/sprites.py paints them: smoke under an additive glow), launch smoke and
-- propellant vapour.
for _, kind in pairs({"liquid", "solid", "icbm", "rocket"}) do
  data:extend({{type = "animation", name = "bmp-flame-" .. kind,
    layers = {table.deepcopy(S["flame-" .. kind .. "-smoke"]), table.deepcopy(S["flame-" .. kind])}}})
end
data:extend({
  smoke("bmp-ignition-puff", {0.40, 0.33, 0.26, 0.55}, 42, 1.3),
  smoke("bmp-launch-smoke", {0.8, 0.78, 0.74, 0.9}, 60 * 13, 10),
  smoke("bmp-launch-dark", {0.34, 0.31, 0.28, 0.85}, 60 * 9, 7),
  smoke("bmp-trail-smoke", {0.75, 0.74, 0.72, 0.7}, 60 * 4, 3),
  smoke("bmp-vapour", {0.9, 0.93, 0.96, 0.5}, 60 * 3, 2.5),
})
-- Missile and rocket trails (EmberGen puffs, tools/trailsprites.py): dropped along a flight while the engine burns
-- (scripts/trails.lua trail); each is born thin at the nozzle and swells as it ages, so the trail tapers from the flame
-- back, and hangs like a contrail for the "Missile trail lifetime" setting, fading over its last part. Texture side
-- in tiles at full size: the puff's EmberGen frame.
local TRAIL = math.floor(settings.startup["bmp-trail-seconds"].value * 60)
-- Two tiers (trails.lua trail), for trails of 6 s or more: the puff dropped every 0.8 tiles (bmp-trail-<kind>) lives
-- CORE ticks, fading out from birth, while at every Nth of them a long-lived puff (bmp-trail-<kind>-long, its texture
-- N puffs stacked: tools/trailsprites.py) fades in over the same CORE ticks and hangs for the whole trail: the same
-- density everywhere, at about half the smoke alive. For puffs made late, when a view reaches a stretch of trail
-- nobody saw being laid (scripts/trails.lua backfill), a copy of each as it is n * AGE_STEP ticks after birth:
-- bmp-trail-<kind>[-long]-a<n> (its size, its fade, its place in the animation, its time left).
-- scripts/trails.lua works out CORE and AGE_STEP the same way.
local CORE = TRAIL >= 360 and 180 or TRAIL
local AGE_STEP = math.max(30, math.ceil(TRAIL / 30))
local SPREAD, FRAMES, SPEED = 240, 30, 0.05
local CYCLE = {} -- forward-then-backward, as the engine plays it
for f = 1, FRAMES do CYCLE[#CYCLE + 1] = f end
for f = FRAMES - 1, 2, -1 do CYCLE[#CYCLE + 1] = f end
-- (start 0.2, full size after the 4 s spread: smaller and slower left strings of beads; the liquid puff is thinnest)
-- Opacity per propellant (the liquid puff is the thinnest); tints are premultiplied, so a see-through smoke takes
-- {a, a, a, a} ({1, 1, 1, a} drew almost additively: glowing white bars).
-- One puff prototype, as it is `age` ticks after birth: it lives `life`, fades in over `fade_in` from birth and out
-- over the last `fade` ticks (already part way through either: it starts that far along).
local function trail_puff(name, file, tiles, alpha, life, fade_in, fade, age)
  local left = life - age
  local k = alpha * math.min(1, left / fade) -- already fading out: as faint as it would be by now
  local anim = {filename = "__ballistic-missile-program__/graphics/trail/" .. file .. ".png", width = 128,
    height = 128, line_length = 6, frame_count = FRAMES, animation_speed = SPEED, scale = tiles * 32 / 128,
    run_mode = "forward-then-backward", flags = {"smoke"}}  -- (looping back would jump thin -> dense)
  if age > 0 then
    local shift = math.floor(age * SPEED) % #CYCLE
    anim.run_mode, anim.frame_sequence = "forward", {}
    for i = 1, #CYCLE do anim.frame_sequence[i] = CYCLE[(i - 1 + shift) % #CYCLE + 1] end
  end
  -- (a copy part way through its fade-in starts it again over what is left: a little faint for a moment)
  return {type = "trivial-smoke", name = name, duration = left, fade_in_duration = math.max(0, fade_in - age),
    fade_away_duration = math.min(fade, left), spread_duration = math.max(1, SPREAD - age),
    start_scale = 0.2 + 0.8 * math.min(1, age / SPREAD), end_scale = 1, color = {k, k, k, k}, cyclic = true,
    affected_by_wind = true, movement_slow_down_factor = 0.98, render_layer = "higher-object-above", animation = anim}
end
for kind, t in pairs({liquid = {12, 0.85}, solid = {12, 0.5}, icbm = {14, 0.5}, rocket = {8, 0.65}}) do
  -- {name, texture, tint, life, fade in, fade out}
  local tex = "trail-" .. (kind == "icbm" and "solid" or kind) -- (the ICBM borrows the solid motor's puff for now)
  local tiers = {{"bmp-trail-" .. kind, tex, t[2], TRAIL, 6, math.floor(TRAIL * 0.45)}}
  if CORE < TRAIL then
    tiers = {{"bmp-trail-" .. kind, tex, t[2], CORE, 6, CORE - 6},
      {"bmp-trail-" .. kind .. "-long", tex .. "-long", 1, TRAIL, CORE, math.floor(TRAIL * 0.45)}}
  end
  for _, tier in pairs(tiers) do
    local n = 0
    while n * AGE_STEP < tier[4] do
      data:extend({trail_puff(tier[1] .. (n > 0 and "-a" .. n or ""), tier[2], t[1], tier[3], tier[4], tier[5], tier[6],
        n * AGE_STEP)})
      n = n + 1
    end
  end
end

return {
}
