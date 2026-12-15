extends RefCounted
## Site selection for buildings that need a live edge of the city grid.
## A parcel is bought and built in separate host turns. Recheck the site
## after purchase, including both the footprint and the adjacent source.
@warning_ignore_start("integer_division")

const G = CityToolIds.Group
const P = CityToolIds.Power
const B = preload("res://src/tools/shared/building_tile_ids.gd")
const SLICE := 2048

var ai: RefCounted
var city: CityState
var plan: Dictionary


func _init(planner: RefCounted) -> void:
	ai = planner
	city = ai.city
	plan = ai.plan


static func plant_tool(id: int) -> int:
	match id:
		B.COAL_POWER: return P.COAL
		B.GAS_POWER: return P.GAS
		B.OIL_POWER: return P.OIL
		B.NUCLEAR_POWER: return P.NUCLEAR
		B.SOLAR_POWER: return P.SOLAR
		B.MICROWAVE_POWER: return P.MICROWAVE
		B.FUSION_POWER: return P.FUSION
	return -1


func plant_choice(keep := 0) -> int:
	var best := -1
	var score := -1
	var cash: int = city.funds() - ai.reserve() - keep - (16 * ai.world.land_price if ai.owner else 0)
	for tool: int in [P.COAL, P.OIL, P.NUCLEAR, P.GAS, P.SOLAR, P.MICROWAVE, P.FUSION]:
		var price := ToolCatalog.tool(G.POWER, tool).cost
		if price > cash or not ToolAvailability.is_available(city, G.POWER, tool):
			continue
		var info := ToolCatalog.power_plant_details(tool)
		# Compare the cost of the same four-by-four site, with a premium
		# for pollution and a penalty for variable production in rain.
		var output: int = ai.Resources.dependable(tool)
		# Large sites consume 16 cells even at the minimum output.
		if tool == P.SOLAR and ai.own != null and ai.own.engine.power_usage_percent > 96:
			output = maxi(0, output - 16)
		var value := output * 10000 / (price + 1000 + info.pollution * 20)
		if value > score:
			score = value
			best = tool
	return best


# Launch, fire or expiry can leave a well-supplied plant far from
# the surviving consumers. A positive citywide balance says nothing
# about capacity on the disconnected side of the break.
func restore(split := false) -> Dictionary:
	if ai.day < int(plan.get("restore_due", 0)) or ai.day < int(plan.get("verify", 0)):
		return {}
	var total := city.buildings.size()
	var cursor := clampi(int(plan.get("restore_walk", 0)), 0, total - 1)
	var stop := mini(total, cursor + SLICE)
	plan.restore_due = ai.day + (40 if stop == total else 4)
	plan.restore_walk = stop % total
	if split:
		var tie := interconnect(cursor, stop)
		if not tie.is_empty():
			return tie
	var tool := plant_choice(2000 if split else 0)
	if tool < 0 or spare_records() < 1:
		return {}
	var best := -1
	var site := Vector2i(-1, -1)
	var attempts := 0
	for i in range(cursor, stop):
		if city.tile_flags[i] & (Sc2TileFlags.POWERABLE | Sc2TileFlags.POWERED) != Sc2TileFlags.POWERABLE:
			continue
		var p: Vector2i = ai.point(i)
		for dir: Vector2i in RegionRules.DIRECTIONS:
			if not ai.clear_site(p + dir, 1, 1):
				continue
			var axis := Vector2i(absi(dir.y), absi(dir.x))
			for shift in 4:
				var q := p + dir + dir.min(Vector2i.ZERO) * 3 - axis * shift
				if not ai.clear_site(q, 4, 4):
					continue
				var score := 0
				for x in range(maxi(0, q.x - 6), mini(city.map_size, q.x + 10)):
					for y in range(maxi(0, q.y - 6), mini(city.map_size, q.y + 10)):
						var j := x * city.map_size + y
						if city.tile_flags[j] & 192 == 128:
							score += 1
				if score > best:
					best = score
					site = q
			attempts += 1
		if attempts >= 4:
			plan.restore_walk = (i + 1) % total
			break
	if best < 16 or not BuildingSites.preview_valid(city, G.POWER, tool, site + Vector2i.ONE):
		return {}
	var copy := CityState.copy_for_edit(city)
	var test := BuildingCommand.apply(copy, G.POWER, tool, site + Vector2i.ONE, SimLfsrRandom.new(1), SimRandom.new(1))
	if not test.ok or city.funds() < test.cost + ai.reserve() + 2000:
		return {}
	var power := PowerPhase.run(copy, SimRandom.new(1))
	if not power.ok:
		return {}
	var recovered := 0
	for x in range(maxi(0, site.x - 6), mini(city.map_size, site.x + 10)):
		for y in range(maxi(0, site.y - 6), mini(city.map_size, site.y + 10)):
			var i := x * city.map_size + y
			if city.tile_flags[i] & 192 == 128 and copy.tile_flags[i] & Sc2TileFlags.POWERED:
				recovered += 1
	if recovered < 16:
		return {}
	var action: Dictionary = ai.build(G.POWER, tool, site + Vector2i.ONE)
	if action.get("kind") == "land_buy":
		plan.restore_walk = cursor
	else:
		plan.restore_due = ai.day + 40
	return action


# Compare short interties on a scratch copy. Even an overloaded
# network has powered branches, so consider powered endpoints too.
# A connection must recover existing consumers after its own cost.
func interconnect(cursor: int, stop: int) -> Dictionary:
	if ai.day < int(plan.get("balance_due", 0)):
		return {}
	plan.balance_due = ai.day + 20
	var before := -1
	var checked := 0
	var flags := city.tile_flags
	for i in range(cursor, stop):
		if not flags[i] & Sc2TileFlags.POWERABLE or ai.owner and ai.world.owners[i] != ai.owner:
			continue
		var p: Vector2i = ai.point(i)
		for dir: Vector2i in [Vector2i.RIGHT, Vector2i.DOWN]:
			for distance in range(1, 21):
				var q := p + dir * distance
				var j: int = ai.tile(q)
				if j < 0 or ai.owner and ai.world.owners[j] != ai.owner:
					break
				if not flags[j] & Sc2TileFlags.POWERABLE:
					if city.zones[j] & 15 or city.is_water(q.x, q.y) or city.buildings[j] >= B.DEVELOPED_FIRST:
						break
					continue
				if distance < 3 or not (flags[j] | flags[i]) & Sc2TileFlags.POWERED:
					break
				if checked >= 3:
					plan.restore_walk = (i + 1) % city.buildings.size()
					return {}
				checked += 1
				var copy := CityState.copy_for_edit(city)
				var line := NetworkCommand.apply(copy, G.POWER, P.WIRES, p + dir, q - dir, -1, 0)
				if not line.ok or line.stopped_early or line.cost <= 0 or line.cost + ai.reserve() + 2000 > city.funds():
					break
				if before < 0:
					before = PowerPhase.run(CityState.copy_for_edit(city), SimRandom.new(1)).supplied_consumers
				var after := PowerPhase.run(copy, SimRandom.new(1))
				if after.ok and after.supplied_consumers >= before + distance + 8:
					var order: Dictionary = ai.build(G.POWER, P.WIRES, p + dir, q - dir)
					if order.get("kind") == "build":
						order.limit = line.cost
					return order
				break
	return {}


