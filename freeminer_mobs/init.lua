-- The freeminer facade loads the mob definitions itself when present. This
-- keeps the facade's Default Game registration order and storage namespace.
if core.get_modpath("freeminer") then
	return
end

local path = core.get_modpath("freeminer_mobs")
dofile(path .. "/fm_mobs.lua")
