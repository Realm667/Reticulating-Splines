extends RefCounted
## Replace a block only after proving that a replacement fits and that
## the neighbouring utilities will survive. Store the intent across turns.
@warning_ignore_start("integer_division")

const G = CityToolIds.Group
const P = CityToolIds.Power
const B = preload("res://src/tools/shared/building_tile_ids.gd")
const D = preload("res://src/multiplayer/mayor_districts.gd")

var ai: RefCounted
var city: CityState
var plan: Dictionary


func _init(planner: RefCounted) -> void:
	ai = planner
	city = ai.city
	plan = ai.plan


func local_value(layer: String, p: Vector2i) -> int:
	var chunk := city.document.find_chunk(layer)
	if not chunk:
		return -1
	var data := chunk.decoded_payload
	var index := CityDataGrid.index(data, city.map_size, p.x, p.y)
	return int(data[index]) if index >= 0 else -1


func construction_site(p: Vector2i, width: int) -> bool:
	if p.x < 1 or p.y < 1 or p.x + width >= city.map_size or p.y + width >= city.map_size:
		return false
	for x in range(p.x, p.x + width):
		for y in range(p.y, p.y + width):
			var i := city.index_of(x, y)
			if ai.owner and ai.world.owners[i] != ai.owner:
				return false
			if city.terrain[i] or city.tile_flags[i] & Sc2TileFlags.WATER or city.underground[i]:
				return false
			var zone := city.zones[i] & 15
			if zone < 1 or zone > 6:
				return false
			var tile := city.buildings[i]
			if tile > B.DEVELOPED_3X3_LAST or (tile >= B.SMALL_PARK and tile < B.DEVELOPED_FIRST):
				return false
	return true


# In a built-out coastal city a working port can raise the industrial
# ceiling without a rail link. Convert surplus shops one plot at a time,
# only while the last census and both demand bars support the change.
func rebalance() -> Dictionary:
	if not plan.has("full") or ai.day < int(plan.get("mix_due", 0)) or ai.zones.y <= ai.zones.z + 24:
		return {}
	if ai.surplus < 500 or city.funds() < ai.reserve() + 12000:
		return {}
	var demand := city.rci_demand()
	if demand.y >= 500 or demand.z < 1000:
		return {}
	var sites: RefCounted = ai.Sites.new(ai)
	var capacity: int = (sites.tiles(B.CRANE) + 1 + ai.own.engine.industry_connections) * 1500
	if sites.workers(5) + 50 >= capacity or sites.mature():
		return {}
	plan.mix_due = ai.day + 25
	return prepare(G.INDUSTRIAL, 1)


func zoning_valid(map: CityState, p: Vector2i, group: int = G.INDUSTRIAL, width := 3) -> bool:
	var quote := ZoneCommand.preview_rectangle(map, group, 1, p, p + Vector2i.ONE * (width - 1))
	return quote.ok and quote.changed_tiles == width * width and quote.affordable and quote.cost + ai.reserve() < map.funds()


