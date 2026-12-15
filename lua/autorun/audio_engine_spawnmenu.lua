--[[
	PERP Cars spawn menu loader. Stand-alone: nothing else refers to it; delete this file and
	lua/audio_engine_spawnmenu/ to drop the menu (and its paint). Loads after audio_engine_init.lua
	(autorun goes in name order): it reads AUDIO_ENGINE's car list and sh_perp.lua's spawn entries.
]]

if not AUDIO_ENGINE then return end

local FOLDER = "audio_engine_spawnmenu/"

AddCSLuaFile(FOLDER .. "sh_spawnmenu.lua")
AddCSLuaFile(FOLDER .. "cl_paint.lua")
AddCSLuaFile(FOLDER .. "cl_spawnmenu.lua")
include(FOLDER .. "sh_spawnmenu.lua")

if SERVER then
	include(FOLDER .. "sv_spawnmenu.lua")
else
	include(FOLDER .. "cl_paint.lua")
	include(FOLDER .. "cl_spawnmenu.lua")
end