# Look beyond the short links used during expansion. Work on one
# disconnected service area per inspection, including the powered side
# of a partly overloaded grid. A still wet tower may mask a dry branch.
func valley_link() -> Dictionary:
	if ai.day < int(plan.get("link_due", 0)):
		return {}
	var water := bool(plan.get("link_water", 0))
	plan.link_water = int(not water)
	var field := "aqueduct" if water else "circuit"
	var total := city.buildings.size()
	var cursor := clampi(int(plan.get(field, 0)), 0, total - 1)
	var end := mini(total, cursor + SLICE * 2)
	plan[field] = end % total
	plan.link_due = ai.day + 30
	var map := city
	if water:
		map = CityState.copy_for_edit(city)
		map.document.set_misc_u32(Sc2MiscLayout.WEATHER_RAIN, 0)
		map.document.set_misc_u32(Sc2MiscLayout.WATER_LEVEL, 0)
		if not WaterPhase.run(map).ok or not WaterPhase.run(map).ok:
			return {}
	var network := Sc2TileFlags.PIPED if water else Sc2TileFlags.POWERABLE
	var live := Sc2TileFlags.WATERED if water else Sc2TileFlags.POWERED
	var flags := map.tile_flags
	for i in range(cursor, end):
		if flags[i] & (network | live) != network or city.buildings[i] < B.DEVELOPED_FIRST:
			continue
		if water and city.buildings[i] in [B.WATER_TOWER, B.WATER_TREATMENT, B.WATER_PUMP]:
			continue
		plan[field] = (i + 1) % total
		var connection := span(map, i, network, live, water)
		if not connection.is_empty() or water or city.population() < 4000000:
			return connection
		# The general emergency ratio counts developed zones. A whole
		# outlying grid of towers and public facilities can be dark while
		# every ordinary home remains powered. Check that branch directly.
		if ai.surplus > 5000 and city.funds() >= ai.reserve() + 20000:
			plan.restore_walk = i
			return restore(true)
		return {}
	# A second feed can still reach the last houses on a saturated grid.
	# Establish headroom before taking a feeder out for redevelopment.
	if not water and end == total:
		var demand := PowerPhase.run(CityState.copy_for_edit(city), SimRandom.new(1))
		if demand.ok and demand.consumers > demand.supplied_consumers:
			return span(city, ai.tile(ai.origin), network, live, false)
	return {}


func branch(map: CityState, root: int, network: int) -> Dictionary:
	var queue := PackedInt32Array([root])
	var visited := {root: true}
	var next := 0
	var flags := map.tile_flags
	while next < queue.size():
		var p: Vector2i = ai.point(queue[next])
		next += 1
		for dir: Vector2i in RegionRules.DIRECTIONS:
			var j: int = ai.tile(p + dir)
			if j >= 0 and flags[j] & network and not visited.has(j):
				queue.append(j)
				visited[j] = true
	return visited


func span(map: CityState, root: int, network: int, live: int, water: bool) -> Dictionary:
	var area := branch(map, root, network)
	var flags := map.tile_flags
	var options: Array[Vector3i] = []
	# Distant valleys can be more than 48 cells apart. A pipe may
	# cross the ridge underground without changing the surface. Still
	# price the full line and require a dry-season improvement.
	var reach := 48
	if water and city.population() >= 4000000 and city.funds() >= ai.reserve() + 20000:
		reach = maxi(reach, city.map_size / 2)
	var step_size := 1 + area.size() / 640
	var count := posmod(ai.day / 30, step_size)
	for i: int in area:
		count += 1
		if count % step_size:
			continue
		var p: Vector2i = ai.point(i)
		for dir: Vector2i in RegionRules.DIRECTIONS:
			for length in range(1, reach + 1):
				var j: int = ai.tile(p + dir * length)
				if j < 0 or ai.owner and ai.world.owners[j] != ai.owner:
					break
				if flags[j] & network:
					if length > 1 and not area.has(j) and flags[j] & live:
						options.append(Vector3i(length, i, j))
					break
				if not water and (city.zones[j] & 15 or flags[j] & Sc2TileFlags.WATER or city.buildings[j] >= B.DEVELOPED_FIRST):
					break
	options.sort()
	if options.is_empty():
		return {}
	var missing := 0
	if not water:
		var baseline := CityState.copy_for_edit(map)
		var power := PowerPhase.run(baseline, SimRandom.new(1))
		if not power.ok:
			return {}
		missing = power.consumers - power.supplied_consumers
		flags = baseline.tile_flags
	var group := G.WATER if water else G.POWER
	var offset := posmod(int(plan.get("span_turn", 0)), options.size())
	for k in mini(4, options.size()):
		var pair := options[(offset + k) % options.size()]
		var a: Vector2i = ai.point(pair.y)
		var b: Vector2i = ai.point(pair.z)
		var step := (b - a).sign()
		var copy := CityState.copy_for_edit(map)
		var test := NetworkCommand.apply(copy, group, 0, a + step, b - step, -1, 0)
		if not test.ok or test.stopped_early or test.cost <= 0 or test.cost + ai.reserve() + 2000 > city.funds():
			continue
		var relief := false
		if water:
			if not WaterPhase.run(copy).ok:
				continue
		else:
			var power := PowerPhase.run(copy, SimRandom.new(1))
			if not power.ok:
				continue
			relief = missing > 0 and power.consumers == power.supplied_consumers
		var benefit := 0
		var after := copy.tile_flags
		var buildings := city.buildings
		for i in flags.size():
			if flags[i] & network and (flags[i] ^ after[i]) & live and buildings[i] >= B.DEVELOPED_FIRST:
				benefit += int(bool(after[i] & live)) - int(bool(flags[i] & live))
		if benefit > 0 or benefit == 0 and relief:
			var order: Dictionary = ai.build(group, 0, a + step, b - step)
			if order.get("kind") == "build":
				order.limit = test.cost
				plan.span_turn = 0
			return order
	plan.span_turn = (offset + 4) % options.size()
	return {}


func supply() -> Dictionary:
	if ai.day < int(plan.get("grid_due", 0)):
		return {}
	var load_percent: int = ai.own.engine.power_usage_percent
	if load_percent < 100 - 5 * ai.level:
		return {}
	var urgent: bool = load_percent >= 97 or ai.day < int(plan.get("recovery_budget", 0))
	if urgent:
		ai.reason = "wait"
	if not urgent and ai.developed > 80 and ai.day >= int(plan.get("source_due", 0)):
		var small: Dictionary = ai.Resources.new(ai).alternatives()
		if not small.is_empty():
			return small
	if city.funds() < ai.reserve() + 2000:
		return {}
	var tool := plant_choice()
	if tool < 0:
		return {}
	# A town approaching the limit can still save up for a larger unit
	# while the existing grid has headroom. Keep the emergency option.
	if tool == P.GAS and tiles(B.GAS_POWER) >= 48 and ai.surplus >= 500 and not urgent:
		var price := ToolCatalog.tool(G.POWER, P.COAL).cost
		if city.funds() < ai.reserve() + price and price <= city.funds() - ai.reserve() + ai.surplus * 5:
			ai.reason = "wait"
			return {}
	var order := locate(G.POWER, tool)
	if order.get("kind") == "build" and order.group == G.POWER:
		plan.grid_due = ai.day + 30
	elif order.is_empty():
		# Retain the current slice until we have checked the whole map.
		# An investment search uses the same cursor and would restart
		# both searches every turn, even on a grid with spare capacity.
		if plan.has("site_scan"):
			ai.reason = "wait"
		else:
			plan.grid_due = ai.day + 45
			ai.reason = ""
	return order


# Only consider new coastline after a failed search on land. Keep
# cash for the building itself and use the normal paid terrain preview.
func shore_project(group: int, tool: int) -> bool:
	if group == G.POWER and tool == P.FUSION:
		return true
	return group == G.REWARDS and tool >= CityToolIds.Rewards.PLYMOUTH and tool <= CityToolIds.Rewards.LAUNCH


