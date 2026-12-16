-- Run from the repository root with lua.
local village = {id="v",stockpile_start=false,setup_actor="village",meeting={x=0,y=1,z=0},
	resource_areas={},projects={}}
local admitted = 0
core = {
	get_node_or_nil=function() return {name="default:gravel"} end,
	is_protected=function() return false end,
}
freeminer_villagers = {
	_load=function() return village end,
	get_template_bounds=function() return {min_x=0,max_x=3,min_y=0,max_y=0,min_z=0,max_z=0} end,
	get_template_materials=function() return {} end,
	is_safe_node_position=function() return true end,
	set_resource_areas=function(_, areas) village.resource_areas=areas; return true end,
	set_village_entrance=function(_, origin) village.entrance=origin; return true end,
	add_build_project=function(_, template, origin)
		admitted=admitted+1
		village.projects[template]={template=template,origin=origin,complete=false}
		return nil, "job deferred"
	end,
}
dofile("mods/freeminer/freeminer_villagers/fm_bootstrap_paths.lua")
local plan = freeminer_villagers.plan_bootstrap_paths
village.pending_house_plot = {template="starter_house"}
plan("v")
assert(admitted == 0 and not village.projects.starter_path,
	"bootstrap road must wait while a house plot depends on a surveyed approach")
village.pending_house_plot = nil
village.service_paths = {field={project_id="9",ready=false,blocked=false}}
plan("v")
assert(admitted == 0 and not village.projects.starter_path,
	"bootstrap road must wait while a resource service path owns the material budget")
village.service_paths = {}
plan("v")
assert(admitted == 1 and village.projects.starter_path)
plan("v")
assert(admitted == 1 and #village.resource_areas == 0)
-- Another admitted starter project must not suppress a missing road.
village.projects.bootstrap_furnace={template="bootstrap_furnace",complete=false,
	origin={x=20,y=1,z=20}}
village.projects.starter_path = nil
plan("v")
local road = assert(village.projects.starter_path)
assert(admitted == 2 and not road.complete)
-- A completed road must register even when a pending house needs to claim it
-- as its access anchor. The pending plan still blocks optional lighting work.
road.complete = true
village.projects.bootstrap_furnace = nil
village.pending_house_plot = {template="starter_house"}
plan("v")
assert(admitted == 2 and #village.resource_areas == 1 and
	village.resource_areas[1].kind == "road" and not village.projects.starter_lighting,
	"completed starter road must register before a house grade can finish")
village.pending_house_plot = nil
village.service_paths = {field={project_id="9",ready=false,blocked=false}}
plan("v")
assert(admitted == 2 and #village.resource_areas == 1 and
	not village.projects.starter_lighting,
	"pending resource routes may defer lighting but must retain the registered road")
village.service_paths = {}
plan("v")
assert(admitted == 3 and village.projects.starter_lighting)
assert(#village.resource_areas == 1 and village.resource_areas[1].kind == "road")
assert(village.entrance and village.entrance.x == -4)
plan("v")
assert(admitted == 3 and #village.resource_areas == 1)
print("bootstrap path planning checks passed")
