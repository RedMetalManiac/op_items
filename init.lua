local modname = minetest.get_current_modname()

local S = minetest.get_translator and minetest.get_translator(modname) or function(text)
	return text
end

local GRAVITY_ACCEL = 9.81
local CUSTOM_GRAVITY_MAX_SPEED = 18

local gravity_modes = {
	{label = S("normal down"), vector = {x = 0, y = -1, z = 0}, normal = true},
	{label = S("up"), vector = {x = 0, y = 1, z = 0}},
	{label = S("north"), vector = {x = 0, y = 0, z = 1}},
	{label = S("south"), vector = {x = 0, y = 0, z = -1}},
	{label = S("east"), vector = {x = 1, y = 0, z = 0}},
	{label = S("west"), vector = {x = -1, y = 0, z = 0}},
}

local player_gravity_mode = {}
local player_original_gravity = {}
local player_regen_until = {}
local player_invincible_until = {}
local player_thunder_armor_until = {}
local player_portal_return_pos = {}
local player_undo_snapshots = {}
local player_remote_tnt_positions = {}
local player_superfruit_until = {}
local player_superfruit_had_fly = {}
local player_speed_boots_until = {}
local player_superman_until = {}
local player_phase_until = {}
local player_thor_strike = {}
local player_pocket_leggings_active = {}
local player_pocket_leggings_base_size = {}
local frozen_objects = {}
local regen_timer = 0
local op_job_queue = {}

local settings = minetest.settings
local OP_JOB_NODE_BUDGET = tonumber(settings and settings:get("op_items_job_nodes_per_step")) or 900
local OP_JOB_CHUNK_SIZE = tonumber(settings and settings:get("op_items_job_chunk_size")) or 220
local OP_MAX_QUEUED_JOBS = tonumber(settings and settings:get("op_items_max_queued_jobs")) or 24
local PARTICLE_SCALE = tonumber(settings and settings:get("op_items_particles_scale")) or 0.35
local PARTICLE_CAP = tonumber(settings and settings:get("op_items_particles_cap")) or 180

if OP_JOB_NODE_BUDGET < 150 then
	OP_JOB_NODE_BUDGET = 150
end
if OP_JOB_CHUNK_SIZE < 40 then
	OP_JOB_CHUNK_SIZE = 40
end
if OP_MAX_QUEUED_JOBS < 4 then
	OP_MAX_QUEUED_JOBS = 4
end
if PARTICLE_SCALE < 0.05 then
	PARTICLE_SCALE = 0.05
elseif PARTICLE_SCALE > 1 then
	PARTICLE_SCALE = 1
end
if PARTICLE_CAP < 8 then
	PARTICLE_CAP = 8
end

local diamond_candidates = {
	"default:diamondblock",
	"mcl_core:diamondblock",
	"mcl_core:diamond_block",
	"mcl_core:block_diamond",
	modname .. ":diamond_block",
}

local ore_candidates = {
	"default:stone_with_coal",
	"default:stone_with_iron",
	"default:stone_with_copper",
	"default:stone_with_tin",
	"default:stone_with_gold",
	"default:stone_with_mese",
	"default:stone_with_diamond",
	"moreores:mineral_silver",
	"moreores:mineral_mithril",
	"mcl_core:stone_with_coal",
	"mcl_core:stone_with_iron",
	"mcl_core:stone_with_gold",
	"mcl_core:stone_with_redstone",
	"mcl_core:stone_with_lapis",
	"mcl_core:stone_with_diamond",
	modname .. ":gold_ore",
}

local steel_candidates = {
	"default:steelblock",
	"mcl_core:ironblock",
	"mcl_core:iron_block",
	modname .. ":steel_block",
}

local gold_ore_candidates = {
	"default:stone_with_gold",
	"mcl_core:stone_with_gold",
	"mcl_core:gold_ore",
	modname .. ":gold_ore",
}

local lucky_tool_items = {}

local function v_add(a, b)
	return {x = a.x + b.x, y = a.y + b.y, z = a.z + b.z}
end

local function v_sub(a, b)
	return {x = a.x - b.x, y = a.y - b.y, z = a.z - b.z}
end

local function v_mul(a, n)
	return {x = a.x * n, y = a.y * n, z = a.z * n}
end

local function v_dot(a, b)
	return a.x * b.x + a.y * b.y + a.z * b.z
end

local function v_length(a)
	return math.sqrt(a.x * a.x + a.y * a.y + a.z * a.z)
end

local function round_pos(pos)
	return {
		x = math.floor(pos.x + 0.5),
		y = math.floor(pos.y + 0.5),
		z = math.floor(pos.z + 0.5),
	}
end

local function get_player_name(player)
	if player and player:is_player() then
		return player:get_player_name()
	end
	return ""
end

local function tell(player, message)
	local name = get_player_name(player)
	if name ~= "" then
		minetest.chat_send_player(name, message)
	end
end

local function is_protected(pos, name)
	return name and name ~= "" and minetest.is_protected(pos, name)
end

local function warn_protected(pos, player)
	local name = get_player_name(player)
	if name ~= "" then
		if minetest.record_protection_violation then
			minetest.record_protection_violation(pos, name)
		end
		tell(player, S("That area is protected."))
	end
end

local function can_change(pos, player)
	local name = get_player_name(player)
	if is_protected(pos, name) then
		warn_protected(pos, player)
		return false
	end
	return true
end

local function set_object_hp(obj, hp, reason)
	if not obj or not obj.set_hp then
		return
	end

	local ok = pcall(function()
		obj:set_hp(hp, reason)
	end)
	if not ok then
		obj:set_hp(hp)
	end
end

local function punch_object(obj, puncher, damage)
	if not obj or not obj.punch then
		return
	end

	local dir = {x = 0, y = 1, z = 0}
	if puncher and puncher.get_pos and obj.get_pos then
		local p1 = puncher:get_pos()
		local p2 = obj:get_pos()
		if p1 and p2 then
			local diff = v_sub(p2, p1)
			local len = v_length(diff)
			if len > 0 then
				dir = v_mul(diff, 1 / len)
			end
		end
	end

	pcall(function()
		obj:punch(puncher, 1.0, {
			full_punch_interval = 0.1,
			damage_groups = {fleshy = damage},
		}, dir)
	end)
end

local function damage_object(obj, puncher, damage)
	if not obj then
		return
	end

	punch_object(obj, puncher, damage)
	local hp = obj.get_hp and obj:get_hp()
	if hp and hp > 0 then
		set_object_hp(obj, math.max(0, hp - damage), {type = "punch", puncher = puncher})
	end
end

local function kill_object(obj, puncher)
	if not obj then
		return
	end

	punch_object(obj, puncher, 100000)
	set_object_hp(obj, 0, {type = "punch", puncher = puncher})

	local hp = obj.get_hp and obj:get_hp()
	if hp and hp > 0 and not obj:is_player() then
		obj:remove()
	end
end

local function get_diamond_block()
	for _, name in ipairs(diamond_candidates) do
		if minetest.registered_nodes[name] then
			return name
		end
	end
	return modname .. ":diamond_block"
end