func prepare(group: int, tool: int) -> Dictionary:
	if ai.day < int(plan.get("renew_due", 0)) or ai.developed < 2200:
		return {}
	var width := 3 if group == G.INDUSTRIAL else ToolCatalog.tool(group, tool).area
	var blocks: Array = plan.blocks
	var cursor := clampi(int(plan.get("renew_walk", 0)), 0, blocks.size())
	var end := mini(blocks.size(), cursor + 32)
	var best := -1
	var corner := Vector2i(-1, -1)
	var old := 0
	var districts := D.new(ai)
	var urban: RefCounted = ai.Urban.new(ai)
	for index in range(cursor, end):
		var row: Array = blocks[index]
		if row[D.USE] == G.WATER or not row[D.FINISHED]:
			continue
		var area := districts.rect(row).grow(-1)
		if mini(area.size.x, area.size.y) < width:
			continue
		var category := int(row[D.USE]) - G.RESIDENTIAL
		if category < 0 or category > 2 or ai.zones[category] < (950 if category == 0 else 350):
			continue
		if group == G.INDUSTRIAL and category != 1:
			continue
		if group == G.RECREATION and category != 2:
			continue
		var feed: Vector2i = ai.point(int(row[D.FEED]))
		if not city.is_powered(feed.x, feed.y) or not city.is_piped(feed.x, feed.y):
			continue
		var start := (feed - Vector2i.ONE * (width / 2)).clamp(area.position, area.end - Vector2i.ONE * width)
		if group in [G.RECREATION, G.SERVICES, G.REWARDS, G.EDUCATION]:
			# Put parks on the far side of the block. The feed itself
			# often carries electricity through to the next district.
			var turn := int(plan.get("corner", 0)) % 5
			if turn < 4:
				var span := area.size - Vector2i.ONE * width
				start = area.position + Vector2i(span.x if turn & 1 else 0, span.y if turn & 2 else 0)
			if start.x < 0 or ai.tile(start) == int(plan.get("avoid_site", -1)):
				continue
		if ai.Urban.public_project(group, tool) and urban.incompatible(city, Rect2i(start, Vector2i.ONE * width)):
			continue
		if not construction_site(start, width):
			continue
		var centre := start + Vector2i.ONE * (width / 2)
		var value := local_value("XVAL", centre)
		var people := local_value("XPOP", centre)
		var pollution := local_value("XPLT", centre)
		if mini(value, mini(people, pollution)) < 0:
			continue
		# Prefer low-value, underused or polluting sites. Keep dense
		# employment and housing next to the busiest transit corridors.
		var score := 1100 - value - 2 * people + pollution - city.traffic_density(centre.x, centre.y)
		if group in [G.SERVICES, G.EDUCATION]:
			var pressure: int = urban.pressure(start, width, group, tool)
			if pressure >= ai.Urban.CROWDED:
				continue
			score -= pressure
			if group == G.SERVICES:
				score += urban.service_gain(centre, tool)
		elif group == G.REWARDS and tool in [5, 6, 7, 8]:
			score += urban.centre_score(start) - urban.pressure(start, width, group, tool) / 5
		if group == G.INDUSTRIAL:
			var commercial := true
			for x in range(start.x, start.x + width):
				for y in range(start.y, start.y + width):
					if (city.zones[city.index_of(x, y)] & 15) not in [3, 4]:
						commercial = false
			if not commercial or not ai.Access.new(ai).accessible(start, width):
				continue
			score -= 2 * value + people
		if group == G.EDUCATION:
			if not ai.Access.new(ai).accessible(start, width):
				continue
			var growth := local_value("XROG", centre)
			score += 2 * people - 2 * pollution - 2 * local_value("XCRM", centre)
			if growth >= 0:
				score -= maxi(0, growth - 128) * 3
		elif group == G.SERVICES and tool == CityToolIds.Services.HOSPITAL:
			score += 3 * people - 2 * pollution - 2 * city.traffic_density(centre.x, centre.y)
			if category == 2 or not ai.Access.new(ai).accessible(start, width):
				continue
		elif group == G.SERVICES:
			var strength := local_value("XPLC" if tool == CityToolIds.Services.POLICE_STATION else "XFIR", centre)
			score += local_value("XCRM", centre) * 2 - strength * 2
			if category == 2:
				score += 150
			if strength >= 210:
				continue
			if tool == CityToolIds.Services.POLICE_STATION and city.population() >= 4250000 and int(plan.get("support", 10000)) < 8100:
				if strength > 100 or urban.service_gain(centre, tool) < 280:
					continue
		if group == G.RECREATION:
			score += 3 * people - 3 * pollution + urban.greenway(start, width)
		if score > best:
			best = score
			corner = start
			old = int(row[D.USE])
	plan.renew_walk = end % maxi(1, blocks.size())
	if end == blocks.size():
		plan.corner = (int(plan.get("corner", 0)) + 1) % 5
	if best < 0:
		return {}
	var action := replace(corner, group, tool, old)
	if action.is_empty():
		plan.avoid_site = ai.tile(corner)
	return action


