-- Explosion sprites from the fluid sims (tools/drafts/explosions.py -> tools/fxsprites.py -> prototypes/fx.lua): the HE
-- blast in takes (a sharp "core", its fire as a glow layer that lights the night, and a wide "dust" pass that starts
-- 0.77 s later), the thermobaric fireball, fragment strikes, the cluster dispenser's air burst, an interceptor's
-- kill in the air, the burning incendiary loop, tile-tinted crater decals, the blast wave's dust and soft lingering dust. One set of sprites
-- serves every charge: each charge class scales it by the cube root of mass and slows it the same way (Hopkinson
-- scaling).
-- control.lua picks a random take for each explosion (script trigger "bmp-fx-<kind>-<charge class>").
local blast = require("blast")
local FX = require("prototypes.fx")
local M = {}

M.CLASSES = {5, 20, 60, 90, 175, 300, 500, 1000, 2000, 5000}
-- kinds drawn per charge class (each take scales from its own simulated mass): he (5000 kg takes), hesmall (250 kg:
-- every HE charge up to 300 kg), herocket (a low burst for rocket-sized charges up to 90 kg), thermobaric, kinetic
-- (inert impacts) and fragpop (a frag bomblet's own blast)
local REF = {he = 1000, hesmall = 250, herocket = 250, thermobaric = 20, kinetic = 1000, fragpop = 250}

function M.class(mass) -- the nearest charge class, on a log scale
  local best, d = M.CLASSES[1], math.huge
  for _, c in pairs(M.CLASSES) do
    local x = math.abs(math.log(c / mass))
    if x < d then best, d = c, x end
  end
  return best
end

-- An effect's body with its fire drawn on top (the exporter took the fire out of the body, so it has to go back over
-- it), scaled by k round ground zero and moved dy tiles.
local function layered(e, speed, k, dy, as_light)
  local function one(a, glow)
    local t = {width = a.width, height = a.height, frame_count = a.frame_count, scale = a.scale * k,
      shift = {a.shift[1] * k, a.shift[2] * k + dy}, animation_speed = speed, stripes = a.stripes,
      frame_sequence = a.sequence, flags = {"always-compressed", "linear-magnification"}} -- (sequence: fxsprites.py)
    if glow and as_light then -- light: only seen in the dark, as the flame lighting the cloud at night
      t.draw_as_light = true
    elseif glow then
      t.draw_as_glow, t.blend_mode = true, "additive"
    end
    return t
  end
  return {layers = {one(e.body), e.glow and one(e.glow, true) or nil}}
end

-- Drawn over everything in the world (smoke, flying robots, the lit night) except the blast wave, which hugs the ground.
local function explosion(name, animation, extra)
  local e = {type = "explosion", name = name, flags = {"not-on-map"}, hidden = true, animations = {animation},
    render_layer = "air-object"}
  for k, v in pairs(extra or {}) do e[k] = v end
  return e
end

local protos = {}
-- Blasts, craters and blast waves are made only for the (kind, charge class) pairs some warhead, failure or impact
-- actually sets off (M.effects, M.kinetic below), as they are asked for: a class no charge rounds to, or a kind no
-- warhead of that weight uses, would only be loaded for nothing.
local made = {}
local function once(key) if made[key] then return false end made[key] = true return true end
-- The blasts of one kind at one charge class: every take and part.
local function blasts(kind, cls)
  if not once(kind .. "-" .. cls) then return end
  local out = {}
  for name, e in pairs(FX.effects) do
    local k_, take, part = name:match("^(%a+)%-(%d+)%-?(%a*)$")
    if k_ == kind then
      part = part ~= "" and part or "core"
      local k = (cls / (e.mass or REF[kind])) ^ (1 / 3) -- each take scales from the charge it was simulated for
      local size = k * (kind == "fragpop" and 1 or 0.5) -- (drawn 0.5x; damage and radius unchanged)
      -- the dust pass starts where its frames start
      local extra = {delay = math.floor((e.start - 1) * 60 / e.fps * k + 0.5)}
      if e.glow then -- the flash lights the ground round the fire, fading with it
        extra.light = {intensity = 0.5, size = blast(kind == "thermobaric" and cls * 3 or cls).severe * size / k,
          color = {1, 0.72, 0.42}}
        extra.light_intensity_factor_initial, extra.light_intensity_factor_final = 1, 0
        extra.light_size_factor_initial, extra.light_size_factor_final = 1, 0.6
        if kind ~= "fragpop" then extra.light_intensity_peak_end_progress = 0.08 end
      end
      out[#out + 1] = explosion("bmp-fx-" .. kind .. "-" .. take .. "-" .. part .. "-" .. cls,
        layered(e, e.fps / 60 / e.step / k, size, 0), extra)
    end
  end
  data:extend(out)