local function get_registered_nodes(candidates, fallback)
	local registered = {}
	for _, name in ipairs(candidates) do
		if minetest.registered_nodes[name] then
			registered[#registered + 1] = name
		end
	end

	if #registered == 0 and fallback and minetest.registered_nodes[fallback] then
		registered[1] = fallback
	end

	return registered
end

local function get_steel_block()
	local nodes = get_registered_nodes(steel_candidates, modname .. ":steel_block")
	return nodes[1]
end

local function get_gold_ore()
	local nodes = get_registered_nodes(gold_ore_candidates, modname .. ":gold_ore")
	return nodes[1]
end

local function get_first_registered(candidates, fallback)
	for _, name in ipairs(candidates) do
		if minetest.registered_nodes[name] then
			return name
		end
	end
	if fallback and minetest.registered_nodes[fallback] then
		return fallback
	end
	return "air"
end

local function is_creative_enabled(name)
	if minetest.is_creative_enabled then
		return minetest.is_creative_enabled(name)
	end
	return minetest.settings and minetest.settings:get_bool("creative_mode")
end

local function copy_pos(pos)
	return {x = pos.x, y = pos.y, z = pos.z}
end

local function add_scaled_particlespawner(def)
	local spec = {}
	for k, v in pairs(def) do
		spec[k] = v
	end
	local amount = tonumber(spec.amount) or 0
	spec.amount = math.floor(math.min(PARTICLE_CAP, amount * PARTICLE_SCALE) + 0.5)
	if spec.amount < 1 then
		return
	end
	minetest.add_particlespawner(spec)
end

local function add_scaled_particle(def)
	if PARTICLE_SCALE >= 1 or math.random() <= PARTICLE_SCALE then
		minetest.add_particle(def)
	end
end

local function queue_op_job(job)
	if #op_job_queue >= OP_MAX_QUEUED_JOBS then
		local player = minetest.get_player_by_name(job.owner_name or "")
		if player then
			tell(player, S("OP action queue is full right now. Try again in a moment."))
		end
		return false
	end
	op_job_queue[#op_job_queue + 1] = job
	return true
end

local function process_op_jobs()
	local budget = OP_JOB_NODE_BUDGET
	local turns = 0
	while budget > 0 and #op_job_queue > 0 and turns < OP_MAX_QUEUED_JOBS do
		turns = turns + 1
		local job = table.remove(op_job_queue, 1)
		local slice = math.min(OP_JOB_CHUNK_SIZE, budget)
		local ok, used, done = pcall(job.step, slice)
		if not ok then
			local player = minetest.get_player_by_name(job.owner_name or "")
			if player then
				tell(player, S("An OP action failed before finishing."))
			end
		else
			local consumed = tonumber(used) or slice
			if consumed < 1 then
				consumed = 1
			end
			budget = budget - math.min(consumed, slice)
			if done then
				if job.finish then
					pcall(job.finish)
				end
			else
				op_job_queue[#op_job_queue + 1] = job
			end
		end
	end
end

local function start_undo_snapshot(owner_name, label)
	if not owner_name or owner_name == "" then
		return nil
	end

	return {
		owner = owner_name,
		label = label or S("OP effect"),
		nodes = {},
		order = {},
	}
end

local function snapshot_node(snapshot, pos)
	if not snapshot then
		return
	end

	local rounded = round_pos(pos)
	local key = minetest.pos_to_string(rounded)
	if snapshot.nodes[key] then
		return
	end

	local node = minetest.get_node_or_nil(rounded)
	if not node or node.name == "ignore" then
		return
	end

	local meta_table = nil
	local meta = minetest.get_meta(rounded)
	if meta then
		meta_table = meta:to_table()
	end

	snapshot.nodes[key] = {
		pos = rounded,
		node = {name = node.name, param1 = node.param1, param2 = node.param2},
		meta = meta_table,
	}
	snapshot.order[#snapshot.order + 1] = key
end

local function commit_undo_snapshot(snapshot)
	if snapshot and #snapshot.order > 0 then
		player_undo_snapshots[snapshot.owner] = snapshot
	end
end

local function restore_undo_snapshot(player)
	local name = get_player_name(player)
	local snapshot = player_undo_snapshots[name]
	if not snapshot then
		tell(player, S("No OP item effect to undo."))
		return
	end

	local restored = 0
	local skipped = 0
	for i = #snapshot.order, 1, -1 do
		local entry = snapshot.nodes[snapshot.order[i]]
		if entry then
			if is_protected(entry.pos, name) then
				skipped = skipped + 1
			else
				minetest.set_node(entry.pos, entry.node)
				if entry.meta then
					minetest.get_meta(entry.pos):from_table(entry.meta)
				end
				restored = restored + 1
			end
		end
	end

	player_undo_snapshots[name] = nil
	tell(player, S("Undid ") .. snapshot.label .. S(": restored ") .. restored .. S(" nodes."))
	if skipped > 0 then
		tell(player, S("Skipped ") .. skipped .. S(" protected nodes."))
	end
end

local function set_player_fly_priv(name, enabled)
	if not name or name == "" or not minetest.get_player_privs or not minetest.set_player_privs then
		return
	end

	local privs = minetest.get_player_privs(name)
	privs.fly = enabled or nil
	pcall(function()
		minetest.set_player_privs(name, privs)
	end)
end

local function get_equipped_armor(player)
	if armor and armor.get_weared_armor_elements then
		return armor:get_weared_armor_elements(player)
	end
	return nil
end

local function has_equipped_armor(player, element, item_name)
	local equipped = get_equipped_armor(player)
	return equipped and equipped[element] == item_name
end

local function is_superman_active(player)
	local name = get_player_name(player)
	if name == "" then
		return false
	end

	local now = minetest.get_gametime()
	return (player_superman_until[name] and now <= player_superman_until[name]) or
		has_equipped_armor(player, "torso", modname .. ":superman_chestplate")
end

local function refresh_op_player_physics(player)
	if not player then
		return
	end

	local name = get_player_name(player)
	local now = minetest.get_gametime()
	local speed = 1
	local jump = 1
	local active = false

	if player_superfruit_until[name] and now <= player_superfruit_until[name] then
		speed = math.max(speed, 1.5)
		jump = math.max(jump, 3)
		active = true
	end

	if player_phase_until[name] and now <= player_phase_until[name] then
		speed = math.max(speed, 2.2)
		jump = math.max(jump, 1.8)
		active = true
	end

	if is_superman_active(player) then
		speed = math.max(speed, 2.5)
		jump = math.max(jump, 5)
		active = true
	end

	if player_speed_boots_until[name] and now <= player_speed_boots_until[name] then
		speed = math.max(speed, 4)
		active = true
	end

	if armor and armor.get_weared_armor_elements then
		local equipped = get_equipped_armor(player)
		if equipped and equipped.feet == modname .. ":superspeed_boots" then
			speed = math.max(speed, 4)
			active = true
		end
	end

	if active then
		player:set_physics_override({speed = speed, jump = jump})
	elseif armor and armor.set_player_armor then
		armor:set_player_armor(player)
	else
		player:set_physics_override({speed = 1, jump = 1})
	end
end

local function activate_superfruit(player)
	local name = get_player_name(player)
	if name == "" then
		return
	end

	local now = minetest.get_gametime()
	local privs = minetest.get_player_privs and minetest.get_player_privs(name) or {}
	if player_superfruit_had_fly[name] == nil then
		player_superfruit_had_fly[name] = privs.fly and true or false
	end

	player_superfruit_until[name] = now + 45
	player_regen_until[name] = math.max(player_regen_until[name] or 0, now + 45)
	set_player_fly_priv(name, true)
	refresh_op_player_physics(player)
end

local function clear_superfruit(player)
	local name = get_player_name(player)
	if name == "" then
		return
	end

	player_superfruit_until[name] = nil
	if player_superfruit_had_fly[name] == false then
		set_player_fly_priv(name, false)
	end
	player_superfruit_had_fly[name] = nil
	refresh_op_player_physics(player)
end

local function activate_speed_boots_fallback(player)
	local name = get_player_name(player)
	if name == "" then
		return
	end

	player_speed_boots_until[name] = minetest.get_gametime() + 60
	refresh_op_player_physics(player)
	tell(player, S("Superspeed active for 60 seconds."))
end

local function activate_superman_fallback(player)
	local name = get_player_name(player)
	if name == "" then
		return
	end

	player_superman_until[name] = minetest.get_gametime() + 60
	refresh_op_player_physics(player)
	tell(player, S("Superman power active for 60 seconds."))
end

local function activate_phase_bar(player)
	local name = get_player_name(player)
	if name == "" then
		return
	end

	player_phase_until[name] = minetest.get_gametime() + 30
	refresh_op_player_physics(player)
	tell(player, S("Phase mode active for 30 seconds. Walk into a wall to pass through it."))
end

local function set_pocket_leggings_active(player, active)
	local name = get_player_name(player)
	local inv = player and player:get_inventory()
	if name == "" or not inv then
		return
	end

	if active then
		if player_pocket_leggings_active[name] then
			return
		end

		local base_size = inv:get_size("main")
		player_pocket_leggings_base_size[name] = base_size
		if base_size < 64 then
			inv:set_size("main", 64)
		end
		player_pocket_leggings_active[name] = true
		tell(player, S("Pocket leggings expanded your inventory."))
		return
	end

	if not player_pocket_leggings_active[name] then
		return
	end

	local base_size = player_pocket_leggings_base_size[name] or 32
	local current_size = inv:get_size("main")
	local pos = player:get_pos()
	for i = base_size + 1, current_size do
		local stack = inv:get_stack("main", i)
		if not stack:is_empty() then
			minetest.add_item(pos, stack)
			inv:set_stack("main", i, "")
		end
	end
	if current_size > base_size then
		inv:set_size("main", base_size)
	end

	player_pocket_leggings_active[name] = nil
	player_pocket_leggings_base_size[name] = nil
	tell(player, S("Pocket leggings removed. Extra pocket items were dropped nearby."))
end

local function register_pocket_inventory_page()
	if not (sfinv and sfinv.register_page) then
		return
	end

	sfinv.register_page(modname .. ":pockets", {
		title = S("Pockets"),
		is_in_nav = function(self, player)
			return player_pocket_leggings_active[player:get_player_name()] == true
		end,
		get = function(self, player, context)
			local formspec = "label[0,0;" .. minetest.formspec_escape(S("Pocket Leggings Inventory")) .. "]" ..
				"list[current_player;main;0,0.5;8,8;]" ..
				"listring[current_player;main]"
			return sfinv.make_formspec(player, context, formspec, true)
		end,
	})
end

local function give_or_drop_drops(pos, drops, player)
	if minetest.handle_node_drops then
		minetest.handle_node_drops(pos, drops, player)
		return
	end

	local inv = player and player.get_inventory and player:get_inventory()
	for _, drop in ipairs(drops) do
		local leftover = ItemStack(drop)
		if inv then
			leftover = inv:add_item("main", leftover)
		end
		if not leftover:is_empty() then
			minetest.add_item(pos, leftover)
		end
	end
end

local function remove_sphere(center, radius, owner_name, keep_drops, player, ragged_edge, snapshot)
	local removed = 0
	local skipped_protected = false
	local r2 = radius * radius

	for x = -radius, radius do
		for y = -radius, radius do
			for z = -radius, radius do
				local d2 = x * x + y * y + z * z
				if d2 <= r2 then
					local pos = {x = center.x + x, y = center.y + y, z = center.z + z}
					if is_protected(pos, owner_name) then
						skipped_protected = true
					else
						local should_remove = true
						if ragged_edge and d2 > (radius - 2) * (radius - 2) then
							should_remove = math.random() < 0.55
						end

						if should_remove then
							local node = minetest.get_node(pos)
							if node.name ~= "air" and node.name ~= "ignore" then
								local drops
								if keep_drops then
									local wielded_name = ""
									if player and player.get_wielded_item then
										wielded_name = player:get_wielded_item():get_name()
									end
									drops = minetest.get_node_drops(node.name, wielded_name)
								end

								snapshot_node(snapshot, pos)
								minetest.remove_node(pos)
								if drops then
									give_or_drop_drops(pos, drops, player)
								end
								removed = removed + 1
							end
						end
					end
				end
			end
		end
	end

	return removed, skipped_protected
end

local function strike_particles(pos, color)
	add_scaled_particlespawner({
		amount = 90,
		time = 0.25,
		minpos = {x = pos.x - 0.2, y = pos.y, z = pos.z - 0.2},
		maxpos = {x = pos.x + 0.2, y = pos.y + 18, z = pos.z + 0.2},
		minvel = {x = -0.3, y = -25, z = -0.3},
		maxvel = {x = 0.3, y = -15, z = 0.3},
		minexptime = 0.15,
		maxexptime = 0.45,
		minsize = 2,
		maxsize = 5,
		collisiondetection = false,
		glow = 14,
		texture = "default_mese_crystal.png^[colorize:" .. color .. ":190",
	})
end

local function blast_particles(pos)
	add_scaled_particlespawner({
		amount = 600,
		time = 1.2,
		minpos = {x = pos.x - 2, y = pos.y - 2, z = pos.z - 2},
		maxpos = {x = pos.x + 2, y = pos.y + 2, z = pos.z + 2},
		minvel = {x = -18, y = 3, z = -18},
		maxvel = {x = 18, y = 22, z = 18},
		minacc = {x = 0, y = -8, z = 0},
		maxacc = {x = 0, y = -12, z = 0},
		minexptime = 1.2,
		maxexptime = 2.8,
		minsize = 5,
		maxsize = 18,
		collisiondetection = false,
		glow = 10,
		texture = "default_mese_crystal.png^[colorize:#ff7a00:180",
	})
end

local function damage_radius(pos, radius, puncher, damage, include_puncher)
	for _, obj in ipairs(minetest.get_objects_inside_radius(pos, radius)) do
		if include_puncher or obj ~= puncher then
			damage_object(obj, puncher, damage)
		end
	end
end

local function nuclear_explode(pos, owner_name)
	local snapshot = start_undo_snapshot(owner_name, S("Nuclear Bomb"))
	snapshot_node(snapshot, pos)
	minetest.remove_node(pos)
	blast_particles(pos)
	minetest.sound_play("tnt_explode", {pos = pos, gain = 1.8, max_hear_distance = 128}, true)
	remove_sphere(round_pos(pos), 12, owner_name, false, nil, true, snapshot)
	damage_radius(pos, 18, nil, 1000, true)
	commit_undo_snapshot(snapshot)
end

local function small_explode(pos, owner_name)
	local snapshot = start_undo_snapshot(owner_name, S("Throwable Exploding Frisbee"))
	blast_particles(pos)
	minetest.sound_play("tnt_explode", {pos = pos, gain = 1.0, max_hear_distance = 64}, true)
	remove_sphere(round_pos(pos), 4, owner_name, false, nil, true, snapshot)
	damage_radius(pos, 7, nil, 90, true)
	commit_undo_snapshot(snapshot)
end

local function ore_burst(pos, owner_name)
	local ores = get_registered_nodes(ore_candidates, get_diamond_block())
	if #ores == 0 then
		return 0, false
	end

	local changed = 0
	local skipped_protected = false
	local center = round_pos(pos)
	local radius = 8
	local r2 = radius * radius
	local snapshot = start_undo_snapshot(owner_name, S("Ore Bomb"))

	for x = -radius, radius do
		for y = -radius, radius do
			for z = -radius, radius do
				if x * x + y * y + z * z <= r2 then
					local target = {x = center.x + x, y = center.y + y, z = center.z + z}
					if is_protected(target, owner_name) then
						skipped_protected = true
					else
						local node = minetest.get_node(target)
						if node.name ~= "air" and node.name ~= "ignore" then
							snapshot_node(snapshot, target)
							minetest.set_node(target, {name = ores[math.random(#ores)]})
							changed = changed + 1
						end
					end
				end
			end
		end
	end

	add_scaled_particlespawner({
		amount = 260,
		time = 0.8,
		minpos = {x = center.x - 3, y = center.y - 3, z = center.z - 3},
		maxpos = {x = center.x + 3, y = center.y + 3, z = center.z + 3},
		minvel = {x = -7, y = 0, z = -7},
		maxvel = {x = 7, y = 10, z = 7},
		minexptime = 0.8,
		maxexptime = 1.8,
		minsize = 2,
		maxsize = 8,
		collisiondetection = false,
		glow = 9,
		texture = "default_mineral_mese.png^[colorize:#ffd84d:160",
	})

	commit_undo_snapshot(snapshot)
	return changed, skipped_protected
end

local function give_lucky_tools(pos, player)
	local pool = {}
	for _, name in ipairs(lucky_tool_items) do
		if minetest.registered_items[name] then
			pool[#pool + 1] = name
		end
	end

	if #pool == 0 then
		return 0
	end

	local drops = {}
	for i = 1, 3 do
		drops[#drops + 1] = pool[math.random(#pool)]
	end

	local inv = player and player.get_inventory and player:get_inventory()
	for _, drop in ipairs(drops) do
		local stack = ItemStack(drop)
		if inv then
			stack = inv:add_item("main", stack)
		end
		if not stack:is_empty() then
			minetest.add_item(pos, stack)
		end
	end
	return #drops
end

local function pop_lucky_block(pos, player)
	if not can_change(pos, player) then
		return
	end

	local name = get_player_name(player)
	local snapshot = start_undo_snapshot(name, S("Lucky Block"))
	snapshot_node(snapshot, pos)
	minetest.remove_node(pos)
	commit_undo_snapshot(snapshot)
	local count = give_lucky_tools(pos, player)
	add_scaled_particlespawner({
		amount = 80,
		time = 0.35,
		minpos = {x = pos.x - 0.5, y = pos.y - 0.5, z = pos.z - 0.5},
		maxpos = {x = pos.x + 0.5, y = pos.y + 0.5, z = pos.z + 0.5},
		minvel = {x = -3, y = 1, z = -3},
		maxvel = {x = 3, y = 6, z = 3},
		minexptime = 0.5,
		maxexptime = 1.1,
		minsize = 2,
		maxsize = 6,
		collisiondetection = false,
		glow = 10,
		texture = "default_gold_block.png^[colorize:#ff66ff:120",
	})

	tell(player, S("Lucky block opened: ") .. count .. S(" tools awarded."))
end

local function can_replace_for_tree(pos, sapling_pos, owner_name)
	if is_protected(pos, owner_name) then
		return false
	end

	if pos.x == sapling_pos.x and pos.y == sapling_pos.y and pos.z == sapling_pos.z then
		return true
	end

	local node = minetest.get_node_or_nil(pos)
	if not node or node.name == "ignore" then
		return false
	end

	local def = minetest.registered_nodes[node.name]
	return node.name == "air" or (def and def.buildable_to) or (def and def.groups and def.groups.leaves)
end

local function grow_steel_gold_tree(pos, owner_name)
	local steel = get_steel_block()
	local ores = get_registered_nodes(ore_candidates, get_gold_ore())
	if not steel or #ores == 0 then
		return false
	end

	local placements = {}
	for y = 0, 5 do
		placements[#placements + 1] = {
			pos = {x = pos.x, y = pos.y + y, z = pos.z},
			name = steel,
		}
	end

	for y = 3, 7 do
		for x = -2, 2 do
			for z = -2, 2 do
				local distance = math.abs(x) + math.abs(z) + math.abs(y - 5)
				local is_trunk = x == 0 and z == 0 and y <= 5
				if distance <= 3 and not is_trunk then
					placements[#placements + 1] = {
						pos = {x = pos.x + x, y = pos.y + y, z = pos.z + z},
						name = ores[math.random(#ores)],
					}
				end
			end
		end
	end

	for _, placement in ipairs(placements) do
		if not can_replace_for_tree(placement.pos, pos, owner_name) then
			return false
		end
	end

	local snapshot = start_undo_snapshot(owner_name, S("Steel-Gold Sapling"))
	for _, placement in ipairs(placements) do
		snapshot_node(snapshot, placement.pos)
		minetest.set_node(placement.pos, {name = placement.name})
	end
	commit_undo_snapshot(snapshot)
	return true
end

local function grow_superfruit_tree(pos, owner_name)
	local trunk = get_first_registered({"default:tree", "mcl_core:tree", "mcl_core:oak_tree"}, modname .. ":steel_block")
	local leaves = modname .. ":superfruit_leaves"
	local fruit = modname .. ":superfruit_node"
	if not minetest.registered_nodes[leaves] or not minetest.registered_nodes[fruit] then
		return false
	end

	local placements = {}
	for y = 0, 5 do
		placements[#placements + 1] = {
			pos = {x = pos.x, y = pos.y + y, z = pos.z},
			name = trunk,
		}
	end

	for y = 3, 7 do
		for x = -2, 2 do
			for z = -2, 2 do
				local distance = math.abs(x) + math.abs(z) + math.abs(y - 5)
				local is_trunk = x == 0 and z == 0 and y <= 5
				if distance <= 3 and not is_trunk then
					local name = leaves
					if y <= 5 and math.random(1, 4) == 1 then
						name = fruit
					end
					placements[#placements + 1] = {
						pos = {x = pos.x + x, y = pos.y + y, z = pos.z + z},
						name = name,
					}
				end
			end
		end
	end

	for _, placement in ipairs(placements) do
		if not can_replace_for_tree(placement.pos, pos, owner_name) then
			return false
		end
	end

	local snapshot = start_undo_snapshot(owner_name, S("Superfruit Sapling"))
	for _, placement in ipairs(placements) do
		snapshot_node(snapshot, placement.pos)
		minetest.set_node(placement.pos, {name = placement.name})
	end
	commit_undo_snapshot(snapshot)
	return true
end

local function get_final_growth_stage(name)
	local current = name
	for i = 1, 32 do
		local prefix, number = current:match("^(.*_)(%d+)$")
		if not prefix or not number then
			break
		end

		local next_name = prefix .. (tonumber(number) + 1)
		if not minetest.registered_nodes[next_name] then
			break
		end
		current = next_name
	end
	return current
end

local function grow_single_plant(pos, owner_name, snapshot)
	if is_protected(pos, owner_name) then
		return false, true
	end

	local node = minetest.get_node(pos)
	local def = minetest.registered_nodes[node.name]
	if not def then
		return false, false
	end

	local final_stage = get_final_growth_stage(node.name)
	if final_stage ~= node.name then
		snapshot_node(snapshot, pos)
		minetest.set_node(pos, {name = final_stage, param2 = node.param2})
		return true, false
	end

	if def.on_timer then
		local old_name = node.name
		snapshot_node(snapshot, pos)
		pcall(function()
			def.on_timer(pos, 999)
		end)
		return minetest.get_node(pos).name ~= old_name, false
	end

	if node.name:find("cactus") or node.name:find("papyrus") then
		local grown = false
		for i = 1, 5 do
			local above = {x = pos.x, y = pos.y + i, z = pos.z}
			if is_protected(above, owner_name) then
				return grown, true
			end
			if minetest.get_node(above).name ~= "air" then
				break
			end
			snapshot_node(snapshot, above)
			minetest.set_node(above, {name = node.name})
			grown = true
		end
		return grown, false
	end

	return false, false
end

local function grow_plants_radius(pos, owner_name, radius, label, existing_snapshot)
	radius = radius or 50
	local center = round_pos(pos)
	local minp = {x = center.x - radius, y = center.y - radius, z = center.z - radius}
	local maxp = {x = center.x + radius, y = center.y + radius, z = center.z + radius}
	local nodes = minetest.find_nodes_in_area(minp, maxp, {
		"group:sapling",
		"group:flora",
		"group:plant",
		"group:seed",
		"group:grass",
		"group:flower",
	})

	local r2 = radius * radius
	local grown = 0
	local skipped_protected = false
	local snapshot = existing_snapshot or start_undo_snapshot(owner_name, label or S("Growth Bomb"))

	for _, target in ipairs(nodes) do
		local diff = v_sub(target, center)
		if v_dot(diff, diff) <= r2 then
			local changed, skipped = grow_single_plant(target, owner_name, snapshot)
			if changed then
				grown = grown + 1
			end
			if skipped then
				skipped_protected = true
			end
		end
	end

	add_scaled_particlespawner({
		amount = 400,
		time = 1.2,
		minpos = {x = center.x - 5, y = center.y - 1, z = center.z - 5},
		maxpos = {x = center.x + 5, y = center.y + 5, z = center.z + 5},
		minvel = {x = -5, y = 1, z = -5},
		maxvel = {x = 5, y = 10, z = 5},
		minexptime = 0.8,
		maxexptime = 2.2,
		minsize = 2,
		maxsize = 8,
		collisiondetection = false,
		glow = 8,
		texture = "default_grass.png^[colorize:#55ff55:150",
	})

	if not existing_snapshot then
		commit_undo_snapshot(snapshot)
	end
	return grown, skipped_protected
end

local function absorb_water_radius(pos, owner_name)
	local radius = 40
	local center = round_pos(pos)
	local minp = {x = center.x - radius, y = center.y - radius, z = center.z - radius}
	local maxp = {x = center.x + radius, y = center.y + radius, z = center.z + radius}
	local nodes = minetest.find_nodes_in_area(minp, maxp, {"group:water"})
	local snapshot = start_undo_snapshot(owner_name, S("Ocean Sponge Bomb"))
	local r2 = radius * radius
	local removed = 0
	local skipped_protected = false

	for _, target in ipairs(nodes) do
		local diff = v_sub(target, center)
		if v_dot(diff, diff) <= r2 then
			if is_protected(target, owner_name) then
				skipped_protected = true
			else
				snapshot_node(snapshot, target)
				minetest.remove_node(target)
				removed = removed + 1
			end
		end
	end

	add_scaled_particlespawner({
		amount = 300,
		time = 1.0,
		minpos = {x = center.x - 5, y = center.y - 2, z = center.z - 5},
		maxpos = {x = center.x + 5, y = center.y + 5, z = center.z + 5},
		minvel = {x = -4, y = 0, z = -4},
		maxvel = {x = 4, y = 8, z = 4},
		minexptime = 0.6,
		maxexptime = 1.5,
		minsize = 2,
		maxsize = 7,
		collisiondetection = false,
		glow = 6,
		texture = "default_water.png^[colorize:#66ccff:130",
	})

	commit_undo_snapshot(snapshot)
	return removed, skipped_protected
end

local function get_bonemeal_plants()
	local candidates = {
		"default:grass_5",
		"default:junglegrass",
		"flowers:rose",
		"flowers:tulip",
		"flowers:dandelion_yellow",
		"flowers:geranium",
		"flowers:viola",
		"flowers:mushroom_brown",
		"flowers:mushroom_red",
		"ethereal:strawberry_8",
	}
	local plants = {}
	for _, name in ipairs(candidates) do
		if minetest.registered_nodes[name] then
			plants[#plants + 1] = name
		end
	end
	return plants
end

local function bloom_random_plants(pos, owner_name, radius, snapshot)
	local plants = get_bonemeal_plants()
	if #plants == 0 then
		return 0, false
	end

	local center = round_pos(pos)
	local minp = {x = center.x - radius, y = center.y - 6, z = center.z - radius}
	local maxp = {x = center.x + radius, y = center.y + 6, z = center.z + radius}
	local grounds = minetest.find_nodes_in_area(minp, maxp, {
		"group:soil",
		"group:spreading_dirt_type",
		"default:dirt_with_grass",
		"default:dirt",
	})
	local r2 = radius * radius
	local placed = 0
	local skipped_protected = false

	for _, ground in ipairs(grounds) do
		if placed >= 350 then
			break
		end
		if math.random(1, 10) <= 3 then
			local target = {x = ground.x, y = ground.y + 1, z = ground.z}
			local diff = v_sub(target, center)
			if v_dot(diff, diff) <= r2 then
				if is_protected(target, owner_name) then
					skipped_protected = true
				elseif minetest.get_node(target).name == "air" then
					snapshot_node(snapshot, target)
					minetest.set_node(target, {name = plants[math.random(#plants)]})
					placed = placed + 1
				end
			end
		end
	end

	return placed, skipped_protected
end

local function super_bonemeal(pos, owner_name)
	local snapshot = start_undo_snapshot(owner_name, S("Super Bonemeal Wand"))
	local grown, skipped_a = grow_plants_radius(pos, owner_name, 50, S("Super Bonemeal Wand"), snapshot)
	local placed, skipped_b = bloom_random_plants(pos, owner_name, 30, snapshot)
	commit_undo_snapshot(snapshot)
	return grown + placed, skipped_a or skipped_b
end

local function queue_growth_bomb(pos, owner_name)
	local radius = 50
	local center = round_pos(pos)
	local minp = {x = center.x - radius, y = center.y - radius, z = center.z - radius}
	local maxp = {x = center.x + radius, y = center.y + radius, z = center.z + radius}
	local nodes = minetest.find_nodes_in_area(minp, maxp, {
		"group:sapling",
		"group:flora",
		"group:plant",
		"group:seed",
		"group:grass",
		"group:flower",
	})
	local r2 = radius * radius
	local snapshot = start_undo_snapshot(owner_name, S("Growth Bomb"))
	local index = 1
	local grown = 0
	local skipped_protected = false

	return queue_op_job({
		owner_name = owner_name,
		step = function(limit)
			local processed = 0
			while index <= #nodes and processed < limit do
				local target = nodes[index]
				index = index + 1
				processed = processed + 1
				local diff = v_sub(target, center)
				if v_dot(diff, diff) <= r2 then
					local changed, skipped = grow_single_plant(target, owner_name, snapshot)
					if changed then
						grown = grown + 1
					end
					if skipped then
						skipped_protected = true
					end
				end
			end
			return processed, index > #nodes
		end,
		finish = function()
			add_scaled_particlespawner({
				amount = 400,
				time = 1.2,
				minpos = {x = center.x - 5, y = center.y - 1, z = center.z - 5},
				maxpos = {x = center.x + 5, y = center.y + 5, z = center.z + 5},
				minvel = {x = -5, y = 1, z = -5},
				maxvel = {x = 5, y = 10, z = 5},
				minexptime = 0.8,
				maxexptime = 2.2,
				minsize = 2,
				maxsize = 8,
				collisiondetection = false,
				glow = 8,
				texture = "default_grass.png^[colorize:#55ff55:150",
			})
			commit_undo_snapshot(snapshot)
			local player = minetest.get_player_by_name(owner_name or "")
			if player then
				tell(player, S("Growth bomb grew or planted ") .. grown .. S(" plants."))
				if skipped_protected then
					tell(player, S("Some protected plants were skipped."))
				end
			end
		end,
	})
end

local function queue_ocean_sponge(pos, owner_name)
	local radius = 40
	local center = round_pos(pos)
	local minp = {x = center.x - radius, y = center.y - radius, z = center.z - radius}
	local maxp = {x = center.x + radius, y = center.y + radius, z = center.z + radius}
	local nodes = minetest.find_nodes_in_area(minp, maxp, {"group:water"})
	local r2 = radius * radius
	local snapshot = start_undo_snapshot(owner_name, S("Ocean Sponge Bomb"))
	local index = 1
	local removed = 0
	local skipped_protected = false

	return queue_op_job({
		owner_name = owner_name,
		step = function(limit)
			local processed = 0
			while index <= #nodes and processed < limit do
				local target = nodes[index]
				index = index + 1
				processed = processed + 1
				local diff = v_sub(target, center)
				if v_dot(diff, diff) <= r2 then
					if is_protected(target, owner_name) then
						skipped_protected = true
					else
						snapshot_node(snapshot, target)
						minetest.remove_node(target)
						removed = removed + 1
					end
				end
			end
			return processed, index > #nodes
		end,
		finish = function()
			add_scaled_particlespawner({
				amount = 300,
				time = 1.0,
				minpos = {x = center.x - 5, y = center.y - 2, z = center.z - 5},
				maxpos = {x = center.x + 5, y = center.y + 5, z = center.z + 5},
				minvel = {x = -4, y = 0, z = -4},
				maxvel = {x = 4, y = 8, z = 4},
				minexptime = 0.6,
				maxexptime = 1.5,
				minsize = 2,
				maxsize = 7,
				collisiondetection = false,
				glow = 6,
				texture = "default_water.png^[colorize:#66ccff:130",
			})
			commit_undo_snapshot(snapshot)
			local player = minetest.get_player_by_name(owner_name or "")
			if player then
				tell(player, S("Ocean sponge removed ") .. removed .. S(" water nodes."))
				if skipped_protected then
					tell(player, S("Some protected nodes were skipped."))
				end
			end
		end,
	})
end

local function queue_super_bonemeal(pos, owner_name)
	local center = round_pos(pos)
	local grow_radius = 50
	local bloom_radius = 30
	local grow_minp = {x = center.x - grow_radius, y = center.y - grow_radius, z = center.z - grow_radius}
	local grow_maxp = {x = center.x + grow_radius, y = center.y + grow_radius, z = center.z + grow_radius}
	local grow_nodes = minetest.find_nodes_in_area(grow_minp, grow_maxp, {
		"group:sapling",
		"group:flora",
		"group:plant",
		"group:seed",
		"group:grass",
		"group:flower",
	})
	local bloom_minp = {x = center.x - bloom_radius, y = center.y - 6, z = center.z - bloom_radius}
	local bloom_maxp = {x = center.x + bloom_radius, y = center.y + 6, z = center.z + bloom_radius}
	local bloom_grounds = minetest.find_nodes_in_area(bloom_minp, bloom_maxp, {
		"group:soil",
		"group:spreading_dirt_type",
		"default:dirt_with_grass",
		"default:dirt",
	})
	local plants = get_bonemeal_plants()
	local grow_r2 = grow_radius * grow_radius
	local bloom_r2 = bloom_radius * bloom_radius
	local snapshot = start_undo_snapshot(owner_name, S("Super Bonemeal Wand"))
	local grow_index = 1
	local bloom_index = 1
	local grown = 0
	local placed = 0
	local skipped_protected = false

	return queue_op_job({
		owner_name = owner_name,
		step = function(limit)
			local processed = 0
			while grow_index <= #grow_nodes and processed < limit do
				local target = grow_nodes[grow_index]
				grow_index = grow_index + 1
				processed = processed + 1
				local diff = v_sub(target, center)
				if v_dot(diff, diff) <= grow_r2 then
					local changed, skipped = grow_single_plant(target, owner_name, snapshot)
					if changed then
						grown = grown + 1
					end
					if skipped then
						skipped_protected = true
					end
				end
			end

			while #plants > 0 and bloom_index <= #bloom_grounds and processed < limit and placed < 350 do
				local ground = bloom_grounds[bloom_index]
				bloom_index = bloom_index + 1
				processed = processed + 1
				if math.random(1, 10) <= 3 then
					local target = {x = ground.x, y = ground.y + 1, z = ground.z}
					local diff = v_sub(target, center)
					if v_dot(diff, diff) <= bloom_r2 then
						if is_protected(target, owner_name) then
							skipped_protected = true
						elseif minetest.get_node(target).name == "air" then
							snapshot_node(snapshot, target)
							minetest.set_node(target, {name = plants[math.random(#plants)]})
							placed = placed + 1
						end
					end
				end
			end

			local done = grow_index > #grow_nodes and (bloom_index > #bloom_grounds or placed >= 350 or #plants == 0)
			return processed, done
		end,
		finish = function()
			add_scaled_particlespawner({
				amount = 400,
				time = 1.2,
				minpos = {x = center.x - 5, y = center.y - 1, z = center.z - 5},
				maxpos = {x = center.x + 5, y = center.y + 5, z = center.z + 5},
				minvel = {x = -5, y = 1, z = -5},
				maxvel = {x = 5, y = 10, z = 5},
				minexptime = 0.8,
				maxexptime = 2.2,
				minsize = 2,
				maxsize = 8,
				collisiondetection = false,
				glow = 8,
				texture = "default_grass.png^[colorize:#55ff55:150",
			})
			commit_undo_snapshot(snapshot)
			local player = minetest.get_player_by_name(owner_name or "")
			if player then
				tell(player, S("Super bonemeal grew or planted ") .. (grown + placed) .. S(" plants."))
				if skipped_protected then
					tell(player, S("Some protected plants were skipped."))
				end
			end
		end,
	})
end

local function clone_block_cube(pos, owner_name)
	local source = minetest.get_node(pos)
	if source.name == "air" or source.name == "ignore" then
		return 0, false
	end
	if is_protected(pos, owner_name) then
		return 0, true
	end

	local snapshot = start_undo_snapshot(owner_name, S("Clone Wand"))
	local changed = 0
	local skipped_protected = false

	for x = -2, 2 do
		for y = -2, 2 do
			for z = -2, 2 do
				local target = {x = pos.x + x, y = pos.y + y, z = pos.z + z}
				if is_protected(target, owner_name) then
					skipped_protected = true
				else
					snapshot_node(snapshot, target)
					minetest.set_node(target, source)
					changed = changed + 1
				end
			end
		end
	end

	commit_undo_snapshot(snapshot)
	return changed, skipped_protected
end

local function meteor_storm(pos, owner_name, user)
	local center = round_pos(pos)
	local snapshot = start_undo_snapshot(owner_name, S("Meteor Staff"))

	for i = 1, 7 do
		local impact = {
			x = center.x + math.random(-8, 8),
			y = center.y + math.random(-1, 4),
			z = center.z + math.random(-8, 8),
		}
		strike_particles({x = impact.x, y = impact.y + 10, z = impact.z}, "#ff5500")
		blast_particles(impact)
		minetest.sound_play("tnt_explode", {pos = impact, gain = 1.0, max_hear_distance = 96}, true)
		remove_sphere(impact, 5, owner_name, false, nil, true, snapshot)
		damage_radius(impact, 9, user, 120, false)
	end

	commit_undo_snapshot(snapshot)
end

local function get_spawn_pos()
	if minetest.setting_get_pos then
		local spawn = minetest.setting_get_pos("static_spawnpoint")
		if spawn then
			return spawn
		end
	end

	if minetest.settings and minetest.settings:get("static_spawnpoint") then
		local spawn = minetest.string_to_pos(minetest.settings:get("static_spawnpoint"))
		if spawn then
			return spawn
		end
	end

	return {x = 0, y = 10, z = 0}
end

local function build_auto_house(pos, owner_name)
	local base = round_pos(pos)
	local floor_node = get_first_registered({"default:wood", "mcl_core:wood", "mcl_core:oakwood"}, modname .. ":steel_block")
	local wall_node = get_first_registered({"default:tree", "mcl_core:tree", "mcl_core:oak_tree"}, floor_node)
	local roof_node = get_first_registered({"default:aspen_wood", "default:junglewood", "mcl_core:sprucewood"}, floor_node)
	local glass_node = get_first_registered({"default:glass", "mcl_core:glass"}, "air")
	local light_node = get_first_registered({"default:torch", "mcl_torches:torch"}, "air")
	local snapshot = start_undo_snapshot(owner_name, S("Auto-Builder Hammer"))
	local changed = 0
	local skipped_protected = false

	for x = -3, 3 do
		for y = 0, 5 do
			for z = -3, 3 do
				local target = {x = base.x + x, y = base.y + y, z = base.z + z}
				local node_name = nil
				local is_wall = math.abs(x) == 3 or math.abs(z) == 3
				local is_door = z == -3 and x == 0 and (y == 1 or y == 2)
				local is_window = is_wall and y == 2 and not is_door and (math.abs(x) < 3 or math.abs(z) < 3)

				if y == 0 then
					node_name = floor_node
				elseif y == 5 then
					node_name = roof_node
				elseif is_door then
					node_name = "air"
				elseif is_window then
					node_name = glass_node
				elseif is_wall then
					node_name = wall_node
				else
					node_name = "air"
				end

				if node_name and node_name ~= "" then
					if is_protected(target, owner_name) then
						skipped_protected = true
					else
						snapshot_node(snapshot, target)
						minetest.set_node(target, {name = node_name})
						changed = changed + 1
					end
				end
			end
		end
	end

	if light_node ~= "air" then
		for _, target in ipairs({
			{x = base.x - 2, y = base.y + 3, z = base.z - 2},
			{x = base.x + 2, y = base.y + 3, z = base.z + 2},
		}) do
			if is_protected(target, owner_name) then
				skipped_protected = true
			else
				snapshot_node(snapshot, target)
				minetest.set_node(target, {name = light_node})
				changed = changed + 1
			end
		end
	end

	commit_undo_snapshot(snapshot)
	return changed, skipped_protected
end

local function remote_tnt_explode(pos, owner_name)
	local snapshot = start_undo_snapshot(owner_name, S("Remote TNT"))
	snapshot_node(snapshot, pos)
	minetest.remove_node(pos)
	blast_particles(pos)
	minetest.sound_play("tnt_explode", {pos = pos, gain = 1.3, max_hear_distance = 96}, true)
	remove_sphere(round_pos(pos), 7, owner_name, false, nil, true, snapshot)
	damage_radius(pos, 11, nil, 180, true)
	commit_undo_snapshot(snapshot)
end

local function remember_remote_tnt(owner_name, pos)
	if owner_name == "" then
		return
	end

	player_remote_tnt_positions[owner_name] = player_remote_tnt_positions[owner_name] or {}
	player_remote_tnt_positions[owner_name][minetest.pos_to_string(round_pos(pos))] = round_pos(pos)
end

local function detonate_remote_tnt(player)
	local name = get_player_name(player)
	local positions = player_remote_tnt_positions[name] or {}
	local count = 0

	for key, pos in pairs(positions) do
		local node = minetest.get_node_or_nil(pos)
		if node and node.name == modname .. ":remote_tnt" then
			remote_tnt_explode(pos, name)
			count = count + 1
		end
		positions[key] = nil
	end

	tell(player, S("Remote TNT detonated: ") .. count)
end

local function mine_straight_line(start_pos, dir, owner_name)
	local player = minetest.get_player_by_name(owner_name or "")
	local snapshot = start_undo_snapshot(owner_name, S("Throwable Line Pickaxe"))
	local mined = 0
	local skipped_protected = false
	local seen = {}

	for i = 0, 19 do
		local target = round_pos(v_add(start_pos, v_mul(dir, i)))
		local key = minetest.pos_to_string(target)
		if not seen[key] then
			seen[key] = true
			if is_protected(target, owner_name) then
				skipped_protected = true
			else
				local node = minetest.get_node(target)
				if node.name ~= "air" and node.name ~= "ignore" then
					local drops = minetest.get_node_drops(node.name, modname .. ":line_pickaxe")
					snapshot_node(snapshot, target)
					minetest.remove_node(target)
					give_or_drop_drops(target, drops, player)
					mined = mined + 1
				end
			end
		end
	end

	commit_undo_snapshot(snapshot)
	if player then
		tell(player, S("Line pickaxe mined ") .. mined .. S(" blocks."))
		if skipped_protected then
			tell(player, S("Some protected nodes were skipped."))
		end
	end
	return mined
end

local function get_look_target(player, distance, include_objects)
	local start = v_add(player:get_pos(), {x = 0, y = 1.5, z = 0})
	local finish = v_add(start, v_mul(player:get_look_dir(), distance))

	if minetest.raycast then
		local ray = minetest.raycast(start, finish, include_objects, false)
		for pointed in ray do
			if pointed.type == "object" and pointed.ref ~= player then
				return pointed, finish
			end
			if pointed.type == "node" then
				return pointed, finish
			end
		end
	end

	return nil, finish
end

local function is_walkable(pos)
	local node = minetest.get_node_or_nil(pos)
	if not node or node.name == "ignore" then
		return true
	end

	local def = minetest.registered_nodes[node.name]
	return not def or def.walkable
end

local function is_safe_player_pos(pos)
	local feet = round_pos(pos)
	local head = {x = feet.x, y = feet.y + 1, z = feet.z}
	return not is_walkable(feet) and not is_walkable(head)
end

local function find_safe_pos(pos)
	local base = round_pos(pos)
	for radius = 0, 3 do
		for x = -radius, radius do
			for y = -radius, radius do
				for z = -radius, radius do
					if math.max(math.abs(x), math.abs(y), math.abs(z)) == radius then
						local test = {x = base.x + x, y = base.y + y, z = base.z + z}
						if is_safe_player_pos(test) then
							return test
						end
					end
				end
			end
		end
	end
	return nil
end

local function ignite_area(pos, owner_name, radius)
	radius = radius or 2
	if not minetest.registered_nodes["fire:basic_flame"] then
		return 0, false
	end

	local center = round_pos(pos)
	local lit = 0
	local skipped_protected = false
	for x = -radius, radius do
		for y = -1, 1 do
			for z = -radius, radius do
				if x * x + z * z <= radius * radius then
					local target = {x = center.x + x, y = center.y + y, z = center.z + z}
					if is_protected(target, owner_name) then
						skipped_protected = true
					elseif minetest.get_node(target).name == "air" then
						minetest.set_node(target, {name = "fire:basic_flame"})
						lit = lit + 1
					end
				end
			end
		end
	end
	return lit, skipped_protected
end

local function phase_player_step(player)
	local name = get_player_name(player)
	if name == "" then
		return
	end

	local control = player:get_player_control()
	if not control or not control.up then
		return
	end

	local pos = player:get_pos()
	local dir = player:get_look_dir()
	local front = round_pos(v_add(pos, v_mul(dir, 1.2)))
	if not is_walkable(front) and not is_walkable({x = front.x, y = front.y + 1, z = front.z}) then
		return
	end

	for i = 2, 9 do
		local target = round_pos(v_add(pos, v_mul(dir, i)))
		if is_safe_player_pos(target) then
			player:set_pos(target)
			return
		end
	end
end

local function queue_thor_crater(pos, owner_name)
	local center = round_pos(pos)
	center.y = center.y - 1
	local radius = 28
	local r2 = radius * radius
	local snapshot = start_undo_snapshot(owner_name, S("Thor Hammer"))
	local targets = {}
	local removed = 0
	local skipped_protected = false

	for x = -radius, radius do
		for z = -radius, radius do
			local d2 = x * x + z * z
			if d2 <= r2 then
				local local_depth = 1
				if d2 < r2 * 0.35 then
					local_depth = 2
				end
				for dy = 0, -(local_depth - 1), -1 do
					targets[#targets + 1] = {x = center.x + x, y = center.y + dy, z = center.z + z}
				end
			end
		end
	end

	local index = 1
	return queue_op_job({
		owner_name = owner_name,
		step = function(limit)
			local processed = 0
			while index <= #targets and processed < limit do
				local target = targets[index]
				index = index + 1
				processed = processed + 1
				if is_protected(target, owner_name) then
					skipped_protected = true
				else
					local node = minetest.get_node(target)
					if node.name ~= "air" and node.name ~= "ignore" then
						snapshot_node(snapshot, target)
						minetest.remove_node(target)
						removed = removed + 1
					end
				end
			end
			return processed, index > #targets
		end,
		finish = function()
			blast_particles(center)
			strike_particles({x = center.x, y = center.y + 4, z = center.z}, "#ffffff")
			minetest.sound_play("tnt_explode", {pos = center, gain = 1.8, max_hear_distance = 160}, true)
			damage_radius(center, radius, nil, 260, true)
			commit_undo_snapshot(snapshot)
			local player = minetest.get_player_by_name(owner_name or "")
			if player then
				player_invincible_until[owner_name] = minetest.get_gametime() + 4
				tell(player, S("Thor impact removed ") .. removed .. S(" blocks."))
				if skipped_protected then
					tell(player, S("Some protected nodes were skipped."))
				end
			end
		end,
	})
end

local function launch_thor(player)
	local name = get_player_name(player)
	if name == "" then
		return
	end

	local pos = player:get_pos()
	local target_y = math.min(pos.y + 220, 30000)
	player_thor_strike[name] = {
		start_time = minetest.get_gametime(),
		armed = true,
	}
	player_invincible_until[name] = minetest.get_gametime() + 180
	player:set_pos({x = pos.x, y = target_y, z = pos.z})
	player:set_velocity({x = 0, y = 80, z = 0})
	tell(player, S("Thor Hammer launched you skyward. Land to create the crater."))
end

local function handle_thor_landing(player)
	local name = get_player_name(player)
	local state = player_thor_strike[name]
	if not state or not state.armed then
		return
	end

	local now = minetest.get_gametime()
	if now - state.start_time < 2 then
		return
	end

	local pos = player:get_pos()
	local below = round_pos({x = pos.x, y = pos.y - 1, z = pos.z})
	local vel = player:get_velocity() or {x = 0, y = 0, z = 0}
	if math.abs(vel.y) < 0.2 and is_walkable(below) then
		player_thor_strike[name] = nil
		if queue_thor_crater(pos, name) then
			player_invincible_until[name] = minetest.get_gametime() + 120
			tell(player, S("Thor impact queued. Crater is forming..."))
		else
			tell(player, S("Thor crater could not start because the OP queue is full."))
		end
	end
end

local function restore_gravity(player)
	local name = get_player_name(player)
	if name == "" then
		return
	end

	local gravity = player_original_gravity[name] or 1
	player:set_physics_override({gravity = gravity})
	player_gravity_mode[name] = nil
	player_original_gravity[name] = nil
end

local function apply_custom_gravity(player, dir, dtime)
	local vel = player:get_velocity() or {x = 0, y = 0, z = 0}
	local component = v_dot(vel, dir)
	if component >= CUSTOM_GRAVITY_MAX_SPEED then
		return
	end

	local amount = math.min(GRAVITY_ACCEL * dtime, CUSTOM_GRAVITY_MAX_SPEED - component)
	local delta = v_mul(dir, amount)

	if player.add_velocity then
		player:add_velocity(delta)
	else
		player:set_velocity(v_add(vel, delta))
	end
end

minetest.register_node(modname .. ":diamond_block", {
	description = S("OP Diamond Block"),
	tiles = {"default_diamond_block.png^[colorize:#5fffff:45"},
	groups = {cracky = 1, level = 3},
	sounds = default and default.node_sound_stone_defaults and default.node_sound_stone_defaults(),
})

minetest.register_node(modname .. ":steel_block", {
	description = S("OP Steel Block"),
	tiles = {"default_steel_block.png^[colorize:#eeeeee:35"},
	groups = {cracky = 1, level = 3},
	sounds = default and default.node_sound_metal_defaults and default.node_sound_metal_defaults(),
})

minetest.register_node(modname .. ":gold_ore", {
	description = S("OP Gold Ore"),
	tiles = {"default_stone.png^default_mineral_gold.png"},
	groups = {cracky = 1, level = 2},
	sounds = default and default.node_sound_stone_defaults and default.node_sound_stone_defaults(),
})

minetest.register_craftitem(modname .. ":superfruit", {
	description = S("Superfruit"),
	inventory_image = "default_apple.png^[colorize:#2277ff:170",
	on_use = function(itemstack, user)
		if not user then
			return itemstack
		end

		local name = get_player_name(user)
		activate_superfruit(user)
		tell(user, S("Superfruit activated: jump boost, regeneration, and flying for 45 seconds."))
		if not is_creative_enabled(name) then
			itemstack:take_item()
		end
		return itemstack
	end,
})

minetest.register_node(modname .. ":superfruit_leaves", {
	description = S("Superfruit Leaves"),
	drawtype = "allfaces_optional",
	tiles = {"default_leaves.png^[colorize:#2244ff:130"},
	paramtype = "light",
	groups = {snappy = 3, leafdecay = 3, leaves = 1, flammable = 2},
	drop = {
		max_items = 1,
		items = {
			{items = {modname .. ":superfruit_sapling"}, rarity = 18},
			{items = {modname .. ":superfruit_leaves"}},
		},
	},
	sounds = default and default.node_sound_leaves_defaults and default.node_sound_leaves_defaults(),
})

minetest.register_node(modname .. ":superfruit_node", {
	description = S("Superfruit Node"),
	drawtype = "plantlike",
	tiles = {"default_apple.png^[colorize:#2277ff:170"},
	inventory_image = "default_apple.png^[colorize:#2277ff:170",
	wield_image = "default_apple.png^[colorize:#2277ff:170",
	paramtype = "light",
	walkable = false,
	groups = {fleshy = 3, dig_immediate = 3, flammable = 2, attached_node = 1},
	drop = modname .. ":superfruit",
	sounds = default and default.node_sound_leaves_defaults and default.node_sound_leaves_defaults(),
})

minetest.register_node(modname .. ":superfruit_sapling", {
	description = S("Superfruit Sapling"),
	drawtype = "plantlike",
	tiles = {"default_sapling.png^[colorize:#2277ff:130"},
	inventory_image = "default_sapling.png^[colorize:#2277ff:130",
	wield_image = "default_sapling.png^[colorize:#2277ff:130",
	paramtype = "light",
	walkable = false,
	selection_box = {
		type = "fixed",
		fixed = {-0.35, -0.5, -0.35, 0.35, 0.35, 0.35},
	},
	groups = {snappy = 2, dig_immediate = 3, flammable = 2, attached_node = 1, sapling = 1},
	sounds = default and default.node_sound_leaves_defaults and default.node_sound_leaves_defaults(),
	on_construct = function(pos)
		minetest.get_node_timer(pos):start(math.random(12, 20))
	end,
	after_place_node = function(pos, placer)
		minetest.get_meta(pos):set_string("owner", get_player_name(placer))
		minetest.get_node_timer(pos):start(math.random(12, 20))
	end,
	on_timer = function(pos)
		local owner = minetest.get_meta(pos):get_string("owner")
		if grow_superfruit_tree(pos, owner) then
			return false
		end
		return true
	end,
})

minetest.register_tool(modname .. ":diamond_wand", {
	description = S("Diamond Wand"),
	inventory_image = "default_stick.png^[colorize:#00ffff:170",
	on_use = function(itemstack, user, pointed_thing)
		if not user or not pointed_thing or pointed_thing.type ~= "node" then
			return itemstack
		end

		local pos = pointed_thing.under
		if not can_change(pos, user) then
			return itemstack
		end

		local name = get_player_name(user)
		local snapshot = start_undo_snapshot(name, S("Diamond Wand"))
		snapshot_node(snapshot, pos)
		minetest.set_node(pos, {name = get_diamond_block()})
		commit_undo_snapshot(snapshot)
		tell(user, S("Block changed to diamond."))
		return itemstack
	end,
})

minetest.register_tool(modname .. ":one_shot_sword", {
	description = S("One-Shot Sword"),
	inventory_image = "default_tool_steelsword.png^[colorize:#ff0000:170",
	tool_capabilities = {
		full_punch_interval = 0.1,
		max_drop_level = 3,
		groupcaps = {
			snappy = {times = {[1] = 0.05, [2] = 0.05, [3] = 0.05}, uses = 0, maxlevel = 3},
		},
		damage_groups = {fleshy = 100000},
	},
	on_use = function(itemstack, user, pointed_thing)
		if pointed_thing and pointed_thing.type == "object" then
			kill_object(pointed_thing.ref, user)
		end
		return itemstack
	end,
})

minetest.register_tool(modname .. ":gravity_switcher", {
	description = S("Gravity Switcher"),
	inventory_image = "default_mese_crystal.png^[colorize:#66ccff:160",
	on_use = function(itemstack, user)
		if not user then
			return itemstack
		end

		local name = get_player_name(user)
		if name == "" then
			return itemstack
		end

		local next_mode = (player_gravity_mode[name] or 1) + 1
		if next_mode > #gravity_modes then
			next_mode = 1
		end

		local mode = gravity_modes[next_mode]
		if mode.normal then
			restore_gravity(user)
		else
			if not player_original_gravity[name] then
				local overrides = user:get_physics_override()
				player_original_gravity[name] = overrides.gravity or 1
			end
			user:set_physics_override({gravity = 0})
			player_gravity_mode[name] = next_mode
		end

		tell(user, S("Gravity direction: ") .. mode.label)
		return itemstack
	end,
})

minetest.register_tool(modname .. ":morning_wand", {
	description = S("Morning Wand"),
	inventory_image = "default_stick.png^[colorize:#ffdd55:165",
	on_use = function(itemstack, user)
		minetest.set_timeofday(0.25)
		tell(user, S("The time is now morning."))
		return itemstack
	end,
})

minetest.register_node(modname .. ":nuclear_bomb", {
	description = S("Nuclear Bomb"),
	tiles = {
		"default_tree_top.png^[colorize:#222222:175",
		"default_tree_top.png^[colorize:#222222:175",
		"default_wood.png^[colorize:#335533:145",
	},
	inventory_image = "default_tree_top.png^[colorize:#335533:145",
	wield_image = "default_tree_top.png^[colorize:#335533:145",
	groups = {oddly_breakable_by_hand = 1},
	on_construct = function(pos)
		local meta = minetest.get_meta(pos)
		meta:set_string("infotext", S("Nuclear Bomb (unarmed)"))
	end,
	after_place_node = function(pos, placer)
		local meta = minetest.get_meta(pos)
		meta:set_string("owner", get_player_name(placer))
		meta:set_string("infotext", S("Nuclear Bomb (armed: 5 seconds)"))
		minetest.get_node_timer(pos):start(5)
		tell(placer, S("Nuclear bomb armed. Clear the area."))
	end,
	on_timer = function(pos)
		local owner = minetest.get_meta(pos):get_string("owner")
		nuclear_explode(pos, owner)
		return false
	end,
	on_blast = function(pos)
		local owner = minetest.get_meta(pos):get_string("owner")
		nuclear_explode(pos, owner)
	end,
})

minetest.register_tool(modname .. ":singularity_pickaxe", {
	description = S("Singularity Pickaxe"),
	inventory_image = "default_tool_diamondpick.png^[colorize:#7a00ff:155",
	tool_capabilities = {
		full_punch_interval = 0.1,
		max_drop_level = 3,
		groupcaps = {
			cracky = {times = {[1] = 0.05, [2] = 0.05, [3] = 0.05}, uses = 0, maxlevel = 3},
			crumbly = {times = {[1] = 0.05, [2] = 0.05, [3] = 0.05}, uses = 0, maxlevel = 3},
			choppy = {times = {[1] = 0.05, [2] = 0.05, [3] = 0.05}, uses = 0, maxlevel = 3},
		},
		damage_groups = {fleshy = 25},
	},
	on_use = function(itemstack, user, pointed_thing)
		if not user or not pointed_thing or pointed_thing.type ~= "node" then
			return itemstack
		end

		local name = get_player_name(user)
		local snapshot = start_undo_snapshot(name, S("Singularity Pickaxe"))
		local removed, skipped = remove_sphere(round_pos(pointed_thing.under), 2, name, true, user, false, snapshot)
		commit_undo_snapshot(snapshot)
		tell(user, S("Singularity mined ") .. removed .. S(" blocks."))
		if skipped then
			tell(user, S("Some protected nodes were skipped."))
		end
		return itemstack
	end,
})

minetest.register_tool(modname .. ":blink_staff", {
	description = S("Blink Staff"),
	inventory_image = "default_stick.png^[colorize:#9933ff:170",
	on_use = function(itemstack, user)
		if not user then
			return itemstack
		end

		local pointed, finish = get_look_target(user, 50, false)
		local target = finish
		if pointed and pointed.type == "node" then
			target = pointed.above
		end

		local safe = find_safe_pos(target)
		if safe then
			user:set_pos(safe)
			strike_particles(safe, "#a64dff")
			tell(user, S("Blink!"))
		else
			tell(user, S("No safe blink destination found."))
		end
		return itemstack
	end,
})

minetest.register_tool(modname .. ":life_charm", {
	description = S("Life Charm"),
	inventory_image = "default_apple.png^[colorize:#00ff66:135",
	on_use = function(itemstack, user)
		if not user then
			return itemstack
		end

		local name = get_player_name(user)
		local props = user:get_properties()
		local max_hp = (props and props.hp_max) or 20
		set_object_hp(user, max_hp, {type = "set_hp"})
		if user.set_breath then
			user:set_breath(11)
		end
		player_regen_until[name] = minetest.get_gametime() + 30
		tell(user, S("Life Charm activated: full heal and regeneration."))
		return itemstack
	end,
})

minetest.register_craftitem(modname .. ":invincibility_diamond", {
	description = S("Invincibility Diamond"),
	inventory_image = "default_diamond.png^[colorize:#ffffff:80",
	on_use = function(itemstack, user)
		if not user then
			return itemstack
		end

		local name = get_player_name(user)
		player_invincible_until[name] = minetest.get_gametime() + 10
		add_scaled_particlespawner({
			amount = 100,
			time = 0.45,
			minpos = {x = user:get_pos().x - 0.8, y = user:get_pos().y, z = user:get_pos().z - 0.8},
			maxpos = {x = user:get_pos().x + 0.8, y = user:get_pos().y + 2.0, z = user:get_pos().z + 0.8},
			minvel = {x = -1, y = 0.5, z = -1},
			maxvel = {x = 1, y = 2.5, z = 1},
			minexptime = 0.5,
			maxexptime = 1.2,
			minsize = 2,
			maxsize = 5,
			collisiondetection = false,
			glow = 13,
			texture = "default_diamond.png^[colorize:#ffffff:140",
		})
		tell(user, S("You are invincible for 10 seconds."))

		if not is_creative_enabled(name) then
			itemstack:take_item()
		end
		return itemstack
	end,
})

minetest.register_tool(modname .. ":storm_scepter", {
	description = S("Storm Scepter"),
	inventory_image = "default_mese_crystal.png^[colorize:#ffffff:165",
	on_use = function(itemstack, user, pointed_thing)
		if not user then
			return itemstack
		end

		local target = get_look_target(user, 50, true) or pointed_thing
		local strike_pos
		if target and target.type == "object" and target.ref and target.ref:get_pos() then
			strike_pos = target.ref:get_pos()
		elseif target and target.type == "node" then
			strike_pos = target.under
		else
			local _, finish = get_look_target(user, 50, false)
			strike_pos = finish
		end

		strike_pos = round_pos(strike_pos)
		local name = get_player_name(user)
		local snapshot = start_undo_snapshot(name, S("Storm Scepter"))
		strike_particles(strike_pos, "#ffffff")
		remove_sphere(strike_pos, 3, name, false, nil, true, snapshot)
		damage_radius(strike_pos, 7, user, 80, false)

		if minetest.registered_nodes["fire:basic_flame"] then
			for i = 1, 10 do
				local pos = {
					x = strike_pos.x + math.random(-3, 3),
					y = strike_pos.y + math.random(-1, 2),
					z = strike_pos.z + math.random(-3, 3),
				}
				if minetest.get_node(pos).name == "air" and not is_protected(pos, name) then
					snapshot_node(snapshot, pos)
					minetest.set_node(pos, {name = "fire:basic_flame"})
				end
			end
		end

		commit_undo_snapshot(snapshot)
		return itemstack
	end,
})

minetest.register_tool(modname .. ":chrono_orb", {
	description = S("Chrono Orb"),
	inventory_image = "default_obsidian_glass.png^[colorize:#ff33ff:155",
	on_use = function(itemstack, user)
		if not user then
			return itemstack
		end

		local pos = user:get_pos()
		local until_time = minetest.get_gametime() + 10
		local count = 0
		for _, obj in ipairs(minetest.get_objects_inside_radius(pos, 20)) do
			if obj ~= user and not obj:is_player() then
				frozen_objects[obj] = until_time
				count = count + 1
			end
		end

		add_scaled_particlespawner({
			amount = 120,
			time = 0.6,
			minpos = {x = pos.x - 4, y = pos.y - 1, z = pos.z - 4},
			maxpos = {x = pos.x + 4, y = pos.y + 3, z = pos.z + 4},
			minvel = {x = -1, y = 0, z = -1},
			maxvel = {x = 1, y = 1, z = 1},
			minexptime = 0.7,
			maxexptime = 1.4,
			minsize = 2,
			maxsize = 6,
			collisiondetection = false,
			glow = 10,
			texture = "default_obsidian_glass.png^[colorize:#ff33ff:180",
		})

		tell(user, S("Time frozen around you: ") .. count .. S(" entities."))
		return itemstack
	end,
})

minetest.register_tool(modname .. ":lumberstorm_axe", {
	description = S("Lumberstorm Axe"),
	inventory_image = "default_tool_steelaxe.png^[colorize:#00bb44:150",
	tool_capabilities = {
		full_punch_interval = 0.1,
		max_drop_level = 3,
		groupcaps = {
			choppy = {times = {[1] = 0.05, [2] = 0.05, [3] = 0.05}, uses = 0, maxlevel = 3},
		},
		damage_groups = {fleshy = 20},
	},
	on_use = function(itemstack, user, pointed_thing)
		if not user then
			return itemstack
		end

		local center = round_pos(user:get_pos())
		if pointed_thing and pointed_thing.type == "node" then
			center = pointed_thing.under
		end

		local name = get_player_name(user)
		local minp = {x = center.x - 12, y = center.y - 12, z = center.z - 12}
		local maxp = {x = center.x + 12, y = center.y + 18, z = center.z + 12}
		local nodes = minetest.find_nodes_in_area(minp, maxp, {"group:tree"})
		local removed = 0
		local skipped = false
		local snapshot = start_undo_snapshot(name, S("Lumberstorm Axe"))

		for _, pos in ipairs(nodes) do
			if is_protected(pos, name) then
				skipped = true
			else
				local node = minetest.get_node(pos)
				local drops = minetest.get_node_drops(node.name, itemstack:get_name())
				snapshot_node(snapshot, pos)
				minetest.remove_node(pos)
				give_or_drop_drops(pos, drops, user)
				removed = removed + 1
			end
		end

		commit_undo_snapshot(snapshot)
		tell(user, S("Lumberstorm harvested ") .. removed .. S(" logs."))
		if skipped then
			tell(user, S("Some protected logs were skipped."))
		end
		return itemstack
	end,
})

minetest.register_entity(modname .. ":exploding_frisbee_entity", {
	initial_properties = {
		physical = true,
		collide_with_objects = false,
		visual = "sprite",
		textures = {"default_wood.png^[colorize:#ff8800:150"},
		visual_size = {x = 0.75, y = 0.75},
		collisionbox = {-0.25, -0.08, -0.25, 0.25, 0.08, 0.25},
		pointable = false,
		glow = 6,
	},
	timer = 0,
	owner = "",
	on_step = function(self, dtime, moveresult)
		self.timer = (self.timer or 0) + dtime
		local pos = self.object:get_pos()
		if not pos then
			return
		end

		if self.timer > 8 then
			small_explode(pos, self.owner)
			self.object:remove()
			return
		end

		if moveresult and moveresult.collides then
			small_explode(pos, self.owner)
			self.object:remove()
			return
		end

		local node = minetest.get_node_or_nil(pos)
		local def = node and minetest.registered_nodes[node.name]
		if def and def.walkable then
			small_explode(pos, self.owner)
			self.object:remove()
			return
		end

		for _, obj in ipairs(minetest.get_objects_inside_radius(pos, 1.1)) do
			local ent = obj:get_luaentity()
			local is_self = obj == self.object
			local is_frisbee = ent and ent.name == modname .. ":exploding_frisbee_entity"
			local is_owner = obj:is_player() and obj:get_player_name() == self.owner and self.timer < 0.5
			if not is_self and not is_frisbee and not is_owner then
				small_explode(pos, self.owner)
				self.object:remove()
				return
			end
		end
	end,
})

minetest.register_craftitem(modname .. ":exploding_frisbee", {
	description = S("Throwable Exploding Frisbee"),
	inventory_image = "default_wood.png^[colorize:#ff8800:150",
	stack_max = 99,
	on_use = function(itemstack, user)
		if not user then
			return itemstack
		end

		local name = get_player_name(user)
		local pos = v_add(user:get_pos(), {x = 0, y = 1.4, z = 0})
		local dir = user:get_look_dir()
		local obj = minetest.add_entity(pos, modname .. ":exploding_frisbee_entity")
		if obj then
			local ent = obj:get_luaentity()
			if ent then
				ent.owner = name
			end
			obj:set_velocity(v_mul(dir, 24))
			obj:set_acceleration({x = 0, y = -2, z = 0})
		end

		if not is_creative_enabled(name) then
			itemstack:take_item()
		end
		return itemstack
	end,
})

minetest.register_node(modname .. ":ore_bomb", {
	description = S("Ore Bomb"),
	tiles = {
		"default_tree_top.png^[colorize:#444444:150",
		"default_tree_top.png^[colorize:#444444:150",
		"default_wood.png^[colorize:#d4af37:130",
	},
	inventory_image = "default_tree_top.png^[colorize:#d4af37:130",
	wield_image = "default_tree_top.png^[colorize:#d4af37:130",
	groups = {oddly_breakable_by_hand = 1},
	on_construct = function(pos)
		minetest.get_meta(pos):set_string("infotext", S("Ore Bomb (unarmed)"))
	end,
	after_place_node = function(pos, placer)
		local meta = minetest.get_meta(pos)
		meta:set_string("owner", get_player_name(placer))
		meta:set_string("infotext", S("Ore Bomb (armed: 4 seconds)"))
		minetest.get_node_timer(pos):start(4)
		tell(placer, S("Ore bomb armed. Nearby blocks will become ores."))
	end,
	on_timer = function(pos)
		local owner = minetest.get_meta(pos):get_string("owner")
		minetest.remove_node(pos)
		ore_burst(pos, owner)
		return false
	end,
	on_blast = function(pos)
		local owner = minetest.get_meta(pos):get_string("owner")
		minetest.remove_node(pos)
		ore_burst(pos, owner)
	end,
})

minetest.register_node(modname .. ":lucky_block", {
	description = S("Lucky Block"),
	tiles = {"default_gold_block.png^[colorize:#ff66ff:110"},
	groups = {cracky = 1, oddly_breakable_by_hand = 1},
	sounds = default and default.node_sound_metal_defaults and default.node_sound_metal_defaults(),
	on_punch = function(pos, node, puncher)
		pop_lucky_block(pos, puncher)
	end,
	on_rightclick = function(pos, node, clicker)
		pop_lucky_block(pos, clicker)
	end,
})

minetest.register_tool(modname .. ":lucky_block_wand", {
	description = S("Lucky Block Wand"),
	inventory_image = "default_stick.png^[colorize:#ffd700:150^[colorize:#ff66ff:80",
	on_use = function(itemstack, user, pointed_thing)
		if not user or not pointed_thing or pointed_thing.type ~= "node" then
			return itemstack
		end

		local pos = pointed_thing.under
		if not can_change(pos, user) then
			return itemstack
		end

		local name = get_player_name(user)
		local snapshot = start_undo_snapshot(name, S("Lucky Block Wand"))
		snapshot_node(snapshot, pos)
		minetest.set_node(pos, {name = modname .. ":lucky_block"})
		commit_undo_snapshot(snapshot)
		tell(user, S("Block changed to a lucky block."))
		return itemstack
	end,
})

minetest.register_node(modname .. ":steel_gold_sapling", {
	description = S("Steel-Gold Sapling"),
	drawtype = "plantlike",
	tiles = {"default_sapling.png^[colorize:#ffd700:135"},
	inventory_image = "default_sapling.png^[colorize:#ffd700:135",
	wield_image = "default_sapling.png^[colorize:#ffd700:135",
	paramtype = "light",
	walkable = false,
	selection_box = {
		type = "fixed",
		fixed = {-0.35, -0.5, -0.35, 0.35, 0.35, 0.35},
	},
	groups = {snappy = 2, dig_immediate = 3, flammable = 2, attached_node = 1, sapling = 1},
	sounds = default and default.node_sound_leaves_defaults and default.node_sound_leaves_defaults(),
	on_construct = function(pos)
		minetest.get_node_timer(pos):start(math.random(12, 20))
	end,
	after_place_node = function(pos, placer)
		minetest.get_meta(pos):set_string("owner", get_player_name(placer))
		minetest.get_node_timer(pos):start(math.random(12, 20))
	end,
	on_timer = function(pos)
		local owner = minetest.get_meta(pos):get_string("owner")
		if grow_steel_gold_tree(pos, owner) then
			return false
		end
		return true
	end,
})

minetest.register_node(modname .. ":growth_bomb", {
	description = S("Growth Bomb"),
	tiles = {
		"default_tree_top.png^[colorize:#116611:150",
		"default_tree_top.png^[colorize:#116611:150",
		"default_wood.png^[colorize:#33bb33:130",
	},
	inventory_image = "default_tree_top.png^[colorize:#33bb33:130",
	wield_image = "default_tree_top.png^[colorize:#33bb33:130",
	groups = {oddly_breakable_by_hand = 1},
	on_construct = function(pos)
		minetest.get_meta(pos):set_string("infotext", S("Growth Bomb (unarmed)"))
	end,
	after_place_node = function(pos, placer)
		local meta = minetest.get_meta(pos)
		meta:set_string("owner", get_player_name(placer))
		meta:set_string("infotext", S("Growth Bomb (armed: 4 seconds)"))
		minetest.get_node_timer(pos):start(4)
		tell(placer, S("Growth bomb armed. Plants in a 50-node radius will grow."))
	end,
	on_timer = function(pos)
		local owner = minetest.get_meta(pos):get_string("owner")
		minetest.remove_node(pos)
		queue_growth_bomb(pos, owner)
		return false
	end,
	on_blast = function(pos)
		local owner = minetest.get_meta(pos):get_string("owner")
		minetest.remove_node(pos)
		queue_growth_bomb(pos, owner)
	end,
})

minetest.register_node(modname .. ":ocean_sponge_bomb", {
	description = S("Ocean Sponge Bomb"),
	tiles = {
		"default_tree_top.png^[colorize:#0b5f8a:150",
		"default_tree_top.png^[colorize:#0b5f8a:150",
		"default_wood.png^[colorize:#1da7d8:130",
	},
	inventory_image = "default_tree_top.png^[colorize:#1da7d8:130",
	wield_image = "default_tree_top.png^[colorize:#1da7d8:130",
	groups = {oddly_breakable_by_hand = 1},
	on_construct = function(pos)
		minetest.get_meta(pos):set_string("infotext", S("Ocean Sponge Bomb (unarmed)"))
	end,
	after_place_node = function(pos, placer)
		local meta = minetest.get_meta(pos)
		meta:set_string("owner", get_player_name(placer))
		meta:set_string("infotext", S("Ocean Sponge Bomb (armed: 4 seconds)"))
		minetest.get_node_timer(pos):start(4)
		tell(placer, S("Ocean sponge bomb armed. Water in a 40-node radius will vanish."))
	end,
	on_timer = function(pos)
		local owner = minetest.get_meta(pos):get_string("owner")
		minetest.remove_node(pos)
		queue_ocean_sponge(pos, owner)
		return false
	end,
	on_blast = function(pos)
		local owner = minetest.get_meta(pos):get_string("owner")
		minetest.remove_node(pos)
		queue_ocean_sponge(pos, owner)
	end,
})

minetest.register_tool(modname .. ":super_bonemeal_wand", {
	description = S("Super Bonemeal Wand"),
	inventory_image = "default_stick.png^[colorize:#55ff55:150",
	on_use = function(itemstack, user, pointed_thing)
		if not user then
			return itemstack
		end

		local center = round_pos(user:get_pos())
		if pointed_thing and pointed_thing.type == "node" then
			center = pointed_thing.under
		end

		local owner = get_player_name(user)
		if queue_super_bonemeal(center, owner) then
			tell(user, S("Super bonemeal queued. Growth is spreading now."))
		else
			tell(user, S("Super bonemeal could not start because the OP queue is full."))
		end
		return itemstack
	end,
})

minetest.register_craftitem(modname .. ":undo_crystal", {
	description = S("Undo Crystal"),
	inventory_image = "default_mese_crystal.png^[colorize:#66ffff:160",
	on_use = function(itemstack, user)
		restore_undo_snapshot(user)
		return itemstack
	end,
})

minetest.register_craftitem(modname .. ":thunder_armor", {
	description = S("Thunder Armor"),
	inventory_image = "default_steel_block.png^[colorize:#99ddff:120",
	on_use = function(itemstack, user)
		if not user then
			return itemstack
		end

		local name = get_player_name(user)
		player_thunder_armor_until[name] = minetest.get_gametime() + 30
		tell(user, S("Thunder Armor active for 30 seconds."))
		strike_particles(user:get_pos(), "#99ddff")
		return itemstack
	end,
})

minetest.register_tool(modname .. ":meteor_staff", {
	description = S("Meteor Staff"),
	inventory_image = "default_stick.png^[colorize:#ff3300:150",
	on_use = function(itemstack, user, pointed_thing)
		if not user then
			return itemstack
		end

		local target = get_look_target(user, 60, false) or pointed_thing
		local strike_pos
		if target and target.type == "node" then
			strike_pos = target.under
		else
			local _, finish = get_look_target(user, 60, false)
			strike_pos = finish
		end

		meteor_storm(strike_pos, get_player_name(user), user)
		return itemstack
	end,
})

minetest.register_tool(modname .. ":thor_hammer", {
	description = S("Thor Hammer"),
	inventory_image = "default_tool_steelaxe.png^[colorize:#ddddff:130",
	on_use = function(itemstack, user)
		if user then
			launch_thor(user)
		end
		return itemstack
	end,
})

minetest.register_craftitem(modname .. ":portal_apple", {
	description = S("Portal Apple"),
	inventory_image = "default_apple.png^[colorize:#9955ff:150",
	on_use = function(itemstack, user)
		if not user then
			return itemstack
		end

		local name = get_player_name(user)
		local return_pos = player_portal_return_pos[name]
		if return_pos then
			user:set_pos(return_pos)
			player_portal_return_pos[name] = nil
			tell(user, S("Returned to your saved portal location."))
		else
			player_portal_return_pos[name] = copy_pos(user:get_pos())
			user:set_pos(get_spawn_pos())
			tell(user, S("Teleported to spawn. Use again to return."))
		end
		return itemstack
	end,
})

minetest.register_tool(modname .. ":flamethrower", {
	description = S("Flamethrower"),
	inventory_image = "default_torch.png^[colorize:#ff5500:150",
	on_use = function(itemstack, user)
		if not user then
			return itemstack
		end

		local name = get_player_name(user)
		local start = v_add(user:get_pos(), {x = 0, y = 1.4, z = 0})
		local dir = user:get_look_dir()
		local lit = 0
		local skipped = false
		for i = 2, 14 do
			local center = v_add(start, v_mul(dir, i))
			local count, protected = ignite_area(center, name, 1)
			lit = lit + count
			skipped = skipped or protected
			add_scaled_particle({
				pos = center,
				velocity = v_mul(dir, 3),
				expirationtime = 0.35,
				size = 7,
				collisiondetection = false,
				glow = 12,
				texture = "default_mese_crystal.png^[colorize:#ff7700:190",
			})
		end
		if lit == 0 and not minetest.registered_nodes["fire:basic_flame"] then
			tell(user, S("No fire mod is active, so the flamethrower can only make sparks."))
		elseif skipped then
			tell(user, S("Some protected nodes were skipped."))
		end
		return itemstack
	end,
})

minetest.register_craftitem(modname .. ":phase_bar", {
	description = S("Phase Bar"),
	inventory_image = "default_paper.png^[colorize:#aa88ff:170",
	on_use = function(itemstack, user)
		if not user then
			return itemstack
		end

		local name = get_player_name(user)
		activate_phase_bar(user)
		if not is_creative_enabled(name) then
			itemstack:take_item()
		end
		return itemstack
	end,
})

minetest.register_tool(modname .. ":clone_wand", {
	description = S("Clone Wand"),
	inventory_image = "default_stick.png^[colorize:#ff99ff:155",
	on_use = function(itemstack, user, pointed_thing)
		if not user or not pointed_thing or pointed_thing.type ~= "node" then
			return itemstack
		end

		local changed, skipped = clone_block_cube(pointed_thing.under, get_player_name(user))
		tell(user, S("Clone Wand filled ") .. changed .. S(" blocks."))
		if skipped then
			tell(user, S("Some protected nodes were skipped."))
		end
		return itemstack
	end,
})

minetest.register_tool(modname .. ":auto_builder_hammer", {
	description = S("Auto-Builder Hammer"),
	inventory_image = "default_tool_steelaxe.png^[colorize:#ffaa33:135",
	on_use = function(itemstack, user, pointed_thing)
		if not user then
			return itemstack
		end

		local base
		if pointed_thing and pointed_thing.type == "node" then
			base = pointed_thing.above
		else
			base = v_add(round_pos(user:get_pos()), v_mul(user:get_look_dir(), 5))
		end

		local changed, skipped = build_auto_house(base, get_player_name(user))
		tell(user, S("Auto-builder placed ") .. changed .. S(" house blocks."))
		if skipped then
			tell(user, S("Some protected nodes were skipped."))
		end
		return itemstack
	end,
})

minetest.register_node(modname .. ":remote_tnt", {
	description = S("Remote TNT"),
	tiles = {
		"default_tree_top.png^[colorize:#660000:160",
		"default_tree_top.png^[colorize:#660000:160",
		"default_wood.png^[colorize:#cc0000:145",
	},
	inventory_image = "default_tree_top.png^[colorize:#cc0000:145",
	wield_image = "default_tree_top.png^[colorize:#cc0000:145",
	groups = {oddly_breakable_by_hand = 1},
	on_construct = function(pos)
		minetest.get_meta(pos):set_string("infotext", S("Remote TNT"))
	end,
	after_place_node = function(pos, placer)
		local owner = get_player_name(placer)
		local meta = minetest.get_meta(pos)
		meta:set_string("owner", owner)
		meta:set_string("infotext", S("Remote TNT (linked)"))
		remember_remote_tnt(owner, pos)
		tell(placer, S("Remote TNT linked. Use a Remote TNT stack to detonate all linked charges."))
	end,
	on_use = function(itemstack, user)
		detonate_remote_tnt(user)
		return itemstack
	end,
	on_secondary_use = function(itemstack, user)
		detonate_remote_tnt(user)
		return itemstack
	end,
	on_rightclick = function(pos, node, clicker)
		remote_tnt_explode(pos, minetest.get_meta(pos):get_string("owner"))
		tell(clicker, S("Remote TNT manually detonated."))
	end,
	on_blast = function(pos)
		remote_tnt_explode(pos, minetest.get_meta(pos):get_string("owner"))
	end,
})

minetest.register_entity(modname .. ":line_pickaxe_entity", {
	initial_properties = {
		physical = true,
		collide_with_objects = false,
		visual = "sprite",
		textures = {"default_tool_diamondpick.png^[colorize:#55ddff:120"},
		visual_size = {x = 0.8, y = 0.8},
		collisionbox = {-0.25, -0.25, -0.25, 0.25, 0.25, 0.25},
		pointable = false,
		glow = 7,
	},
	timer = 0,
	owner = "",
	dir = {x = 0, y = 0, z = 1},
	on_step = function(self, dtime, moveresult)
		self.timer = (self.timer or 0) + dtime
		local pos = self.object:get_pos()
		if not pos then
			return
		end

		local should_mine = self.timer > 8 or (moveresult and moveresult.collides)
		if not should_mine then
			local node = minetest.get_node_or_nil(pos)
			local def = node and minetest.registered_nodes[node.name]
			should_mine = def and def.walkable
		end

		if should_mine then
			local dir = self.dir or {x = 0, y = 0, z = 1}
			local len = v_length(dir)
			if len > 0 then
				dir = v_mul(dir, 1 / len)
			end
			mine_straight_line(pos, dir, self.owner)
			self.object:remove()
		end
	end,
})

minetest.register_craftitem(modname .. ":line_pickaxe", {
	description = S("Throwable Line Pickaxe"),
	inventory_image = "default_tool_diamondpick.png^[colorize:#55ddff:120",
	stack_max = 99,
	on_use = function(itemstack, user)
		if not user then
			return itemstack
		end

		local name = get_player_name(user)
		local dir = user:get_look_dir()
		local obj = minetest.add_entity(v_add(user:get_pos(), {x = 0, y = 1.4, z = 0}), modname .. ":line_pickaxe_entity")
		if obj then
			local ent = obj:get_luaentity()
			if ent then
				ent.owner = name
				ent.dir = dir
			end
			obj:set_velocity(v_mul(dir, 22))
			obj:set_acceleration({x = 0, y = -3, z = 0})
		end

		if not is_creative_enabled(name) then
			itemstack:take_item()
		end
		return itemstack
	end,
})

if armor and armor.register_armor then
	armor:register_armor(modname .. ":superspeed_boots", {
		description = S("Superspeed Boots"),
		inventory_image = "default_steel_block.png^[colorize:#00ffff:120",
		groups = {armor_feet = 1, armor_heal = 10, armor_use = 0, physics_speed = 3},
		armor_groups = {fleshy = 12},
		damage_groups = {cracky = 1, snappy = 1, level = 3},
	})

	armor:register_armor(modname .. ":pocket_leggings", {
		description = S("Pocket Leggings"),
		inventory_image = "default_steel_block.png^[colorize:#7755ff:120",
		groups = {armor_legs = 1, armor_heal = 10, armor_use = 0},
		armor_groups = {fleshy = 18},
		damage_groups = {cracky = 1, snappy = 1, level = 3},
	})

	armor:register_armor(modname .. ":superman_chestplate", {
		description = S("Superman Chestplate"),
		inventory_image = "default_mese_crystal.png^[colorize:#2255ff:110^[colorize:#ff2222:70",
		groups = {armor_torso = 1, armor_heal = 100, armor_use = 0, physics_jump = 4},
		armor_groups = {fleshy = 100},
		damage_groups = {cracky = 1, snappy = 1, level = 3},
		on_use = function(itemstack, user, pointed_thing)
			if user and pointed_thing and pointed_thing.type == "node" then
				local lit, skipped = ignite_area(pointed_thing.above, get_player_name(user), 2)
				tell(user, S("Superman flames created: ") .. lit)
				if skipped then
					tell(user, S("Some protected nodes were skipped."))
				end
			end
			return itemstack
		end,
	})

	armor:register_on_equip(function(player, index, stack)
		if stack:get_name() == modname .. ":pocket_leggings" then
			set_pocket_leggings_active(player, true)
		elseif stack:get_name() == modname .. ":superman_chestplate" then
			refresh_op_player_physics(player)
		end
	end)

	armor:register_on_unequip(function(player, index, stack)
		if stack:get_name() == modname .. ":pocket_leggings" then
			set_pocket_leggings_active(player, false)
		elseif stack:get_name() == modname .. ":superman_chestplate" then
			refresh_op_player_physics(player)
		end
	end)
else
	minetest.register_tool(modname .. ":superspeed_boots", {
		description = S("Superspeed Boots"),
		inventory_image = "default_steel_block.png^[colorize:#00ffff:120",
		on_use = function(itemstack, user)
			if user then
				activate_speed_boots_fallback(user)
			end
			return itemstack
		end,
	})

	minetest.register_tool(modname .. ":pocket_leggings", {
		description = S("Pocket Leggings"),
		inventory_image = "default_steel_block.png^[colorize:#7755ff:120",
		on_use = function(itemstack, user)
			if user then
				set_pocket_leggings_active(user, not player_pocket_leggings_active[get_player_name(user)])
			end
			return itemstack
		end,
	})

	minetest.register_tool(modname .. ":superman_chestplate", {
		description = S("Superman Chestplate"),
		inventory_image = "default_mese_crystal.png^[colorize:#2255ff:110^[colorize:#ff2222:70",
		on_use = function(itemstack, user, pointed_thing)
			if not user then
				return itemstack
			end
			activate_superman_fallback(user)
			if pointed_thing and pointed_thing.type == "node" then
				ignite_area(pointed_thing.above, get_player_name(user), 2)
			end
			return itemstack
		end,
	})
end

if minetest.register_on_punchnode then
	minetest.register_on_punchnode(function(pos, node, puncher, pointed_thing)
		if puncher and is_superman_active(puncher) then
			local target = pointed_thing and pointed_thing.above or {x = pos.x, y = pos.y + 1, z = pos.z}
			ignite_area(target, get_player_name(puncher), 2)
		end
	end)
end

if minetest.register_on_player_hpchange then
	minetest.register_on_player_hpchange(function(player, hp_change, reason)
		local name = get_player_name(player)
		local now = minetest.get_gametime()
		local thunder_expires = player_thunder_armor_until[name]
		if hp_change < 0 and thunder_expires and now <= thunder_expires then
			local attacker = reason and (reason.object or reason.from or reason.puncher)
			local strike_pos = player:get_pos()
			if attacker and attacker.get_pos and attacker:get_pos() then
				strike_pos = attacker:get_pos()
				minetest.after(0, function()
					if attacker and attacker.get_pos and attacker:get_pos() then
						damage_object(attacker, player, 80)
					end
				end)
			else
				minetest.after(0, function()
					damage_radius(strike_pos, 5, player, 50, false)
				end)
			end
			strike_particles(strike_pos, "#99ddff")
		end

		local expires = player_invincible_until[name]
		if hp_change < 0 and expires and now <= expires then
			return 0
		end
		return hp_change
	end, true)
end

minetest.register_globalstep(function(dtime)
	process_op_jobs()

	for _, player in ipairs(minetest.get_connected_players()) do
		local name = player:get_player_name()
		local mode = gravity_modes[player_gravity_mode[name] or 0]
		if mode and not mode.normal then
			apply_custom_gravity(player, mode.vector, dtime)
		end
		handle_thor_landing(player)
	end

	regen_timer = regen_timer + dtime
	if regen_timer >= 1 then
		regen_timer = 0
		local now = minetest.get_gametime()
		for _, player in ipairs(minetest.get_connected_players()) do
			local name = player:get_player_name()
			local invincible_expires = player_invincible_until[name]
			if invincible_expires and now > invincible_expires then
				player_invincible_until[name] = nil
			end

			local thunder_expires = player_thunder_armor_until[name]
			if thunder_expires and now > thunder_expires then
				player_thunder_armor_until[name] = nil
			end

			local superfruit_expires = player_superfruit_until[name]
			if superfruit_expires and now > superfruit_expires then
				clear_superfruit(player)
			end

			local speed_boots_expires = player_speed_boots_until[name]
			if speed_boots_expires and now > speed_boots_expires then
				player_speed_boots_until[name] = nil
				refresh_op_player_physics(player)
			end

			local expires = player_regen_until[name]
			if expires then
				if now > expires then
					player_regen_until[name] = nil
				else
					local props = player:get_properties()
					local max_hp = (props and props.hp_max) or 20
					local hp = player:get_hp()
					if hp and hp > 0 and hp < max_hp then
						set_object_hp(player, math.min(max_hp, hp + 4), {type = "set_hp"})
					end
				end
			end
		end
	end

	local now = minetest.get_gametime()
	for obj, expires in pairs(frozen_objects) do
		if now > expires or not obj:get_pos() then
			frozen_objects[obj] = nil
		else
			obj:set_velocity({x = 0, y = 0, z = 0})
			if obj.set_acceleration then
				obj:set_acceleration({x = 0, y = 0, z = 0})
			end
		end
	end
end)

minetest.register_on_dieplayer(function(player)
	restore_gravity(player)
	clear_superfruit(player)
	player_regen_until[player:get_player_name()] = nil
	player_invincible_until[player:get_player_name()] = nil
	player_thunder_armor_until[player:get_player_name()] = nil
	player_speed_boots_until[player:get_player_name()] = nil
end)

minetest.register_on_leaveplayer(function(player)
	local name = player:get_player_name()
	clear_superfruit(player)
	player_gravity_mode[name] = nil
	player_original_gravity[name] = nil
	player_regen_until[name] = nil
	player_invincible_until[name] = nil
	player_thunder_armor_until[name] = nil
	player_speed_boots_until[name] = nil
	player_portal_return_pos[name] = nil
	player_undo_snapshots[name] = nil
end)

lucky_tool_items = {
	modname .. ":diamond_wand",
	modname .. ":one_shot_sword",
	modname .. ":gravity_switcher",
	modname .. ":morning_wand",
	modname .. ":singularity_pickaxe",
	modname .. ":blink_staff",
	modname .. ":life_charm",
	modname .. ":super_bonemeal_wand",
	modname .. ":storm_scepter",
	modname .. ":chrono_orb",
	modname .. ":lumberstorm_axe",
	modname .. ":lucky_block_wand",
	modname .. ":undo_crystal",
	modname .. ":meteor_staff",
	modname .. ":portal_apple",
	modname .. ":clone_wand",
	modname .. ":auto_builder_hammer",
	modname .. ":line_pickaxe",
	modname .. ":superspeed_boots",
	modname .. ":pocket_leggings",
}

local op_creative_item_names = {
	modname .. ":diamond_wand",
	modname .. ":one_shot_sword",
	modname .. ":gravity_switcher",
	modname .. ":morning_wand",
	modname .. ":nuclear_bomb",
	modname .. ":singularity_pickaxe",
	modname .. ":blink_staff",
	modname .. ":life_charm",
	modname .. ":invincibility_diamond",
	modname .. ":super_bonemeal_wand",
	modname .. ":storm_scepter",
	modname .. ":chrono_orb",
	modname .. ":lumberstorm_axe",
	modname .. ":exploding_frisbee",
	modname .. ":ore_bomb",
	modname .. ":lucky_block_wand",
	modname .. ":lucky_block",
	modname .. ":steel_gold_sapling",
	modname .. ":growth_bomb",
	modname .. ":ocean_sponge_bomb",
	modname .. ":undo_crystal",
	modname .. ":thunder_armor",
	modname .. ":meteor_staff",
	modname .. ":portal_apple",
	modname .. ":clone_wand",
	modname .. ":auto_builder_hammer",
	modname .. ":remote_tnt",
	modname .. ":superfruit_sapling",
	modname .. ":superfruit",
	modname .. ":superspeed_boots",
	modname .. ":line_pickaxe",
	modname .. ":pocket_leggings",
	modname .. ":superman_chestplate",
	modname .. ":thor_hammer",
	modname .. ":flamethrower",
	modname .. ":phase_bar",
}

local function register_op_creative_tab()
	if not (creative and creative.register_tab) then
		return
	end

	local items = {}
	for _, name in ipairs(op_creative_item_names) do
		local def = minetest.registered_items[name]
		if def then
			items[name] = def
		end
	end

	creative.register_tab("op_items", S("OP Items"), items)
end

local stick = "group:stick"
local log = "group:tree"
local plank = "group:wood"

local crafts = {
	{
		output = modname .. ":diamond_wand",
		recipe = {
			{log, plank, stick},
			{plank, stick, plank},
			{stick, plank, log},
		},
	},
	{
		output = modname .. ":one_shot_sword",
		recipe = {
			{plank, log, plank},
			{plank, log, plank},
			{stick, stick, stick},
		},
	},
	{
		output = modname .. ":gravity_switcher",
		recipe = {
			{stick, plank, stick},
			{log, stick, log},
			{stick, plank, stick},
		},
	},
	{
		output = modname .. ":morning_wand",
		recipe = {
			{plank, log, plank},
			{stick, stick, stick},
			{plank, log, plank},
		},
	},
	{
		output = modname .. ":nuclear_bomb",
		recipe = {
			{log, plank, log},
			{plank, stick, plank},
			{log, plank, log},
		},
	},
	{
		output = modname .. ":singularity_pickaxe",
		recipe = {
			{log, log, log},
			{plank, stick, plank},
			{stick, stick, stick},
		},
	},
	{
		output = modname .. ":blink_staff",
		recipe = {
			{stick, plank, log},
			{plank, log, plank},
			{log, plank, stick},
		},
	},
	{
		output = modname .. ":life_charm",
		recipe = {
			{plank, stick, plank},
			{log, log, log},
			{plank, stick, plank},
		},
	},
	{
		output = modname .. ":invincibility_diamond",
		recipe = {
			{log, plank, log},
			{stick, stick, stick},
			{log, plank, log},
		},
	},
	{
		output = modname .. ":storm_scepter",
		recipe = {
			{stick, log, stick},
			{plank, stick, plank},
			{stick, log, stick},
		},
	},
	{
		output = modname .. ":chrono_orb",
		recipe = {
			{plank, log, plank},
			{stick, plank, stick},
			{plank, log, plank},
		},
	},
	{
		output = modname .. ":lumberstorm_axe",
		recipe = {
			{log, log, plank},
			{log, stick, plank},
			{plank, stick, stick},
		},
	},
	{
		output = modname .. ":exploding_frisbee 8",
		recipe = {
			{plank, plank, plank},
			{plank, stick, plank},
			{plank, plank, plank},
		},
	},
	{
		output = modname .. ":ore_bomb",
		recipe = {
			{plank, log, plank},
			{log, stick, log},
			{plank, log, plank},
		},
	},
	{
		output = modname .. ":lucky_block_wand",
		recipe = {
			{log, stick, plank},
			{stick, plank, stick},
			{plank, stick, log},
		},
	},
	{
		output = modname .. ":steel_gold_sapling",
		recipe = {
			{stick, log, stick},
			{plank, log, plank},
			{stick, plank, stick},
		},
	},
	{
		output = modname .. ":growth_bomb",
		recipe = {
			{log, plank, log},
			{stick, plank, stick},
			{log, plank, log},
		},
	},
	{
		output = modname .. ":ocean_sponge_bomb",
		recipe = {
			{plank, plank, plank},
			{log, stick, log},
			{plank, plank, plank},
		},
	},
	{
		output = modname .. ":super_bonemeal_wand",
		recipe = {
			{stick, log, stick},
			{log, plank, log},
			{stick, log, stick},
		},
	},
	{
		output = modname .. ":undo_crystal",
		recipe = {
			{plank, stick, plank},
			{stick, log, stick},
			{plank, stick, plank},
		},
	},
	{
		output = modname .. ":thunder_armor",
		recipe = {
			{log, stick, log},
			{plank, plank, plank},
			{log, stick, log},
		},
	},
	{
		output = modname .. ":meteor_staff",
		recipe = {
			{log, log, stick},
			{plank, stick, plank},
			{stick, log, log},
		},
	},
	{
		output = modname .. ":portal_apple",
		recipe = {
			{stick, plank, stick},
			{plank, log, plank},
			{stick, plank, stick},
		},
	},
	{
		output = modname .. ":clone_wand",
		recipe = {
			{plank, stick, log},
			{stick, log, stick},
			{log, stick, plank},
		},
	},
	{
		output = modname .. ":auto_builder_hammer",
		recipe = {
			{log, log, plank},
			{log, stick, plank},
			{stick, stick, plank},
		},
	},
	{
		output = modname .. ":remote_tnt",
		recipe = {
			{log, plank, log},
			{plank, log, plank},
			{log, stick, log},
		},
	},
	{
		output = modname .. ":superfruit_sapling",
		recipe = {
			{stick, plank, stick},
			{plank, log, plank},
			{log, plank, log},
		},
	},
	{
		output = modname .. ":superspeed_boots",
		recipe = {
			{stick, plank, stick},
			{log, "", log},
			{plank, "", plank},
		},
	},
	{
		output = modname .. ":superman_chestplate",
		recipe = {
			{log, plank, log},
			{plank, log, plank},
			{stick, plank, stick},
		},
	},
	{
		output = modname .. ":line_pickaxe 4",
		recipe = {
			{log, log, log},
			{plank, stick, plank},
			{plank, stick, plank},
		},
	},
	{
		output = modname .. ":pocket_leggings",
		recipe = {
			{log, log, log},
			{plank, "", plank},
			{stick, "", stick},
		},
	},
	{
		output = modname .. ":thor_hammer",
		recipe = {
			{log, log, plank},
			{log, stick, plank},
			{stick, stick, stick},
		},
	},
	{
		output = modname .. ":flamethrower",
		recipe = {
			{plank, plank, stick},
			{log, stick, plank},
			{stick, plank, ""},
		},
	},
	{
		output = modname .. ":phase_bar 2",
		recipe = {
			{plank, plank, plank},
			{stick, log, stick},
			{plank, plank, plank},
		},
	},
}

for _, craft in ipairs(crafts) do
	minetest.register_craft(craft)
end

register_op_creative_tab()
register_pocket_inventory_page()