func replace(p: Vector2i, group: int, tool: int, old: int) -> Dictionary:
	var entry := ToolCatalog.tool(group, tool)
	var width := 4 if old in [G.POWER, G.REWARDS] else (3 if group == G.INDUSTRIAL else entry.area)
	var path: Array[Vector2i] = []
	var former := city.building_id(p.x, p.y)
	if old == G.REWARDS and (former < B.ARCOLOGY_FIRST or former > B.ARCOLOGY_LAST):
		return {}
	for x in range(p.x, p.x + width):
		for y in range(p.y, p.y + width):
			if old == G.EDUCATION and city.building_id(x, y) != B.SCHOOL:
				return {}
			if old == G.REWARDS and city.building_id(x, y) != former:
				return {}
			path.append(Vector2i(x, y))
	var copy := CityState.copy_for_edit(city)
	# Independent scratch generator for cosmetic rubble. No sampling
	# of future city draws and no use of those draws for site selection.
	var edit := DemolishCommand.apply_path(copy, G.BULLDOZER, 0, path, SimRandom.new(1))
	var pointer := p + Vector2i.ONE * ((entry.area - 1) / 2) if group != G.INDUSTRIAL else p
	if not edit.ok or city.funds() < ai.reserve() + entry.cost + edit.cost + 1500:
		return {}
	if group in [G.RESIDENTIAL, G.COMMERCIAL, G.INDUSTRIAL]:
		if not zoning_valid(copy, p, group, width):
			return {}
	elif not BuildingSites.preview_valid(copy, group, tool, pointer):
		return {}
	var bounds := Rect2i(p, Vector2i.ONE * width)
	for i in CoopWorld.changed_tiles(city.document, copy.document):
		var q: Vector2i = ai.point(i)
		if ai.owner and ai.world.owners[i] != ai.owner:
			return {}
		if not bounds.has_point(q):
			# A multi-tile RCI building can straddle the cleared site.
			# Leave the neighbouring zones intact for redevelopment.
			var zone := city.zones[i] & 15
			if old in [G.POWER, G.REWARDS] or zone < 1 or zone > 6 or copy.zones[i] & 15 != zone:
				return {}
	var power := PowerPhase.run(copy, SimRandom.new(1))
	var water := WaterPhase.run(copy)
	if not power.ok or not water.ok or water.watered_consumers < water.consumers:
		return {}
	if power.supplied_consumers < power.consumers:
		# Repeated supply traces can count the same consumers several
		# times. Only reuse a small lot when every connected consumer
		# actually has electricity throughout the demolition preview.
		if not plan.has("satellite") or not plan.has("terrace") or group != G.ROADS or tool != CityToolIds.Roads.BUS_DEPOT:
			return {}
		var supplied := copy.tile_flags
		for i in supplied.size():
			if supplied[i] & (Sc2TileFlags.POWERABLE | Sc2TileFlags.POWERED) == Sc2TileFlags.POWERABLE:
				return {}
	# The power tally only includes components reached from a plant.
	# Compare flags as well, so an island cannot vanish from both totals.
	# Any new island borders the cleared site or a changed neighbour
	# (including the rest of a demolished multi-tile RCI building).
	var flags := city.tile_flags
	var after := copy.tile_flags
	for x in range(maxi(0, p.x - 3), mini(city.map_size, p.x + width + 3)):
		for y in range(maxi(0, p.y - 3), mini(city.map_size, p.y + width + 3)):
			var i := city.index_of(x, y)
			if old in [G.POWER, G.REWARDS] and group in [G.RESIDENTIAL, G.COMMERCIAL] and flags[i] & Sc2TileFlags.WATERED and not after[i] & Sc2TileFlags.WATERED and not bounds.has_point(Vector2i(x, y)):
				return {}
			if flags[i] & Sc2TileFlags.POWERED and not after[i] & Sc2TileFlags.POWERED and not bounds.has_point(Vector2i(x, y)):
				if copy.buildings[i] != city.buildings[i]:
					continue
				return bypass(copy, Vector2i(x, y), bounds)
	if group == G.REWARDS and tool in [5, 6, 7, 8]:
		# Old generators often shared a single row. Do not copy their
		# arrangement into the next generation of housing. This applies
		# to all conversions, including reuse of private lots.
		if plan.get("group_retry", -1) != group * 256 + tool and ai.Urban.new(ai).pressure(p, width, group, tool) >= 3 * ai.Urban.CROWDED:
			return {}
		if not ai.Metropolis.new(ai).commissioning(copy, p, tool):
			return {}
	var order: Dictionary = ai.build(G.BULLDOZER, 0, p, p + Vector2i.ONE * (width - 1))
	if order.get("kind") != "build":
		return {}
	order.path = path.map(func(q: Vector2i) -> Array: return [q.x, q.y])
	order.limit = edit.cost
	plan.rebuild = ai.tile(p)
	plan.new_kind = group * 256 + tool
	if old == G.REWARDS:
		plan.retired_tower = former
	plan.previous = old
	plan.rebuild_due = ai.day + 60
	return order


