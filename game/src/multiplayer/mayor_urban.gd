extends RefCounted
## Site comparisons use neighbourhoods on the current map. All scores
## are preferences. The host still owns placement, cost and title checks.
@warning_ignore_start("integer_division")

const G = CityToolIds.Group
const P = CityToolIds.Power
const S = CityToolIds.Services
const B = preload("res://src/tools/shared/building_tile_ids.gd")
const CROWDED := 6000

var ai: RefCounted
var city: CityState
var plan: Dictionary
var layers: RefCounted


func _init(planner: RefCounted) -> void:
	ai = planner
	city = ai.city
	plan = ai.plan
	layers = ai.Renewal.new(ai)


static func plant_limit(tool: int) -> int:
	match tool:
		P.GAS: return 3
		P.COAL, P.OIL, P.SOLAR: return 2
		P.NUCLEAR, P.MICROWAVE, P.FUSION: return 1
	return 0


static func facility(group: int, tool: int) -> int:
	if group == G.SERVICES:
		return [B.POLICE_STATION, B.FIRE_STATION, B.HOSPITAL, B.PRISON][tool]
	if group == G.EDUCATION:
		return [B.SCHOOL, B.COLLEGE, B.LIBRARY, B.MUSEUM][tool]
	return -1


# Inspect the entire perimeter, including diagonal contacts. Use this
# preference in both directions so later utilities respect older parks.
static func public_space(id: int) -> bool:
	return id in [B.SCHOOL, B.COLLEGE, B.LIBRARY, B.MUSEUM, B.SMALL_PARK, B.BIG_PARK, B.ZOO, B.STADIUM, B.MARINA, B.LLAMA_DOME, B.HOSPITAL]


static func public_project(group: int, tool: int) -> bool:
	return group in [G.EDUCATION, G.RECREATION] or (group == G.SERVICES and tool == S.HOSPITAL) or (group == G.REWARDS and tool == CityToolIds.Rewards.LLAMA_DOME)


static func incompatible(map: CityState, area: Rect2i, utility := false) -> bool:
	var rim := area.grow(1).intersection(Rect2i(0, 0, map.map_size, map.map_size))
	for x in range(rim.position.x, rim.end.x):
		for y in range(rim.position.y, rim.end.y):
			if area.has_point(Vector2i(x, y)):
				continue
			var id := map.buildings[x * map.map_size + y]
			if utility:
				if public_space(id):
					return true
			elif id == B.WATER_PUMP or id >= B.HYDRO_POWER_1 and id <= B.COAL_POWER:
				return true
	return false


# A vacant corner by a green space or a transit stop is valuable for
# growth. Reserve distinct centres in different parts of a growing city.
func centre_score(p: Vector2i) -> int:
	var mid := p + Vector2i(2, 2)
	var score := 0
	var same := 0
	var amenity := false
	var station := false
	for x in range(maxi(0, p.x - 6), mini(city.map_size, p.x + 10)):
		for y in range(maxi(0, p.y - 6), mini(city.map_size, p.y + 10)):
			var id := city.buildings[x * city.map_size + y]
			if id >= B.PLYMOUTH_ARCOLOGY and id <= B.LAUNCH_ARCOLOGY:
				same += 1
			elif id in [B.RAIL_STATION, B.BUS_DEPOT, B.SUBWAY_STATION]:
				station = true
			elif id in [B.BIG_PARK, B.SMALL_PARK, B.MUSEUM, B.LIBRARY, B.CITY_HALL]:
				amenity = true
	score += 320 * int(station) + 200 * int(amenity) - 12 * same
	score += layers.local_value("XVAL", mid) + layers.local_value("XPOP", mid)
	var margin := mini(mini(p.x, p.y), city.map_size - maxi(p.x, p.y) - 4)
	if margin < 8:
		score -= 120 * (8 - margin)
	return score


# Use samples across the service area, not only the crime reading at
# the front door. Higher coverage reduces the gain from another station.
func service_gain(p: Vector2i, tool: int) -> int:
	if tool not in [S.POLICE_STATION, S.FIRE_STATION]:
		return 0
	var layer := "XPLC" if tool == S.POLICE_STATION else "XFIR"
	var result := 0
	for dx in [-6, 0, 6]:
		for dy in [-6, 0, 6]:
			var q := p + Vector2i(dx, dy)
			if ai.tile(q) < 0:
				continue
			var people := maxi(0, layers.local_value("XPOP", q))
			var risk := maxi(0, layers.local_value("XCRM", q)) if tool == S.POLICE_STATION else people
			var protection := maxi(0, layers.local_value(layer, q))
			result += (people + risk) * maxi(0, 220 - protection) / 256
	return result