func locate(group: int, tool: int) -> Dictionary:
	var width := 6 if group == G.PORTS else ToolCatalog.tool(group, tool).area
	if group == G.WATER and tool == CityToolIds.Water.PUMP:
		width = 3
	var extent := BuildingSites.footprint(Vector2i.ZERO, width).size
	var count := city.buildings.size()
	var needs_water := group == G.REWARDS and shore_project(group, tool)
	var key := group * 256 + tool
	if plan.get("site_kind", -1) != key:
		plan.erase("site_scan")
		plan.erase("site_buy")
		plan.site_kind = key
	if plan.has("site_buy"):
		var site: Vector2i = ai.point(clampi(int(plan.site_buy), 0, count - 1))
		plan.erase("site_buy")
		if ai.clear_site(site, width, extent.y) and live_edge(site, width, needs_water, extent.y) and (group != G.PORTS or ai.Access.new(ai).accessible(site, width)):
			return place(group, tool, site, width)
	var cursor := clampi(int(plan.get("site_scan", 0)), 0, count)
	var reserved := Rect2i()
	if plan.has("expo") and ExpandedRules.enabled(city.document):
		var parcel: Vector2i = ai.point(clampi(int(plan.expo), 0, count - 1))
		if ai.clear_site(parcel, 6, 6) and live_edge(parcel, 6):
			if key == G.REWARDS * 256 + ExpandedRules.FIRST_TOOL + 7:
				var exhibit := place(group, tool, parcel, 6)
				if not exhibit.is_empty():
					return exhibit
				plan.erase("expo")
			reserved = Rect2i(parcel, Vector2i(6, 6))
		else:
			plan.erase("expo")
	var stop := mini(count, cursor + SLICE)
	var first: int = int(plan.origin) - 5 * city.map_size
	var urban: RefCounted = ai.Urban.new(ai)
	var distributed: bool = needs_water or group == G.SERVICES or group == G.EDUCATION or (group == G.POWER and ai.Urban.plant_limit(tool) > 0)
	if distributed:
		# Change the starting district after each successful project.
		first += int(plan.get("district_shift", 0))
	var best := Vector2i(-1, -1)
	var quality := -1000000
	var utility := group == G.POWER or (group == G.WATER and tool == CityToolIds.Water.PUMP)
	var separate: bool = utility or ai.Urban.public_project(group, tool)
	# Try the entire map once, then allow an imperfect site. Never
	# delay emergency supply for a visual preference.
	var urgent: bool = group == G.POWER and ai.own.engine.power_usage_percent >= 97 or group == G.WATER and ai.watered * 10 < ai.developed * 9
	var relax: bool = urgent or plan.get("buffer_retry", -1) == key
	var seen := {}
	var level_site := Vector2i(-1, -1)
	var link := Vector2i.ZERO
	var slope_sites := 0
	var turn := int(plan.get("slope_turn", 0))
	var shore: bool = width == 4 and shore_project(group, tool) and ai.surplus >= 1200 and ai.day >= int(plan.get("fill_due", 0))
	var coast := Vector2i(-1, -1)
	var bank := Vector2i.ZERO
	var options := 0
	var retry: bool = shore and int(plan.get("coast_kind", -1)) == key
	# Try isolated towers first, then pairs and triples. Only after
	# both searches may growth join larger groups on a confined map.
	var allow_group := not needs_water or int(plan.get("group_retry", -1)) == key
	for index in range(cursor, stop):
		var i := posmod(first + index, count)
		if not (city.tile_flags[i] & Sc2TileFlags.POWERED):
			continue
		if needs_water and not city.tile_flags[i] & Sc2TileFlags.WATERED:
			continue
		var source: Vector2i = ai.point(i)
		for direction: Vector2i in RegionRules.DIRECTIONS:
			var near := source + direction
			var j := city.index_of(near.x, near.y)
			if j < 0 or city.buildings[j] >= B.POWER_LINE_FIRST or (city.zones[j] & 15):
				continue
			var along := Vector2i(absi(direction.y), absi(direction.x))
			for shift in (extent.y if direction.x else width):
				var p := near + direction.min(Vector2i.ZERO) * (extent - Vector2i.ONE) - along * shift
				if seen.has(p):
					continue
				seen[p] = true
				if reserved.has_area() and reserved.intersects(Rect2i(p, extent)):
					continue
				if width == 4 and group == G.REWARDS and tool < ExpandedRules.FIRST_TOOL and ExpandedRules.enabled(city.document) and not plan.has("expo"):
					if ai.clear_site(p, 6, 6) and live_edge(p, 6) and city.population() < 4000000:
						reserved = Rect2i(p, Vector2i(6, 6))
						plan.expo = ai.tile(p)
						best = Vector2i(-1, -1)
						level_site = best
						quality = -1000000
						continue
				if not ai.clear_site(p, width, extent.y):
					if separate and not relax and urban.incompatible(city, Rect2i(p, extent), utility):
						continue
					if ai.clear_site(p, width, extent.y, true):
						# Rotate which of the uneven parcels gets the full
						# terrain preview. Never stick to the first cliff.
						if slope_sites <= turn or level_site.x < 0:
							level_site = p
							link = source
						slope_sites += 1
					elif retry and ai.clear_site(p, width, extent.y, true, true):
						if options <= turn or coast.x < 0:
							coast = p
							bank = source
						options += 1
					continue
				if group == G.POWER and ai.day < int(plan.get("reassess", 0)) and ai.tile(p + Vector2i.ONE) == int(plan.get("declined_site", -1)):
					continue
				# A power connection alone can strand an airfield deep
				# inside a utility district. Reserve a street approach.
				if group == G.PORTS and not ai.Access.new(ai).accessible(p, width):
					continue
				var score := suitability(p, width, group, tool)
				if separate and urban.incompatible(city, Rect2i(p, extent), utility):
					if not relax:
						continue
					score -= ai.Urban.CROWDED
				if distributed:
					var penalty: int = urban.pressure(p, width, group, tool)
					if not allow_group and penalty >= 3 * ai.Urban.CROWDED:
						continue
					if penalty >= ai.Urban.CROWDED:
						if group in [G.SERVICES, G.EDUCATION]:
							continue
						if plan.get("dense_kind", -1) != key and (group != G.POWER or ai.own.engine.power_usage_percent < 97):
							continue
					score -= penalty
					if needs_water:
						score += urban.centre_score(p)
					elif group == G.SERVICES:
						score += urban.service_gain(p + Vector2i.ONE, tool)
				if score > quality:
					quality = score
					best = p
	if best.x >= 0:
		var action := place(group, tool, best, width)
		if not action.is_empty():
			plan.erase("coast_kind")
			return action
	if level_site.x >= 0 and distributed and urban.pressure(level_site, width, group, tool) >= ai.Urban.CROWDED:
		if group in [G.SERVICES, G.EDUCATION] or plan.get("dense_kind", -1) != key or not allow_group and urban.pressure(level_site, width, group, tool) >= 3 * ai.Urban.CROWDED:
			level_site = Vector2i(-1, -1)
	if level_site.x >= 0 and (group != G.PORTS or ai.Access.new(ai).accessible(level_site, width)) and ai.day >= int(plan.get("grade_after", 0)):
		var grade: Dictionary = ai.grade(level_site, extent.y, link, width)
		if not grade.is_empty():
			if grade.get("kind") == "build":
				plan.site_buy = ai.tile(level_site)
			plan.site_scan = cursor
			return grade
	if coast.x >= 0 and needs_water:
		var pressure: int = urban.pressure(coast, width, group, tool)
		if pressure >= ai.Urban.CROWDED and (plan.get("dense_kind", -1) != key or not allow_group and pressure >= 3 * ai.Urban.CROWDED):
			coast = Vector2i(-1, -1)
	if coast.x >= 0 and ai.day >= int(plan.get("grade_after", 0)):
		var price := ToolCatalog.tool(group, tool).cost
		var grade: Dictionary = ai.grade(coast, width, bank, width, true, price, width * width)
		if not grade.is_empty():
			plan.site_scan = cursor
			if grade.get("kind") == "build":
				plan.site_buy = ai.tile(coast)
				plan.fill_due = ai.day + 200
				plan.erase("coast_kind")
			return grade
	if stop == count:
		if separate:
			plan.buffer_retry = key
		if distributed and (needs_water or group == G.POWER):
			if needs_water and plan.get("dense_kind", -1) == key:
				plan.group_retry = key
			plan.dense_kind = key
		if shore:
			plan.coast_kind = key
		plan.slope_turn = (turn + 1) % 40
		plan.erase("site_scan")
	else:
		plan.site_scan = stop
		plan.next = ai.day
	return {}


func live_edge(p: Vector2i, width: int, wet := false, height := 0) -> bool:
	var extent := Vector2i(width, height if height > 0 else width)
	for side in RegionRules.DIRECTIONS:
		var along := Vector2i(absi(side.y), absi(side.x))
		for step in (extent.y if side.x else width):
			var q: Vector2i = p + side + side.max(Vector2i.ZERO) * (extent - Vector2i.ONE) + along * step
			if city.is_powered(q.x, q.y) and (not wet or city.tile_flags[ai.tile(q)] & Sc2TileFlags.WATERED):
				return true
	return false


