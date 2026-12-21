-- Flexible material allocation and per-cell road verification inputs.
local function copy(value)
	if type(value) ~= "table" then return value end
	local result = {}
	for key, child in pairs(value) do result[key] = copy(child) end
	return result
end
local templates, stored = {}, {}
local function register(id, definition)
	if templates[id] then return false,"duplicate template" end
	templates[id] = copy(definition)
	return true
end
freeminer_villagers = {
	_copy=copy,
	register_build_template=register,
	get_build_template_definition=function(id) return templates[id] and copy(templates[id]) end,
	get_template_materials=function(id)
		local template = templates[id]
		if not template then return nil end
		local result = {}
		for _,step in ipairs(template.steps) do
			result[step.item] = (result[step.item] or 0)+1
		end
		return result
	end,
}
core = {registered_nodes={},registered_items={}}
local function block(name, group)
	core.registered_nodes[name] = {walkable=true,node_box={type="regular"}}
	core.registered_items[name] = {type="node"}
	definitions_groups[name] = {[group]=1}
end
definitions_groups = {}
block("default:cobble","stone")
block("default:stonebrick","stone")
block("default:wood","wood")
block("default:pine_wood","wood")
block("default:gravel","gravel")
core.registered_items["beds:bed_bottom"] = {type="node"}
core.registered_nodes["beds:bed_bottom"] = {walkable=false}
core.get_item_group = function(name,group)
	return (definitions_groups[name] or {})[group] or 0
end
core.register_build_template = register
freeminer_villagers.register_build_template = register
dofile("mods/freeminer/freeminer_villagers/fm_flexible_build.lua")
local api = freeminer_villagers
assert(register("test_house", {version=1,title="Test house",steps={
	{pos={x=0,y=0,z=0},support={x=0,y=-1,z=0},item="default:wood",node={name="default:wood"}},
	{pos={x=0,y=1,z=0},support={x=0,y=0,z=0},item="default:cobble",node={name="default:cobble"}},
	{pos={x=0,y=2,z=0},support={x=0,y=1,z=0},item="default:cobble",node={name="default:cobble"}},
	{pos={x=1,y=1,z=0},support={x=1,y=0,z=0},item="beds:bed_bottom",node={name="beds:bed_bottom"}},
}}))
local flexible_id = assert(api.register_flexible_build_template("test_house", {
	["default:wood"]={name="planks",groups={"wood"}},
	["default:cobble"]={name="masonry",groups={"stone"}},
}))
assert(api.build_template_is_flexible(flexible_id))
assert(api.get_template_materials(flexible_id)["default:cobble"] == 2)
local flexible_ready, flexible_bill = api.resolve_build_template_materials(flexible_id, {
	["default:pine_wood"]=1, ["default:stonebrick"]=2, ["beds:bed_bottom"]=1,
})
assert(flexible_ready and flexible_bill["default:pine_wood"] == 1 and
	flexible_bill["default:stonebrick"] == 2)
local supplied, bill, definition = api.resolve_build_template_materials("test_house", {
	["default:wood"]=1,["default:pine_wood"]=1,
	["default:cobble"]=1,["default:stonebrick"]=2,["beds:bed_bottom"]=1,
})
assert(supplied)
assert(bill["default:pine_wood"] == nil and bill["default:wood"] == 1)
assert(bill["default:stonebrick"] == 2)
local frozen_id, frozen_definition = api.freeze_resolved_build_template("test_house",definition)
assert(frozen_id == flexible_id.."_1")
-- The resolved node names and fixed bed survive independently of later stock.
definition = frozen_definition
assert(definition.steps[1].item=="default:wood" and definition.steps[1].node.name=="default:wood")
assert(definition.steps[2].item=="default:stonebrick")
assert(definition.steps[4].item=="beds:bed_bottom")
assert(definition.steps[4].node.name=="beds:bed_bottom")
-- A fragmented palette is allowed without losing exact per-cell assignments.
local mixed_ok, mixed_bill, mixed_def = api.resolve_build_template_materials("test_house", {
	["default:pine_wood"]=1,["default:wood"]=0,
	["default:cobble"]=1,["default:stonebrick"]=1,["beds:bed_bottom"]=1,
})
assert(mixed_ok and mixed_bill["default:cobble"]==1)
assert(mixed_bill["default:stonebrick"]==1)
assert(mixed_def.steps[2].node.name ~= mixed_def.steps[3].node.name or
	mixed_def.steps[2].node.name=="default:cobble")
assert(not api.resolve_build_template_materials("test_house",{}))
assert(register("road_test", {version=1,title="Road",steps={
	{pos={x=0,y=0,z=0},support={x=0,y=-1,z=0},item="default:gravel",node={name="default:gravel"}},
}}))
local link = {template="road_test",origin={x=10,y=1,z=10},cells={
	{x=10,y=1,z=10},{x=11,y=1,z=10},
}}
local road_id, road_definition, first_item = api.create_flexible_road_template(link, {
	["default:gravel"]=0,["default:cobble"]=1,["default:stonebrick"]=1,
})
assert(road_id and road_id ~= link.template)
assert(first_item=="default:cobble" or first_item=="default:stonebrick")
assert(road_definition.steps[1].node.name ~= road_definition.steps[2].node.name)
assert(road_definition.steps[1].pos.x==0 and road_definition.steps[2].pos.x==1)
assert(api.can_supply_road_materials(2,{["default:stonebrick"]=2}))
-- Both stair and level policies register without renaming the legacy IDs.
block("default:stone","stone")
local variant_base = {version=1,title="Variant",steps={{
	pos={x=0,y=0,z=0},item="default:wood",node={name="default:wood"}},}}
assert(register("test_variant_house",variant_base))
local variant_stairs = copy(variant_base)
table.insert(variant_stairs.steps,{pos={x=-1,y=-1,z=0},
	item="default:cobble",node={name="default:cobble"}})
assert(register("test_variant_house_stairs",variant_stairs))
api._house_plank_templates = {["default:wood"]="test_variant_house_stairs"}
core.register_on_mods_loaded = function(callback) callback() end
dofile("mods/freeminer/freeminer_villagers/fm_flexible_build.lua")
local family = api._house_variant_families.test_variant_house_stairs_flexible
assert(family and #family==2 and family[1]=="test_variant_house_stairs_flexible" and
	family[2]=="test_variant_house_flexible")
assert(api._house_plank_templates["default:wood"]=="test_variant_house_stairs_flexible")
assert(api.build_template_is_flexible(family[1]) and
	api.build_template_is_flexible(family[2]))
assert(#templates.test_variant_house.steps==1 and
	#templates.test_variant_house_stairs.steps==2)
print("flexible construction palettes and road surfaces passed")