# Count the perimeter as well as a wider sample. In particular a new
# site may otherwise join two individually small groups of gas plants.
func pressure(p: Vector2i, width: int, group: int, tool: int) -> int:
	var plant := group == G.POWER
	var arc := group == G.REWARDS and tool in [5, 6, 7, 8]
	var kind := facility(group, tool)
	var limit := plant_limit(tool) if plant else 1
	if not limit or not (plant or arc or kind >= 0):
		return 0
	var nearby := 0
	var contacts: Array[int] = []
	var reach := 5 if plant else 4
	for x in range(maxi(0, p.x - reach), mini(city.map_size, p.x + width + reach)):
		for y in range(maxi(0, p.y - reach), mini(city.map_size, p.y + width + reach)):
			var id := city.buildings[x * city.map_size + y]
			if plant:
				if id < B.GAS_POWER or id > B.COAL_POWER or ai.Sites.plant_tool(id) != tool:
					continue
			elif arc:
				if id < B.PLYMOUTH_ARCOLOGY or id > B.LAUNCH_ARCOLOGY:
					continue
			elif id != kind:
				continue
			nearby += 1
			var dx := maxi(p.x - x, x - p.x - width + 1)
			var dy := maxi(p.y - y, y - p.y - width + 1)
			if maxi(dx, 0) + maxi(dy, 0) == 1:
				contacts.append(x * city.map_size + y)
	var cost := nearby * (12 if plant or arc else 30)
	if arc and not contacts.is_empty():
		# A second pass may allow a pair. Count all types, including
		# contacts that would merge two previously separate groups.
		if linked_plants(contacts, 48, true):
			return cost + 3 * CROWDED
		return cost + CROWDED
	if not contacts.is_empty() and (not plant or limit == 1 or linked_plants(contacts, width * width * limit)):
		cost += CROWDED
	return cost


# A row of three plants may reach beyond the local sample. Follow only
# touching tiles and stop as soon as the preferred group size is met.
func linked_plants(queue: Array[int], threshold: int, towers := false) -> bool:
	var id := city.buildings[queue[0]]
	var seen := {}
	for i in queue:
		seen[i] = true
	var next := 0
	while next < queue.size() and queue.size() < threshold:
		var p: Vector2i = ai.point(queue[next])
		next += 1
		for step: Vector2i in RegionRules.DIRECTIONS:
			var j: int = ai.tile(p + step)
			if j < 0 or seen.has(j):
				continue
			var neighbour := city.buildings[j]
			if neighbour == id or towers and neighbour >= B.ARCOLOGY_FIRST and neighbour <= B.ARCOLOGY_LAST:
				seen[j] = true
				queue.append(j)
	return queue.size() >= threshold


# Prefer a pair of neighbouring parks between jobs and homes. Larger
# clusters have less value than a first park in another district.
func greenway(p: Vector2i, width: int) -> int:
	var other := 0
	var water := 0
	var industry := 0
	for x in range(maxi(0, p.x - 3), mini(city.map_size, p.x + width + 3)):
		for y in range(maxi(0, p.y - 3), mini(city.map_size, p.y + width + 3)):
			var i := x * city.map_size + y
			other += int(city.buildings[i] == B.BIG_PARK)
			water += int(bool(city.tile_flags[i] & Sc2TileFlags.WATER))
			industry += int(city.zones[i] & 15 in [5, 6])
	return mini(water, 10) * 5 + mini(industry, 12) * 3 + (80 if other == 9 else -other * 5)


func park_value(p: Vector2i) -> int:
	if incompatible(city, Rect2i(p, Vector2i.ONE)):
		return -1
	var residents := 0
	var buffer := 0
	var shore := 0
	for x in range(maxi(0, p.x - 6), mini(city.map_size, p.x + 7)):
		for y in range(maxi(0, p.y - 6), mini(city.map_size, p.y + 7)):
			var i := x * city.map_size + y
			if city.buildings[i] in [B.SMALL_PARK, B.BIG_PARK]:
				return -1
			if city.zones[i] & 15 in [1, 2]:
				residents += 1
			elif city.zones[i] & 15 in [5, 6]:
				buffer += 1
			if city.buildings[i] in [B.SCHOOL, B.MUSEUM, B.LIBRARY] or city.tile_flags[i] & Sc2TileFlags.WATER:
				shore += 1
	return residents + mini(10, buffer) + mini(10, shore) if residents >= 6 else -1


