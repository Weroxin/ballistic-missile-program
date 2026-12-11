-- Shared setup for the tips & tricks scenes (tips/*.lua; prototypes/technology.lua attaches one to each tip). Each scene
-- runs as a silent console command inside its simulation, with the mod's own script loaded, so what it shows is the
-- real thing. require("__ballistic-missile-program__/tips/common")
require("__core__/lualib/story")
local c = {}

-- The view (camera centre, zoom), lab tiles, everything researched, flights drawn though no player looks at them. No
-- alt-mode overlay: the launchers' status labels (round, warhead slot, prep) cluttered every scene.
function c.setup(at, zoom)
  local s = game.surfaces[1]
  s.build_checkerboard{{-80, -80}, {80, 80}} -- (room for launchers out of the picture)
  local player = game.simulation.create_test_player{name = "big k"}
  player.teleport({at[1], at[2] + 40}) -- (out of the picture)
  -- (and out of harm's way: a blast reaching it flashed the whole view red)
  if player.character then player.character.destructible = false end
  game.simulation.camera_player = player
  game.simulation.camera_position = at
  game.simulation.camera_zoom = zoom
  game.simulation.camera_alt_info = false
  game.simulation.hide_cursor = true
  game.forces.player.research_all_technologies()
  remote.call("bmp", "set_culling", false)
  return s
end

-- Power for a scene: a medium pole at {x, y} beside what it feeds, wired in from a substation and an energy source out
-- of the picture to the south (the wire runs off the edge, like a line from the rest of the base).
function c.power(s, x, y, force)
  force = force or "player"
  local pole = s.create_entity{name = "medium-electric-pole", position = {x, y}, force = force}
  local sub = s.create_entity{name = "substation", position = {x, y + 20}, force = force}
  local eei = s.create_entity{name = "electric-energy-interface", position = {x, y + 22}, force = force}
  eei.power_production, eei.electric_buffer_size = 1e9, 1e11
  -- (a pad explosion in the scene must not cut the power the next loop needs)
  pole.destructible, sub.destructible, eei.destructible = false, false, false
  local copper = defines.wire_connector_id.pole_copper
  pole.get_wire_connector(copper, true).connect_to(sub.get_wire_connector(copper, true), false)
  return pole
end

-- A machine's prep or craft run fast (step: progress per tick), to just short of the end: the machine finishes it.
function c.hurry(e, step)
  if e.valid and e.is_crafting() and e.crafting_progress < 0.999 then
    e.crafting_progress = math.min(0.999, e.crafting_progress + step)
  end
end

-- A launcher loaded with a round (and its warhead, if it takes one) and prepping it.
function c.load(e, item, warhead, count)
  e.set_recipe("bmp-prep-" .. item)
  e.insert{name = item, count = count or 1}
  if warhead then e.get_module_inventory().insert{name = warhead, count = 1} end
end

function c.ready(e)
  return e.valid and remote.call("bmp", "ready", e.unit_number) ~= nil
end

-- count: rockets this strike (a rocket truck fires them all if not given)
function c.fire(e, force, x, y, count)
  return remote.call("bmp", "strike", e.surface.name, force or "player", {x = x, y = y},
    {pads = {[e.unit_number] = true}, rockets_per_strike = count})
end

return c