func resume() -> Dictionary:
	var p: Vector2i = ai.point(int(plan.rebuild))
	var group := int(plan.new_kind) / 256
	var tool := int(plan.new_kind) % 256
	var old := int(plan.previous)
	var width := 4 if group in [G.RESIDENTIAL, G.COMMERCIAL] else (3 if group == G.INDUSTRIAL else ToolCatalog.tool(group, tool).area)
	var pointer := p + Vector2i.ONE * ((width - 1) / 2)
	if group in [G.RESIDENTIAL, G.COMMERCIAL, G.INDUSTRIAL]:
		if ai.day < int(plan.rebuild_due) and zoning_valid(city, p, group, width):
			return ai.build(group, tool, p, p + Vector2i.ONE * (width - 1))
	elif ai.day < int(plan.rebuild_due) and BuildingSites.preview_valid(city, group, tool, pointer):
		return ai.build(group, tool, pointer)
	plan.erase("rebuild")
	plan.erase("retired_tower")
	plan.renew_due = ai.day + CityCalendar.DAYS_PER_YEAR
	if old == G.EDUCATION and BuildingSites.preview_valid(city, G.EDUCATION, CityToolIds.Education.SCHOOL, pointer):
		return ai.build(G.EDUCATION, CityToolIds.Education.SCHOOL, pointer)
	if old in [G.RESIDENTIAL, G.INDUSTRIAL, G.COMMERCIAL] and city.zones[ai.tile(p)] & 15 == 0:
		if city.building_id(p.x, p.y) < B.SMALL_PARK:
			return ai.build(old, 1, p, p + Vector2i.ONE * (width - 1))
	return {}


# Compare two ways of housing the same residents, relative to leaving
# the coal site alone. In this simulation there is no repair tool for a
# working plant. Keeping the old plant means paying its renewal at expiry.
func conversion(site: Vector2i, age: int, tool: int) -> Dictionary:
	var price := ToolCatalog.tool(G.REWARDS, tool).cost
	var fuel := P.GAS if city.building_id(site.x, site.y) == B.GAS_POWER else P.COAL
	var upkeep := ToolCatalog.tool(G.POWER, fuel).cost
	var area := 16
	var land: int = area * ai.world.land_price if ai.owner else 0
	var removal := area * ToolCatalog.tool(G.BULLDOZER, CityToolIds.Bulldozer.DEMOLISH).cost
	var count := tool - CityToolIds.Rewards.PLYMOUTH
	var people: int = [55000, 30000, 45000, 65000][count]
	# The operating margin already accounts for services and recurring
	# fees. Scale by occupied population, not by normal residents alone.
	var annual: int = maxi(0, ai.surplus) * people / maxi(1, city.population())
	var years := maxi(0, 50 - age)
	var noise := local_value("XPLT", site)
	var alternative := {
		"hold": 0, "renew": upkeep, "reuse": price + removal,
		"expand": price + land, "capacity": people, "years": years,
		"annual": annual, "pollution": noise, "price": price, "loss": ai.Resources.dependable(fuel),
		"payback": (price + removal + annual - 1) / annual if annual > 0 else -1
	}
	# A 20% construction overrun and only half the per-capita margin.
	# Count no revenue at all during the first decade of settlement.
	for horizon: int in [5, 20, 50]:
		var avoid := upkeep if years <= horizon else 0
		var income := maxi(0, horizon - 10) * annual / 2
		alternative["reuse_" + str(horizon)] = income + avoid - (price + removal) * 6 / 5
		alternative["expand_" + str(horizon)] = income - (price + land) * 6 / 5
	return alternative


