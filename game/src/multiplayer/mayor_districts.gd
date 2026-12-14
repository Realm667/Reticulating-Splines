extends RefCounted
## Grow along existing streets. Each rectangle includes the public-facing
## streets on its rim. Adjacent districts share that street and its crossing.
@warning_ignore_start("integer_division")

const G = CityToolIds.Group
const MIN_LIMIT := 64
const SITE := 0
const WIDTH := 1
const HEIGHT := 2
const FEED := 3
const USE := 4
const DENSITY := 5
const FINISHED := 6
const FRONTAGE := 7
const DIRECTIONS := [Vector2i.DOWN, Vector2i.RIGHT, Vector2i.UP, Vector2i.LEFT]

var ai: RefCounted
var city: CityState
var plan: Dictionary
var blocks: Array
var level: int
var origin: Vector2i


static func valid(rows: Variant, size: int) -> bool:
	if not rows is Array or rows.size() > maxi(MIN_LIMIT, size * size / 12):
		return false
	for row: Variant in rows:
		if not row is Array or row.size() != 8:
			return false
		for i in row.size():
			if not CoopWorld.whole_number(row[i], 0, size * size - 1):
				return false
		var p := Vector2i(int(row[SITE]) / size, int(row[SITE]) % size)
		var extent := Vector2i(int(row[WIDTH]), int(row[HEIGHT]))
		if row[FRONTAGE] > 2 or extent.x < 3 or extent.y < 3 or extent.x > 11 or extent.y > 11:
			return false
		if p.x < 1 or p.y < 1 or p.x + extent.x >= size or p.y + extent.y >= size:
			return false
		var feed := Vector2i(int(row[FEED]) / size, int(row[FEED]) % size)
		var rim := Rect2i(p, extent)
		if not rim.has_point(feed) or rim.grow(-1).has_point(feed):
			return false
		if int(row[USE]) not in [G.RESIDENTIAL, G.COMMERCIAL, G.INDUSTRIAL, G.WATER] or row[DENSITY] > 1 or row[FINISHED] > 1:
			return false
	return true


func _init(planner: RefCounted) -> void:
	ai = planner
	city = ai.city
	plan = ai.plan
	blocks = plan.get("blocks", [])
	level = ai.level
	origin = ai.point(int(plan.satellite)) if plan.has("satellite") else ai.origin


func rect(row: Array) -> Rect2i:
	return Rect2i(ai.point(int(row[SITE])), Vector2i(int(row[WIDTH]), int(row[HEIGHT])))


func rim(area: Rect2i) -> Array[Vector2i]:
	var a := area.position
	var b := area.end - Vector2i.ONE
	return [a, Vector2i(b.x, a.y), b, Vector2i(a.x, b.y), a]


func survey() -> void:
	# A bank along the road can occupy unused space in an older waterworks.
	var pumps := {}
	for row: Array in blocks:
		var area := rect(row)
		if int(row[USE]) == G.WATER:
			for x in range(area.position.x + 1, area.end.x - 1):
				for y in range(area.position.y + 1, area.end.y - 1):
					var p := Vector2i(x, y)
					if not pumps.has(p):
						pumps[p] = true
						ai.reliable_water += ai.pump_yield(p)
		ai.count_lots(area.grow(-1))
		ai.traffic = maxi(ai.traffic, city.traffic_density(area.position.x, area.position.y))


func sloping_road(p: Vector2i) -> bool:
	var id := city.building_id(p.x, p.y)
	return id >= ai.B.ROAD_SLOPE_1 and id <= ai.B.ROAD_SLOPE_4


func repair() -> Dictionary:
	# Inspect the active site every turn and rotate through older streets.
	var first := int(plan.get("inspect", 0))
	var samples := mini(blocks.size(), 8)
	plan.inspect = (first + 7) % maxi(1, blocks.size() - 1)
	for index in samples:
		var row: Array = blocks.back() if index == 0 else blocks[(first + index - 1) % (blocks.size() - 1)]
		if row[FRONTAGE] == 2:
			continue
		var area := rect(row)
		var corners := rim(area)
		for edge in (0 if int(row[FRONTAGE]) else 4):
			var a := corners[edge]
			var b := corners[edge + 1]
			var step := (b - a).sign()
			var p := a
			while p != b:
				if not ai.road_at(p):
					# Older plans can put a corner on a ramp. Leave the
					# existing road intact and release the unbuilt lots for
					# infill instead of retrying an impossible junction.
					if sloping_road(a) or sloping_road(b):
						row[FRONTAGE] = 2
						row[FINISHED] = 1
						return {}
					# Drag inland from a shore. Dragging toward the water
					# can also request a bridge beyond the last road tile.
					var beyond := b + step
					if city.is_water(beyond.x, beyond.y):
						var before := a - step
						if city.is_water(before.x, before.y):
							return ai.build(G.ROADS, 0, p)
						return ai.build(G.ROADS, 0, b, a)
					return ai.build(G.ROADS, 0, a, b)
				p += step
		var feed: Vector2i = ai.point(int(row[FEED]))
		if not ai.wire(city.building_id(feed.x, feed.y)):
			return ai.build(G.POWER, 0, feed)
		if not city.is_piped(feed.x, feed.y) and ai.feed_possible(feed):
			return ai.build(G.WATER, 0, feed)
	return {}


