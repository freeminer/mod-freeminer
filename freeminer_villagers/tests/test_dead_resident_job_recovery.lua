local saved = 0
local save_ok = true
local nodes = {}
local function key(pos)
	return pos.x .. ":" .. pos.y .. ":" .. pos.z
end
core = {
	get_node_or_nil=function(pos) return nodes[key(pos)] or {name="air"} end,
	is_protected=function() return false end,
	log=function() end,
}
freeminer_villagers = {
	_copy=function(value)
		if type(value) ~= "table" then return value end
		local result = {}
		for k, child in pairs(value) do result[k] = freeminer_villagers._copy(child) end
		return result
	end,
	_position=function(value) return value end,
	_save=function() saved=saved+1;return save_ok end,
	is_safe_node_position=function() return true end,
	resident_inventory_pending_delivery_count=function() return 0 end,
	_build_cell_matches=function(expected,node) return expected.name==node.name end,
}
dofile("mods/freeminer/freeminer_villagers/fm_job_recovery.lua")
local gather_pos={x=1,y=2,z=3}
local placed_pos={x=4,y=2,z=3}
local retry_pos={x=7,y=2,z=3}
nodes[key(gather_pos)]={name="air"}
nodes[key(placed_pos)]={name="default:wood"}
nodes[key(retry_pos)]={name="air"}
local spent_gather={id=1,kind="gather",resident="dead",area_id="woodlot",
	harvest_phase="prepared",harvest_resident="dead",work_pos=gather_pos,
	expected={name="default:tree"}}
local completed_build={id=2,kind="build",resident="dead",build_item="default:wood",
	build_phase="prepared",before="default:wood",target=placed_pos,work_pos=placed_pos,
	stockpile={x=0,y=0,z=0},expected={name="default:wood"}}
local retry_build={id=3,kind="build",resident="dead",build_item="default:wood",
	build_phase="prepared",before="default:wood",target=retry_pos,work_pos=retry_pos,
	stockpile={x=0,y=0,z=0},expected={name="default:wood"}}
local village={id="v",stockpile={x=0,y=0,z=0},residents={},
	jobs={spent_gather,completed_build,retry_build}}
local ok,changed=freeminer_villagers.recover_unleased_job_assignments(village,{})
assert(ok and changed and saved==1)
assert(spent_gather.dispersed and not spent_gather.resident and
	spent_gather.harvest_phase==nil,
	"a dead worker's changed prepared harvest must not retry the dig forever")
assert(completed_build.build_phase=="placed" and not completed_build.build_item and
	not completed_build.resident,
	"a placed build node should advance after its worker dies")
assert(retry_build.build_phase==nil and retry_build.build_item==nil and
	not retry_build.resident and retry_build.target.x==0,
	"an unplaced build should return to stock for a replacement worker")

local clearance={id=5,kind="gather",managed_adapter="stuck_path_cut",
	resident="worker",area_id="path_repair",work_pos=gather_pos,
	expected={name="default:dirt"}}
village.residents={worker={carried="",inventory={}}}
village.jobs={clearance}
local before_clearance_save=saved
ok,changed=freeminer_villagers.recover_unleased_job_assignments(village,{})
assert(ok and not changed and saved==before_clearance_save and
	clearance.resident=="worker",
	"a stuck-path cut should stay with the resident whose stance was validated")
village.residents={}
ok,changed=freeminer_villagers.recover_unleased_job_assignments(village,{})
assert(ok and changed and not clearance.resident,
	"a dead clearance owner must release its cut for a surviving resident")

local stale_build={id=9,kind="build",resident="worker",build_item="default:torch",
	build_phase="prepared",before="air",target={x=5,y=2,z=3},
	stock_target={x=0,y=0,z=0},work_pos={x=5,y=2,z=3},
	expected={name="default:torch"}}
village.residents={worker={carried="",inventory={}}}
village.jobs={stale_build}
ok,changed=freeminer_villagers.recover_unleased_job_assignments(village,{})
assert(ok and changed and not stale_build.resident and not stale_build.build_item and
	stale_build.build_phase==nil and stale_build.target.x==0,
	"a prepared build with missing worker cargo must return to stock for a fresh claim")

local empty_delivery={id=6,kind="deliver",resident="worker",
	inventory_delivery=true,actor="village"}
village.residents={worker={carried="",inventory={}}}
village.jobs={empty_delivery}
ok,changed=freeminer_villagers.recover_unleased_job_assignments(village,{})
assert(ok and changed and #village.jobs==0,
	"an unleased inventory delivery with no cargo must be retired")
local required_delivery={id=7,kind="deliver",resident="worker",
	inventory_delivery=true,actor="village"}
local dependent={id=8,kind="build",depends_on={7}}
village.jobs={required_delivery,dependent}
ok,changed=freeminer_villagers.recover_unleased_job_assignments(village,{})
assert(ok and not changed and #village.jobs==2 and village.jobs[1]==required_delivery,
	"an empty delivery that another job depends on must remain queued")
village.jobs={empty_delivery}
save_ok=false
local saved_delivery,delivery_error=
	freeminer_villagers.recover_unleased_job_assignments(village,{})
assert(not saved_delivery and delivery_error=="could not save recovered job assignments" and
	#village.jobs==1 and village.jobs[1]==empty_delivery,
	"a failed stale-delivery cleanup save must restore its job")

local failed={id=4,kind="gather",resident="dead",area_id="woodlot",
	harvest_phase="prepared",harvest_resident="dead",work_pos=gather_pos,
	expected={name="default:tree"}}
village.jobs={failed}
save_ok=false
local rejected,reason=freeminer_villagers.recover_unleased_job_assignments(village,{})
assert(not rejected and reason=="could not save recovered job assignments" and
	failed.resident=="dead" and failed.harvest_phase=="prepared" and not failed.dispersed,
	"failed recovery saves must retain the previous job state")
print("dead resident job recovery checks passed")
