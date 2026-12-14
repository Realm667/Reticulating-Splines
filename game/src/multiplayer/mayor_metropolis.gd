extends RefCounted
## Compare the value of existing neighbourhoods with the cost of extending
## utilities. Keep only the search cursor between decisions.
@warning_ignore_start("integer_division")

const G = CityToolIds.Group
const B = preload("res://src/tools/shared/building_tile_ids.gd")
const D = preload("res://src/multiplayer/mayor_districts.gd")
const R = CityToolIds.Rewards

var ai: RefCounted
var city: CityState
var plan: Dictionary
var layers: RefCounted
var urban: RefCounted


func _init(planner: RefCounted) -> void:
	ai = planner
	city = ai.city
	plan = ai.plan
	layers = ai.Renewal.new(ai)
	urban = ai.Urban.new(ai)


static func vacant(id: int) -> bool:
	return id < B.SMALL_PARK or (id >= B.ABANDONED_1X1_FIRST and id <= B.DEVELOPED_1X1_LAST) or (
		id >= B.ABANDONED_2X2_FIRST and id <= B.DEVELOPED_2X2_LAST) or (
		id >= B.ABANDONED_3X3_FIRST and id <= B.DEVELOPED_3X3_LAST)


# Only ordinary private lots may be combined. Roads, pipes, public
# buildings, disputed land and multi-tile spill are checked again by
# the host, including changes outside the selected rectangle.
func parcel(p: Vector2i, demand: Vector3i) -> Vector2i:
	if p.x < 1 or p.y < 1 or p.x + 4 >= city.map_size or p.y + 4 >= city.map_size:
		return Vector2i(-1, -1)
	var loss := 0
	var old := -1
	for x in range(p.x, p.x + 4):
		for y in range(p.y, p.y + 4):
			var i := x * city.map_size + y
			if ai.owner and ai.world.owners[i] != ai.owner:
				return Vector2i(-1, -1)
			var zone := city.zones[i] & 15
			var id := city.buildings[i]
			if id == B.RADIOACTIVE_WASTE or city.terrain[i] or city.tile_flags[i] & Sc2TileFlags.WATER or city.underground[i] or zone > 6:
				return Vector2i(-1, -1)
			if id >= B.SMALL_PARK and (id < B.DEVELOPED_FIRST or id > B.DEVELOPED_3X3_LAST or not zone):
				return Vector2i(-1, -1)
			if not zone:
				continue
			var sector := (zone - 1) / 2
			if ai.zones[sector] < (950 if not sector else 350):
				return Vector2i(-1, -1)
			old = G.RESIDENTIAL + sector
			if not vacant(id):
				loss += 12 + maxi(0, demand[sector]) / 100 + 12 * int(sector == 0)
				loss += 30 * int(id >= B.RESIDENTIAL_2X2_FIRST) + 35 * int(id >= B.RESIDENTIAL_3X3_FIRST)
	return Vector2i(loss, old)


func redevelop(tool: int, sites: RefCounted, crowded: bool) -> Dictionary:
	if ai.day < int(plan.get("redevelop_due", 0)) or ai.developed < 2200 or not plan.has("blocks"):
		return {}
	if city.population() < 200000 or city.funds() < ai.reserve() + ToolCatalog.tool(G.REWARDS, tool).cost + 1800:
		return {}
	var blocks: Array = plan.blocks
	if blocks.is_empty():
		return {}
	var choice := Vector2i(-1, -1)
	var old := -1
	var best := -1800 if crowded else 420
	var cursor := posmod(int(plan.get("estate", 0)), blocks.size())
	var count := mini(blocks.size(), 24 + 16 * ai.level)
	var districts := D.new(ai)
	var demand := city.rci_demand()
	var checked := {}
	for n in count:
		var row: Array = blocks[(cursor + n) % blocks.size()]
		if not row[D.FINISHED] or row[D.USE] == G.WATER:
			continue
		var area := districts.rect(row).grow(-1)
		var span := area.size - Vector2i(4, 4)
		for corner in 4:
			var p := area.position + Vector2i(span.x if corner & 1 else 0, span.y if corner & 2 else 0)
			if checked.has(p) or ai.tile(p) == int(plan.get("avoid_site", -1)):
				continue
			checked[p] = true
			var option := parcel(p, demand)
			if option.y < 0 or not sites.live_edge(p, 4, true) or not ai.Access.new(ai).accessible(p, 4):
				continue
			var pressure: int = urban.pressure(p, 4, G.REWARDS, tool)
			if pressure >= ai.Urban.CROWDED:
				continue
			var centre := p + Vector2i(2, 2)
			var rank: int = urban.centre_score(p) - pressure - option.x
			rank += 350 + layers.local_value("XPLT", centre) - layers.local_value("XVAL", centre)
			rank -= city.traffic_density(centre.x, centre.y) + maxi(0, layers.local_value("XROG", centre) - 128)
			if rank > best:
				best = rank
				choice = p
				old = option.y
	plan.estate = (cursor + count) % blocks.size()
	plan.redevelop_due = ai.day + (12 if crowded else 120)
	if old < 0:
		return {}
	var order: Dictionary = layers.replace(choice, G.REWARDS, tool, old)
	if order.is_empty():
		plan.avoid_site = ai.tile(choice)
	return order