# Street intervals of four to six tiles are common along shores.
# On a slope test the longer frontage along the contour first. Keep
# the short alternative for a narrow saddle or a turn in the coast.
func depths(base: Rect2i, direction: Vector2i) -> Array:
	if ai.developed <= 240:
		return [5 + (base.position.x + base.position.y) % 4, 5]
	var centre := base.get_center()
	var near := centre + direction * 5
	var far := centre + direction * 9
	if ai.tile(far) < 0:
		return [5, 6]
	if city.is_water(far.x, far.y) or city.is_water(near.x, near.y):
		return [6, 5, 7]
	var rise := absi(city.land_altitude(far.x, far.y) - city.land_altitude(centre.x, centre.y))
	if rise >= 2:
		return [5, 4, 6]
	if rise or city.terrain[ai.tile(near)]:
		return [7, 5]
	return [8, 7, 5]


func extension_value(area: Rect2i, inside: Rect2i) -> int:
	var usable := 0
	var cost := 0
	var centre := area.get_center()
	var height := city.land_altitude(centre.x, centre.y)
	for axis: Vector2i in DIRECTIONS:
		for distance in [5, 7, 9]:
			var p := centre + axis * int(distance)
			var i: int = ai.tile(p)
			if i < 0 or city.is_water(p.x, p.y) or ai.owner and not ai.available(i):
				break
			if ai.road_at(p):
				usable += 2
				break
			if city.buildings[i] >= ai.B.POWER_LINE_FIRST or city.zones[i] & 15:
				break
			cost += absi(height - city.land_altitude(p.x, p.y))
			usable += 1
	var land: int = ai.world.land_price if ai.owner else 0
	return maxi(0, 2 * usable - cost - land * area.get_area() / (10 * inside.get_area()))