# Replace thermal plants only after a new plant is on line. A candidate which
# disconnects any other consumer is ineligible even with ample total MW.
func retire(tool: int) -> Dictionary:
	if ai.day < int(plan.get("verify", 0)) + 30 or plan.has("supply_check") or ai.day < int(plan.get("retire_due", 0)) or ai.own.engine.power_usage_percent > 75:
		return {}
	plan.retire_due = ai.day + 150
	var age := 9
	var site := Vector2i(-1, -1)
	for id in city.microsim_count():
		var record := city.microsim(id)
		if record == null or record.tile_id not in [B.COAL_POWER, B.GAS_POWER] or record.stat_0 <= age:
			continue
		var plant := city.microsim_site(id)
		if plant == null or plant.tiles != 16:
			continue
		var p := Vector2i(plant.x, plant.y)
		if ai.tile(p) == int(plan.get("skip_plant", -1)):
			continue
		if p != ai.origin and ai.Sites.new(ai).live_edge(p, 4):
			age = record.stat_0
			site = p
	if site.x < 0:
		return {}
	var option := conversion(site, age, tool)
	# If renewal is distant and the site is clean, preserve generating
	# headroom and look for another parcel. Reassess as the plant ages.
	if option.reuse_20 < option.expand_20 and option.pollution < 24 and not plan.has("full"):
		return {}
	if option.reuse_50 < option.expand_50 or site == ai.origin:
		return {}
	plan.skip_plant = ai.tile(site)
	var order := replace(site, G.REWARDS, tool, G.POWER)
	if order.get("group") == G.BULLDOZER:
		plan.supply_check = ai.day + 75
		plan.supply_before = ai.own.engine.power_usage_percent
		plan.smoke_before = option.pollution
		plan.review_site = ai.tile(site)
		plan.estimate = option.reuse_20
	return order


# A new large generator can cover several older gas plants. If a
# landlocked town cannot reach its next milestone, reuse surplus
# sites rather than paying to rebuild them for another fifty years.
func reclaim(sites: RefCounted) -> Dictionary:
	if not plan.has("full") or plan.has("supply_check") or ai.day < int(plan.get("reuse_due", 0)):
		return {}
	if ai.day < int(plan.get("verify", 0)) + 3000 or city.population() < 60000 or sites.mature() or ai.surplus < 500 or city.funds() < ai.reserve() + 15000:
		return {}
	if ai.own.engine.power_usage_percent > 75 or sites.tiles(B.MICROWAVE_POWER) + sites.tiles(B.FUSION_POWER) < 16:
		return {}
	var demand := city.rci_demand()
	if demand.x < 800 and demand.y < 800:
		return {}
	plan.reuse_due = ai.day + 75
	var group := G.RESIDENTIAL
	if demand.x < 800 or (demand.y >= 800 and sites.workers(1) >= sites.workers(3) + sites.workers(5)):
		group = G.COMMERCIAL
	var count := city.microsim_count()
	for index in mini(32, count):
		var id := posmod(int(plan.get("reuse_walk", 0)), count)
		plan.reuse_walk = (id + 1) % count
		var record := city.microsim(id)
		if record == null or record.tile_id not in [B.GAS_POWER, B.COAL_POWER, B.OIL_POWER] or record.stat_0 < 15:
			continue
		var plant := city.microsim_site(id)
		if plant == null or plant.tiles != 16:
			continue
		var p := Vector2i(plant.x, plant.y)
		if p == ai.origin or not sites.live_edge(p, 4, true):
			continue
		# Zoning a remote generating complex does not create housing.
		# Count usable frontage rather than the gross area removed.
		var access: RefCounted = ai.Access.new(ai)
		var served := 0
		for x in 4:
			for y in 4:
				if access.accessible(p + Vector2i(x, y), 1):
					served += 1
		if served < 10:
			continue
		var saving := ToolCatalog.tool(G.POWER, sites.plant_tool(record.tile_id)).cost
		var investment := 16 * (ToolCatalog.tool(group, 1).cost + ToolCatalog.tool(G.BULLDOZER, 0).cost)
		if investment * 6 / 5 >= saving:
			continue
		var order := replace(p, group, 1, G.POWER)
		if order.get("group") == G.BULLDOZER:
			plan.reuse_due = ai.day + 300
			plan.supply_check = ai.day + 75
			plan.supply_before = ai.own.engine.power_usage_percent
			plan.smoke_before = local_value("XPLT", p)
			plan.review_site = ai.tile(p)
			plan.estimate = saving - investment
		return order
	return {}