func suitability(p: Vector2i, width: int, group: int, tool: int) -> int:
	var residents := 0
	var roads := 0
	for x in range(maxi(1, p.x - 3), mini(p.x + width + 3, city.map_size)):
		for y in range(maxi(1, p.y - 3), mini(p.y + width + 3, city.map_size)):
			var zone := city.zones[x * city.map_size + y] & 15
			if zone in [1, 2]:
				residents += 1
			if ai.road_at(Vector2i(x, y)):
				roads += 1
	var layers: RefCounted = ai.Renewal.new(ai)
	var centre := p + Vector2i.ONE * (width / 2)
	if group == G.SERVICES and tool == CityToolIds.Services.POLICE_STATION:
		return 3 * layers.local_value("XCRM", centre) - layers.local_value("XPLC", centre) + residents + roads
	if group == G.SERVICES and tool == CityToolIds.Services.FIRE_STATION:
		return residents + roads - layers.local_value("XFIR", centre)
	if group == G.SERVICES and tool == CityToolIds.Services.PRISON:
		return mini(roads, 5) * 24 - 12 * residents - layers.local_value("XVAL", centre)
	if group == G.SERVICES and tool == CityToolIds.Services.HOSPITAL:
		return 6 * residents + 6 * roads + layers.local_value("XPOP", centre) - 2 * layers.local_value("XPLT", centre)
	if group == G.EDUCATION:
		return 4 * residents + 6 * roads + layers.local_value("XPOP", centre) - 2 * layers.local_value("XPLT", centre) - (city.traffic_density(p.x, p.y) / 8 if tool == CityToolIds.Education.SCHOOL else 0)
	if group == G.WATER and tool == CityToolIds.Water.TREATMENT:
		return layers.local_value("XPLT", centre) - residents * 6
	if group == G.REWARDS and tool >= CityToolIds.Rewards.PLYMOUTH and tool < ExpandedRules.FIRST_TOOL:
		return roads * 30 + layers.local_value("XPLC", centre) - layers.local_value("XPLT", centre) - layers.local_value("XCRM", centre)
	if group == G.PORTS:
		var yard: bool = ai.clear_site(p, 10, 10)
		var room := 300 if yard else (150 if ai.clear_site(p, 8, 8) else 0)
		return roads * 4 - residents * 6 + room
	if group == G.RECREATION and tool == CityToolIds.Recreation.BIG_PARK:
		return ai.Urban.new(ai).greenway(p, width) + residents * 3 + roads
	if group == G.POWER:
		return -residents * 12 - roads
	return residents + roads * 2 - city.traffic_density(p.x, p.y) / 8


func place(group: int, tool: int, p: Vector2i, width: int) -> Dictionary:
	var action: Dictionary
	if group == G.REWARDS and tool in [5, 6, 7, 8] and ai.Urban.new(ai).pressure(p, width, group, tool) >= 3 * ai.Urban.CROWDED:
		var alternative: Dictionary = ai.Metropolis.new(ai).alternative(self, tool)
		if not alternative.is_empty():
			plan.erase("lot_tries")
			plan.erase("site_buy")
			return alternative
		if ai.developed >= 2200 and ai.goal == "endless" and int(plan.get("lot_tries", 0)) < 7:
			plan.lot_tries = int(plan.get("lot_tries", 0)) + 1
			plan.site_buy = ai.tile(p)
			ai.reason = "wait"
			return {}
	plan.erase("lot_tries")
	if group == G.WATER and tool == CityToolIds.Water.PUMP:
		if ai.owner:
			if not ai.acquire(p, Vector2i(3, 3), 1000):
				return {}
			if not ai.purchase.is_empty():
				plan.site_buy = ai.tile(p)
				return ai.purchase
		plan.erase("buffer_retry")
		plan.bank_site = ai.tile(p)
		plan.erase("site_scan")
		return finish_bank()
	if group == G.PORTS:
		action = ai.build(group, tool, p, p + Vector2i.ONE * (width - 1))
	else:
		var pointer := p - BuildingSites.footprint(Vector2i.ZERO, width).position
		if not BuildingSites.preview_valid(city, group, tool, pointer):
			if ExpandedRules.is_reward_tool(group, tool):
				return clear_reward(p, width, pointer, tool)
			return {}
		action = ai.build(group, tool, pointer)
		if group == G.RECREATION and tool == CityToolIds.Recreation.STADIUM and action.get("kind") == "build":
			var teams := BuildingFacilities.stadium_team_choices(city)
			if not teams.is_empty():
				action.team = teams[0]
	if action.get("kind") == "land_buy":
		plan.site_buy = ai.tile(p)
	elif action.get("kind") == "build":
		plan.erase("site_scan")
		if plan.get("buffer_retry", -1) == group * 256 + tool:
			plan.erase("buffer_retry")
		if group in [G.POWER, G.REWARDS, G.SERVICES, G.EDUCATION]:
			plan.district_shift = (ai.tile(p) - int(plan.origin) + city.map_size * (city.map_size / 3)) % city.buildings.size()
			if plan.get("dense_kind", -1) == group * 256 + tool:
				if group == G.REWARDS and tool in [5, 6, 7, 8] and ai.Urban.new(ai).pressure(p, width, group, tool) >= ai.Urban.CROWDED:
					plan.close_sites = int(plan.get("close_sites", 0)) + 1
				plan.erase("dense_kind")
				plan.erase("group_retry")
	return action


# Expanded buildings require bare ground, even on a flat parcel.
# Clear only vegetation and debris after simulating the actual tool.
func clear_reward(p: Vector2i, width: int, pointer: Vector2i, tool: int) -> Dictionary:
	var path: Array[Vector2i] = []
	var extent := BuildingSites.footprint(pointer, width).size
	for x in range(p.x, p.x + width):
		for y in range(p.y, p.y + extent.y):
			var id := city.building_id(x, y)
			if id == B.RADIOACTIVE_WASTE or id >= B.SMALL_PARK:
				return {}
			if id:
				path.append(Vector2i(x, y))
	if path.is_empty():
		return {}
	var copy := CityState.copy_for_edit(city)
	var test := DemolishCommand.apply_path(copy, G.BULLDOZER, 0, path, SimRandom.new(1))
	if not test.ok or not BuildingSites.preview_valid(copy, G.REWARDS, tool, pointer):
		return {}
	if ai.owner and not ai.acquire(p, extent, test.cost + ToolCatalog.tool(G.REWARDS, tool).cost):
		return {}
	plan.site_buy = ai.tile(p)
	if ai.owner and not ai.purchase.is_empty():
		return ai.purchase
	var command: Dictionary = ai.build(G.BULLDOZER, 0, path.front(), path.back())
	if command.get("kind") == "build":
		command.path = path.map(func(q: Vector2i) -> Array: return [q.x, q.y])
		command.limit = test.cost
	return command


func tiles(id: int) -> int:
	return city.document.misc_u32(Sc2MiscLayout.TILE_COUNTS + id * 4)


func workers(zone: int) -> int:
	# Zone census fields are cleared at the start of the month. Read
	# the last completed census, removing the arcology tax contribution.
	var offset := Sc2MiscLayout.BUDGETS + (zone / 2) * Sc2BudgetLayout.RECORD_SIZE
	var extra := city.document.misc_u32(Sc2MiscLayout.ARCOLOGY_POPULATION) / (6 if zone == 1 else 12)
	return maxi(0, city.document.misc_u32(offset) - extra) / 10


# Match the units in growth/demand. A five-tile runway counts as one
# connection group. A zoned airport does not count until it develops.
# The annual update launches all Launch arcologies above 300 sites
# and six million arcology residents. Preserve a non-launch city and
# room for future power and services in the same record pool.
func space_program() -> bool:
	if city.microsim_count() < 400 or ai.level < 3 or ai.goal != "endless":
		return false
	var count := tiles(B.LAUNCH_ARCOLOGY) / 16
	var high := int(plan.get("launch_peak", 0))
	if high >= 300 and count < 10:
		plan.recovery = 1
	plan.launch_peak = maxi(count, high)
	if plan.has("recovery") or count + spare_records() < 316:
		return false
	if city.population() < 4200000:
		return false
	if not plan.has("program_due"):
		plan.program_due = ai.day + 150 * CityCalendar.DAYS_PER_YEAR
	if ai.day < int(plan.program_due):
		return false
	return city.funds() >= ai.reserve() + 500000 and ai.surplus >= 15000


# The annual prison census releases a quarter of the inmates. At
# steady admissions four cohorts remain. Above 79 percent occupancy
# station coverage loses the prison bonus across the entire city.
func custody_needed(complaints: int) -> bool:
	var count := tiles(B.PRISON) / 16
	if count == 0:
		return city.population() < 1500000 and complaints > 12
	if complaints < 12 or city.population() < 900000 or city.document.misc_u32(Sc2MiscLayout.PRISON_BONUS):
		return false
	var arrests := city.document.misc_u32(Sc2MiscLayout.OLD_ARRESTS)
	return count < 3 and arrests * 4 > count * 7900