func grow(rush: bool) -> Dictionary:
	if not blocks.is_empty() and not int(blocks.back()[FINISHED]):
		return fill(blocks.back())
	if blocks.size() >= maxi(MIN_LIMIT, city.map_size * city.map_size / 12):
		plan.full = 1
		return {}
	if ai.day < int(plan.get("review_blocks", 0)):
		return {}
	# Test a bounded part of the frontage at a time. Longer frontages
	# suit a centre, shorter ones fit the edge of a hill or an inlet.
	if plan.has("full") and not ai.Sites.new(ai).mature():
		var addition := gap(rush)
		if not addition.is_empty():
			return addition
	if plan.has("full") and not ai.Sites.new(ai).mature() and ai.developed >= 150:
		var valley: Dictionary = ai.Frontier.new(ai).search()
		if not valley.is_empty():
			return valley
	if plan.has("full") and (ai.developed < 2200 or
			(city.funds() >= ai.reserve() + 22000 and not ai.Sites.new(ai).mature())):
		var extra := branch(rush)
		if not extra.is_empty():
			return extra
	if plan.has("outskirts"):
		return outskirts(rush)
	if plan.has("full") and ai.developed > 16 and ai.day >= int(plan.get("hub_due", 0)):
		var extension := frontage(rush)
		if not extension.is_empty() or plan.has("hub_scan"):
			return extension
	var candidates: Array[Rect2i] = []
	var road := origin + Vector2i(4, 8)
	var north := origin + Vector2i(4, -1)
	for size in [Vector2i(7, 8), Vector2i(6, 7), Vector2i(5, 6), Vector2i(5, 4)]:
		candidates.append(Rect2i(road, size))
		candidates.append(Rect2i(road - Vector2i(size.x - 1, 0), size))
		candidates.append(Rect2i(north - size + Vector2i.ONE, size))
		candidates.append(Rect2i(north - Vector2i(0, size.y - 1), size))
	if blocks.is_empty():
		# A turn closer to the centre fits narrow headlands.
		for height in [6, 4]:
			for shift in [1, 2, 3]:
				var size := Vector2i(5, height)
				candidates.append(Rect2i(road - Vector2i(shift, 0), size))
				candidates.append(Rect2i(north - Vector2i(shift, height - 1), size))
	var offset_block := clampi(int(plan.get("walk", 0)), 0, blocks.size())
	var end_block := mini(offset_block + 6, blocks.size())
	if offset_block > 0:
		candidates.clear()
	var section := blocks.slice(blocks.size() - end_block, blocks.size() - offset_block)
	for row: Array in section:
		if int(row[FRONTAGE]):
			continue
		var base := rect(row)
		for direction: Vector2i in DIRECTIONS:
			for depth in depths(base, direction):
				var size := Vector2i(base.size.x, depth) if direction.x == 0 else Vector2i(depth, base.size.y)
				var offset := direction * ((base.size if direction.x + direction.y > 0 else size) - Vector2i.ONE)
				candidates.append(Rect2i(base.position + offset, size))
	# Shared towns cannot switch regional cells. On a second pass around
	# a tight parcel, try a staggered extension sharing part of a street.
	# New contour roads can become the spine of a larger district.
	# Reach beyond the founding grid on a second pass.
	if plan.has("full") and plan.has("routes") and not plan.routes.is_empty():
		var routes: Array = plan.routes
		var first_route := int(plan.get("avenue", 0)) % routes.size()
		for j in mini(3, routes.size()):
			var edge: Array[Vector2i] = ai.street_edge((first_route + j) % routes.size())
			var step := (edge[1] - edge[0]).sign()
			var normal := Vector2i(step.y, -step.x)
			if step == Vector2i.ZERO:
				continue
			for length in [7, 5]:
				for shift in [0, -2]:
					var start: Vector2i = edge[0] + step * int(shift)
					var finish: Vector2i = start + step * int(length) + normal * 7
					candidates.append(Rect2i(start.min(finish), (start - finish).abs() + Vector2i.ONE))
	var regular := candidates.size()
	if level > 1 and plan.has("full") and ai.city.funds() >= 2 * ai.RESERVE[level]:
		for row: Array in section:
			if int(row[FRONTAGE]):
				continue
			var base := rect(row)
			for direction: Vector2i in DIRECTIONS:
				var along := Vector2i(absi(direction.y), absi(direction.x))
				var length := base.size.x if along.x else base.size.y
				var depth := 3 + level
				var size := along * 5 + direction.abs() * depth
				var edge := direction * ((base.size if direction.x + direction.y > 0 else size) - Vector2i.ONE)
				for shift: int in [-2, length - 3]:
					candidates.append(Rect2i(base.position + edge + along * shift, size))
	var cursor := clampi(int(plan.get("front", 0)), 0, candidates.size())
	var score := 0
	var best := Rect2i()
	var feed := -1
	var stop := mini(cursor + (32 if level == 3 else 16), candidates.size())
	for i in range(cursor, stop):
		var area := candidates[i]
		var inside := area.grow(-1)
		if not ai.clear_site(inside.position, inside.size.x, inside.size.y):
			continue
		var assessment := evaluate(area, false, i >= regular)
		if assessment.y >= 0 and level == 3 and ai.developed >= 80:
			# Estimate the return on a second row before committing to
			# streets and land. The present frontage is still sufficient
			# when there is no developable land behind it.
			assessment.x += extension_value(area, inside)
		if assessment.x > score:
			score = assessment.x
			feed = assessment.y
			best = area
	if feed >= 0:
		if ai.owner != 0:
			if not ai.acquire(best.position, best.size, 650):
				plan.front = stop
				return {}
			if not ai.purchase.is_empty():
				return ai.purchase
		var group: int = ai.zone_type(rush)
		# In Shared, allow for growth while buying the next parcel. Once
		# funds are tied up in land it may take a year to afford the pumps.
		var demand: int = ai.developed + 40 + 16 * level + ai.developed / 4
		if ai.owner != 0:
			demand += clampi(ai.zones.x + ai.zones.y + ai.zones.z - ai.developed, 0, 15 * level)
		if ai.reliable_water < demand and ai.developed >= 45:
			if ai.developed >= 85:
				var intake: Dictionary = ai.Urban.new(ai).intake()
				if not intake.is_empty():
					return intake
			group = G.WATER
		var dense := int(level == 3 or rush or ai.developed > 60 or (level == 2 and (group == G.COMMERCIAL or plan.has("terrace"))))
		ai.Urban.new(ai).district(best.grow(-1), group)
		# A pump does not require road access. Reuse an existing street
		# crossing when possible, but only install the utility feed here.
		var frontage := int(group == G.WATER and ai.developed >= 85)
		blocks.append([ai.tile(best.position), best.size.x, best.size.y, feed, group, dense, 0, frontage])
		plan.blocks = blocks
		plan.walk = 0
		plan.front = 0
		plan.erase("full")
		return repair()
	if stop < candidates.size():
		plan.front = stop
		plan.next = ai.day
		return {}
	plan.front = 0
	if (level > 1 or ai.day >= 1500) and (blocks.size() <= 6 or ai.surplus > 500) and ai.day >= int(plan.get("grade_after", 0)):
		var extension := extend_terrace(candidates)
		if not extension.is_empty():
			return extension
	if end_block < blocks.size():
		plan.walk = end_block
		plan.avenue = (int(plan.get("avenue", 0)) + 3) % maxi(1, plan.get("routes", []).size())
		plan.next = ai.day
		return {}
	plan.walk = 0
	return outskirts(rush)


# If a small town has exhausted the flat land, compare the cost of the
# next street with the usable lots. Only preview one brush per decision.
func extend_terrace(candidates: Array[Rect2i]) -> Dictionary:
	var best := Rect2i()
	var link := Vector2i.ZERO
	var price := 80 * level
	for area in candidates:
		var lots := area.grow(-1)
		if not ai.clear_site(lots.position, lots.size.x, lots.size.y, true):
			continue
		var feed := evaluate(area, true).y
		if feed < 0:
			continue
		var p: Vector2i = ai.point(feed)
		var altitude := city.land_altitude(p.x, p.y)
		var amount := 0
		for x in range(area.position.x - 1, area.end.x + 1):
			for y in range(area.position.y - 1, area.end.y + 1):
				amount += absi(city.land_altitude(x, y) - altitude)
		var per_lot := amount * 25 / lots.get_area()
		if amount > 0 and per_lot < price:
			price = per_lot
			best = area
			link = p
	if best != Rect2i():
		var order: Dictionary = ai.grade(best.position, best.size.y, link, best.size.x)
		if order.get("kind") == "build":
			plan.grade_after = ai.day + 150
		return order
	return {}


