-- Tips & tricks scene (bmp-triangulation): an enemy pad launches and the player's early-warning radars fix where it
-- stands. One radar: its bearing line and a wide circle somewhere round the launcher. A second in line behind it hears
-- along the same line: the same circle. A third off to the side: the lines cross and the circle shrinks. A fourth on
-- the other side, three lines spread: locked, the mark on the launcher. The circle shrinks by the real factor for the
-- radars' spread (geometry.fix_factor, as early_warning.fix uses it); the numbers are the real ones for radars 500
-- tiles out of their 600 (FIX_EDGE 60, a lock at 3 tiles or less: scripts/constants.lua).
local c = require("__ballistic-missile-program__/tips/common")
local geometry = require("__ballistic-missile-program__/scripts/geometry")
local s = c.setup({0, -1}, 0.65)
local red = game.forces["red"] or game.create_force("red")
red.research_all_technologies()
-- (the scene draws the fix itself: no real alerts, marks or air raid siren)
red.set_cease_fire(game.forces.player, true)
game.forces.player.set_cease_fire(red, true)

local P = {x = 0, y = -5}
local pad = s.create_entity{name = "bmp-launch-pad", position = P, force = red, raise_built = true}
pad.destructible = false
-- power: the pad's from the north, the radars' from one substation among them, each wired off the picture
local copper = defines.wire_connector_id.pole_copper
local function feed(entity, x, y, force)
  local sub = s.create_entity{name = "substation", position = {x, y}, force = force}
  local eei = s.create_entity{name = "electric-energy-interface", position = {x, y + 2}, force = force}
  eei.power_production, eei.electric_buffer_size = 1e9, 1e11
  sub.destructible, eei.destructible = false, false
  entity.get_wire_connector(copper, true).connect_to(sub.get_wire_connector(copper, true), false)
end
local pole = s.create_entity{name = "medium-electric-pole", position = {-2.5, -7.5}, force = red}
feed(pole, -2.5, -30, red)
local hub = s.create_entity{name = "substation", position = {3, 4}, force = "player"}
feed(hub, 3, 22, "player")

local SPOTS = {{0, 2}, {0, 7}, {6, -1.5}, {-6, -1.5}} -- south; behind it, in line; 60 degrees either side
-- each radar's bearing line in its own colour (the circle is red); the two in line share one line, dashes interleaved
local LINES = {{0.35, 0.85, 1, 0.85}, {1, 0.8, 0.2, 0.85}, {0.45, 1, 0.45, 0.85}, {0.8, 0.55, 1, 0.85}}
local radars, drawn, side = {}, {}, 0
local function radar(i)
  local r = s.create_entity{name = "bmp-early-warning-radar", position = SPOTS[i], force = "player", raise_built = true}
  r.destructible = false
  radars[#radars + 1] = r
end
local function clear()
  for _, o in pairs(drawn) do if o.valid then o.destroy() end end
  drawn = {}
end
local function draw(o) drawn[#drawn + 1] = o end

-- The radars' bearing lines through the launcher, and the mark: on a side of it chosen each loop, inside a circle that
-- shrinks with the lines' spread; locked, on the launcher itself.
local function show()
  clear()
  local lines = {}
  for i, r in ipairs(radars) do
    local p = r.position
    local dx, dy = P.x - p.x, P.y - p.y
    local len = math.sqrt(dx * dx + dy * dy)
    lines[i] = math.atan2(-dy, -dx)
    draw(rendering.draw_line{color = LINES[i], width = 2, from = p, to = {P.x + dx / len * 5, P.y + dy / len * 5},
      surface = s, dash_length = 0.35, gap_length = 0.35, dash_offset = (i - 1) % 2 * 0.35})
  end
  local g = geometry.fix_factor(geometry.spread(lines))
  local r, at = 50 * g, P
  if r > 3 then
    local R = 4.5 * g
    at = {x = P.x + math.cos(side) * R * 0.6, y = P.y + math.sin(side) * R * 0.6}
    draw(rendering.draw_circle{color = {0.9, 0.2, 0.15, 0.85}, radius = R, width = 4, target = at, surface = s})
  end
  draw(rendering.draw_sprite{sprite = "item/bmp-vanguard-srbm", target = at, surface = s, x_scale = 0.7, y_scale = 0.7})
  draw(rendering.draw_text{text = r > 3 and "Launch site \194\177" .. math.ceil(r) or "Launch site", surface = s,
    target = {at.x + 0.9, at.y - 0.45}, color = {1, 1, 1}, scale = 1.6})
end

radar(1)
tip_story_init({{
  {name = "start", init = function()
      clear()
      for i = #radars, 2, -1 do radars[i].destroy() radars[i] = nil end
      side = math.random() * 2 * math.pi
      c.load(pad, "bmp-vanguard-srbm", "bmp-warhead-he-500")
    end,
    condition = function() c.hurry(pad, 0.01) return c.ready(pad) end},
  {condition = story_elapsed_check(0.5), action = function() c.fire(pad, "red", 0, -150) end},
  {condition = story_elapsed_check(3), action = show},
  {condition = story_elapsed_check(3.5), action = function() radar(2) show() end},
  {condition = story_elapsed_check(3.5), action = function() radar(3) show() end},
  {condition = story_elapsed_check(3.5), action = function() radar(4) show() end},
  {condition = story_elapsed_check(5), action = function() story_jump_to(storage.story, "start") end},
}})
