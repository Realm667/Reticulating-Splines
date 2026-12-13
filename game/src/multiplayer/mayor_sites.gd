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


func plant_choice() -> int:
	var best := -1
	var score := -1
	var cash: int = city.funds() - ai.reserve() - (16 * ai.world.land_price if ai.owner else 0)
	for tool: int in [P.COAL, P.OIL, P.NUCLEAR, P.GAS, P.SOLAR, P.MICROWAVE, P.FUSION]:
		var price := ToolCatalog.tool(G.POWER, tool).cost
		if price > cash or not ToolAvailability.is_available(city, G.POWER, tool):
			continue
		var info := ToolCatalog.power_plant_details(tool)
		# Compare the cost of the same four-by-four site, with a premium
		# for pollution and a penalty for variable production in rain.
		var output := info.output_mw
		if tool == P.SOLAR:
			output = output * 2 / 3
		var value := output * 10000 / (price + 1000 + info.pollution * 20)
		if value > score:
			score = value
			best = tool
	return best


func supply() -> Dictionary:
	if ai.day < int(plan.get("grid_due", 0)):
		return {}
	var load_percent: int = ai.own.engine.power_usage_percent
	if load_percent < 100 - 5 * ai.level:
		return {}
	var urgent := load_percent >= 97
	if urgent:
		ai.reason = "wait"
	if city.funds() < ai.reserve() + 4000:
		return {}
	var tool := plant_choice()
	if tool < 0:
		return {}
	var order := locate(G.POWER, tool)
	if order.get("kind") == "build" and order.group == G.POWER:
		plan.grid_due = ai.day + 30
	elif order.is_empty() and not plan.has("site_scan"):
		plan.grid_due = ai.day + 45
		ai.reason = ""
	return order


func locate(group: int, tool: int) -> Dictionary:
	var width := 6 if group == G.PORTS else ToolCatalog.tool(group, tool).area
	var count := city.buildings.size()
	var key := group * 256 + tool
	if plan.get("site_kind", -1) != key:
		plan.erase("site_scan")
		plan.erase("site_buy")
		plan.site_kind = key
	if plan.has("site_buy"):
		var site: Vector2i = ai.point(clampi(int(plan.site_buy), 0, count - 1))
		plan.erase("site_buy")
		if ai.clear_site(site, width, width) and live_edge(site, width):
			return place(group, tool, site, width)
	var cursor := clampi(int(plan.get("site_scan", 0)), 0, count)
	var stop := mini(count, cursor + SLICE)
	var first: int = int(plan.origin) - 5 * city.map_size
	var best := Vector2i(-1, -1)
	var quality := -1000000
	var seen := {}
	var level_site := Vector2i(-1, -1)
	var link := Vector2i.ZERO
	for index in range(cursor, stop):
		var i := posmod(first + index, count)
		if not (city.tile_flags[i] & Sc2TileFlags.POWERED):
			continue
		var source: Vector2i = ai.point(i)
		for direction: Vector2i in RegionRules.DIRECTIONS:
			var near := source + direction
			var j := city.index_of(near.x, near.y)
			if j < 0 or city.buildings[j] >= B.POWER_LINE_FIRST or (city.zones[j] & 15):
				continue
			var along := Vector2i(absi(direction.y), absi(direction.x))
			for shift in width:
				var p := near + direction.min(Vector2i.ZERO) * (width - 1) - along * shift
				if seen.has(p):
					continue
				seen[p] = true
				if not ai.clear_site(p, width, width):
					if level_site.x < 0 and ai.clear_site(p, width, width, true):
						level_site = p
						link = source
					continue
				var score := suitability(p, width, group)
				if score > quality:
					quality = score
					best = p
	if best.x >= 0:
		var action := place(group, tool, best, width)
		if not action.is_empty():
			return action
	if level_site.x >= 0 and ai.day >= int(plan.get("grade_after", 0)):
		var grade: Dictionary = ai.grade(level_site, width, link, width)
		if not grade.is_empty():
			plan.site_scan = cursor
			return grade
	if stop == count:
		plan.erase("site_scan")
	else:
		plan.site_scan = stop
		plan.next = ai.day
	return {}