# Preserve room for growth until there is a population buffer. Once
# established, use part of that reserve on persistent coverage gaps.
func patrol_reserve() -> int:
	if ai.goal == "endless" and city.population() >= 4250000 and int(plan.get("support", 10000)) < 8100 and ai.surplus >= 8000:
		return 1
	return 4


func investment() -> Vector2i:
	var residents := workers(1)
	var amenities := tiles(B.BIG_PARK) / 3 + tiles(B.STADIUM) + tiles(B.ZOO) + tiles(B.MARINA) + 10
	var runways: int = tiles(B.RUNWAY) + tiles(B.RUNWAY_CROSSING) + ai.own.engine.commerce_connections
	var normal := city.document.misc_u32(Sc2MiscLayout.NORMAL_POPULATION)
	if residents * 5 >= amenities * 600:
		if normal >= 40000 and city.funds() >= ai.reserve() + 7000 and ai.day >= int(plan.get("leisure_due", 0)):
			if tiles(B.ZOO) == 0:
				return Vector2i(G.RECREATION, CityToolIds.Recreation.ZOO)
			if tiles(B.STADIUM) == 0:
				return Vector2i(G.RECREATION, CityToolIds.Recreation.STADIUM)
		return Vector2i(G.RECREATION, CityToolIds.Recreation.BIG_PARK)
	if workers(3) >= (1 + runways / 5) * 950 and ai.day >= int(plan.get("air_due", 0)):
		if ToolAvailability.is_available(city, G.PORTS, CityToolIds.Ports.AIRPORT):
			return Vector2i(G.PORTS, CityToolIds.Ports.AIRPORT)
	var rewards := [B.MAYOR_HOUSE, B.CITY_HALL, B.STATUE, B.LLAMA_DOME]
	for i in rewards.size():
		if tiles(rewards[i]) == 0 and ToolAvailability.is_available(city, G.REWARDS, i):
			return Vector2i(G.REWARDS, i)
	if ExpandedRules.enabled(city.document):
		for kind in ExpandedRules.NAMES.size():
			if ai.day >= int(plan.get("award_due", 0)) and ExpandedRules.available(city, kind) and ai.surplus >= 2 * ExpandedRules.UPKEEP[kind]:
				if city.funds() >= ai.reserve() + ExpandedRules.COSTS[kind] + 1000:
					return Vector2i(G.REWARDS, ExpandedRules.FIRST_TOOL + kind)
	# A confined town may need the sites occupied by old plants to
	# unlock arcologies. Fund fusion and its replacement without
	# spending the savings for the first large residential project.
	if normal >= 60000 and city.population() < 120000 and plan.has("full") and not mature():
		if can_consolidate():
			return Vector2i(G.POWER, P.FUSION)
	if mature() and normal >= 10000:
		if city.population() >= 900000 and ai.surplus >= 5000 and ai.day >= int(plan.get("prison_due", 0)) and tiles(B.PRISON):
			var complaints := MayorApprovalPhase.complaint_weights(city)
			if complaints.size() == 7 and custody_needed(complaints[2]) and spare_records() >= 2 + maxi(0, (4200000 - expected_population()) / 62000):
				return Vector2i(G.SERVICES, CityToolIds.Services.PRISON)
		if city.population() >= 500000 and ai.surplus >= 4000 and spare_records() > 10:
			var healthy := city.document.misc_u32(Sc2MiscLayout.WORKFORCE_LIFE_EXPECTANCY) >= 78
			var patients := 9000 if healthy and city.microsim_count() < 400 else 6500
			if ai.day >= int(plan.get("civic_due", 0)) and tiles(B.HOSPITAL) / 9 < maxi(1, normal / patients):
				return Vector2i(G.SERVICES, CityToolIds.Services.HOSPITAL)
			if ai.day >= int(plan.get("leisure_due", 0)) and city.funds() >= ai.reserve() + 12000:
				if not tiles(B.ZOO):
					return Vector2i(G.RECREATION, CityToolIds.Recreation.ZOO)
				if not tiles(B.STADIUM):
					return Vector2i(G.RECREATION, CityToolIds.Recreation.STADIUM)
		var coal := tiles(B.COAL_POWER) / 16
		var fusion := tiles(B.FUSION_POWER) / 16
		if (coal > 3 or tiles(B.GAS_POWER) >= 16 * 12) and fusion == 0 and city.population() >= 300000 and ToolAvailability.is_available(city, G.POWER, P.FUSION):
			return Vector2i(G.POWER, P.FUSION)
		if ai.surplus > 4000 and city.population() >= 350000 and ai.day >= int(plan.get("civic_due", 0)):
			if city.document.misc_u32(Sc2MiscLayout.TREATMENT_SUFFICIENT) == 0 and tiles(B.WATER_TREATMENT) < maxi(4, ai.developed / 200) and spare_records() > 5:
				return Vector2i(G.WATER, CityToolIds.Water.TREATMENT)
			var issues := MayorApprovalPhase.complaint_weights(city)
			if ai.day >= int(plan.get("prison_due", 0)) and not tiles(B.PRISON) and issues.size() == 7 and custody_needed(issues[2]):
				return Vector2i(G.SERVICES, CityToolIds.Services.PRISON)
			var patrols := tiles(B.POLICE_STATION) / 9
			var demand: int = ai.Urban.new(ai).police_need(normal, issues[2] if issues.size() == 7 else 0)
			var spares := spare_records()
			if city.microsim_count() >= 400 and ai.level == 3 and not plan.has("recovery") and ExpandedRules.enabled(city.document):
				demand = mini(demand, 105)
			if spares <= patrol_reserve() + maxi(0, (4200000 - city.population()) / 62000):
				demand = 0
			elif patrol_reserve() == 1 and issues.size() == 7 and issues[2] >= 16 and patrols < normal / 3000 + 90:
				return Vector2i(G.SERVICES, CityToolIds.Services.POLICE_STATION)
			elif spares <= 4:
				demand = 0
			if issues.size() == 7 and issues[2] > 10 and patrols < demand:
				return Vector2i(G.SERVICES, CityToolIds.Services.POLICE_STATION)
			var covered: bool = city.microsim_count() < 400 and ai.Urban.new(ai).fire_coverage()
			if demand and tiles(B.FIRE_STATION) / 9 < normal / (9000 if covered else 6000):
				return Vector2i(G.SERVICES, CityToolIds.Services.FIRE_STATION)
		if plan.has("recovery") and expected_population() >= 4250000:
			return Vector2i(-1, -1)
		if space_program():
			return Vector2i(G.REWARDS, CityToolIds.Rewards.LAUNCH)
		if city.population() >= 4180000 and (int(plan.get("support", 0)) < 8550 or int(plan.get("smoke_trend", 0)) > 2 or spare_records() <= 4):
			if ai.zones.z > 540 and workers(3) + workers(5) >= workers(1) + 140 and tiles(B.BIG_PARK) / 9 < 95:
				return Vector2i(G.RECREATION, CityToolIds.Recreation.BIG_PARK)
			return Vector2i(-1, -1)
		return Vector2i(G.REWARDS, arcology())
	if ai.surplus >= 500:
		if normal >= 16000 and tiles(B.COLLEGE) / 16 < normal / 16000:
			return Vector2i(G.EDUCATION, CityToolIds.Education.COLLEGE)
		if normal >= 8000 and tiles(B.LIBRARY) / 4 < normal / 8000:
			return Vector2i(G.EDUCATION, CityToolIds.Education.LIBRARY)
		if normal >= 25000 and tiles(B.MUSEUM) / 9 < normal / 25000:
			return Vector2i(G.EDUCATION, CityToolIds.Education.MUSEUM)
	return Vector2i(-1, -1)


static func expansion_fund() -> int:
	return 2 * ToolCatalog.tool(G.POWER, P.FUSION).cost + ToolCatalog.tool(G.REWARDS, CityToolIds.Rewards.PLYMOUTH).cost


func can_consolidate() -> bool:
	if ai.surplus < 500 or ai.own.engine.power_usage_percent <= 75 or ai.day < int(plan.get("verify", 0)) + 3000:
		return false
	if city.funds() < ai.reserve() + expansion_fund() or not ToolAvailability.is_available(city, G.POWER, P.FUSION):
		return false
	if tiles(B.FUSION_POWER) or tiles(B.MICROWAVE_POWER) or tiles(B.GAS_POWER) + tiles(B.COAL_POWER) < 16 * 8:
		return false
	var demand := city.rci_demand()
	return demand.x >= 800 or demand.y >= 800