end
-- Fragment strikes and the air burst. control.lua sets the burst off where the round is when its dispenser opens,
-- high over the aim point. The EmberGen air burst was simulated as 60 kg bursting 45 m up
-- (tools/drafts/embergen_fx.py): shrunk to the dispenser's ~10 kg (and played faster the same way). Its frames are
-- centred on the burst, AIRBURST_CENTRE m up in the sim, so they come down by that much (scaled) to centre the puff on
-- the burst.
local AIRBURST_CENTRE, DISPENSER_KG = 45, 10
-- An interceptor's kill (scripts/air_defense.lua): the round torn apart in the air, its fuel burning off in a dark
-- cloud, centred where the round was. Simulated 45 m up and filmed from 60 degrees, so its frames are centred 26 tiles
-- (45 x cot 60) over ground zero. A missile's and a rocket's: drawn this big and played this much faster than the sim
-- (a few seconds of cloud would hang over every salvo), with the game's own explosion sounds and a flash of light.
local AIRKILL_CENTRE = 26
local AIRKILL = {["bmp-fx-airkill"] = {0.12, 0.6, "big-explosion"}, ["bmp-fx-airkill-small"] = {0.06, 0.45, "medium-explosion"}}
for name, e in pairs(FX.effects) do
  if name:match("^frag%-") or name == "incburst" then
    protos[#protos + 1] = explosion("bmp-fx-" .. name, layered(e, e.fps / 60 / e.step, 1, 0))
  elseif name == "airburst" then
    local k = e.embergen and (DISPENSER_KG / e.mass) ^ (1 / 3) or 1
    local size = k * 0.3 -- (smaller than the sim scale gives; same timing)
    protos[#protos + 1] = explosion("bmp-fx-" .. name, layered(e, e.fps / 60 / e.step / k, size,
      e.embergen and AIRBURST_CENTRE * size or 0))
  elseif name == "airkill" then
    for proto, a in pairs(AIRKILL) do
      local size, time, vanilla = a[1], a[2], data.raw.explosion[a[3]]
      protos[#protos + 1] = explosion(proto, layered(e, e.fps / 60 / e.step / time, size, AIRKILL_CENTRE * size), {
        sound = vanilla and table.deepcopy(vanilla.sound),
        light = {intensity = 0.6, size = 120 * size, color = {1, 0.72, 0.42}},
        light_intensity_factor_initial = 1, light_intensity_factor_final = 0, light_intensity_peak_end_progress = 0.1,
        light_size_factor_initial = 1, light_size_factor_final = 0.6})
    end
  end