# At a coast or hillside, build only on the free side of the road.
# The buffered rectangle describes lots here, without a new perimeter.
func outskirts(rush: bool) -> Dictionary:
	var count: int = blocks.size() + plan.get("routes", []).size()
	var cursor := clampi(int(plan.get("outskirts", 0)), 0, count)
	plan.erase("outskirts")
	var stop := mini(cursor + 3, count)
	var slope := Rect2i()
	var link := Vector2i.ZERO
	for index in range(cursor, stop):
		var corners: Array[Vector2i]
		if index >= blocks.size():
			corners = ai.street_edge(index - blocks.size())
		elif int(blocks[index][FRONTAGE]):
			continue
		else:
			corners = rim(rect(blocks[index]))
		for edge in corners.size() - 1:
			var a := corners[edge]
			var b := corners[edge + 1]
			var step := (b - a).sign()
			var normal := Vector2i(step.y, -step.x)
			var p := a + step
			while p != b:
				var source := p - normal
				if city.is_powered(source.x, source.y) and not ai.road_at(source) and ai.feed_possible(p):
					var near := p + normal
					for depth: int in [3, 2, 1]:
						var far := p + normal * depth
						var first := near
						var last := far
						if not free_strip(first, last):
							if slope == Rect2i() and (level > 1 or ai.day >= 1500) and depth == 3:
								var end := b - step + normal * depth
								var lots := Rect2i(near.min(end), (end - near).abs() + Vector2i.ONE)
								if lots.get_area() >= 9 and ai.clear_site(lots.position, lots.size.x, lots.size.y, true):
									slope = lots
									link = p
							continue
						while first - step - normal != a and free_strip(first - step, last):
							first -= step
						while last + step - normal * depth != b and free_strip(first, last + step):
							last += step
						var area := Rect2i(first.min(last), (last - first).abs() + Vector2i.ONE)
						if area.get_area() < 4 or area.position.x < 2 or area.position.y < 2 or area.end.x + 1 >= city.map_size or area.end.y + 1 >= city.map_size:
							continue
						if ai.owner != 0:
							if not ai.acquire(area.position, area.size, 300):
								continue
							if not ai.purchase.is_empty():
								plan.outskirts = index
								return ai.purchase
						var group: int = ai.zone_type(rush)
						if ai.reliable_water < ai.developed + 60 and depth >= 2 and area.get_area() >= 6:
							var intake: Dictionary = ai.Urban.new(ai).intake()
							if not intake.is_empty():
								return intake
							group = G.WATER
						blocks.append([ai.tile(area.position - Vector2i.ONE), area.size.x + 2, area.size.y + 2,
							ai.tile(p), group, int(level > 1 or rush or ai.developed >= 650), 0, 1])
						plan.erase("full")
						return repair()
				p += step
	if slope != Rect2i() and ai.day >= int(plan.get("grade_after", 0)):
		var order: Dictionary = ai.grade(slope.position, slope.size.y, link, slope.size.x)
		if not order.is_empty():
			plan.outskirts = cursor
			if order.kind == "build":
				plan.grade_after = ai.day + 150
			return order
	if stop < count:
		plan.outskirts = stop
		plan.next = ai.day
	else:
		plan.full = 1
		plan.review_blocks = ai.day + 60
	return {}


func free_strip(a: Vector2i, b: Vector2i) -> bool:
	return ai.clear_site(a.min(b), absi(a.x - b.x) + 1, absi(a.y - b.y) + 1)


func evaluate(area: Rect2i, allow_slope := false, needs_street := false, shore := false) -> Vector2i:
	var corners := rim(area)
	var feed := -1
	var shared := 0
	var quality := 0
	for edge in 4:
		var a := corners[edge]
		var b := corners[edge + 1]
		var step := (b - a).sign()
		var outward := Vector2i(step.y, -step.x)
		var p := a
		while p != b:
			var id: int = ai.tile(p)
			if id < 0 or p.x < 1 or p.y < 1 or p.x >= city.map_size - 1 or p.y >= city.map_size - 1:
				return Vector2i(-1, -1)
			if ai.owner != 0 and not ai.available(id):
				return Vector2i(-1, -1)
			if ai.road_at(p):
				shared += 1
				if p == a and (ai.wire(city.buildings[id]) or sloping_road(p)):
					return Vector2i(-1, -1)
			elif not ai.clear_site(p, 1, 1, allow_slope, shore):
				return Vector2i(-1, -1)
			var source := p + outward
			if p != a and city.is_powered(source.x, source.y) and not ai.road_at(source) and ai.feed_possible(p):
				var priority := 12 * int(city.is_piped(source.x, source.y)) + 10 - (p - (a + b) / 2).abs().length_squared() / 2
				if priority > quality:
					quality = priority
					feed = id
			p += step
	if feed < 0 or (needs_street and shared < 3):
		return Vector2i(-1, -1)
	var lots := area.grow(-1).get_area()
	var score := lots + shared * 3 - (area.size.x + area.size.y)
	return Vector2i(maxi(1, score), feed)