# If no more large facilities fit in the city's operating register,
# reuse a redundant thermal footprint for a park. A park takes no
# operating slot, so a later patrol or clinic can serve the district.
func green_site(sites: RefCounted) -> Dictionary:
	if city.population() < 4120000 or ai.day < int(plan.get("green_due", 0)):
		return {}
	if ai.surplus < 8000 or city.funds() < ai.reserve() + 40000 or ai.own.engine.power_usage_percent > 78:
		return {}
	plan.green_due = ai.day + 75
	if sites.spare_records() > 5 or sites.tiles(B.FUSION_POWER) < 16:
		return {}
	var issues := MayorApprovalPhase.complaint_weights(city)
	if issues.size() != 7 or issues[1] + issues[2] < 34:
		return {}
	var count := city.microsim_count()
	for index in count:
		var id := posmod(int(plan.get("green_walk", 0)) + index, count)
		var record := city.microsim(id)
		if record == null or record.tile_id not in [B.GAS_POWER, B.COAL_POWER, B.OIL_POWER] or record.stat_0 < 5:
			continue
		var plant := city.microsim_site(id)
		if plant == null or plant.tiles != 16:
			continue
		var p := Vector2i(plant.x, plant.y)
		if ai.Urban.incompatible(city, Rect2i(p, Vector2i(4, 4))) or p == ai.origin or local_value("XPLT", p) < 15 or not sites.live_edge(p, 3, true):
			continue
		plan.green_walk = (id + 1) % count
		var order := replace(p, G.RECREATION, CityToolIds.Recreation.BIG_PARK, G.POWER)
		if order.get("group") == G.BULLDOZER:
			plan.green_due = ai.day + 600
			plan.supply_check = ai.day + 75
			plan.supply_before = ai.own.engine.power_usage_percent
			plan.smoke_before = local_value("XPLT", p)
			plan.review_site = ai.tile(p)
		return order
	return {}


