extends RefCounted
## Local competitors have an ordinary actor and command sequence but no credential.

const Planner = preload("res://src/multiplayer/mayor_planner.gd")


static func present(members: Dictionary) -> bool:
	for member: Variant in members.values():
		if member is Dictionary and member.has("ai_level"):
			return true
	return false


static func editable(session: CoopSession) -> bool:
	if not session.hosting or not session.waiting_for_start or session.continuing or session.starts.assigned:
		return false
	if not session.world is SharedWorld or not session.channels.is_empty() or not session.seats.pending.is_empty():
		return false
	for actor: String in session.members:
		if actor != session.token and not session.members[actor].has("ai_level"):
			return false
	return session.starts.handicaps.is_empty()


static func configure(session: CoopSession, actor: String, request: Dictionary) -> Dictionary:
	if actor != session.token or not editable(session) or request.get("lobby_generation") != session.lobby_generation:
		return CoopWorld.rejected("Readiness can only be changed in the lobby.")
	if not CoopWorld.whole_number(request.get("level"), 0, 3) or not request.get("seat", "") is String:
		return CoopWorld.rejected("Invalid command.")
	var level := int(request.level)
	var world: SharedWorld = session.world
	var seat: String = request.get("seat", "")
	if seat.is_empty():
		if level == 0 or world.actors.size() >= session.player_limit():
			return CoopWorld.rejected("All player seats are occupied. Request an unoccupied seat instead.")
		var key := Crypto.new().generate_random_bytes(24).hex_encode()
		var error := world.add_player(key)
		if not error.is_empty():
			return CoopWorld.rejected(error)
		var number := 1
		var used := {}
		for member: Dictionary in session.members.values():
			used[member.name] = true
		while used.has("CPU %d" % number):
			number += 1
		var label := "CPU %d" % number
		world.municipalities[key].city.document.set_city_name(label)
		session.members[key] = {"name": label, "sequence": 0, "ai_level": level, "plan": {},
			"color": session.available_color("ff9c40"), "ranked": true, "seat_status": "connected"}
		session.requested_speed[key] = 2
	else:
		var key := session.seats.find_seat(seat)
		if key.is_empty() or not session.members[key].has("ai_level"):
			return CoopWorld.rejected("This seat is no longer available.")
		if level == 0:
			world.actors.erase(key)
			world.municipalities.erase(key)
			world.land_statistics.erase(key)
			world.land_allowance.erase(key)
			if world is RegionWorld:
				world.region_versions.erase(key)
			session.members.erase(key)
			session.requested_speed.erase(key)
			world.revision += 1
			world.snapshot_cache.clear()
		else:
			session.members[key].ai_level = level
	session.reset_lobby_ready()
	return CoopWorld.accepted("Readiness updated.")


static func valid(data: Dictionary, world: CoopWorld) -> bool:
	if not present(data.members):
		return true
	if not world is SharedWorld or data.members[data.host].has("ai_level") or not data.get("seats") is Dictionary:
		return false
	if not CoopWorld.whole_number(data.get("mayor_turn", 0), 0, world.actors.size() - 1):
		return false
	for key: String in data.members:
		if key == data.host:
			continue
		var member: Dictionary = data.members[key]
		if not CoopWorld.whole_number(member.get("ai_level"), 1, 3) or not Planner.valid(member.get("plan"), world.city.map_size):
			return false
		# Godot decodes JSON numbers as floats. Array membership tests on
		# street indices must work exactly as they did before saving.
		member.ai_level = int(member.ai_level)
		for field: String in member.plan:
			if field in ["blocks", "routes"]:
				for row: Array in member.plan[field]:
					for index in row.size():
						row[index] = int(row[index])
			elif field == "streets":
				member.plan.streets = member.plan.streets.map(func(index: Variant) -> int: return int(index))
			else:
				member.plan[field] = int(member.plan[field])
	return true


static func step(session: CoopSession) -> Dictionary:
	if session.waiting_for_start or not session.hosting or session.goal.blocked() or session.requested_speed.get(session.token, 1) == 1:
		return {}
	var world: SharedWorld = session.world
	# One bounded planning slice and at most one synchronous command across all seats.
	for offset in world.actors.size():
		var actor := world.actors[session.mayor_turn % world.actors.size()]
		session.mayor_turn = (session.mayor_turn + 1) % world.actors.size()
		var member: Dictionary = session.members[actor]
		if not member.has("ai_level"):
			continue
		var own: CoopWorld = world.municipalities[actor]
		var planner := Planner.new()
		var command := planner.choose(session, actor, own, member)
		if command.is_empty():
			return {}
		command["id"] = int(member.sequence) + 1
		command["revision"] = world.revision
		command["policy"] = own.policy_revision
		if world is RegionWorld and world.campaign != null:
			var cell := RegionRules.cell(world.campaign.active_cells[actor])
			command["view_cell"] = [cell.x, cell.y]
		var result := session.execute(actor, command)
		planner.complete(command, result)
		return {"actor": actor, "command": command, "result": result}
	return {}