func fill(row: Array) -> Dictionary:
	var area := rect(row).grow(-1)
	if int(row[USE]) == G.WATER:
		return waterworks(row, area)
	var service: int = ai.service_needed()
	if service >= 0 and area.size.x >= 3 and area.size.y >= 3 and ai.clear_site(area.position, 3, 3):
		var group := G.SERVICES if service < 3 else G.EDUCATION
		var buffer: bool = ai.Urban.public_project(group, service % 3) and ai.Urban.incompatible(city, Rect2i(area.position, Vector2i(3, 3)))
		if not buffer and ai.Urban.new(ai).pressure(area.position, 3, group, service % 3) < ai.Urban.CROWDED:
			return ai.build(group, service % 3, area.position + Vector2i.ONE)
	if row[USE] == G.RESIDENTIAL and ai.developed >= 90 and ai.surplus >= 150 and city.funds() >= ai.reserve() + 750:
		var corner := area.end - Vector2i.ONE
		if ai.clear_site(corner, 1, 1) and ai.Urban.new(ai).park_value(corner) > 10:
			return ai.build(G.RECREATION, CityToolIds.Recreation.SMALL_PARK, corner)
	for x in range(area.position.x, area.end.x):
		for y in range(area.position.y, area.end.y):
			var p := Vector2i(x, y)
			if not ai.clear_site(p, 1, 1):
				continue
			var width := 1
			while x + width < area.end.x and ai.clear_site(p, width + 1, 1):
				width += 1
			var height := 1
			while y + height < area.end.y and ai.clear_site(p, width, height + 1):
				height += 1
			return ai.build(int(row[USE]), int(row[DENSITY]), p, p + Vector2i(width - 1, height - 1))
	row[FINISHED] = 1
	return {}


# Place the intake along the side facing the existing supply. A second
# bank shares the same reservoir and joins the first one at the end.
func waterworks(row: Array, area: Rect2i) -> Dictionary:
	var feed: Vector2i = ai.point(int(row[FEED]))
	var inside := feed.clamp(area.position, area.end - Vector2i.ONE)
	var along := Vector2i(1, 0) if inside.y != feed.y else Vector2i(0, 1)
	var across := inside - feed
	var start := area.position + (area.size - Vector2i.ONE) * (-across).max(Vector2i.ZERO)
	var length := mini(5, area.size.x if along.x else area.size.y)
	start += along * maxi(0, (inside.x - start.x if along.x else inside.y - start.y) - length + 1)
	var depth := area.size.y if along.x else area.size.x
	# Start at the feeder and keep each new pump connected to it.
	# Across the reservoir only the first column conducts power.
	var entry := absi(inside.x - start.x) + absi(inside.y - start.y)
	for r in mini(3, depth):
		for n in length:
			var step := (entry - n if n <= entry else n) if r == 0 else n
			var p := start + along * step + across * r
			if not ai.clear_site(p, 1, 1):
				continue
			if r == 1 and (step > 0 or depth < 3):
				if not ai.pond_allowed(p):
					continue
				return ai.build(G.LANDSCAPE, CityToolIds.Landscape.WATER, p)
			return ai.build(G.WATER, CityToolIds.Water.PUMP, p)
	if depth >= 5 and ai.developed >= 1500:
		var a := start + across * 3
		var b := a + along * (length - 1) + across * (depth - 4)
		var size := (b - a).abs() + Vector2i.ONE
		if ai.clear_site(a.min(b), size.x, size.y):
			return ai.build(ai.zone_type(false), 1, a.min(b), a.max(b))
	row[FINISHED] = 1
	return {}