# Use the last completed tax census. Current-month counters are cleared
# by the simulation before the next growth cycle.
func sector(sites: RefCounted) -> int:
	var homes: int = sites.workers(1)
	var offices: int = sites.workers(3)
	var factories: int = sites.workers(5)
	var runways: int = sites.tiles(B.RUNWAY) + sites.tiles(B.RUNWAY_CROSSING) + ai.own.engine.commerce_connections
	var trade: int = 1500 * (1 + sites.tiles(B.CRANE) + ai.own.engine.industry_connections)
	var shops := 1500 * (1 + runways / 5)
	var demand := city.rci_demand()
	if demand.x > 400 and homes <= offices + factories and homes < offices * 4 + 500:
		return G.RESIDENTIAL
	if demand.y > 250 and offices < shops and (offices * 4 < homes or demand.z < demand.y or factories >= trade):
		return G.COMMERCIAL
	if demand.z > 250 and factories < trade:
		return G.INDUSTRIAL
	return -1


func neighbourhood(sites: RefCounted) -> Dictionary:
	if ai.day < int(plan.get("infill_due", 0)) or city.funds() < ai.reserve() + 7000 or ai.surplus < 900:
		return {}
	if ai.own.engine.power_usage_percent >= 92 or ai.watered * 100 < ai.developed * 98:
		return {}
	plan.infill_due = ai.day + (4 - ai.level) * 90
	var group := sector(sites)
	if group < 0:
		return {}
	var districts := D.new(ai)
	var blocks: Array = plan.blocks
	if blocks.size() >= maxi(D.MIN_LIMIT, city.buildings.size() / 12):
		return {}
	# Use vacant light lots before opening up a new street.
	var cursor := posmod(int(plan.get("density_walk", 0)), maxi(1, blocks.size()))
	for n in mini(32, blocks.size()):
		var index := (cursor + n) % blocks.size()
		var row: Array = blocks[index]
		if not row[D.FINISHED] or row[D.USE] != group or row[D.DENSITY]:
			continue
		var lots := districts.rect(row).grow(-1)
		var valid := true
		for x in range(lots.position.x, lots.end.x):
			for y in range(lots.position.y, lots.end.y):
				var i := city.index_of(x, y)
				if (ai.owner and ai.world.owners[i] != ai.owner) or city.zones[i] & 15 != 1 + (group - G.RESIDENTIAL) * 2:
					valid = false
		if not valid:
			continue
		var quote := ZoneCommand.preview_rectangle(city, group, 1, lots.position, lots.end - Vector2i.ONE)
		if quote.ok and quote.affordable and quote.changed_tiles > 0 and quote.cost < city.funds() - ai.reserve():
			plan.density_walk = (index + 1) % blocks.size()
			return ai.build(group, 1, lots.position, lots.end - Vector2i.ONE)
	plan.density_walk = (cursor + 32) % maxi(1, blocks.size())
	return districts.gap(false, group)


# Count both expiring capacity and the budget required in the same
# interval. Test the most exposed branch, including connected pumps,
# on a scratch copy. Never remove the plant in the live city here.
func reserve_power(sites: RefCounted) -> Dictionary:
	if city.population() < 60000 or ai.day < int(plan.get("outlook", 0)) or ai.surplus < 900:
		return {}
	if ai.day < int(plan.get("verify", 0)) + 75 or plan.has("site_scan") or plan.has("supply_check"):
		return {}
	plan.outlook = ai.day + CityCalendar.DAYS_PER_YEAR
	if sites.tiles(B.FUSION_POWER) or not ToolAvailability.is_available(city, G.POWER, CityToolIds.Power.FUSION):
		return {}
	var cost := ToolCatalog.tool(G.POWER, CityToolIds.Power.FUSION).cost
	if city.funds() < ai.reserve() + cost + 8000:
		return {}
	var horizon: int = 2 + 3 * ai.level
	var expense := 0
	var exposed := 0
	var oldest := -1
	var age := 0
	for i in city.microsim_count():
		var record := city.microsim(i)
		if record == null or record.tile_id not in [B.GAS_POWER, B.COAL_POWER, B.OIL_POWER]:
			continue
		if record.stat_0 + horizon >= 50:
			var kind: int = sites.plant_tool(record.tile_id)
			expense += ToolCatalog.tool(G.POWER, kind).cost
			exposed += ai.Resources.dependable(kind)
			if record.stat_0 > age:
				age = record.stat_0
				oldest = i
	if oldest < 0 or expense * (50 / horizon) < cost:
		return {}
	var plant := city.microsim_site(oldest)
	if plant == null or plant.tiles != 16:
		return {}
	var cells: Array[Vector2i] = []
	for x in 4:
		for y in 4:
			cells.append(Vector2i(plant.x + x, plant.y + y))
	var trial := CityState.copy_for_edit(city)
	if not DemolishCommand.apply_path(trial, G.BULLDOZER, 0, cells, SimRandom.new(1)).ok:
		return {}
	var grid := PowerPhase.run(trial, SimRandom.new(1))
	if not grid.ok:
		return {}
	var demand := grid.consumers + 16 * horizon
	var loss: int = ai.Resources.dependable(sites.plant_tool(city.building_id(plant.x, plant.y)))
	var margin := grid.generation - demand - maxi(0, exposed - loss)
	plan.grid_margin = margin
	if margin > 0 and grid.supplied_consumers >= grid.consumers and expense < cost:
		return {}
	# Only commit to replacement after accounting for construction
	# overruns and maintenance of the other plants.
	if city.funds() + ai.surplus * horizon / 2 < ai.reserve() + cost * 6 / 5 + expense:
		return {}
	return sites.locate(G.POWER, CityToolIds.Power.FUSION)