func policy() -> Dictionary:
	if ai.day < int(plan.get("policy_due", 0)):
		return {}
	plan.policy_due = ai.day + 300
	var report := OrdinanceCommand.snapshot(city)
	if not report.ok:
		return {}
	var issues := MayorApprovalPhase.complaint_weights(city)
	if issues.size() != 7:
		return {}
	var crisis: bool = ai.surplus < 0 and city.funds() < ai.reserve() * 2
	var wealth := city.document.misc_u32(Sc2MiscLayout.CITY_LAND_VALUE)
	var proposals := {
		OrdinanceIds.Id.NEIGHBORHOOD_WATCH: issues[2] >= 15,
		OrdinanceIds.Id.POLLUTION_CONTROLS: issues[1] >= 12,
		OrdinanceIds.Id.VOLUNTEER_FIRE: ai.developed > 1000,
		OrdinanceIds.Id.PRO_READING: issues[5] > 4,
		OrdinanceIds.Id.FREE_CLINICS: issues[6] > 4,
		OrdinanceIds.Id.SALES_TAX: crisis and city.rci_demand().y > 0,
		OrdinanceIds.Id.INCOME_TAX: crisis and issues[3] < 4,
		OrdinanceIds.Id.LEGALIZED_GAMBLING: crisis and issues[2] < 8,
		OrdinanceIds.Id.PARKING_FINES: crisis and issues[0] > 10,
		OrdinanceIds.Id.PUBLIC_SMOKING_BAN: issues[6] >= 5,
		OrdinanceIds.Id.JUNIOR_SPORTS: issues[2] > 28 and issues[6] > 3,
		OrdinanceIds.Id.ANTI_DRUG: issues[2] > 32,
		OrdinanceIds.Id.CPR_TRAINING: issues[6] > 6,
		OrdinanceIds.Id.TOURIST_ADVERTISING: issues[3] >= 7 and city.rci_demand().y < 0,
		OrdinanceIds.Id.BUSINESS_ADVERTISING: issues[3] >= 7 and city.rci_demand().z < 0,
		OrdinanceIds.Id.CITY_BEAUTIFICATION: wealth < 95 and issues[1] > 20,
		OrdinanceIds.Id.ANNUAL_CARNIVAL: issues[3] > 8 and wealth < 100,
		OrdinanceIds.Id.ENERGY_CONSERVATION: ai.own.engine.power_usage_percent >= 94,
		OrdinanceIds.Id.NUCLEAR_FREE_ZONE: issues[1] > 32 and ai.Sites.new(ai).tiles(B.FUSION_POWER) > 0 and not ai.Sites.new(ai).tiles(B.NUCLEAR_POWER),
		OrdinanceIds.Id.HOMELESS_SHELTER: issues[3] >= 9 and issues[2] > 20,
	}
	for id: int in proposals:
		var price := maxi(0, -report.raw_costs[id] / OrdinanceCommand.DISPLAY_CURRENT_DIVISOR)
		var enabled := bool(report.flags & (1 << id))
		var income := report.raw_costs[id] > 0
		var restore: bool = income and not crisis and ai.surplus > 2 * report.raw_costs[id] / 75 + 2000 and not proposals[id]
		var suspend: bool = crisis and not income and not proposals[id]
		var affordable: bool = income and crisis or ai.surplus > price * 3 + 1000
		if enabled and (restore or suspend) or not enabled and proposals[id] and affordable:
			var change := OrdinanceCommand.set_enabled(CityState.copy_for_edit(city), id, not enabled)
			if change.ok and change.changed:
				return {"kind": "ordinance", "ordinance": id, "enabled": not enabled}
	return industry(issues)


# One site per inspection. Use the actual extension rules, including
# construction in progress, and retain the old service during the work.
func upgrade() -> Dictionary:
	if city.population() < 750000 or not ExpandedRules.enabled(city.document) or ai.day < int(plan.get("upgrade_due", 0)):
		return {}
	plan.upgrade_due = ai.day + 25
	if ai.surplus < 4000 or city.funds() < ai.reserve() + 10000:
		return {}
	var count := city.microsim_count()
	for index in count:
		var id := posmod(int(plan.get("upgrade_site", 0)) + index, count)
		var record := city.microsim(id)
		if record == null:
			continue
		var area := 9
		# Treatment applies to all watered consumers. Annual prison
		# occupancy controls the citywide strength of every police post.
		# Reuse an existing site and record when space is limited.
		if record.tile_id == B.WATER_TREATMENT:
			if ai.day < int(plan.get("plant_check", 0)):
				continue
			if city.document.misc_u32(Sc2MiscLayout.TREATMENT_SUFFICIENT):
				continue
			area = 4
		elif record.tile_id == B.PRISON:
			if city.document.misc_u32(Sc2MiscLayout.PRISON_BONUS) or MayorApprovalPhase.complaint_weights(city)[2] < 12:
				continue
			area = 16
		elif record.tile_id not in [B.POLICE_STATION, B.FIRE_STATION]:
			continue
		var site := city.microsim_site(id)
		if site == null or site.tiles != area:
			continue
		var p := Vector2i(site.x, site.y)
		plan.upgrade_site = (id + 1) % count
		var info := BuildingUpgrades.info(city, p)
		if info.get("level", 2) >= 2 or info.get("target", 1) > 0 or not info.has("identity"):
			return {}
		if info.cost > city.funds() - ai.reserve() - 5000 or info.next_upkeep > ai.surplus * 100:
			return {}
		# The station itself is normally saturated. Judge the streets
		# on the edge of its reach before upgrading an existing site.
		if record.tile_id == B.POLICE_STATION and (MayorApprovalPhase.complaint_weights(city)[2] < 8 or ai.Urban.new(ai).service_gain(p, CityToolIds.Services.POLICE_STATION) < 70):
			return {}
		var result := BuildingUpgrades.apply(CityState.copy_for_edit(city), p, info.identity, info.level)
		if not result.ok:
			return {}
		if record.tile_id == B.WATER_TREATMENT:
			plan.plant_check = ai.day + 300
		return {"kind": "upgrade", "start": [p.x, p.y], "finish": [p.x, p.y],
			"identity": info.identity, "level": info.level}
	return {}


