-- These sheets are laid out for Ballistic Missile Program 3.5.0 and newer. An older version reads them with its own
-- layout and fails to load on a sprite error that names no cause: say plainly what to do instead.
local NEED = "3.5.0"
local have = mods["ballistic-missile-program"]
local function parts(v)
  local t = {}
  for n in v:gmatch("%d+") do t[#t + 1] = tonumber(n) end
  return t
end
local function older(a, b)
  a, b = parts(a), parts(b)
  for i = 1, 3 do
    if (a[i] or 0) ~= (b[i] or 0) then return (a[i] or 0) < (b[i] or 0) end
  end
  return false
end
if have and older(have, NEED) then
  error("Ballistic Missile Program: explosion graphics " .. mods["ballistic-missile-program-fx"] .. " needs Ballistic Missile "
    .. "Program " .. NEED .. " or newer (this game has " .. have .. "). Update both mods.")
end
