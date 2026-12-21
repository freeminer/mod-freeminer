local function copy(value)
	if type(value) ~= "table" then return value end
	local result = {}
	for key, entry in pairs(value) do result[key]=copy(entry) end
	return result
end
local templates = {}
local valid_id = dofile("mods/freeminer/freeminer_villagers/fm_village_store.lua")({
	api={},MAX_COORD=30800,MAX_FIELD_EXPANSION_CURSOR=262143,
	MAX_JOBS=512,MAX_RESIDENTS=128,
}).valid_id
local function register(id, definition)
	if not valid_id(id) then return false,"invalid concrete template ID" end
	if templates[id] then return false,"duplicate template" end
	templates[id]=copy(definition)
	return true
end
freeminer_villagers = {
	_copy=copy,register_build_template=register,
	get_build_template_definition=function(id, saved)
		if not templates[id] and saved then register(id,saved) end
		return templates[id] and copy(templates[id])
	end,
	get_template_materials=function(id)
		local result = {}
		for _,step in ipairs((templates[id] or {}).steps or {}) do
			result[step.item]=(result[step.item] or 0)+1
		end
		return next(result) and result or nil
	end,
}
local groups = {}
core = {
	registered_nodes={},registered_items={},
	get_item_group=function(name,group)
		return ((groups[name] or {})[group]) or 0
	end,
}
local function block(name, group)
	core.registered_nodes[name]={walkable=true,node_box={type="regular"}}
	core.registered_items[name]={type="node"}
	groups[name] = {[group]=1}
end
for _,spec in ipairs({{"default:wood","wood"},{"default:pine_wood","wood"},
		{"default:cobble","stone"},{"default:stonebrick","stone"}}) do
	block(spec[1],spec[2])
end
local digest_inputs, digest_count = {}, 0
core.native_village_template_identity = function(base,canonical)
	assert(type(base)=="string" and #base<=64 and type(canonical)=="string")
	local key=base.."\0"..canonical
	if not digest_inputs[key] then
		digest_count = digest_count + 1
		digest_inputs[key]=string.format("%024x",digest_count)
	end
	return digest_inputs[key]
end
local api = freeminer_villagers
dofile("mods/freeminer/freeminer_villagers/fm_flexible_identity.lua")
dofile("mods/freeminer/freeminer_villagers/fm_flexible_build.lua")

local function register_base()
	assert(register("identity_house",{version=1,title="Identity",steps={
		{pos={x=0,y=0,z=0},item="default:wood",node={name="default:wood"}},
		{pos={x=0,y=1,z=0},item="default:cobble",node={name="default:cobble"}},
	}}))
	assert(api.register_flexible_build_template("identity_house",{
		["default:wood"]={name="planks",groups={"wood"}},
		["default:cobble"]={name="masonry",groups={"stone"}},
	}))
end
local function resolve(stock)
	local supplied,bill,definition,reason=api.resolve_build_template_materials("identity_house",stock)
	assert(supplied,reason)
	return definition
end
register_base()
local first_definition=resolve({["default:wood"]=1,["default:cobble"]=1})
local first_id,saved=assert(api.freeze_resolved_build_template("identity_house",first_definition))
local same_id=api.freeze_resolved_build_template("identity_house",copy(first_definition))
assert(same_id==first_id,"identical concrete definitions should share their digest")

-- Schema maps are canonical; the ordered construction steps are not reordered.
local ordered={version=1,steps={{pos={x=0,y=0,z=0},item="default:wood"},{item="default:cobble"}}}
local shuffled={steps={{item="default:cobble"},{item="default:wood",pos={z=0,y=0,x=0}}},version=1}
local repeated, ordered_error=api.concrete_template_identity("identity_house",ordered)
assert(repeated,ordered_error)
local shuffled_id,shuffled_error=api.concrete_template_identity("identity_house",shuffled)
assert(shuffled_id,shuffled_error)
assert(repeated~=shuffled_id,
	"step order must change the concrete construction identity")
local map_order={steps={{item="default:wood",pos={z=0,y=0,x=0}},
	{item="default:cobble"}},version=1}
assert(repeated==api.concrete_template_identity("identity_house",map_order),
	"map insertion order must not change the identity")
local cyclic={version=1};cyclic.loop=cyclic
assert(not api.concrete_template_identity("identity_house",cyclic),
	"cyclic template data must not recurse or register")

-- Recreate the process-local policy and registry but not the saved project's
-- lazily materialized definition. A different palette must not steal its ID.
templates={}
dofile("mods/freeminer/freeminer_villagers/fm_flexible_build.lua")
register_base()
local other_definition=resolve({["default:pine_wood"]=1,["default:stonebrick"]=1})
local other_id=assert(api.freeze_resolved_build_template("identity_house",other_definition))
assert(other_id~=first_id,"restart palette generation collided with a saved material plan")
local restored=api.get_build_template_definition(first_id,saved)
assert(restored and restored.steps[1].item=="default:wood",
	"saved material palette was overwritten during restoration")
local duplicate_id=api.freeze_resolved_build_template("identity_house",copy(other_definition))
assert(duplicate_id==other_id,"same post-restart palette should not duplicate registration")
assert((templates[other_id] or {}).steps and #other_id<=64 and valid_id(other_id))
local long_base="starter_house_acacia_wood_stairs_flexible"
assert(#long_base>39)
local long_definition={version=1,steps={{item="default:wood"}}}
local long_id,long_error=api.concrete_template_identity(long_base,long_definition)
assert(type(long_id)=="string" and #long_id==64 and valid_id(long_id),
	"long prefixes must still produce a valid 64-byte durable ID: "..tostring(long_error))
assert(long_id:sub(1,39)==long_base:sub(1,39) and long_id:sub(40,40)=="_",
	"the bounded durable ID must retain the starter family prefix")
local long_digest=long_id:sub(41)
assert(#long_digest==24 and long_digest:match("^[0-9a-f]+$"),
	"the complete canonical digest suffix must be retained")
local managed_project={template=long_id}
assert(managed_project.template:match("^starter_house"),
	"the starter construction manager prefix must match bounded flexible IDs")
local changed_base=long_base.."_alternate"
local changed_id=assert(api.concrete_template_identity(changed_base,long_definition))
assert(changed_base:sub(1,39)==long_base:sub(1,39) and changed_id~=long_id,
	"the complete base ID, not only its visible prefix, must affect the identity")
print("restart-stable concrete template identities passed")