# Verify supply in the gap between demolition and reconstruction, and
# again with the paid project on site in a rainless month.
func commissioning(after: CityState, p: Vector2i, tool: int) -> bool:
	var copy := CityState.copy_for_edit(after)
	var test := BuildingCommand.apply(copy, G.REWARDS, tool, p + Vector2i.ONE, SimLfsrRandom.new(1), SimRandom.new(1))
	if not test.ok or city.funds() < ai.reserve() + test.cost:
		return false
	copy.document.set_misc_u32(Sc2MiscLayout.WEATHER_RAIN, 0)
	copy.document.set_misc_u32(Sc2MiscLayout.WATER_LEVEL, 0)
	var grid := PowerPhase.run(copy, SimRandom.new(1))
	var dry := WaterPhase.run(copy)
	if not grid.ok or not dry.ok:
		return false
	for x in range(p.x, p.x + 4):
		for y in range(p.y, p.y + 4):
			var flags := copy.tile_flags[copy.index_of(x, y)]
			if not flags & Sc2TileFlags.POWERED or not flags & Sc2TileFlags.WATERED:
				return false
	if dry.watered_consumers < dry.consumers:
		plan.bank_due = ai.day
		return false
	return true


# A mature city may have inherited a continuous wall of towers. Return
# a poorly occupied site to commerce or housing only with spare homes
# elsewhere and no pending launch or replacement campaign.
func thin(sites: RefCounted) -> Dictionary:
	if ai.goal != "endless" or city.population() < 4400000 or ai.day < int(plan.get("thin_due", 0)):
		return {}
	if ai.surplus < 10000 or city.funds() < ai.reserve() + 400000 or plan.has("recovery") or sites.space_program():
		return {}
	plan.thin_due = ai.day + 5 * CityCalendar.DAYS_PER_YEAR
	var group := sector(sites)
	if group not in [G.RESIDENTIAL, G.COMMERCIAL]:
		return {}
	var normal := city.document.misc_u32(Sc2MiscLayout.NORMAL_POPULATION)
	var remaining: int = sites.expected_population() - city.population()
	if remaining < 90000 or normal >= 160000:
		return {}
	var start := posmod(int(plan.get("thin_walk", 0)), city.microsim_count())
	for n in mini(48, city.microsim_count()):
		var i := (start + n) % city.microsim_count()
		plan.thin_walk = i + 1
		var record := city.microsim(i)
		if record == null or record.tile_id < B.ARCOLOGY_FIRST or record.tile_id > B.ARCOLOGY_LAST:
			continue
		if record.stat_2 * 4 > record.stat_1 * 1000 or sites.tiles(record.tile_id) <= 16:
			continue
		var site := city.microsim_site(i)
		if site == null or site.tiles != 16:
			continue
		var p := Vector2i(site.x, site.y)
		if not sites.live_edge(p, 4, true) or not ai.Access.new(ai).accessible(p, 4):
			continue
		var queue: Array[int] = [ai.tile(p)]
		if not urban.linked_plants(queue, 64, true):
			continue
		# Recheck after a decade. Never tear down a newly opened tower
		# just because it has not yet had time to fill.
		if plan.get("thin_site", -1) != ai.tile(p):
			plan.thin_site = ai.tile(p)
			plan.thin_due = ai.day + 10 * CityCalendar.DAYS_PER_YEAR
			plan.thin_walk = i
			return {}
		plan.erase("thin_site")
		plan.thin_due = ai.day + 25 * CityCalendar.DAYS_PER_YEAR
		return layers.replace(p, group, 1, G.REWARDS)
	return {}