# Prefer natural freshwater beside a flat strip. In dry hills a central
# pond can serve both banks. Charge for the entire connection and for
# land in Shared, and compare the rain-independent output per dollar.
func intake() -> Dictionary:
	if ai.day < int(plan.get("intake_due", 0)) or ai.surplus < 100 or city.funds() < ai.reserve() + 1100:
		return {}
	if not plan.has("blocks") or not plan.blocks.is_empty() and not plan.blocks.back()[6]:
		return {}
	var total := city.buildings.size()
	var cursor := clampi(int(plan.get("intake_walk", 0)), 0, total - 1)
	var end := mini(total, cursor + 1024)
	var best := 0
	var choice := []
	var checked := 0
	for k in range(cursor, end):
		var start := int(plan.origin) - 2 * city.map_size
		var i := posmod(start + k, total)
		if city.tile_flags[i] & (Sc2TileFlags.POWERED | Sc2TileFlags.PIPED) != (Sc2TileFlags.POWERED | Sc2TileFlags.PIPED):
			continue
		if ai.owner and ai.world.owners[i] != ai.owner:
			continue
		var p: Vector2i = ai.point(i)
		for dir: Vector2i in RegionRules.DIRECTIONS:
			if not ai.clear_site(p + dir, 1, 1) or not ai.feed_possible(p + dir):
				continue
			var side := Vector2i(dir.y, dir.x)
			for distance in range(1, 8):
				var feed := p + dir * distance
				if not ai.clear_site(feed, 1, 1) or not ai.feed_possible(feed):
					break
				var a := feed + dir - side * 2
				var b := feed + dir * 3 + side * 2
				var site := Rect2i(a.min(b), (a - b).abs() + Vector2i.ONE)
				if site.position.x < 2 or site.position.y < 2 or site.end.x + 1 >= city.map_size or site.end.y + 1 >= city.map_size:
					continue
				if not ai.clear_site(site.position, site.size.x, site.size.y):
					continue
				checked += 1
				var fresh := 0
				var roads := 0
				var land := 0
				var safe := true
				var rim := site.grow(1)
				for x in range(rim.position.x, rim.end.x):
					for y in range(rim.position.y, rim.end.y):
						var j := x * city.map_size + y
						if site.has_point(Vector2i(x, y)):
							if city.underground[j]:
								safe = false
							if ai.owner and ai.world.owners[j] != ai.owner:
								land += ai.world.land_price
						elif city.is_water(x, y) and not city.is_salt_water(x, y):
							fresh += 1
						elif ai.road_at(Vector2i(x, y)):
							roads += 1
				if not safe or incompatible(city, site, true):
					continue
				var price := 11 * ToolCatalog.tool(G.WATER, CityToolIds.Water.PUMP).cost + 4 * ToolCatalog.tool(G.LANDSCAPE, CityToolIds.Landscape.WATER).cost
				price += land + distance * (ToolCatalog.tool(G.WATER, 0).cost + ToolCatalog.tool(G.POWER, 0).cost)
				# Save prime frontage. A short common main is cheaper than
				# another street and leaves space for homes on either side.
				var rank := (230 + 10 * fresh) * 10000 / maxi(1, price) - roads * 90 + mini(4, distance) * 50
				if rank > best:
					best = rank
					choice = [p + dir, feed, site, price]
			if checked >= 6:
				break
		if checked >= 6:
			end = k + 1
			break
	plan.intake_walk = end % total
	plan.intake_due = ai.day + (60 if end == total else 5)
	if choice.is_empty():
		return {}
	var from: Vector2i = choice[0]
	var to: Vector2i = choice[1]
	var lots: Rect2i = choice[2]
	var cost: int = choice[3]
	if cost + ai.reserve() > city.funds():
		return {}
	var copy := CityState.copy_for_edit(city)
	for group: int in [G.WATER, G.POWER]:
		var test := NetworkCommand.apply(copy, group, 0, from, to, -1, 0)
		if not test.ok or test.stopped_early or test.cost <= 0:
			return {}
	if ai.owner:
		var extra := PackedInt32Array()
		var step := (to - from).sign()
		for n in range(1 + absi(to.x - from.x) + absi(to.y - from.y)):
			extra.append(ai.tile(from + step * n))
		if not ai.acquire(lots.position, lots.size, cost, false, extra):
			return {}
		if not ai.purchase.is_empty():
			plan.intake_walk = cursor
			plan.intake_due = ai.day
			return ai.purchase
	plan.main_from = ai.tile(from)
	plan.main_to = ai.tile(to)
	plan.intake_due = ai.day + 120
	plan.blocks.append([ai.tile(lots.position - Vector2i.ONE), lots.size.x + 2, lots.size.y + 2, ai.tile(to), G.WATER, 1, 0, 1])
	return ai.build(G.WATER, 0, from, to)