func spare_records() -> int:
	var records := city.document.find_chunk("XMIC").decoded_payload
	var free := 0
	for offset in range(10 * Sc2MicrosimLayout.RECORD_SIZE, records.size(), Sc2MicrosimLayout.RECORD_SIZE):
		if not records[offset + Sc2MicrosimLayout.TILE_ID]:
			free += 1
	return free


func invest() -> Dictionary:
	if ai.day < int(plan.get("invest_due", 0)):
		return {}
	var choice := investment()
	if plan.has("site_scan") and plan.has("site_kind"):
		var key := int(plan.site_kind)
		# A successful redevelopment can make a pending request obsolete.
		if key / 256 == G.SERVICES and choice != Vector2i(key / 256, key % 256):
			plan.erase("site_scan")
			plan.erase("site_buy")
			key = -1
		if key / 256 in [G.REWARDS, G.SERVICES, G.EDUCATION, G.RECREATION, G.PORTS] and ToolAvailability.is_available(city, key / 256, key % 256):
			choice = Vector2i(key / 256, key % 256)
	if choice.x < 0:
		return {}
	var reserved := 1 if choice.y == CityToolIds.Services.PRISON else 4
	if choice.x == G.SERVICES and choice.y == CityToolIds.Services.POLICE_STATION:
		reserved = patrol_reserve()
	if choice.x == G.SERVICES and spare_records() <= reserved:
		plan.civic_due = ai.day + 600
		return {}
	if choice.x == G.REWARDS and choice.y in [5, 6, 7, 8] and spare_records() == 0:
		return {}
	var entry := ToolCatalog.tool(choice.x, choice.y)
	var price := entry.cost * (36 if choice.x == G.PORTS else 1)
	if city.funds() < ai.reserve() + price + 500:
		if choice.x == G.PORTS and ai.surplus > 0 and city.funds() >= ai.reserve():
			ai.reason = "wait"
		return {}
	if choice.x == G.REWARDS and choice.y in [5, 6, 7, 8]:
		var crowded: bool = plan.get("dense_kind", -1) == choice.x * 256 + choice.y
		var project: Dictionary = ai.Metropolis.new(ai).redevelop(choice.y, self, crowded)
		if not project.is_empty():
			return project
		var centre: Dictionary = ai.Urban.new(ai).central_site(choice.y, self)
		if not centre.is_empty():
			return centre
	if choice.x == G.REWARDS and choice.y >= 5 and choice.y <= 8 and tiles(B.FUSION_POWER) > 0:
		var rebuild: Dictionary = ai.Renewal.new(ai).retire(choice.y)
		if not rebuild.is_empty():
			return rebuild
	if choice.x == G.SERVICES and choice.y == CityToolIds.Services.HOSPITAL:
		var clinic: Dictionary = ai.Renewal.new(ai).prepare(choice.x, choice.y)
		if not clinic.is_empty():
			plan.civic_due = ai.day + 600
			return clinic
	if choice.x == G.SERVICES and choice.y == CityToolIds.Services.POLICE_STATION and city.population() >= 800000:
		var patrol: Dictionary = ai.Renewal.new(ai).prepare(choice.x, choice.y)
		if not patrol.is_empty():
			return patrol
		if city.population() > 4000000 and ai.day < int(plan.get("patrol_due", 0)):
			plan.civic_due = ai.day + 300
			return {}
		plan.patrol_due = ai.day + 1500
	if choice.x == G.RECREATION and choice.y == CityToolIds.Recreation.BIG_PARK and city.population() >= 4180000:
		plan.invest_due = ai.day + 120
		return ai.Renewal.new(ai).prepare(choice.x, choice.y)
	var order := locate(choice.x, choice.y)
	if order.get("kind") == "build" and order.group == choice.x:
		plan.invest_due = ai.day + 60
		if choice.x == G.PORTS:
			plan.air_due = ai.day + 1500
		if choice.x == G.SERVICES and choice.y == CityToolIds.Services.PRISON:
			plan.prison_due = ai.day + 5 * CityCalendar.DAYS_PER_YEAR
	elif order.is_empty() and not plan.has("site_scan"):
		plan.invest_due = ai.day + 90
		if choice.x == G.PORTS:
			plan.air_due = ai.day + 1500
		if choice.x == G.RECREATION:
			plan.leisure_due = ai.day + 3000
		if choice.x == G.SERVICES and choice.y == CityToolIds.Services.PRISON:
			plan.prison_due = ai.day + 6000
		elif choice.x == G.SERVICES or choice.x == G.WATER:
			plan.civic_due = ai.day + 600
			if choice.x == G.SERVICES and choice.y <= CityToolIds.Services.FIRE_STATION:
				return ai.Renewal.new(ai).prepare(choice.x, choice.y)
		if choice.x == G.REWARDS and choice.y >= ExpandedRules.FIRST_TOOL:
			plan.award_due = ai.day + 600
		if choice.x == G.REWARDS and choice.y >= CityToolIds.Rewards.PLYMOUTH:
			return ai.Renewal.new(ai).prepare(choice.x, choice.y)
	elif order.is_empty():
		ai.reason = "wait"
	return order


# Scan from the boundary inward for an unobstructed freight route.
# Require either a railhead or a powered station site next to the line.
func freight() -> Dictionary:
	if plan.has("depot"):
		var corner: Vector2i = ai.point(clampi(int(plan.depot), 0, city.buildings.size() - 1))
		if ai.clear_site(corner, 2, 2) and live_edge(corner, 2):
			var order: Dictionary = ai.build(G.RAIL, CityToolIds.Rail.RAIL_DEPOT, corner)
			if not order.is_empty():
				return order
		plan.erase("depot")
	if ai.day < int(plan.get("freight_due", 0)) or not ToolAvailability.is_available(city, G.RAIL, CityToolIds.Rail.RAIL_DEPOT):
		return {}
	var connections: int = ai.own.engine.industry_connections + tiles(B.CRANE)
	if workers(5) < 1050 + connections * 1150 or city.funds() < ai.reserve() + 4000:
		return {}
	var n := city.map_size
	var cursor: int = clampi(int(plan.get("freight_scan", 0)), 0, 4 * n - 1)
	var stop := mini(4 * n, cursor + 12)
	for k in range(cursor, stop):
		var direction: Vector2i = RegionRules.DIRECTIONS[k / n]
		var along := Vector2i(absi(direction.y), absi(direction.x))
		var end := direction.max(Vector2i.ZERO) * (n - 1) + along * (k % n)
		var p := end
		for distance in n:
			var i: int = ai.tile(p)
			if i < 0 or (ai.owner and not ai.available(i)) or city.tile_flags[i] & Sc2TileFlags.WATER or city.zones[i] & 15:
				break
			var id := city.buildings[i]
			var rail := id >= B.RAIL_FIRST and id <= B.RAIL_LAST
			if not rail and id >= B.POWER_LINE_FIRST:
				break
			var depot := -1
			if not rail and distance > 2:
				for side in [-1, 1]:
					var q: Vector2i = p + along * int(side)
					if not city.is_powered(q.x - direction.x, q.y - direction.y):
						continue
					var site := q.min(q + along * int(side) + direction)
					if ai.clear_site(site, 2, 2):
						depot = ai.tile(site)
						break
			if not rail and depot < 0:
				p -= direction
				continue
			if distance < 3:
				break
			var copy := CityState.copy_for_edit(city)
			var test := NetworkCommand.apply(copy, G.RAIL, 0, p, end, -1, 1)
			plan.freight_scan = k + 1
			if not test.ok or not test.connection_built or test.stopped_early or test.cost + ai.reserve() + 600 > city.funds():
				return {}
			if ai.owner:
				var extra := PackedInt32Array()
				if depot >= 0:
					extra.append_array(PackedInt32Array([depot, depot + 1, depot + n, depot + n + 1]))
				if not ai.acquire(p.min(end), (p - end).abs() + Vector2i.ONE, test.cost + 600, false, extra):
					return {}
				if not ai.purchase.is_empty():
					plan.freight_scan = k
					return ai.purchase
			var order: Dictionary = ai.build(G.RAIL, 0, p, end)
			if order.get("kind") == "build":
				order.connection = 1
				order.limit = test.cost
				plan.freight_due = ai.day + 600
				if depot >= 0:
					plan.depot = depot
			return order
	plan.freight_scan = stop % (4 * n)
	if stop == 4 * n:
		plan.freight_due = ai.day + 120
	return {}