# Reroute the load before demolition through a second crossing if it
# would leave a neighbouring district without a feed.
func bypass(after: CityState, dark: Vector2i, bounds: Rect2i) -> Dictionary:
	for step: Vector2i in RegionRules.DIRECTIONS:
		for distance in range(1, 8):
			var p := dark + step * distance
			var i: int = ai.tile(p)
			if i < 0 or bounds.has_point(p):
				break
			if after.tile_flags[i] & Sc2TileFlags.POWERABLE:
				continue
			if city.buildings[i] not in [B.ROAD_STRAIGHT_1, B.ROAD_STRAIGHT_2] or (ai.owner and ai.world.owners[i] != ai.owner):
				break
			if not after.is_powered(p.x + step.x, p.y + step.y):
				break
			var test := NetworkCommand.apply(after, G.POWER, P.WIRES, p, p, -1, 0)
			if test.ok and PowerPhase.run(after, SimRandom.new(1)).ok and after.is_powered(dark.x, dark.y):
				plan.renew_due = ai.day + 30
				return ai.build(G.POWER, P.WIRES, p)
			return {}
	return {}


# Other departments cannot all be treated as discretionary spending.
# Emergency funding protects scarce services and stressed networks.
func emergency_rate(index: int, issues: PackedInt32Array) -> int:
	if issues.size() != 7:
		return 100
	match index:
		Sc2BudgetLayout.POLICE: return 100 if issues[2] > 15 else 95
		Sc2BudgetLayout.FIRE: return 100
		Sc2BudgetLayout.HEALTH: return 100 if issues[6] > 0 else 90
		Sc2BudgetLayout.SCHOOL, Sc2BudgetLayout.COLLEGE: return 100 if issues[5] > 0 else 90
		Sc2BudgetLayout.BRIDGE, Sc2BudgetLayout.TUNNEL: return 100
		_: return 100 if issues[0] > 8 else 95


func industry(issues: PackedInt32Array) -> Dictionary:
	# Use the sectors affected by industrial pollution controls and
	# workforce education in growth/demand. Do not forecast random demand.
	var best := -1
	var value := 0
	var rate := 7
	for industry_id in Sc2IndustryLayout.COUNT:
		var offset := Sc2MiscLayout.INDUSTRIES + industry_id * Sc2IndustryLayout.RECORD_SIZE
		var share := city.document.misc_u32(offset + Sc2IndustryLayout.RATIO)
		var demand := city.document.misc_i32(offset + Sc2IndustryLayout.DEMAND)
		var current := city.document.misc_u32(offset + Sc2IndustryLayout.TAX_RATE)
		var target := 7
		if industry_id in [0, 1, 2, 5] and share and issues[1] > 24 and issues[3] < 4:
			target = 10
		elif industry_id in [6, 9] and demand > 0 and not issues[5] and (issues[3] >= 5 or issues[1] > 24):
			target = 4
		var score := absi(target - current) * (1 + mini(100, share))
		if score > value:
			best = industry_id
			value = score
			rate = target
	if best >= 0 and IndustryTaxCommand.set_tax_rate(CityState.copy_for_edit(city), best, rate).changed:
		return {"kind": "industry_tax", "industry": best, "rate": rate}
	return {}