# Search the whole urban fringe for a new centre. This also reaches
# sites on the sides of old corridors that have no rectangular parent.
func frontage(rush: bool) -> Dictionary:
	var count := city.buildings.size()
	var cursor := clampi(int(plan.get("hub_scan", 0)), 0, count)
	var stop := mini(cursor + 512, count)
	var best := Rect2i()
	var feed := -1
	var score := 0
	var tested := 0
	var hills: Array[Rect2i] = []
	for i in range(cursor, stop):
		if not (city.tile_flags[i] & Sc2TileFlags.POWERED):
			continue
		var source: Vector2i = ai.point(i)
		for direction: Vector2i in DIRECTIONS:
			var start := source + direction
			var inside := start + direction
			if not ai.clear_site(inside, 1, 1, true):
				continue
			var along := Vector2i(absi(direction.y), absi(direction.x))
			if not ai.road_at(start) and not ai.road_at(start + along) and not ai.road_at(start - along):
				continue
			for length in [7, 5, 4]:
				for shift in [1, 2, 3, 4]:
					var a: Vector2i = start - along * int(shift)
					var b: Vector2i = a + along * int(length) + direction * int(length)
					var area := Rect2i(a.min(b), (a - b).abs() + Vector2i.ONE)
					var lots := area.grow(-1)
					if not ai.clear_site(lots.position, lots.size.x, lots.size.y):
						if ai.day >= int(plan.get("grade_after", 0)) and (ai.surplus > 150 or ai.surplus > 20 and city.funds() >= ai.reserve() + 3200):
							hills.append(area)
						continue
					var result := evaluate(area)
					if result.x > score:
						best = area
						score = result.x
						feed = result.y
			tested += 1
		if tested >= 5:
			stop = i + 1
			break
	if feed >= 0:
		if ai.owner and ai.acquire(best.position, best.size, 1200) and not ai.purchase.is_empty():
			plan.hub_scan = cursor
			return ai.purchase
		if not ai.owner or ai.acquire(best.position, best.size, 1200):
			blocks.append([ai.tile(best.position), best.size.x, best.size.y, feed, ai.zone_type(rush), 1, 0, 0])
			plan.erase("full")
			plan.erase("hub_scan")
			plan.walk = 0
			plan.front = 0
			return repair()
	if not hills.is_empty():
		var grade := extend_terrace(hills)
		if not grade.is_empty():
			plan.hub_scan = cursor
			return grade
	if stop == count:
		plan.erase("hub_scan")
		plan.hub_due = ai.day + 600
	else:
		plan.hub_scan = stop
		plan.next = ai.day
	return {}


# A feeder can turn around the back of a long strip. Search for new
# street corners which meet the old road at a different point from the
# utility crossing. Stagger the rotated search across visits to the edge.
func branch(rush: bool) -> Dictionary:
	if ai.day < int(plan.get("branch_due", 0)) or city.funds() < ai.reserve() + 1800:
		return {}
	var total := city.buildings.size()
	var cursor := clampi(int(plan.get("branch_walk", 0)), 0, total - 1)
	var stop := mini(cursor + 1024, total)
	var turn := posmod(int(plan.get("branch_turn", 0)), 12)
	var length := 7 - turn % 4
	var width := 5 + (turn / 4)
	var checked := 0
	var cheapest := 300
	var shore: bool = ai.developed > 3800 and city.funds() >= ai.reserve() + 45000 and ai.day >= int(plan.get("fill_due", 0))
	var reclaim := false
	var anchor := Vector2i.ZERO
	var chosen := Rect2i()
	var feed := -1
	var grade := false
	var cut := []
	for i in range(cursor, stop):
		if not city.tile_flags[i] & Sc2TileFlags.POWERED:
			continue
		var p: Vector2i = ai.point(i)
		for dir: Vector2i in DIRECTIONS:
			var start := p + dir
			if not ai.clear_site(start, 1, 1, true, shore) or not ai.feed_possible(start):
				continue
			var axis := Vector2i(absi(dir.y), absi(dir.x))
			for offset in range(1, width):
				var a := start - offset * axis
				var b := a + axis * width + dir * length
				var area := Rect2i(a.min(b), (a - b).abs() + Vector2i.ONE)
				if area.position.x < 2 or area.position.y < 2 or area.end.x + 1 >= city.map_size or area.end.y + 1 >= city.map_size:
					continue
				var inside := area.grow(-1)
				if not ai.clear_site(inside.position, inside.size.x, inside.size.y, true, shore):
					continue
				var evaluation := evaluate(area, true, false, shore)
				if evaluation.y < 0:
					continue
				var corners := rim(area)
				var tied := false
				for edge in 4:
					var v := corners[edge]
					var step := (corners[edge + 1] - v).sign()
					var outward := Vector2i(step.y, -step.x)
					while v != corners[edge + 1] and not tied:
						tied = ai.road_at(v) or (ai.tile(v) != evaluation.y and ai.road_at(v + outward))
						v += step
				var link := []
				if not tied and inside.get_area() >= 15:
					for side: int in range(width + 1):
						var gate := a + axis * side
						if ai.tile(gate) == evaluation.y:
							continue
						for distance in range(1, 5):
							var q := gate - dir * distance
							var index: int = ai.tile(q)
							if index < 0 or (ai.owner and ai.world.owners[index] != ai.owner):
								break
							if ai.road_at(q) and not ai.wire(city.buildings[index]):
								if distance >= 2 and ai.tile(q + dir) != int(plan.get("avoid_cut", -1)):
									link = [q + dir, gate, distance]
								break
							if city.terrain[index] or city.underground[index] or not (city.zones[index] & 15 in [1,2,3,4,5,6]) or city.buildings[index] > ai.B.DEVELOPED_3X3_LAST:
								break
						if not link.is_empty():
							break
				if not tied and link.is_empty():
					continue
				var height := city.land_altitude(p.x, p.y)
				var work := 0
				var slope := false
				var sea := false
				for x in range(area.position.x, area.end.x):
					for y in range(area.position.y, area.end.y):
						work += absi(city.land_altitude(x, y) - height)
						slope = slope or city.terrain[x * city.map_size + y] != 0
						sea = sea or city.is_water(x, y)
				var cost := (work * 25 + 20 * (width + length) + 10 * inside.get_area()) / inside.get_area()
				if not link.is_empty():
					cost += 15 * int(link[2])
				if cost < cheapest:
					cut = link
					reclaim = sea
					anchor = p
					cheapest = cost
					feed = evaluation.y
					chosen = area
					grade = slope
			checked += 1
		if checked >= 5:
			stop = i + 1
			break
	plan.branch_walk = stop % total
	if stop == total:
		plan.branch_turn = (turn + 1) % 12
		plan.branch_due = ai.day + 60
	if feed < 0:
		return {}
	var order := {}
	if grade:
		order = ai.grade(chosen.position, chosen.size.y, anchor if reclaim else ai.point(feed), chosen.size.x, reclaim)
		if reclaim and order.get("kind") == "build":
			plan.fill_due = ai.day + 200
	elif ai.owner:
		if not ai.acquire(chosen.position, chosen.size, 1200):
			return {}
		order = ai.purchase
	if not order.is_empty():
		plan.branch_walk = cursor
		plan.branch_turn = turn
		plan.branch_due = ai.day
		return order
	if grade:
		return {}
	if not cut.is_empty():
		order = passage(cut[0], cut[1], chosen, feed)
		if not order.is_empty():
			plan.branch_walk = cursor
			plan.branch_turn = turn
			plan.branch_due = ai.day
		return order
	blocks.append([ai.tile(chosen.position), chosen.size.x, chosen.size.y, feed, ai.zone_type(rush), int(level > 1 or rush or ai.developed >= 650), 0, 0])
	plan.erase("full")
	plan.erase("hub_scan")
	plan.walk = 0
	plan.front = 0
	return repair()