end
-- The burning incendiary bomblet: vanilla's fire with the white-hot loop and its own white smoke, as ONE layer, the
-- way vanilla's fire pictures are (a fire drew a second, glow, layer from the wrong place in the atlas: other sprites'
-- pixels; tools/fxsprites.py packs the incendiary's fire into its body). Vanilla's fire light lights it at night.
if FX.effects.incendiary then
  local e = FX.effects.incendiary
  local a = e.body
  assert(#a.stripes == 1 and a.stripes[1].height_in_frames == 1, "incendiary fire: one row of frames expected")
  local fire = table.deepcopy(data.raw.fire["fire-flame"])
  fire.name, fire.smoke = "bmp-incendiary-fire", nil
  fire.pictures = {{filename = a.stripes[1].filename, line_length = a.stripes[1].width_in_frames, width = a.width,
    height = a.height, frame_count = a.frame_count, scale = a.scale, shift = a.shift, animation_speed = e.fps / 60 / e.step}}
  fire.secondary_pictures = nil
  protos[#protos + 1] = fire
end
-- Craters: corpses whose decal the game tints by the tile they lie on, scaled to each class's crater.
local function crater(size, cls)
  local c = FX.craters[size]
  if once("crater-" .. size .. "-" .. cls) then
    data:extend({{type = "corpse", name = "bmp-crater-" .. size .. "-" .. cls,
      icon = "__base__/graphics/icons/small-scorchmark.png", flags = {"placeable-neutral", "not-on-map",
      "placeable-off-grid"}, hidden = true, selectable_in_game = false, time_before_removed = 60 * 60 * 20,
      final_render_layer = "ground-patch-higher2", remove_on_tile_placement = true, use_tile_color_for_ground_patch_tint = true,
      ground_patch = {sheet = {filename = c.filename, width = c.width, height = c.height, variation_count = c.variation_count,
        line_length = c.variation_count,
        apply_runtime_tint = true, scale = c.scale * blast(cls).crater / c.radius}}}})
  end
end
-- The blast wave: the dust it kicks up as it sweeps out along the ground (tools/shockwave.py), drawn for one charge
-- and scaled to each class's heavy-damage radius, slower for bigger charges as the blasts are; a take at random.
-- Drawn just above the ground: buildings stand up out of the dust.
local function shock(cls)
  if not once("shock-" .. cls) then return end
  local s = FX.shock
  local size, slow = blast(cls).heavy / s.heavy, (cls / s.mass) ^ (1 / 3)
  local takes = {}
  for _, t in pairs(s.takes) do
    takes[#takes + 1] = {filename = t.filename, width = t.width, height = t.height, frame_count = t.frame_count,
      line_length = t.line_length, scale = s.scale * size, animation_speed = s.fps / 60 / slow,
      flags = {"always-compressed", "linear-magnification"}}
  end
  local e = explosion("bmp-fx-shock-" .. cls, nil, {render_layer = "lower-object-above-shadow"})
  e.animations = takes
  data:extend({e})
end
-- Lingering dust and smoke: few, big, soft billows of vanilla's smoke that hang over the blast and drift off,
-- drawn below the explosion sprites.
local function haze(name, color, duration, end_scale)
  return {type = "trivial-smoke", name = name, duration = duration, fade_in_duration = 24, fade_away_duration = duration * 0.6,
    spread_duration = duration * 0.4, start_scale = 0.5, end_scale = end_scale, color = color, cyclic = true,
    affected_by_wind = true, movement_slow_down_factor = 0.985, render_layer = "higher-object-above",
    animation = {filename = "__base__/graphics/entity/smoke/smoke.png", width = 152, height = 120, line_length = 5,
      frame_count = 60, shift = {-0.53125, -0.4375}, priority = "high", animation_speed = 0.25, flags = {"smoke"}}}
end
-- (the rendered blast carries its own dust cloud: the leftover smoke is a few short-lived billows only)
protos[#protos + 1] = haze("bmp-dust-haze", {0.95, 0.78, 0.56, 1}, 60 * 9, 2.6)
protos[#protos + 1] = haze("bmp-smoke-haze", {0.55, 0.5, 0.45, 1}, 60 * 12, 2.2)
-- Launch clouds (tools/drafts/explosions.py launch-* -> tools/fxsprites.py <dir> launch -> prototypes/launchfx.lua):
-- control.lua draws these at liftoff, stretching the footprint horizontally. The light layer shows the exhaust
-- lighting the cloud at night.
for name, e in pairs(require("prototypes.launchfx").effects) do
  local anim = layered(e, e.fps / 60 / e.step, 1, 0, true)
  if e.glow then anim.layers[2].tint = {0.38, 0.28, 0.20, 0.38} end
  anim.type, anim.name = "animation", "bmp-launchfx-" .. name
  protos[#protos + 1] = anim
end
data:extend(protos)

-- The trigger effects for an explosion of `mass` kg: crater, blast wave, lingering dust and smoke, and the script
-- trigger that makes control.lua draw a random take of the blast. kind: "he" or "thermobaric". blast_mass: the charge
-- its damage is worked out from (a thermobaric warhead's blast_mult times its mass), which sizes the wave and the dust.
function M.effects(mass, kind, blast_mass)
  blast_mass = blast_mass or mass
  local cls, b, wave = M.class(mass), blast(blast_mass), M.class(blast_mass)
  local od = function(r) return {{-r, -r}, {r, r}} end
  -- control.lua draws HE up to 300 kg with the takes simulated small, rocket-sized charges with the low burst, where
  -- those exist (scripts/impacts.lua)
  local small = kind == "he" and (cls <= 90 and FX.effects["herocket-1"] and "herocket"
    or cls <= 300 and FX.effects["hesmall-1"] and "hesmall")
  blasts(small or kind, cls)
  crater(mass >= 175 and "big" or "small", cls)
  shock(wave)
  return {
    {type = "create-entity", entity_name = "bmp-crater-" .. (mass >= 175 and "big" or "small") .. "-" .. cls, check_buildability = true},
    {type = "create-entity", entity_name = "bmp-fx-shock-" .. wave},
    {type = "script", effect_id = "bmp-fx-" .. kind .. "-" .. cls},
    {type = "create-trivial-smoke", smoke_name = "bmp-dust-haze", offset_deviation = od(b.severe * 0.55), max_radius = b.severe * 0.55,
      speed_from_center = 0.06, speed_from_center_deviation = 0.03, repeat_count = math.floor(2 + b.severe * 0.15)},
    {type = "create-trivial-smoke", smoke_name = "bmp-smoke-haze", offset_deviation = od(b.crater * 1.2), max_radius = b.crater * 1.2,
      speed_from_center = 0.015, repeat_count = math.floor(1 + b.crater * 0.4)},
  }
end

-- An inert impact's rendered ejecta and dust: the script trigger for its charge class.
function M.kinetic(mass)
  local cls = M.class(mass)
  blasts("kinetic", cls)
  return {type = "script", effect_id = "bmp-fx-kinetic-" .. cls}
end

-- A frag bomblet: the blast of its ~85 kg share (its own EmberGen pop, grey), and its fragments kicking up dust as
-- they strike round it.
function M.frag_bomblet()
  local e = M.effects(85, "fragpop")
  for t = 1, 2 do
    e[#e + 1] = {type = "create-entity", entity_name = "bmp-fx-frag-" .. t, repeat_count = 5, offset_deviation = {{-8, -8}, {8, 8}}}
  end
  return e
end

-- An incendiary bomblet: its burster pops (its own EmberGen burst: a flash and burning fill flung out) and its fill
-- burns white-hot in patches round it.
function M.incendiary_bomblet()
  return {{type = "create-entity", entity_name = FX.effects.incburst and "bmp-fx-incburst" or "bmp-fx-frag-1"},
    {type = "create-fire", entity_name = "bmp-incendiary-fire", initial_ground_flame_count = 5}}
end


return M
