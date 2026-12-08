-- The blast door's end posts and shadow. The game draws the plain door itself, opening with the gate
-- (prototypes/entities/walls.lua); a door segment gets a post at each end where no other door segment of the same
-- orientation continues it, and the shadow of the variant that matches (tools/doorcaps.py cut the posts out of the
-- four rendered variants: 0 none, 1 west / south end, 2 east / north end, 3 both).
local SPR = require("prototypes.sprites").entity
local NAME = "bmp-blast-door"
local ENABLED = SPR[NAME .. "-h0"] ~= nil
local M = {}

local function along_y(gate) -- (the game's own rule: a gate facing north or south is a vertical one, in a north-south wall)
  return gate.direction == defines.direction.north or gate.direction == defines.direction.south
end

local function clear(state)
  for _, o in pairs(state.objs or {}) do
    if o.valid then o.destroy() end
  end
  state.objs = {}
end

local function refresh(state, exclude)
  local gate = state.gate
  if not gate.valid or gate.unit_number == exclude then return end
  local vertical, pos = along_y(gate), gate.position
  local mask = 0
  for _, sign in ipairs({-1, 1}) do
    local target = vertical and {pos.x, pos.y - sign} or {pos.x + sign, pos.y}
    local neighbour = gate.surface.find_entity(NAME, target)
    if not neighbour or neighbour.unit_number == exclude or along_y(neighbour) ~= vertical then
      mask = mask + (sign == -1 and 1 or 2)
    end
  end
  local axis = vertical and "-v" or "-h"
  local key = NAME .. axis .. mask
  if state.key == key and state.objs and state.objs[1] and state.objs[1].valid then return end
  clear(state)
  state.key = key
  state.objs[1] = rendering.draw_sprite({sprite = key .. "-shadow", target = gate, surface = gate.surface,
    render_layer = "lower-object", tint = {0, 0, 0, 0.5}})
  for bit = 1, 2 do
    if mask % (bit * 2) >= bit then -- (a hair south of the door, so the post sorts in front of its leaf)
      state.objs[#state.objs + 1] = rendering.draw_sprite({sprite = NAME .. axis .. "-cap" .. bit,
        target = {entity = gate, offset = {0, 0.01}}, surface = gate.surface, render_layer = "object"})
    end
  end
end

local function refresh_neighbours(surface, pos, exclude)
  if not surface or not surface.valid then return end
  for _, offset in ipairs({{-1, 0}, {1, 0}, {0, -1}, {0, 1}}) do
    local neighbour = surface.find_entity(NAME, {pos.x + offset[1], pos.y + offset[2]})
    local state = neighbour and storage.blast_doors[neighbour.unit_number]
    if state then refresh(state, exclude) end
  end
end

function M.built(gate)
  if not ENABLED or not gate or not gate.valid or gate.name ~= NAME then return end
  local state = storage.blast_doors[gate.unit_number]
  if not state then
    local registration = script.register_on_object_destroyed(gate)
    state = {gate = gate}
    storage.blast_doors[gate.unit_number] = state
    storage.blast_door_registrations[registration] = {
      unit = gate.unit_number, surface = gate.surface.index, position = gate.position,
    }
  else -- (moved by another mod's teleport: the neighbours it left lose its end posts, and it is found where it is now)
    local info = storage.blast_door_registrations[script.register_on_object_destroyed(gate)]
    local p = gate.position
    if info and (info.surface ~= gate.surface.index or info.position.x ~= p.x or info.position.y ~= p.y) then
      local old_surface, old_pos = game.get_surface(info.surface), info.position
      info.surface, info.position = gate.surface.index, p
      refresh_neighbours(old_surface, old_pos, gate.unit_number)
    end
  end
  state.key = nil -- (rotated or rebuilt: draw again)
  refresh(state)
  refresh_neighbours(gate.surface, gate.position)
end

function M.destroyed(registration)
  if not ENABLED then return end
  local info = storage.blast_door_registrations[registration]
  if not info then return end
  storage.blast_door_registrations[registration] = nil
  storage.blast_doors[info.unit] = nil
  refresh_neighbours(game.get_surface(info.surface), info.position, info.unit)
end

function M.init()
  storage.blast_doors = storage.blast_doors or {}
  storage.blast_door_registrations = storage.blast_door_registrations or {}
  if not ENABLED then return end
  for _, surface in pairs(game.surfaces) do
    for _, gate in pairs(surface.find_entities_filtered({name = NAME})) do M.built(gate) end
  end
end

return M