# Cross at most three lots. Demolition is allowed only after the actual
# road preview, with no customer losing either utility. Work from the
# existing street toward the new perimeter and recheck after each step.
func passage(a: Vector2i, b: Vector2i, chosen: Rect2i, feed: int) -> Dictionary:
	var step := (b - a).sign()
	var p := a
	var path: Array[Vector2i] = []
	while p != b:
		var i: int = ai.tile(p)
		if i < 0 or ai.owner and ai.world.owners[i] != ai.owner:
			return {}
		if city.zones[i] & 15 and city.buildings[i] >= ai.B.DEVELOPED_FIRST:
			path.append(p)
		elif city.zones[i] & 15 in [1,2,3,4,5,6] and city.buildings[i] < ai.B.SMALL_PARK:
			pass
		elif not ai.clear_site(p, 1, 1):
			return {}
		p += step
	var copy := CityState.copy_for_edit(city)
	var command := {}
	if not path.is_empty():
		var edit := DemolishCommand.apply_path(copy, G.BULLDOZER, 0, path, SimRandom.new(1))
		if not edit.ok or city.funds() < edit.cost + ai.reserve() + 1500:
			return {}
		for i in CoopWorld.changed_tiles(city.document, copy.document):
			if ai.owner and ai.world.owners[i] != ai.owner:
				return {}
			if not path.has(ai.point(i)) and (not city.zones[i] & 15 or city.zones[i] & 15 != copy.zones[i] & 15):
				return {}
		if not PowerPhase.run(copy, SimRandom.new(1)).ok or not WaterPhase.run(copy).ok:
			return {}
		var before := city.tile_flags
		var after := copy.tile_flags
		for x in range(maxi(0, mini(a.x, b.x) - 3), mini(city.map_size, maxi(a.x, b.x) + 4)):
			for y in range(maxi(0, mini(a.y, b.y) - 3), mini(city.map_size, maxi(a.y, b.y) + 4)):
				var i := city.index_of(x, y)
				if copy.buildings[i] != city.buildings[i]:
					continue
				if before[i] & ~after[i] & (Sc2TileFlags.POWERED | Sc2TileFlags.WATERED):
					return {}
		command = ai.build(G.BULLDOZER, 0, path.front(), path.back())
		if command.get("kind") != "build":
			return {}
		command.path = path.map(func(q: Vector2i) -> Array: return [q.x, q.y])
		command.limit = edit.cost
	var test := NetworkCommand.apply(copy, G.ROADS, 0, a, b, -1, 0)
	if not test.ok or test.stopped_early:
		return {}
	var q: Vector2i = ai.point(feed)
	var connected := false
	for dir: Vector2i in DIRECTIONS:
		var edge := q + dir
		if not chosen.has_point(edge) and copy.is_powered(edge.x, edge.y):
			connected = true
	if not connected:
		return {}
	if not command.is_empty():
		plan.passage = ai.tile(a)
		plan.exit_tile = ai.tile(b)
		return command
	return ai.build(G.ROADS, 0, a, b)


func complete_passage() -> Dictionary:
	var a: Vector2i = ai.point(int(plan.passage))
	var b: Vector2i = ai.point(int(plan.exit_tile))
	plan.erase("passage")
	plan.erase("exit_tile")
	var step := (b - a).sign()
	var p := a
	while p != b:
		var i: int = ai.tile(p)
		if i < 0 or city.buildings[i] >= ai.B.SMALL_PARK or city.zones[i] & 15 > 6 or ai.owner and ai.world.owners[i] != ai.owner:
			plan.avoid_cut = ai.tile(a)
			return {}
		p += step
	var test := NetworkCommand.apply(CityState.copy_for_edit(city), G.ROADS, 0, a, b, -1, 0)
	if not test.ok or test.stopped_early:
		return {}
	return ai.build(G.ROADS, 0, a, b)