func live_edge(p: Vector2i, width: int) -> bool:
	for side in RegionRules.DIRECTIONS:
		var along := Vector2i(absi(side.y), absi(side.x))
		for step in width:
			var q: Vector2i = p + side + side.max(Vector2i.ZERO) * (width - 1) + along * step
			if city.is_powered(q.x, q.y):
				return true
	return false


func suitability(p: Vector2i, width: int, group: int) -> int:
	var residents := 0
	var roads := 0
	for x in range(maxi(1, p.x - 3), mini(p.x + width + 3, city.map_size)):
		for y in range(maxi(1, p.y - 3), mini(p.y + width + 3, city.map_size)):
			var zone := city.zones[x * city.map_size + y] & 15
			if zone in [1, 2]:
				residents += 1
			if ai.road_at(Vector2i(x, y)):
				roads += 1
	if group == G.PORTS:
		return roads * 4 - residents * 6
	if group == G.POWER:
		return -residents * 12 - roads
	return residents + roads * 2 - city.traffic_density(p.x, p.y) / 8


func place(group: int, tool: int, p: Vector2i, width: int) -> Dictionary:
	var action: Dictionary
	if group == G.PORTS:
		action = ai.build(group, tool, p, p + Vector2i.ONE * (width - 1))
	else:
		action = ai.build(group, tool, p + (Vector2i.ONE if width > 2 else Vector2i.ZERO))
	if action.get("kind") == "land_buy":
		plan.site_buy = ai.tile(p)
	elif action.get("kind") == "build":
		plan.erase("site_scan")
	return action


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
func investment() -> Vector2i:
	var residents := workers(1)
	var amenities := tiles(B.BIG_PARK) / 3 + tiles(B.STADIUM) + tiles(B.ZOO) + tiles(B.MARINA) + 10
	var runways: int = tiles(B.RUNWAY) + tiles(B.RUNWAY_CROSSING) + ai.own.engine.commerce_connections
	var normal := city.document.misc_u32(Sc2MiscLayout.NORMAL_POPULATION)
	if residents * 5 >= amenities * 600:
		return Vector2i(G.RECREATION, CityToolIds.Recreation.BIG_PARK)
	if workers(3) >= (1 + runways / 5) * 950 and ai.day >= int(plan.get("air_due", 0)):
		if ToolAvailability.is_available(city, G.PORTS, CityToolIds.Ports.AIRPORT):
			return Vector2i(G.PORTS, CityToolIds.Ports.AIRPORT)
	var rewards := [B.MAYOR_HOUSE, B.CITY_HALL, B.STATUE, B.LLAMA_DOME]
	for i in rewards.size():
		if tiles(rewards[i]) == 0 and ToolAvailability.is_available(city, G.REWARDS, i):
			return Vector2i(G.REWARDS, i)
	if normal >= 10000 and ToolAvailability.is_available(city, G.REWARDS, CityToolIds.Rewards.PLYMOUTH):
		return Vector2i(G.REWARDS, CityToolIds.Rewards.PLYMOUTH)
	if ai.surplus >= 500:
		if normal >= 16000 and tiles(B.COLLEGE) / 16 < normal / 16000:
			return Vector2i(G.EDUCATION, CityToolIds.Education.COLLEGE)
		if normal >= 8000 and tiles(B.LIBRARY) / 4 < normal / 8000:
			return Vector2i(G.EDUCATION, CityToolIds.Education.LIBRARY)
		if normal >= 25000 and tiles(B.MUSEUM) / 9 < normal / 25000:
			return Vector2i(G.EDUCATION, CityToolIds.Education.MUSEUM)
	return Vector2i(-1, -1)


func invest() -> Dictionary:
	if ai.day < int(plan.get("invest_due", 0)):
		return {}
	var choice := investment()
	if choice.x < 0:
		return {}
	var entry := ToolCatalog.tool(choice.x, choice.y)
	var price := entry.cost * (36 if choice.x == G.PORTS else 1)
	if city.funds() < ai.reserve() + price + 500:
		if choice.x == G.PORTS and ai.surplus > 0 and city.funds() >= ai.reserve():
			ai.reason = "wait"
		return {}
	var order := locate(choice.x, choice.y)
	if order.get("kind") == "build" and order.group == choice.x:
		plan.invest_due = ai.day + 60
		if choice.x == G.PORTS:
			plan.air_due = ai.day + 1500
	elif order.is_empty() and not plan.has("site_scan"):
		plan.invest_due = ai.day + 90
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