func connect_intake() -> Dictionary:
	var a: Vector2i = ai.point(int(plan.main_from))
	var b: Vector2i = ai.point(int(plan.main_to))
	plan.erase("main_from")
	plan.erase("main_to")
	if city.is_piped(b.x, b.y):
		var test := NetworkCommand.apply(CityState.copy_for_edit(city), G.POWER, 0, a, b, -1, 0)
		if test.ok and not test.stopped_early and test.cost > 0:
			return ai.build(G.POWER, 0, a, b)
	var rows: Array = plan.blocks
	if rows.back()[4] == G.WATER and rows.back()[3] == ai.tile(b) and not rows.back()[6]:
		rows.pop_back()
	return {}


# Four possible centres are kept in productive commercial use during
# growth. Reconsider them for a tower once there is enough employment.
func district(area: Rect2i, group: int) -> void:
	if group != G.COMMERCIAL or mini(area.size.x, area.size.y) < 4 or ai.developed < 150:
		return
	var p := area.position
	if mini(p.x, p.y) < 8 or maxi(p.x, p.y) + 12 >= city.map_size:
		return
	var separation := clampi(city.map_size / 5, 18, 38)
	for k in 4:
		var key := "centre_" + str(k)
		if not plan.has(key):
			plan[key] = ai.tile(p)
			return
		var other: Vector2i = ai.point(int(plan[key]))
		if other.distance_squared_to(p) < separation * separation:
			return


func central_site(tool: int, sites: RefCounted) -> Dictionary:
	if ai.day < int(plan.get("centre_due", 0)) or ai.zones.y < 500 or city.population() < 350000:
		return {}
	plan.centre_due = ai.day + 500
	var best := -500
	var chosen := Vector2i(-1, -1)
	for k in 4:
		var i := int(plan.get("centre_" + str(k), -1))
		if i < 0 or i >= city.buildings.size():
			continue
		var p: Vector2i = ai.point(i)
		if not layers.construction_site(p, 4) or not sites.live_edge(p, 4, true) or not ai.Access.new(ai).accessible(p, 4):
			continue
		var commercial := true
		for x in range(p.x, p.x + 4):
			for y in range(p.y, p.y + 4):
				if city.zones[x * city.map_size + y] & 15 not in [3, 4]:
					commercial = false
		if not commercial:
			continue
		var score := centre_score(p) - pressure(p, 4, G.REWARDS, tool)
		if score > best:
			best = score
			chosen = p
	if chosen.x < 0:
		return {}
	return layers.replace(chosen, G.REWARDS, tool, G.COMMERCIAL)


# Reassess coverage in a rotating sample of lived-in neighbourhoods.
# Never infer that a sparse new district is served from a citywide mean.
func fire_coverage() -> bool:
	if ai.day >= int(plan.get("fire_survey", 0)) and not plan.get("blocks", []).is_empty():
		var seen := 0
		var reached := 0
		var rows: Array = plan.blocks
		for k in mini(48, rows.size()):
			var row: Array = rows[(ai.day / 30 + k * 17) % rows.size()]
			if row[4] != G.RESIDENTIAL:
				continue
			var p: Vector2i = ai.point(int(row[0])) + Vector2i(int(row[1]) / 2, int(row[2]) / 2)
			seen += 1
			reached += int(layers.local_value("XFIR", p) > 0)
		plan.fire_survey = ai.day + 150
		plan.fire_reach = reached * 100 / maxi(1, seen)
	return int(plan.get("fire_reach", 0)) >= 90


func police_need(normal: int, complaints: int) -> int:
	if ai.day >= int(plan.get("patrol_survey", 0)) and plan.has("blocks") and not plan.blocks.is_empty():
		var seen := 0
		var risk := 0
		var rows: Array = plan.blocks
		for k in mini(32, rows.size()):
			var row: Array = rows[(ai.day / 30 + k * 17) % rows.size()]
			if row[4] != G.RESIDENTIAL:
				continue
			var centre: Vector2i = ai.point(int(row[0])) + Vector2i(int(row[1]) / 2, int(row[2]) / 2)
			var crime: int = layers.local_value("XCRM", centre)
			var reach: int = layers.local_value("XPLC", centre)
			if mini(crime, reach) < 0:
				continue
			seen += 1
			if reach < 64 or crime > 64:
				risk += 1
		if seen:
			plan.vulnerable = 100 * risk / seen
		plan.patrol_survey = ai.day + 150
	var base := normal / 3600
	var burden := clampi(complaints + int(plan.get("safety_trend", 0)), 0, 40)
	var exposure := int(plan.get("vulnerable", 50))
	var need := (city.population() - normal) / 55000
	return base + mini(100, need * clampi(35 + 2 * burden + exposure / 2, 35, 115) / 100)