func mature() -> bool:
	return city.document.misc_u32(Sc2MiscLayout.PROGRESSION) >= 6 and ToolAvailability.is_available(city, G.REWARDS, CityToolIds.Rewards.PLYMOUTH)


func expected_population() -> int:
	# A commissioning wave can take decades to fill. Count homes that
	# are already paid for when planning reconstruction after launch.
	var total := city.document.misc_u32(Sc2MiscLayout.NORMAL_POPULATION)
	for kind in 4:
		var capacity: int = [55000, 30000, 45000, 65000][kind]
		total += tiles(B.PLYMOUTH_ARCOLOGY + kind) / 16 * capacity
	return total


func arcology() -> int:
	var chosen := -1
	var best := -1
	var capacity := [55000, 30000, 45000, 65000]
	for i in capacity.size():
		var tool := CityToolIds.Rewards.PLYMOUTH + i
		if not ToolAvailability.is_available(city, G.REWARDS, tool):
			continue
		var count := tiles(B.PLYMOUTH_ARCOLOGY + i) / 16
		if tool == CityToolIds.Rewards.LAUNCH and count >= 295 and not space_program():
			continue
		var price := ToolCatalog.tool(G.REWARDS, tool).cost
		# Compare inhabitants per thousand, with a premium for the
		# first seat of each kind and floor space in a crowded city.
		var score := int(capacity[i]) * 1000 / price
		if city.population() >= 500000 and count == 0:
			score += 2400
		if city.population() >= 600000 and (count > 0 or city.population() >= 1400000):
			score += int(capacity[i]) / 40
		if city.population() >= 900000 and not plan.has("recovery"):
			# Retain a mix when the capacity advantage is small. A launch
			# programme has its own explicit commissioning decision.
			var total := 0
			for kind in 4:
				total += tiles(B.PLYMOUTH_ARCOLOGY + kind) / 16
			# Small registers must also hold clinics and police.
			# Avoid replacing their slots with polluting, lower capacity
			# housing. Compare pollution per resident as space runs out.
			var scarce: bool = city.microsim_count() < 400 and (spare_records() < 150 or ai.developed > 3500)
			var diversity := 180 if scarce else 650
			score -= diversity * count / maxi(1, total)
			if scarce:
				var smoke: int = [25, 10, 12, 15][i]
				score -= smoke * 800000 / int(capacity[i])
		if score > best:
			chosen = tool
			best = score
	return chosen


# In a confined town the same number of buildings can cover most of
# the usable land. Inspect each supply branch while reserve sites remain.
static func reserve_threshold(area: int, confined: bool) -> int:
	return mini(600, area / 20) if confined else 600


func reserve_start() -> int:
	return reserve_threshold(city.buildings.size(), plan.has("full"))


func water_reserve() -> Dictionary:
	if plan.has("bank_site"):
		return finish_bank()
	var scanning: bool = plan.has("site_scan") and plan.get("site_kind", -1) == G.WATER * 256 + CityToolIds.Water.PUMP
	if not scanning and (ai.developed < reserve_start() or ai.day < int(plan.get("bank_due", 0)) or city.funds() < ai.reserve() + 1800):
		return {}
	if not plan.has("site_buy") and not plan.has("site_scan"):
		# Newly zoned tiles can be unwatered until the next network pass.
		# One dry preview per season distinguishes growth from a shortage.
		var dry := CityState.copy_for_edit(city)
		dry.document.set_misc_u32(Sc2MiscLayout.WEATHER_RAIN, 0)
		dry.document.set_misc_u32(Sc2MiscLayout.WATER_LEVEL, 0)
		var water := WaterPhase.run(dry)
		if water.ok and water.watered_consumers < water.consumers:
			var isolated := reserve_start() < 600 and water.supply >= water.consumers
			var shortage := water.consumers - water.watered_consumers
			var across := not isolated and water.supply >= water.consumers and shortage >= 64 and shortage * 100 > water.consumers
			if isolated or across or (water.supply * 100 >= water.consumers * 109 and city.population() > 200000):
				# Mountain towns already alternate full branch checks with
				# power repairs. Elsewhere a short local pipe search may
				# miss a spare intake on the far side of the same network.
				if not (plan.has("terrace") and plan.has("satellite")) and city.population() > 200000 and ai.day >= int(plan.get("feed_due", 0)):
					var tie := dry_feed(dry)
					if not tie.is_empty():
						return tie
				return pool(dry, shortage, isolated, across)
		if not water.ok or water.supply * 100 >= water.consumers * 109:
			plan.bank_due = ai.day + 75
			return {}
	elif plan.get("site_kind", -1) != G.WATER * 256 + CityToolIds.Water.PUMP:
		return {}
	if not scanning and ai.day >= int(plan.get("salt_due", 0)):
		var source: Dictionary = ai.Resources.new(ai).coastal(false)
		if not source.is_empty():
			return source
	if not scanning and plan.get("blocks", []).size() < maxi(64, city.buildings.size() / 12):
		var intake: Dictionary = ai.Urban.new(ai).intake()
		if not intake.is_empty():
			return intake
	var order := locate(G.WATER, CityToolIds.Water.PUMP)
	if order.is_empty() and not plan.has("site_scan"):
		plan.bank_due = ai.day + 300
	return order


func dry_feed(dry: CityState) -> Dictionary:
	plan.feed_due = ai.day + 75
	var flags := dry.tile_flags
	for i in flags.size():
		if flags[i] & (Sc2TileFlags.PIPED | Sc2TileFlags.WATERED) != Sc2TileFlags.PIPED:
			continue
		if dry.buildings[i] < B.DEVELOPED_FIRST or dry.buildings[i] in [B.WATER_PUMP, B.WATER_TOWER, B.WATER_TREATMENT, B.DESALINIZATION]:
			continue
		return span(dry, i, Sc2TileFlags.PIPED, Sc2TileFlags.WATERED, true)
	return {}


# Small islands can run dry despite a large citywide surplus. Try
# short cross-connections on the same dry copy. Keep only links that
# make more consumers receive water after paying for the new pipe.
func pool(dry: CityState, shortage: int, isolated := false, across := false) -> Dictionary:
	var total := city.buildings.size()
	var cursor := clampi(int(plan.get("pool_walk", 0)), 0, total - 1)
	var end := mini(total, cursor + SLICE)
	var tried := 0
	var flags := dry.tile_flags
	# A remote branch can lie across a valley. Search outwards from
	# the unserved side and accept a crossing only after a dry trial.
	var axes := [Vector2i.RIGHT, Vector2i.DOWN]
	if isolated:
		axes.append_array([Vector2i.LEFT, Vector2i.UP])
	for i in range(cursor, end):
		if not flags[i] & Sc2TileFlags.PIPED:
			continue
		var served := bool(flags[i] & Sc2TileFlags.WATERED)
		if served == isolated:
			continue
		var point: Vector2i = ai.point(i)
		for axis: Vector2i in axes:
			var start := point + axis
			var j: int = ai.tile(start)
			if j < 0 or flags[j] & Sc2TileFlags.PIPED:
				continue
			for length in range(2, 21 if isolated or across else 6):
				var q := point + length * axis
				var k: int = ai.tile(q)
				if k < 0:
					break
				if not flags[k] & Sc2TileFlags.PIPED:
					continue
				if isolated and not flags[k] & Sc2TileFlags.WATERED:
					break
				var side := Vector2i(axis.y, axis.x)
				if dry.is_piped(start.x + side.x, start.y + side.y) and dry.is_piped(q.x + side.x, q.y + side.y) and dry.is_piped(point.x + side.x, point.y + side.y):
					break
				var copy := CityState.copy_for_edit(dry)
				var link := NetworkCommand.apply(copy, G.WATER, 0, start, q - axis, -1, 0)
				if link.ok and not link.stopped_early:
					var trial := WaterPhase.run(copy)
					if trial.ok and trial.consumers - trial.watered_consumers < shortage:
						var order: Dictionary = ai.build(G.WATER, 0, start, q - axis)
						if not order.is_empty():
							plan.pool_walk = i
							plan.bank_due = ai.day + (1 if order.kind == "land_buy" else 30)
							return order
				tried += 1
				break
		if tried >= 3:
			end = i + 1
			break
	plan.pool_walk = end % total
	plan.bank_due = ai.day + (75 if end == total else 4)
	return {}