# Small powered gaps at the back of a block can use the next street
# without another service crossing. Search from a supplied property
# and check the actual walking distance for every tile in the parcel.
# Large districts need headroom for utility extensions. A village
# founded on a terrace can afford smaller gaps along existing streets
# before it can finance a new hillside road. At most 9 x 2 cells, with
# title and land price checked separately before any purchase.
func infill_budget() -> int:
	if ai.developed >= 250:
		return 1800
	if not plan.has("terrace") or ai.day < 5 * CityCalendar.DAYS_PER_YEAR:
		return 0
	if ai.surplus < 0 or ai.own.engine.power_usage_percent > 85:
		return 0
	# A cash-poor mayor cannot afford to cut through new housing
	# to extend a street. Leave the frontage clear on gentler land.
	if level < 3 and not steep_foundation():
		return 0
	return 300


func steep_foundation() -> bool:
	var low := 31
	var high := 0
	for x in range(maxi(0, origin.x - 14), mini(city.map_size, origin.x + 15), 2):
		for y in range(maxi(0, origin.y - 14), mini(city.map_size, origin.y + 15), 2):
			if city.is_water(x, y):
				continue
			var h := city.land_altitude(x, y)
			low = mini(low, h)
			high = maxi(high, h)
			if high - low >= 5:
				return true
	return false


func gap(rush: bool, target := -1) -> Dictionary:
	var budget := infill_budget()
	if not budget or ai.day < int(plan.get("gap_due", 0)) or city.funds() < ai.reserve() + budget:
		return {}
	var total := city.buildings.size()
	var cursor := clampi(int(plan.get("gap_walk", 0)), 0, total - 1)
	var stop := mini(cursor + 1024, total)
	var best := Rect2i()
	var feed := -1
	var rank := -100000
	var tested := 0
	var group: int = target if target >= 0 else ai.zone_type(rush)
	var layers: RefCounted = ai.Renewal.new(ai)
	for i in range(cursor, stop):
		if not city.tile_flags[i] & Sc2TileFlags.POWERED or not city.tile_flags[i] & Sc2TileFlags.WATERED:
			continue
		var source: Vector2i = ai.point(i)
		for dir: Vector2i in DIRECTIONS:
			var p := source + dir
			if not ai.clear_site(p, 1, 1) or not street_near(p):
				continue
			var axis := Vector2i(absi(dir.y), absi(dir.x))
			var area := Rect2i(p, Vector2i.ONE)
			for side: int in [1, -1]:
				for length in range(1, 5):
					var q := p + axis * side * length
					if not ai.clear_site(q, 1, 1) or not street_near(q):
						break
					area = area.merge(Rect2i(q, Vector2i.ONE))
			var extended := area.merge(Rect2i(p + dir, Vector2i.ONE))
			if ai.clear_site(extended.position, extended.size.x, extended.size.y):
				var reachable := true
				for shift in maxi(area.size.x, area.size.y):
					if not street_near(area.position + axis * shift + dir):
						reachable = false
						break
				if reachable:
					area = extended
			if area.position.x < 2 or area.position.y < 2 or area.end.x + 1 >= city.map_size or area.end.y + 1 >= city.map_size:
				continue
			if plan.has("expo") and area.intersects(Rect2i(ai.point(int(plan.expo)), Vector2i(6, 6))):
				continue
			var smoke: int = layers.local_value("XPLT", p)
			var value: int = layers.local_value("XVAL", p)
			var traffic := city.traffic_density(p.x, p.y)
			var score := 50 * area.get_area()
			if group == G.RESIDENTIAL:
				score += value - smoke - traffic
			elif group == G.COMMERCIAL:
				score += value + traffic / 2
			else:
				score += smoke - value
			if score > rank:
				best = area
				feed = i
				rank = score
			tested += 1
		if tested >= 8:
			stop = i + 1
			break
	plan.gap_walk = stop % total
	plan.gap_due = ai.day + (150 if stop == total else 4)
	if feed < 0:
		return {}
	if ai.owner:
		if not ai.acquire(best.position, best.size, mini(500, budget)):
			return {}
		if not ai.purchase.is_empty():
			plan.gap_walk = cursor
			plan.gap_due = ai.day
			return ai.purchase
	var row := [ai.tile(best.position - Vector2i.ONE), best.size.x + 2, best.size.y + 2, feed, group, int(level > 1 or rush or ai.developed >= 650), 0, 2]
	var action := fill(row)
	if action.get("kind") == "build":
		blocks.append(row)
		plan.gap_due = ai.day + 20
	return action


func street_near(p: Vector2i) -> bool:
	for dx in range(-3, 4):
		var distance := 3 - absi(dx)
		for dy in range(-distance, distance + 1):
			if ai.road_at(p + Vector2i(dx, dy)):
				return true
	return false