func finish_bank() -> Dictionary:
	var p: Vector2i = ai.point(clampi(int(plan.bank_site), 0, city.buildings.size() - 1))
	var q := p + Vector2i.ONE
	var next := Vector2i(-1, -1)
	var pond := Vector2i(-1, -1)
	var rank := -1
	if city.index_of(p.x + 2, p.y + 2) >= 0:
		for dx in 3:
			for dy in 3:
				var site := p + Vector2i(dx, dy)
				if not ai.clear_site(site, 1, 1):
					continue
				if site == q or site == q + Vector2i.DOWN:
					if ai.tile(site) != plan.get("skip_pond", -1) and ai.pond_allowed(site):
						pond = site
					continue
				var score := 0
				for dir: Vector2i in RegionRules.DIRECTIONS:
					var edge := site + dir
					if city.is_powered(edge.x, edge.y):
						score += 4
					elif city.building_id(edge.x, edge.y) == B.WATER_PUMP and Rect2i(p, Vector2i(3, 3)).has_point(edge):
						score += 1
				if score > rank:
					rank = score
					next = site
	if pond.x >= 0:
		return ai.build(G.LANDSCAPE, CityToolIds.Landscape.WATER, pond)
	if next.x >= 0:
		return ai.build(G.WATER, CityToolIds.Water.PUMP, next)
	plan.erase("bank_site")
	plan.bank_due = ai.day + 35
	return {}


# A subnetwork can lose its feed even when citywide utilization is low.
# Look for a single missing crossing between powered and dark consumers.
# Two live components can have very different reserves. Losing one
# conductive lot at a port can strand a whole bank of generators.
# Check a bounded slice of the plant boundary, including corners,
# and join it only when the power scan delivers more actual service.
func bridge_supply(cursor: int, end: int) -> Dictionary:
	if ai.developed < 200 or ai.powered * 4 >= ai.developed * 3 or ai.own.engine.power_usage_percent >= 75:
		return {}
	var before := -1
	var attempts := 0
	for i in range(cursor, end):
		if city.buildings[i] != 0 or city.zones[i] & 15 or city.is_water(i / city.map_size, i % city.map_size):
			continue
		if ai.owner and ai.world.owners[i] != ai.owner:
			continue
		var p: Vector2i = ai.point(i)
		var neighbors := 0
		var plant := false
		for dir: Vector2i in RegionRules.DIRECTIONS:
			var j: int = ai.tile(p + dir)
			if j < 0 or not city.tile_flags[j] & Sc2TileFlags.POWERABLE:
				continue
			neighbors += 1
			if plant_tool(city.buildings[j]) >= 0:
				plant = true
		if not plant or neighbors < 2:
			continue
		if before < 0:
			var scan := PowerPhase.run(CityState.copy_for_edit(city), SimRandom.new(1))
			if not scan.ok:
				return {}
			before = scan.supplied_consumers
		var copy := CityState.copy_for_edit(city)
		var edit := NetworkCommand.apply(copy, G.POWER, P.WIRES, p, p, -1, 0)
		if edit.ok and edit.cost > 0 and edit.cost <= city.funds():
			var test := PowerPhase.run(copy, SimRandom.new(1))
			if test.ok and test.supplied_consumers > before:
				plan.tie_due = ai.day + 20
				return ai.build(G.POWER, P.WIRES, p)
		attempts += 1
		if attempts >= 3:
			plan.tie_walk = (i + 1) % city.buildings.size()
			return {}
	return {}


func reconnect() -> Dictionary:
	if ai.day < int(plan.get("tie_due", 0)):
		return {}
	var total := city.buildings.size()
	var cursor := clampi(int(plan.get("tie_walk", 0)), 0, total - 1)
	var end := mini(total, cursor + SLICE)
	plan.tie_walk = end % total
	plan.tie_due = ai.day + (60 if end == total else 4)
	var link := bridge_supply(cursor, end)
	if not link.is_empty():
		return link
	for i in range(cursor, end):
		if city.buildings[i] not in [B.ROAD_STRAIGHT_1, B.ROAD_STRAIGHT_2]:
			continue
		if ai.owner and ai.world.owners[i] != ai.owner:
			continue
		var p: Vector2i = ai.point(i)
		for step: Vector2i in RegionRules.DIRECTIONS:
			var dark: int = ai.tile(p + step)
			if dark < 0 or not city.tile_flags[dark] & Sc2TileFlags.POWERABLE or city.tile_flags[dark] & Sc2TileFlags.POWERED:
				continue
			if not city.is_powered(p.x - step.x, p.y - step.y):
				continue
			var copy := CityState.copy_for_edit(city)
			var edit := NetworkCommand.apply(copy, G.POWER, P.WIRES, p, p, -1, 0)
			if edit.ok and PowerPhase.run(copy, SimRandom.new(1)).ok and copy.tile_flags[dark] & Sc2TileFlags.POWERED:
				plan.tie_due = ai.day + 20
				return ai.build(G.POWER, P.WIRES, p)
	return {}


# An airport, power station or arcology can touch a live conductor
# without its internal pipes reaching the pumped network. Search one
# band at a time for the shortest feasible independent supply.
# Keep a general shortage on the normal pump and feed path. A long
# underground crossing is for an isolated building with no other
# pipe within the seven-tile range of a local connection.
func remote_service(i: int) -> bool:
	if city.buildings[i] not in [B.HOSPITAL, B.POLICE_STATION, B.FIRE_STATION] or city.population() < 4000000:
		return false
	var p: Vector2i = ai.point(i)
	for x in range(-7, 8):
		var radius := 7 - absi(x)
		for y in range(-radius, radius + 1):
			var j: int = ai.tile(p + Vector2i(x, y))
			if j >= 0 and city.tile_flags[j] & Sc2TileFlags.PIPED and city.buildings[j] != city.buildings[i]:
				return false
	return true


func water_link() -> Dictionary:
	if ai.day < int(plan.get("pipe_due", 0)) or city.funds() < ai.reserve() + 300:
		return {}
	var total := city.buildings.size()
	var cursor := clampi(int(plan.get("pipe_walk", 0)), 0, total - 1)
	var end := mini(total, cursor + SLICE)
	plan.pipe_walk = end % total
	plan.pipe_due = ai.day + (600 if end == total else 15)
	var flags := city.tile_flags
	var tried := 0
	for i in range(cursor, end):
		if (city.buildings[i] < B.DEVELOPED_FIRST and city.buildings[i] != B.SMALL_PARK) or flags[i] & Sc2TileFlags.WATERED or not flags[i] & Sc2TileFlags.PIPED:
			continue
		# A detached emergency service can be dry even with every
		# residential block supplied. Quote the nearest owned connection
		# before buying a right of way across the intervening lots.
		var emergency := remote_service(i)
		if emergency:
			var link := span(city, i, Sc2TileFlags.PIPED, Sc2TileFlags.WATERED, true)
			if not link.is_empty():
				return link
		var distant := emergency or city.buildings[i] in [B.CRANE, B.CONTROL_TOWER_1, B.CONTROL_TOWER_2]
		var p: Vector2i = ai.point(i)
		for step: Vector2i in RegionRules.DIRECTIONS:
			var start := p + step
			var index: int = ai.tile(start)
			if index < 0 or flags[index] & Sc2TileFlags.PIPED:
				continue
			for length in range(2, 21 if distant else 8):
				var q := p + step * length
				var j: int = ai.tile(q)
				if j < 0:
					break
				if not flags[j] & Sc2TileFlags.PIPED:
					continue
				if not flags[j] & Sc2TileFlags.WATERED:
					break
				var copy := CityState.copy_for_edit(city)
				var order := NetworkCommand.apply(copy, G.WATER, 0, start, q - step, -1, 0)
				if order.ok and not order.stopped_early and WaterPhase.run(copy).ok and copy.tile_flags[i] & Sc2TileFlags.WATERED:
					var action: Dictionary = ai.build(G.WATER, 0, start, q - step)
					if not action.is_empty():
						if action.kind == "land_buy":
							plan.pipe_walk = i
						return action
				tried += 1
				if tried >= 2:
					plan.pipe_walk = (i + 1) % total
					return {}
				break
	return {}
