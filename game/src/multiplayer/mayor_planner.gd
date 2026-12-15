extends RefCounted
## Poll the simulation and existing infrastructure before expanding on
## each turn. The checkpoint stores sites and deadlines, never pending edits.
@warning_ignore_start("integer_division")

const Metropolis = preload("res://src/multiplayer/mayor_metropolis.gd")
const Passes = preload("res://src/multiplayer/mayor_passes.gd")
const Gateways = preload("res://src/multiplayer/mayor_gateways.gd")
const Urban = preload("res://src/multiplayer/mayor_urban.gd")
const Land = preload("res://src/multiplayer/mayor_land.gd")
const Resources = preload("res://src/multiplayer/mayor_resources.gd")
const Frontier = preload("res://src/multiplayer/mayor_frontier.gd")
const Access = preload("res://src/multiplayer/mayor_access.gd")
const Transit = preload("res://src/multiplayer/mayor_transit.gd")
const Renewal = preload("res://src/multiplayer/mayor_renewal.gd")
const Sites = preload("res://src/multiplayer/mayor_sites.gd")
const Corridors = preload("res://src/multiplayer/mayor_corridors.gd")
const Districts = preload("res://src/multiplayer/mayor_districts.gd")
const G = CityToolIds.Group
const B = preload("res://src/tools/shared/building_tile_ids.gd")
const PERIOD := [0, 15, 7, 3]
const RESERVE := [0, 900, 1500, 2200]
const LEGACY_STREETS := 48

var city: CityState
var own: CoopWorld
var actor: String
var plan: Dictionary
var level: int
var day: int
var origin: Vector2i
var goal: String
var behind := false
var wealth_gap := 0
var time_left := 0
var surplus := 0
var renewal := 0
var recent_replacement := false
var concurrent_renewal := 0
var developed := 0
var powered := 0
var watered := 0
var reliable_water := 0
var zones := Vector3i.ZERO
var traffic := 0
var reason := ""
var world: SharedWorld
var owner := 0
var center: Vector2i
var purchase: Dictionary = {}


static func valid(value: Variant, size: int) -> bool:
	if not value is Dictionary or value.size() > 192 or size < 10:
		return false
	for key: Variant in value:
		if key == "routes":
			if not Corridors.valid(value[key], size):
				return false
		elif key == "blocks":
			if not Districts.valid(value[key], size):
				return false
		elif key == "streets":
			if not value[key] is Array or value[key].size() > maxi(LEGACY_STREETS, size * size / 32):
				return false
			for index: Variant in value[key]:
				if not CoopWorld.whole_number(index, 0, size * size - 1) or int(index) / size + 8 >= size or int(index) % size + 4 >= size:
					return false
		elif not CoopWorld.whole_number(value[key], -2147483648, 2147483647):
			return false
	if not Transit.valid(value, size):
		return false
	if value.has("outpost"):
		if not CoopWorld.whole_number(value.outpost, 0, size * size - 1) or not CoopWorld.whole_number(value.get("access_road"), 0, size * size - 1) or not value.has("outpost_until"):
			return false
		var town := Vector2i(int(value.outpost) / size, int(value.outpost) % size)
		var entry := Vector2i(int(value.access_road) / size, int(value.access_road) % size)
		if town.x + 8 >= size or town.y + 8 >= size:
			return false
		if value.has("express"):
			if int(value.express) not in [3, 5]:
				return false
			var offset := town + Vector2i(5, int(value.express)) - entry
			if (offset.x and offset.y) or offset.length_squared() < 100 or offset.length_squared() > 1024:
				return false
		elif entry.x != town.x + 4 or absi(entry.y - town.y) > 24 or (entry.y >= town.y and entry.y < town.y + 8):
			return false
	if value.has("satellite") and (not CoopWorld.whole_number(value.satellite, 0, size * size - 1) or not value.get("streets") is Array or not value.streets.any(func(index: Variant) -> bool: return (index is float or index is int) and int(index) == int(value.satellite) + 4)):
		return false
	if value.has("wharf") and not CoopWorld.whole_number(value.wharf, 0, size * size - 1):
		return false
	if value.has("main_from") != value.has("main_to"):
		return false
	if value.has("main_from"):
		if not CoopWorld.whole_number(value.main_from, 0, size * size - 1) or not CoopWorld.whole_number(value.get("main_to"), 0, size * size - 1):
			return false
		if not value.has("blocks") or value.blocks.is_empty():
			return false
		var a := Vector2i(int(value.main_from) / size, int(value.main_from) % size)
		var b := Vector2i(int(value.main_to) / size, int(value.main_to) % size)
		var row: Array = value.blocks.back()
		if row[Districts.USE] != G.WATER or row[Districts.FEED] != value.main_to or row[Districts.FINISHED]:
			return false
		if (a.x != b.x and a.y != b.y) or (a - b).length_squared() > 36:
			return false
	if value.has("spur"):
		if not CoopWorld.whole_number(value.spur, 0, size * size - 1) or not CoopWorld.whole_number(value.get("tip"), 0, size * size - 1):
			return false
		var start := Vector2i(int(value.spur) / size, int(value.spur) % size)
		var end := Vector2i(int(value.tip) / size, int(value.tip) % size)
		if (end - start).length_squared() not in [25, 49] or (start.x != end.x and start.y != end.y):
			return false
	if value.has("frontage") and not CoopWorld.whole_number(value.frontage, 0, size * size - 1):
		return false
	if value.has("passage"):
		if not CoopWorld.whole_number(value.passage, 0, size * size - 1) or not CoopWorld.whole_number(value.get("exit_tile"), 0, size * size - 1):
			return false
		var a := Vector2i(int(value.passage) / size, int(value.passage) % size)
		var b := Vector2i(int(value.exit_tile) / size, int(value.exit_tile) % size)
		if a == b or a.x != b.x and a.y != b.y or (a - b).length_squared() > 25:
			return false
	if value.has("rebuild"):
		if not CoopWorld.whole_number(value.rebuild, 0, size * size - 1) or not value.has("rebuild_due"):
			return false
		var choice := int(value.get("new_kind", 0))
		if choice / 256 == G.ROADS:
			if choice % 256 != CityToolIds.Roads.BUS_DEPOT:
				return false
		elif choice / 256 in [G.RESIDENTIAL, G.COMMERCIAL]:
			if choice % 256 != 1 or int(value.get("previous", 0)) not in [G.POWER, G.REWARDS]:
				return false
		elif choice / 256 == G.INDUSTRIAL:
			if choice % 256 != 1 or int(value.get("previous", 0)) != G.COMMERCIAL:
				return false
		elif choice / 256 == G.RECREATION:
			if choice % 256 != CityToolIds.Recreation.BIG_PARK:
				return false
		elif choice / 256 == G.EDUCATION:
			if choice % 256 > CityToolIds.Education.MUSEUM:
				return false
		elif choice / 256 == G.SERVICES:
			if choice % 256 not in [CityToolIds.Services.POLICE_STATION, CityToolIds.Services.FIRE_STATION, CityToolIds.Services.HOSPITAL]:
				return false
		elif choice / 256 != G.REWARDS or choice % 256 < CityToolIds.Rewards.PLYMOUTH or choice % 256 > 16:
			return false
		if int(value.get("previous", 0)) == G.REWARDS:
			if choice / 256 not in [G.RESIDENTIAL, G.COMMERCIAL]:
				return false
			if not CoopWorld.whole_number(value.get("retired_tower"), B.ARCOLOGY_FIRST, B.ARCOLOGY_LAST):
				return false
		if int(value.get("previous", 0)) == G.EDUCATION and choice != G.SERVICES * 256 + CityToolIds.Services.POLICE_STATION:
			return false
		if int(value.get("previous", 0)) not in [G.POWER, G.REWARDS, G.RESIDENTIAL, G.INDUSTRIAL, G.COMMERCIAL, G.EDUCATION]:
			return false
	for field in ["best", "aux", "terrace", "fallback"]:
		if value.has(field) and not CoopWorld.whole_number(value[field], -1 if field in ["best", "fallback"] else 0, size * size - 1):
			return false
	if value.has("origin"):
		return value.has("streets") and not value.streets.is_empty() and CoopWorld.whole_number(value.origin, 0, size * size - 1) and int(value.origin) + 4 == int(value.streets[0])
	return true


func choose(session: CoopSession, key: String, municipality: CoopWorld, member: Dictionary) -> Dictionary:
	own = municipality
	city = own.city
	world = session.world
	actor = key
	if not world is RegionWorld:
		owner = world.actors.find(actor) + 1
		var placement: Array = session.starts.positions.get(actor, {}).get("point", [])
		if placement.size() != 2:
			return {}
		center = Vector2i(int(placement[0]), int(placement[1]))
	level = int(member.ai_level)
	plan = member.plan
	day = city.age_in_days()
	if own.engine.arcology_launch_active:
		return {}
	if own.engine.active_disaster_type != 0:
		return emergency()
	plan.erase("incident_step")
	if plan.has("dispatch"):
		plan.erase("dispatch")
		plan.erase("incident_step")
		plan.erase("incident_focus")
		plan.next = day
		if not own.dispatch_owners.is_empty():
			return {"kind": "recall"}
	var annual := own.engine.pending_interaction == "annual_budget"
	if not annual and day < int(plan.get("next", 0)):
		return {}
	plan.next = day + PERIOD[level]
	if not annual and (city.document.sc2x_metadata.extensions.has("multiplayer_military") or own.engine.pending_interaction in ["military_proposal", "military_notice"]):
		return {"kind": "decision", "accept": military_offer()}
	goal = "endless" if session.goal.unscored else session.goal.kind
	if goal == "timed_score":
		time_left = maxi(0, session.goal.duration_days - session.goal.elapsed_days)
	if goal != "endless":
		var score := session.goal.world_value(world, actor, session.loans)
		if goal == "wealth":
			wealth_gap = maxi(0, session.goal.target - score)
		for other: String in world.actors:
			if other != actor and session.members[other].get("ranked", true) and session.goal.world_value(world, other, session.loans) > score:
				behind = true
				break
	plan["behind"] = int(behind)
	if not annual and plan.has("switch_cell"):
		return regional()
	var budget := finance(annual)
	if annual or not budget.is_empty():
		return budget
	if plan.has("quote_cell"):
		return regional()
	var year := day / CityCalendar.DAYS_PER_YEAR
	if year > int(plan.get("poll", 0)) and city.document.misc_u32(Sc2MiscLayout.NORMAL_POPULATION) > 99:
		return {"kind": "mayor_poll"}
	if not plan.has("origin"):
		plan.compact = 1
		if plan.has("survey"):
			return terrace()
		if owner != 0:
			if not locate_shared():
				return purchase
		elif not locate():
			return {}
	origin = point(int(plan.origin))
	if plan.has("mend"):
		var index := clampi(int(plan.mend), 0, city.buildings.size() - 1)
		plan.erase("mend")
		if city.buildings[index] < B.SMALL_PARK and clear_site(point(index), 1, 1):
			return Access.new(self).close_gap(point(index), false)
	if plan.has("outpost"):
		return Frontier.new(self).resume()
	if plan.has("main_from"):
		return Urban.new(self).connect_intake()
	if plan.has("passage"):
		return Districts.new(self).complete_passage()
	if plan.has("frontage"):
		var frontage := int(plan.frontage)
		var stop := point(frontage)
		plan.erase("frontage")
		if city.buildings[frontage] < B.SMALL_PARK and not city.underground[frontage] and city.zones[frontage] & 15 <= 6 and (not owner or world.owners[frontage] == owner):
			for dir: Vector2i in RegionRules.DIRECTIONS:
				var entry := stop + dir
				if road_at(entry) and (not owner or world.owners[tile(entry)] == owner):
					var test := NetworkCommand.apply(CityState.copy_for_edit(city), G.ROADS, 0, entry, stop, -1, 0)
					if test.ok and not test.stopped_early and stop in test.dry_points and test.cost + reserve() < city.funds():
						return build(G.ROADS, CityToolIds.Roads.ROAD, entry, stop)
	if plan.has("spur"):
		return Land.new(self).finish_spur()
	if plan.has("rebuild"):
		return Renewal.new(self).resume()
	census()
	if plan.has("supply_check") and day >= int(plan.supply_check):
		plan.erase("supply_check")
		var site := point(clampi(int(plan.get("review_site", 0)), 0, city.buildings.size() - 1))
		plan.smoke_after = Renewal.new(self).local_value("XPLT", site)
		plan.supply_after = own.engine.power_usage_percent
		if powered < developed or own.engine.power_usage_percent >= 90 or plan.smoke_after > int(plan.get("smoke_before", 0)):
			plan.retire_due = day + 3000
			plan.grid_due = day
	if plan.get("launch_peak", 0) >= 300 and Sites.new(self).tiles(B.LAUNCH_ARCOLOGY) == 0:
		plan.recovery = 1
		plan.launch_peak = 0
		plan.erase("site_kind")
		plan.erase("site_scan")
		plan.erase("site_buy")
		plan.erase("bank_site")
		plan.erase("survey_due")
	if plan.has("satellite") and plan.has("terrace") and city.population() >= 90000 and city.funds() >= reserve() + 4000:
		var tie := Sites.new(self).valley_link()
		if not tie.is_empty():
			return tie
		var passes := Passes.new(self)
		var bypass := passes.bypass(Sites.new(self))
		if not bypass.is_empty():
			return bypass
		var road := passes.connect_towns()
		if not road.is_empty():
			return road
	elif owner and plan.has("satellite") and city.population() >= 4000000:
		# Purchased satellite settlements on flat land can be separated
		# by unclaimed strips just like towns in different valleys.
		var connection := Passes.new(self).connect_towns(true)
		if not connection.is_empty():
			return connection
	if city.population() >= 120000:
		var manager := Renewal.new(self)
		var improvement := manager.upgrade()
		if not improvement.is_empty():
			return improvement
		var policy := manager.policy()
		if not policy.is_empty():
			return policy
	var repair := utilities()
	if not repair.is_empty() or reason == "wait":
		return repair
	if city.funds() < reserve() or (surplus < 0 and city.funds() + surplus * level < RESERVE[level]):
		return {}
	if day < int(plan.get("verify", 0)):
		return {}
	if plan.has("recovery_budget"):
		if day >= int(plan.recovery_budget):
			plan.erase("recovery_budget")
		elif own.engine.power_usage_percent >= 85 and city.funds() < reserve() + 4500:
			return {}
	if plan.has("wharf") and day >= int(plan.get("port_review", 0)):
		var extension := Gateways.new(self).enlarge(Sites.new(self))
		if not extension.is_empty():
			return extension
	if developed >= 300 and day >= int(plan.get("port_due", 0)) and not plan.has("line_a"):
		var harbour := Access.new(self).trade(Sites.new(self))
		if not harbour.is_empty():
			return harbour
	if bank_surplus(city.population()) and not plan.has("line_a"):
		var active_route: bool = plan.has("routes") and not plan.routes.is_empty() and not plan.routes.back()[Corridors.DONE]
		var active_block: bool = plan.has("blocks") and not plan.blocks.is_empty() and not plan.blocks.back()[Districts.FINISHED]
		if not active_route and not active_block:
			return {}
	if developed > 75 and plan.has("blocks") and not plan.blocks.is_empty() and plan.blocks.back()[Districts.FINISHED]:
		if not plan.has("routes") or plan.routes.is_empty() or plan.routes.back()[Corridors.DONE]:
			var sites := Sites.new(self)
			if developed > sites.reserve_start():
				var tie := sites.water_link()
				if not tie.is_empty():
					return tie
			var order := sites.water_reserve()
			if not order.is_empty() or (plan.has("site_scan") and plan.get("site_kind", -1) == G.WATER * 256 + CityToolIds.Water.PUMP):
				return order
			if developed >= 250:
				if sites.tiles(B.CRANE) and not sites.tiles(B.MARINA) and surplus >= 400 and city.funds() >= reserve() + 4500:
					order = Resources.new(self).coastal(true)
					if not order.is_empty():
						return order
				order = Access.new(self).check(sites)
				if not order.is_empty():
					return order
			order = Land.new(self).review()
			if not order.is_empty():
				return order
			order = sites.freight()
			if not order.is_empty():
				return order
			if developed >= 500 or plan.has("line_a"):
				order = Transit.new(self).next()
				if not order.is_empty():
					return order
			if city.population() >= 4250000 and goal == "endless" and int(plan.get("support", 10000)) < 8100 and city.microsim_count() < 400:
				order = Metropolis.new(self).civic_reuse(sites)
				if not order.is_empty():
					return order
			if city.population() >= 4120000:
				order = Renewal.new(self).green_site(sites)
				if not order.is_empty():
					return order
			if developed >= 2200:
				if city.population() >= 4400000:
					order = Metropolis.new(self).thin(sites)
					if not order.is_empty():
						return order
				if city.population() >= 60000 and day >= int(plan.get("outlook", 0)):
					order = Metropolis.new(self).reserve_power(sites)
					if not order.is_empty():
						return order
				order = Renewal.new(self).reclaim(sites)
				if not order.is_empty():
					return order
				order = Renewal.new(self).rebalance()
				if not order.is_empty():
					return order
			# Idle factories and rising unemployment need access to trade
			# before another round of housing and power investment.
			if day < int(plan.get("shipping_until", 0)) and developed >= 1800 and surplus > 100:
				if not own.engine.industry_connections and not sites.tiles(B.CRANE) and sites.workers(5) >= 1300:
					if city.funds() < reserve() + 8000 and city.document.misc_u32(Sc2MiscLayout.UNEMPLOYMENT) >= 8:
						return {}
			if plan.has("full") and developed >= 1100 and city.population() < 105000 and goal == "endless":
				var frontier := Frontier.new(self)
				if frontier.reserve_pass():
					plan.next = day + PERIOD[level]
					return {}
				if day < int(plan.get("pass_until", 0)):
					var pass_order := frontier.search()
					if not pass_order.is_empty():
						return pass_order
			order = sites.invest()
			if not order.is_empty() or reason == "wait":
				return order
			if sites.mature() and city.document.misc_u32(Sc2MiscLayout.NORMAL_POPULATION) > 90000:
				var infill := Metropolis.new(self).neighbourhood(sites)
				if not infill.is_empty():
					return infill
				# Reserve the remaining large sites. Revisit maintenance and
				# capital spending every month while saving for the next project.
				plan.next = day + 25
				return {}
	var expansion := regional()
	if not expansion.is_empty():
		return expansion
	return develop()


# No random site preview. A proposal does not identify a future plot.
# In Shared the host can refuse a site outside the city. Resolve that
# refusal on the next step even when the clock is paused for the notice.
func military_offer() -> bool:
	if own.engine.pending_interaction == "military_notice" or plan.has("decline"):
		return false
	if city.funds() < RESERVE[level] * 2 or plan.has("full"):
		return false
	var report := BudgetReport.capture(city, BudgetPhase.funding_values(city), false)
	# A base can displace an entire neighbourhood. Require liquidity
	# after near-term debt service and room for both future housing
	# and industry even after accepting the offer.
	var debt := city.document.misc_u32(Sc2MiscLayout.BONDS) * BondCommand.BOND_VALUE
	if report.estimated_cash < 500 or city.funds() + report.estimated_cash * 4 < debt + RESERVE[level] * 3:
		return false
	var usable := 0
	var total := 0
	# Estimate vacant capacity on a lattice, counting only legally
	# owned, clear ground above an empty subsurface.
	for x in range(2, city.map_size - 2, 4):
		for y in range(2, city.map_size - 2, 4):
			total += 1
			var index := city.index_of(x, y)
			if owner and world.owners[index] != owner:
				continue
			if city.underground_id(x, y) == 0 and clear_site(Vector2i(x, y), 1, 1):
				usable += 1
	# Land bases require an eight-square plot. Leave capacity for
	# large rewards, utility replacement and future neighbourhoods.
	return usable * 16 >= 64 * 24 and usable * 4 > total and (not debt or usable * 16 >= 16384)


func reserve() -> int:
	return RESERVE[level] + renewal


# Use the actual age of each plant, including plants built in later
# decades. Set aside the part that future annual income may not cover.
func replacement_fund() -> int:
	if day < 10 * CityCalendar.DAYS_PER_YEAR:
		return 0
	var records := city.document.find_chunk("XMIC").decoded_payload
	var saving := 0
	var imminent := {}
	for offset in range(0, records.size(), Sc2MicrosimLayout.RECORD_SIZE):
		var tool := Sites.plant_tool(records[offset + Sc2MicrosimLayout.TILE_ID])
		if tool < 0:
			continue
		var cost := ToolCatalog.tool(G.POWER, tool).cost
		var age := int(records[offset + Sc2MicrosimLayout.STAT_0])
		if age < 8 and day >= 50 * CityCalendar.DAYS_PER_YEAR:
			recent_replacement = true
		if age >= 10:
			saving += maxi(0, cost - maxi(0, 50 - age) * clampi(surplus * 3 / 4, 30, 400))
		if age >= 42:
			# The entire annual surplus can only be saved once, even
			# when several plants become due in the same year.
			if imminent.has(age):
				concurrent_renewal = maxi(concurrent_renewal, int(imminent[age]) + cost)
			imminent[age] = int(imminent.get(age, 0)) + cost
	return saving


# Running an expensive surplus on a handful of homes can freeze a
# wealth race forever. Establish a tax base first. Weigh new projects
# against years to the actual target, allowing for plant replacement.
func bank_surplus(population: int) -> bool:
	if goal != "wealth" or surplus <= 0:
		return false
	if wealth_gap == 0:
		return true
	return population >= 3000 and wealth_gap + renewal <= surplus * (12 + 6 * level)


func finance(annual: bool) -> Dictionary:
	var rates := BudgetPhase.funding_values(city)
	var report := BudgetReport.capture(city, rates, false)
	surplus = report.estimated_cash
	# Expanded upkeep is collected directly each month, outside the
	# sixteen budget rows. Reserve the annual rate for recurring work.
	if ExpandedRules.enabled(city.document):
		var month := day / CityCalendar.DAYS_PER_MONTH
		if month != int(plan.get("fees_month", -1)):
			plan.fees_month = month
			plan.fees = int(ExpandedRules.budget(city).annual) + int(BuildingUpgrades.budget(city).annual)
		surplus -= int(plan.get("fees", 0))
	renewal = replacement_fund()
	var crisis: bool = city.funds() < RESERVE[level] or city.funds() + surplus * level < RESERVE[level]
	# A profitable town may have just paid for a new plant. Pause
	# expansion until savings recover, but keep maintaining its roads.
	if recent_replacement and surplus > 0 and city.funds() >= RESERVE[level] / 2:
		crisis = false
	# A forced cut can mask the actual load while occupied buildings
	# empty. Wait for a replacement reserve and power headroom before
	# committing additional lots against that transient low demand.
	if city.funds() < 700 and city.document.misc_u32(Sc2MiscLayout.NORMAL_POPULATION) > 25000:
		plan.recovery_budget = day + 4500
	var save := bank_surplus(city.population())
	var tax := 12 if crisis and city.funds() < 700 else (9 if crisis else (6 + level if save else 7))
	if not crisis and city.population() < 5000 and day >= 6000 and renewal > 0 and city.funds() < renewal + 1800:
		# Cover the remaining instalments before a small town loses
		# its only plant. A late bond can cost more than all taxes.
		tax = 9 if city.funds() < renewal + 700 else 8
	if not crisis and renewal > city.funds() and city.population() < 2000:
		tax = 10
	if behind and (goal == "population" or goal == "timed_score" and time_left >= 75) and not crisis and city.funds() > RESERVE[level] * 2:
		tax = 7 - level
	if goal == "endless" and not crisis and city.population() > 36000:
		tax = 5 if city.funds() > reserve() + 14000 else 6
	if goal == "endless" and concurrent_renewal > 0 and city.funds() < concurrent_renewal + RESERVE[level]:
		tax = maxi(tax, 7)
	var mature := goal == "endless" and not crisis and Sites.new(self).mature()
	# Base the rate on the last financed year. Allow a full fiscal
	# year to measure the result before changing it again. A fusion
	# replacement can cost 40,000 in a single year.
	var business := 7 if int(plan.get("fees", 0)) > 12000 else 6
	if mature and city.population() >= 3800000:
		if rates[0] == 0:
			business = clampi(int(rates[1]), business, 10)
			if day >= int(plan.get("levy_due", 0)):
				var target := maxi(14000, renewal / 4)
				if surplus < target:
					business = mini(10, business + (2 if surplus < 5000 else 1))
				elif surplus > target + 25000 and business > 7:
					business -= 1
				plan.levy_due = day + CityCalendar.DAYS_PER_YEAR
		else:
			plan.levy_due = day + CityCalendar.DAYS_PER_YEAR
	var changed := false
	var issues := MayorApprovalPhase.complaint_weights(city) if crisis else PackedInt32Array()
	var manager := Renewal.new(self)
	for index in rates.size():
		if index in [3, 4]:
			continue
		var value := tax if index < 3 else (manager.emergency_rate(index, issues) if crisis else 100)
		if mature and index < 3:
			# Fund construction while new arcologies and public services
			# are still being commissioned. Reduce the household burden
			# once actual cash can also cover recurring upgrade costs.
			value = 5 if index == 0 else 7
			if (city.population() >= 3800000 or plan.has("recovery")) and city.funds() >= reserve() + 30000 and surplus > 0:
				value = 0 if index == 0 else business
		elif index == 2 and goal == "endless" and tax == 5 and city.rci_demand().z < 0:
			value = 3
		changed = changed or rates[index] != value
		rates[index] = value
	if annual or (changed and day >= int(plan.get("budget", 0))):
		plan.budget = day + (PERIOD[level] if crisis else 50)
		return {"kind": "budget", "values": Array(rates), "auto": true}
	var bonds := city.document.misc_u32(Sc2MiscLayout.BONDS)
	if bonds > 0 and city.funds() > BondCommand.BOND_VALUE + RESERVE[level] + 4500 and day >= int(plan.get("debt", 0)):
		plan.debt = day + CityCalendar.DAYS_PER_YEAR
		return {"kind": "repay"}
	if crisis and bonds == 0 and surplus > 0 and day >= int(plan.get("debt", 0)):
		plan.debt = day + CityCalendar.DAYS_PER_YEAR
		var quote := BondCommand.issue(CityState.copy_for_edit(city))
		if quote.confirmation_required and surplus > BondCommand.BOND_VALUE * quote.rate / 100 + 500:
			return {"kind": "bond"}
	return {}


func emergency() -> Dictionary:
	# Disaster ticks can suspend the calendar. Track the visible
	# incident, not its age in days, and redeploy when it moves.
	var step := int(plan.get("incident_step", 0))
	plan.incident_step = (step + 1) % 12
	if step >= 4 or step >= level + 1:
		return {}
	var target := DisasterFocus.find_point(city)
	if target.x < 0:
		return {}
	# A marker occupies the burning tile. Suppression acts from an adjacent
	# tile, and a unit cannot share an overlay with the incident itself.
	var order := [CityToolIds.Dispatch.FIRE, CityToolIds.Dispatch.MILITARY, CityToolIds.Dispatch.POLICE]
	if own.engine.active_disaster_type in [3, 13]:
		order.reverse()
	var adjacent := 0
	for unit: Dictionary in own.dispatch_owners.values():
		var p := Vector2i(int(unit.position[0]), int(unit.position[1]))
		if (p - target).length_squared() == 1 and unit.type in [order[0], order[1]]:
			adjacent += 1
	if adjacent >= level + 1:
		return {}
	var moved: bool = int(plan.get("incident_focus", -1)) != tile(target)
	if not moved and step > 0 and adjacent > 0 and adjacent >= own.engine.dispatch_capacity[order[0]]:
		return {}
	for radius in range(1, 3 if moved and not adjacent else 2):
		for direction: Vector2i in RegionRules.DIRECTIONS:
			var site := target + direction * radius
			if tile(site) < 0 or (owner != 0 and world.owners[tile(site)] != owner) or city.is_water(site.x, site.y) or city.text_overlay_id(site.x, site.y) != 0:
				continue
			for tool in order:
				if own.engine.dispatch_capacity[tool] > 0:
					plan.dispatch = day
					plan.incident_focus = tile(target)
					return build(G.DISPATCH, tool, site)
	return {}


func point(index: int) -> Vector2i:
	return Vector2i(index / city.map_size, index % city.map_size)


func tile(p: Vector2i) -> int:
	return city.index_of(p.x, p.y)


func clear_site(p: Vector2i, width: int, height: int, allow_slope := false, shore := false, boundary := false) -> bool:
	var inset := 0 if boundary else 1
	if p.x < inset or p.y < inset or p.x + width > city.map_size - inset or p.y + height > city.map_size - inset:
		return false
	for x in range(p.x, p.x + width):
		for y in range(p.y, p.y + height):
			var i := x * city.map_size + y
			if owner != 0 and not available(i):
				return false
			if (not allow_slope and city.terrain[i] != 0) or (city.tile_flags[i] & Sc2TileFlags.WATER and (not shore or not city.tile_flags[i] & Sc2TileFlags.SALT_WATER)) or city.buildings[i] >= B.SMALL_PARK or city.buildings[i] == B.RADIOACTIVE_WASTE or city.zones[i] & 15:
				return false
	return true


func available(index: int) -> bool:
	return world.owners[index] == owner or (world.owners[index] == 0 and world.protection[index] in [0, owner])


func shared_radius() -> int:
	# Leave more than a single corridor for a large city. The founding
	# parcel can reach inland via the same legal paid strip as the player.
	if city.map_size >= 128:
		# Only one seat may plan per host tick. In a crowded lobby,
		# secure an adjacent lot before distant choices go stale.
		if world.actors.size() > 2:
			return 3 * level + 2
		return 8 * level
	return maxi(5, 3 * level)


func hinterland(p: Vector2i) -> int:
	var value := 0
	for x in range(-2, 3):
		for y in range(-2, 3):
			var q := p + Vector2i(x, y) * 8 + Vector2i(2, 2)
			if clear_site(q, 4, 4):
				value += 5
			elif clear_site(q, 4, 4, true):
				value += 1
			else:
				value -= 4
	return value


func locate_shared() -> bool:
	# Search expanding rings around the assigned parcel. A paid site needs
	# a legal edge connection from the parcel, even on a narrow coast.
	var cursor := clampi(int(plan.get("scan", 0)), 0, 4095)
	var best := int(plan.get("best", -1))
	var quality := int(plan.get("quality", -100000))
	for n in mini(24, 4096 - cursor):
		var radius := ceili((sqrt(float(cursor + 1)) - 1) * 0.5)
		var offset := Vector2i.ZERO
		if radius > 0:
			var step := cursor - (radius * 2 - 1) ** 2
			var edge := step / (2 * radius)
			var along := step % (2 * radius) - radius
			offset = [Vector2i(along, -radius), Vector2i(radius, along),
				Vector2i(-along, radius), Vector2i(-radius, -along)][edge]
		cursor += 1
		var p := center - Vector2i(4, 4) + offset
		if clear_site(p, 8, 8):
			var score := 0
			for dx in 8:
				for dy in 8:
					score += int(world.owners[tile(p + Vector2i(dx, dy))] == owner)
			# Paying for a few more tiles can avoid a dead end at the coast.
			for row in level:
				if not clear_site(p + Vector2i(0, 8 + row * 4), 8, 4):
					break
				score += 14 * level
			if level > 1 and clear_site(p + Vector2i(8, 0), 8, 8):
				score += 18 * level
			# A cheap start at the edge can block the main road later.
			# Value contiguous building land beyond both ends of the road.
			for row in range(1, [0, 2, 5, 6][level] + 1):
				if not clear_site(p - Vector2i(0, 4 * row), 8, 4):
					break
				score += 13 * level
			if city.map_size >= 128 or level == 3:
				score += hinterland(p) * level
			score -= radius
			if score > quality and acquire(p, Vector2i(8, 8), 5000, true):
				best = tile(p)
				quality = score
		if best >= 0 and radius >= shared_radius():
			break
	plan.scan = cursor % 4096
	plan.next = day if cursor < 4096 else day + 100
	if not plan.has("surveyed") and cursor >= maxi(288, (2 * shared_radius() - 1) ** 2) and best < 0:
		plan.survey = 0
		purchase.clear()
		return false
	if best >= 0 and cursor >= (2 * shared_radius() - 1) ** 2:
		var site := point(best)
		plan.erase("best")
		plan.erase("quality")
		if not plan.has("surveyed") and (cramped(site) or not street_access(site)):
			plan.survey = 0
			plan.fallback = best
			purchase.clear()
			return false
		if clear_site(site, 8, 8) and acquire(site, Vector2i(8, 8), 5000, true):
			plan.next = day + PERIOD[level]
			if not purchase.is_empty():
				plan.best = best
				plan.quality = quality
				return false
			plan.origin = best
			plan.streets = [best + 4]
			return true
	else:
		plan.best = best
		plan.quality = quality
	purchase.clear()
	return false


func acquire(p: Vector2i, extent: Vector2i, investment: int, founding := false, extra := PackedInt32Array()) -> bool:
	purchase = {}
	var selected: Array[int] = []
	for dx in extent.x:
		for dy in extent.y:
			var i := tile(p + Vector2i(dx, dy))
			if i < 0 or not available(i):
				return false
			if world.owners[i] != owner:
				selected.append(i)
	for i in extra:
		if not available(i):
			return false
		if world.owners[i] != owner and i not in selected:
			selected.append(i)
	if selected.is_empty():
		return true
	var allowed := MultiplayerLandRules.purchasable(city, world.owners, world.protection, owner, selected, false)
	if allowed.size() != selected.size() and founding:
		var near := center.clamp(p, p + extent - Vector2i.ONE)
		var link := near
		while link != center and selected.size() < 512:
			link += Vector2i(signi(center.x - link.x), 0) if link.x != center.x else Vector2i(0, signi(center.y - link.y))
			var i := tile(link)
			if i < 0 or not available(i):
				return false
			if world.owners[i] == owner:
				break
			if i not in selected:
				selected.append(i)
		allowed = MultiplayerLandRules.purchasable(city, world.owners, world.protection, owner, selected, true)
	if allowed.size() != selected.size() or city.funds() < selected.size() * world.land_price + investment + reserve():
		return false
	purchase = {"kind": "land_buy", "tiles": allowed, "include_water": founding,
		"start": [p.x, p.y], "finish": [p.x + extent.x - 1, p.y + extent.y - 1]}
	return true


func locate() -> bool:
	# Visit a repeatable, dispersed sample. A large map never triggers a
	# full-map pass on one frame. Prefer room for future service corridors.
	var span := city.map_size - 9
	var count := span * span
	var cursor := maxi(0, int(plan.get("scan", 0)))
	var best := int(plan.get("best", -1))
	if best >= 0 and not clear_site(point(best), 8, 8):
		best = -1
	var quality := int(plan.get("quality", -1)) if best >= 0 else -1
	for n in 64:
		var i := (cursor * (span + 1) + count / 2) % count
		cursor += 1
		var p := Vector2i(1 + i / span, 1 + i % span)
		if clear_site(p, 8, 8):
			var score := 0
			for direction: Vector2i in [Vector2i.DOWN, Vector2i.RIGHT, Vector2i.LEFT]:
				for length in range(1, level + 1):
					if not clear_site(p + direction * length * 8, 8, 8):
						break
					score += 1
			if score > quality:
				quality = score
				best = tile(p)
			if quality >= level * 2:
				break
		if cursor >= count:
			break
	if not plan.has("surveyed") and cursor >= mini(count, level * 256) and (best < 0 or cramped(point(best))):
		plan.survey = 0
		plan.fallback = best
		plan.next = day
		return false
	if best >= 0 and (quality >= level * 2 or cursor >= mini(count, level * 256)):
		plan.origin = best
		plan.streets = [best + 4]
		return true
	plan.scan = cursor % count
	plan.best = best
	plan.quality = quality
	if cursor < count:
		plan.next = day
	else:
		plan.next = day + 100
	return false


func street_access(p: Vector2i) -> bool:
	for dx in range(5):
		if clear_site(p + Vector2i(dx, 8), 5, 4) or clear_site(p + Vector2i(dx, -4), 5, 4):
			return true
	return false


func cramped(p: Vector2i) -> bool:
	return not clear_site(p + Vector2i(0, 8), 8, 4) and not clear_site(p + Vector2i(8, 0), 8, 8)


# If the flat search would strand the town on a single block, price a
# small terrace. Sample a few positions per turn, then preview only the best.
func terrace() -> Dictionary:
	var cursor := clampi(int(plan.survey), 0, 512)
	var attempt := clampi(int(plan.get("attempt", 0)), 0, 8)
	var height := (20 if level == 3 else 16) - (4 if level == 3 else 2) * (attempt / 3)
	var span := city.map_size - height - 3
	var limit := 96 + 32 * level
	plan.next = day
	if span > 0 and cursor < limit:
		for n in 8:
			var sample := cursor + attempt * limit
			cursor += 1
			var p := Vector2i(2 + (sample * 37 + sample / 7) % (city.map_size - 11),
				2 + (sample * 71 + sample / 13) % span)
			if owner != 0:
				p = center + Vector2i((sample * 17 + sample / 5) % 31 - 19, (sample * 11 + sample / 7) % 31 - 15 - height / 2)
			var score := grade_score(p, height)
			if level == 3 and score < 100000:
				score += maxi(0, valley_cost(p, height) - 360) - 3 * hinterland(p)
			elif owner and level == 1 and score < 100000:
				# A cheap terrace with no further frontage cannot cover
				# even its first generator replacement in a small town.
				score -= 3 * hinterland(p)
			if score < int(plan.get("slope", 100000)):
				plan.slope = score
				plan.terrace = tile(p)
		plan.survey = cursor
		return {}
	if plan.has("terrace"):
		var p := point(int(plan.terrace))
		var order := grade(p, height)
		if not order.is_empty():
			plan.next = day + PERIOD[level]
			return order
		if clear_site(p, 8, height) and (owner == 0 or acquire(p, Vector2i(8, height), 5500, true)):
			if not purchase.is_empty():
				plan.next = day + PERIOD[level]
				return purchase
			plan.erase("survey")
			plan.origin = tile(p)
			plan.streets = [tile(p) + 4]
			return {}
	plan.erase("slope")
	plan.erase("terrace")
	if attempt < 8:
		# On a crowded map another town can buy the frontage while
		# we search. Price the next smaller plateau before trying
		# more samples at a height that found no affordable plot.
		var contested := owner != 0 and world.actors.size() > 2 and city.map_size <= 64
		plan.attempt = attempt + (3 if contested and attempt < 6 else 1)
		plan.survey = 0
	else:
		plan.erase("survey")
		plan.surveyed = 1
		plan.best = plan.get("fallback", -1)
		plan.quality = -1
	return {}


# Estimate the price of reaching a second and third neighbourhood.
# A flat shelf on an isolated summit often has the cheapest foundation
# but few crossings at a grade suitable for streets and utilities.
func valley_cost(p: Vector2i, height: int) -> int:
	var start := p + Vector2i(4, height / 2)
	var altitude := city.land_altitude(start.x, start.y)
	var cost := 0
	for x in range(-4, 5):
		for y in range(-4, 5):
			var q := start + Vector2i(x, y) * 7
			var i := tile(q)
			if i < 0 or city.is_water(q.x, q.y) or owner and not available(i):
				cost += 15
				continue
			cost += mini(12, 2 * absi(city.land_altitude(q.x, q.y) - altitude))
			cost += 3 * int(city.terrain[i] != 0)
	return cost


func grade_score(p: Vector2i, height: int) -> int:
	if p.x < 2 or p.y < 2 or p.x + 9 >= city.map_size or p.y + height + 1 >= city.map_size:
		return 100000
	var target := city.land_altitude(p.x + 4, p.y + height / 2)
	var score := 0
	for x in range(p.x - 1, p.x + 9):
		for y in range(p.y - 1, p.y + height + 1):
			var i := x * city.map_size + y
			if city.is_water(x, y) or city.buildings[i] >= B.POWER_LINE_FIRST or city.zones[i] & 15 or (owner != 0 and not available(i)):
				return 100000
			score += absi(city.land_altitude(x, y) - target) * 5 + int(city.terrain[i] != 0)
			if owner != 0 and world.owners[i] != owner:
				score += 1
	return score


func safe_to_grade(i: int) -> bool:
	return city.buildings[i] < B.SMALL_PARK and (city.zones[i] & 15) == 0 and city.underground[i] == 0 and (city.tile_flags[i] & Sc2TileFlags.WATER) == 0


func grade(p: Vector2i, height: int, link := Vector2i(-1, -1), width := 8, shore := false, facility_cost := 0, frontage := 0) -> Dictionary:
	var founding := link.x < 0
	if p.x < 2 or p.y < 2 or p.x + width + 1 >= city.map_size or p.y + height + 1 >= city.map_size:
		return {}
	if founding and grade_score(p, height) >= 100000:
		return {}
	var start := p + Vector2i(4, height / 2) if founding else link
	if founding and level == 1:
		var samples: Array[int] = []
		var anchors := {}
		for x in range(p.x, p.x + width):
			for y in range(p.y, p.y + height):
				var h := city.land_altitude(x, y)
				samples.append(h)
				anchors[h] = Vector2i(x, y)
		samples.sort()
		start = anchors[samples[samples.size() / 2]]
	var target := city.land_altitude(start.x, start.y)
	var path: Array[Vector2i] = []
	for x in range(p.x - 1, p.x + width + 1):
		for y in range(p.y - 1, p.y + height + 1):
			var h := city.land_altitude(x, y)
			if h < target and (x < p.x or y < p.y or x >= p.x + width or y >= p.y + height):
				continue
			for n in absi(h - target):
				path.append(Vector2i(x, y))
	if path.is_empty() or path.size() > 256:
		return {}
	var preview := Land.new(self).earthworks(start, path, Rect2i(p, Vector2i(width, height)), shore)
	var investment := 6500 if founding else 1200 + facility_cost
	if preview.is_empty() or preview.cost + investment + reserve() > city.funds():
		return {}
	# A single small terrace must leave room for the first plant,
	# its eventual successor, streets and the next building block.
	if founding and int(plan.get("attempt", 0)) < 6 and preview.cost > 7800 + 500 * level:
		return {}
	var ceiling := 850 * level
	if not founding and plan.has("full") and surplus > 150 and developed > 80:
		var lots := maxi(1, (width - 2) * (height - 2))
		var return_per_lot := clampi(surplus * 100 / developed, 30, 200)
		ceiling = maxi(ceiling, mini(city.funds() / 3, lots * return_per_lot * 3))
	if not founding and not shore and preview.cost > ceiling:
		return {}
	if owner and not acquire(p - Vector2i.ONE, Vector2i(width + 2, height + 2), investment + preview.cost, founding or shore, preview.changed):
		return {}
	if shore:
		# Count the actual lots beside a spur or under a single facility.
		# Only a full district needs streets on every side.
		var area := frontage if frontage > 0 else maxi(1, (width - 2) * (height - 2))
		var hookup := 20 * (width + height) + area * 10 + 140
		var land: int = purchase.tiles.size() * world.land_price if owner and not purchase.is_empty() else 0
		var quote: int = (preview.cost + hookup + land) * 12 / 10
		# Existing services cover part of the additional frontage. Charge
		# half the current overhead per occupied tile, plus a 20% overrun.
		var report := BudgetReport.capture(city, BudgetPhase.funding_values(city), false)
		var gross := report.estimated[0] + report.estimated[1] + report.estimated[2]
		var annual := mini(gross, (gross + surplus) / 2) * area / maxi(developed, 1)
		if quote > annual * 250 or quote > city.funds() / 8 or quote + investment + reserve() > city.funds():
			purchase.clear()
			return {}
		plan.fill_cost = quote
		plan.fill_lots = area
		plan.fill_return = annual
	if owner and not purchase.is_empty():
		return purchase
	var order := build(G.BULLDOZER, preview.method, preview.start)
	if order.get("kind") != "build":
		return order
	order.path = path.map(func(q: Vector2i) -> Array: return [q.x, q.y])
	order.limit = preview.cost
	return order


# Survey a growing city at most once per month unless a district
# has changed. Always inspect the live construction site separately.
func census() -> void:
	if day < int(plan.get("survey_due", 0)) and plan.get("survey_size", -1) == plan.get("blocks", []).size():
		developed = int(plan.get("developed", 0))
		powered = int(plan.get("powered", 0))
		watered = int(plan.get("watered", 0))
		reliable_water = int(plan.get("yield", 0))
		zones = Vector3i(int(plan.get("homes", 0)), int(plan.get("shops", 0)), int(plan.get("jobs", 0)))
		traffic = int(plan.get("traffic", 0))
		return
	survey()
	if developed >= 250:
		plan.survey_due = day + 25
		plan.survey_size = plan.get("blocks", []).size()
		plan.developed = developed
		plan.powered = powered
		plan.watered = watered
		plan["yield"] = reliable_water
		plan.homes = zones.x
		plan.shops = zones.y
		plan.jobs = zones.z
		plan.traffic = traffic


func survey() -> void:
	for index: Variant in plan.streets:
		var p := point(int(index))
		if tile(p + Vector2i(7, 3)) < 0:
			continue
		traffic = maxi(traffic, city.traffic_density(p.x + 4, p.y + 2))
		count_lots(Rect2i(p + Vector2i.ONE, Vector2i(7, 3)))
	if plan.has("blocks"):
		Districts.new(self).survey()
	if plan.has("routes"):
		Corridors.new(self).survey()
	if plan.has("compact"):
		count_lots(Rect2i(point(int(plan.origin)) + Vector2i(5, 0), Vector2i(3, 4)))


func count_lots(area: Rect2i) -> void:
	for x in range(area.position.x, area.end.x):
		for y in range(area.position.y, area.end.y):
			var i := city.index_of(x, y)
			var zone := city.zones[i] & 15
			if zone < 1 or zone > 6:
				continue
			zones[(zone - 1) / 2] += 1
			if city.buildings[i] >= B.DEVELOPED_FIRST:
				developed += 1
				powered += (city.tile_flags[i] & Sc2TileFlags.POWERED) / Sc2TileFlags.POWERED
				watered += (city.tile_flags[i] & Sc2TileFlags.WATERED) / Sc2TileFlags.WATERED


func utilities() -> Dictionary:
	var plant := origin + Vector2i.ONE
	if Sites.plant_tool(city.buildings[tile(plant)]) < 0:
		if clear_site(origin, 4, 4):
			# A town that has lost its only generator can no longer
			# finance a replacement out of future tax receipts.
			if day > 0 and city.funds() < ToolCatalog.tool(G.POWER, CityToolIds.Power.COAL).cost and city.funds() >= ToolCatalog.tool(G.POWER, CityToolIds.Power.GAS).cost:
				if developed < 125 and ToolAvailability.is_available(city, G.POWER, CityToolIds.Power.GAS):
					return build(G.POWER, CityToolIds.Power.GAS, plant)
			return build(G.POWER, CityToolIds.Power.COAL, plant)
		reason = "wait"
		return {}
	var first := origin + Vector2i(0, 4)
	if plan.has("aux"):
		var auxiliary := point(int(plan.aux))
		if city.buildings[tile(auxiliary)] != B.COAL_POWER and clear_site(auxiliary - Vector2i.ONE, 4, 4):
			return build(G.POWER, CityToolIds.Power.COAL, auxiliary)
	var road := origin + Vector2i(4, 0)
	if not road_at(road):
		return build(G.ROADS, 0, road, road + Vector2i(0, 3))
	for index: Variant in plan.streets:
		var p := point(int(index))
		var end := p + Vector2i(7, 3)
		if tile(end) < 0:
			continue
		var street := p + Vector2i(4, 0)
		if p.y == first.y and p.x != first.x and not road_at(street + Vector2i.UP):
			return build(G.ROADS, 0, street - Vector2i(0, 3), street + Vector2i(0, 3))
		for y in 4:
			if not road_at(street + Vector2i(0, y)):
				return build(G.ROADS, 0, street + Vector2i(0, y), street + Vector2i(0, 3))
		var length := 6 if plan.has("compact") else 8
		for x in length:
			var cable := p + Vector2i(x, 0)
			var id := city.buildings[tile(cable)]
			if not wire(id):
				return build(G.POWER, 0, p, p + Vector2i(length - 1, 0))
		var pump := p + Vector2i(0, 1)
		if city.buildings[tile(pump)] != B.WATER_PUMP:
			return build(G.WATER, CityToolIds.Water.PUMP, pump)
		if not city.is_piped(p.x + length - 1, p.y):
			var end_pipe := p + Vector2i(length - 1, 0)
			var trial := NetworkCommand.apply(CityState.copy_for_edit(city), G.WATER, 0, p, end_pipe, -1, 0)
			if trial.ok and trial.cost > 0:
				return build(G.WATER, 0, p, end_pipe)
			if not city.is_piped(p.x, p.y):
				return build(G.WATER, 0, p)
			# A station or a turn in an older subway can block a
			# crossing. Let the independent water search approach it.

		# Additional powered pumps form a continuous trunk. Dry cities with
		# low groundwater need more sources, particularly as density rises.
		var demand := developed + 16 + level * 3
		var capacity := maxi(1, city.document.misc_u32(Sc2MiscLayout.WATER_LEVEL) * 5 + 6)
		var pumps := city.document.misc_u32(Sc2MiscLayout.TILE_COUNTS + B.WATER_PUMP * 4)
		for dy in [2, 3]:
			var trunk := p + Vector2i(0, dy)
			if city.buildings[tile(trunk)] == B.WATER_PUMP:
				continue
			if developed >= 9 and (capacity * pumps < demand or watered * 10 < developed * (5 + level)) and city.funds() >= RESERVE[level] + 100 and clear_site(trunk, 1, 1):
				return build(G.WATER, CityToolIds.Water.PUMP, trunk)
			if p + Vector2i(0, 4) == origin or tile(p + Vector2i(0, 4)) in plan.streets:
				if not wire(city.buildings[tile(trunk)]):
					return build(G.POWER, 0, trunk)
				if not city.is_piped(trunk.x, trunk.y):
					return build(G.WATER, 0, trunk)
	if plan.has("blocks"):
		var fix := Districts.new(self).repair()
		if not fix.is_empty():
			return fix
	if plan.has("routes") and day >= int(plan.get("transit_check", 0)):
		var fix := Corridors.new(self).repair()
		if not fix.is_empty():
			return fix
		plan.transit_check = day + 30
	if developed >= 40 and (not plan.has("routes") or plan.routes.is_empty() or plan.routes.back()[Corridors.DONE]):
		if developed > 200 and (powered < developed or developed >= 600) and city.funds() >= 100:
			var bridge := Sites.new(self).reconnect()
			if not bridge.is_empty():
				return bridge
		# A town with separate valleys can overload its original grid
		# while the generators across the pass still have idle capacity.
		var split := plan.has("satellite") and plan.has("terrace") and powered * 100 < developed * 94
		if developed > 200 and powered * 100 < developed * 97 and city.funds() >= reserve() + (6000 if split else 20000):
			var local := Sites.new(self).restore(split)
			if not local.is_empty():
				return local
		var plant_order := Sites.new(self).supply()
		if not plant_order.is_empty():
			return plant_order
	if (developed >= 6 or plan.has("compact")) and city.funds() >= RESERVE[level] + 350:
		var water := reservoirs()
		if not water.is_empty():
			return water
	if not plan.has("compact") and developed > 15 and watered < developed and city.funds() >= RESERVE[level] + 250:
		var tower := origin + Vector2i(5, 2)
		if clear_site(tower, 2, 2):
			return build(G.WATER, CityToolIds.Water.TOWER, tower)
	if developed > 4 and powered * 4 < developed * 3:
		reason = "wait"
	return {}


# Only fresh water in the eight neighbouring squares gives a pump a
# rain-independent yield. Keep ponds off the roads and out of building lots.
func pump_yield(pump: Vector2i) -> int:
	if city.building_id(pump.x, pump.y) != B.WATER_PUMP or not city.is_powered(pump.x, pump.y):
		return 0
	var amount := 0
	for dx in range(-1, 2):
		for dy in range(-1, 2):
			var near := pump + Vector2i(dx, dy)
			if city.is_water(near.x, near.y) and not city.is_salt_water(near.x, near.y):
				amount += 10
	return amount


# A pond can change the bank of an adjacent lake. The host checks
# the whole edit, so an owned target alone is not enough in Shared.
func pond_allowed(p: Vector2i) -> bool:
	if not owner:
		return true
	if tile(p) == int(plan.get("skip_pond", -1)):
		return false
	var copy := CityState.copy_for_edit(city)
	var cells: Array[Vector2i] = [p]
	var preview := LandscapeCommand.apply_path(copy, G.LANDSCAPE, CityToolIds.Landscape.WATER, cells, SimRandom.new(1))
	if not preview.ok:
		return false
	for i in CoopWorld.changed_tiles(city.document, copy.document):
		if i != tile(p) and world.owners[i] != owner:
			return false
	return true


func reservoirs() -> Dictionary:
	var sites: Array[Vector2i] = []
	for index: Variant in plan.streets:
		var p := point(int(index))
		for y in range(1, 4):
			var pump := p + Vector2i(0, y)
			reliable_water += pump_yield(pump)
		for side in ([1, -1] if plan.has("compact") else [-1]):
			for y in [2, 1, 3]:
				var site := p + Vector2i(side, y)
				if clear_site(site, 1, 1) and tile(site) != plan.get("skip_pond", -1):
					sites.append(site)
	if reliable_water >= developed + 16 + 6 * level:
		return {}
	for site in sites:
		if owner != 0:
			var safe := true
			for dx in range(-1, 2):
				for dy in range(-1, 2):
					var q := site + Vector2i(dx, dy)
					if city.is_water(q.x, q.y) and world.owners[tile(q)] != owner:
						safe = false
			if not safe or not pond_allowed(site):
				continue
		var order := build(G.LANDSCAPE, CityToolIds.Landscape.WATER, site)
		if not order.is_empty():
			return order
	return {}


func feed_possible(p: Vector2i) -> bool:
	var i := tile(p)
	return i >= 0 and (city.underground[i] == 0 or city.is_piped(p.x, p.y))


func road_at(p: Vector2i) -> bool:
	var index := tile(p)
	if index < 0:
		return false
	var id := city.buildings[index]
	return (id >= B.FIRST_ROAD and id <= B.LAST_ROAD) or id in [B.ROAD_POWER_CROSSING_1, B.ROAD_POWER_CROSSING_2]


func wire(id: int) -> bool:
	return (id >= B.POWER_LINE_FIRST and id <= B.POWER_LINE_LAST) or id in [B.ROAD_POWER_CROSSING_1, B.ROAD_POWER_CROSSING_2]


func street_edge(index: int) -> Array[Vector2i]:
	return Corridors.Strip.new(plan.routes[index], city.map_size).outer_edge()


func develop() -> Dictionary:
	var total := zones.x + zones.y + zones.z
	var rush := behind and (goal == "population" or goal == "timed_score" and time_left >= 75)
	if plan.has("routes") and not plan.routes.is_empty() and not plan.routes.back()[Corridors.DONE]:
		return Corridors.new(self).construct()
	if total >= 18 and developed * 100 < total * (55 - level * 11):
		return {}
	if goal == "timed_score" and time_left <= 25 and total >= 36:
		return {}
	if plan.has("compact"):
		var hub := point(int(plan.get("satellite", plan.origin)))
		var east := hub + Vector2i(5, 0)
		if plan.has("satellite") and clear_site(east, 3, 3) and city.building_id(east.x, east.y + 3) == B.SUBWAY_STATION:
			return build(G.RESIDENTIAL, 1, east, east + Vector2i(2, 2))
		if clear_site(east, 3, 4):
			return build(G.RESIDENTIAL, int(level > 1), east, east + Vector2i(2, 3))
		if plan.has("satellite") and clear_site(east + Vector2i(0, 6), 3, 2) and city.building_id(east.x, east.y + 5) == B.SUBWAY_STATION:
			return build(G.INDUSTRIAL, 0, east + Vector2i(0, 6), east + Vector2i(2, 7))
		if clear_site(east + Vector2i(0, 5), 3, 3):
			return build(G.INDUSTRIAL, 0, east + Vector2i(0, 5), east + Vector2i(2, 7))
		var shops := hub + Vector2i(2, 5)
		if clear_site(shops, 2, 3):
			return build(G.COMMERCIAL, 0, shops, shops + Vector2i(1, 2))
		if plan.has("blocks") and not plan.blocks.is_empty() and plan.blocks.back()[Districts.FINISHED] and (developed >= 45 or plan.has("full")):
			var extension := {}
			if plan.has("route_scan") or plan.has("full") or plan.get("routes", []).size() < 5 + plan.blocks.size() / 8:
				var corridors := Corridors.new(self)
				if corridors.reserve_line():
					if city.funds() < reserve() + 3000:
						return {}
					return corridors.search(rush, true)
				extension = corridors.search(rush)
			if not extension.is_empty() or plan.has("route_scan"):
				return extension
		if level == 1 and day / 75 % 4 == 3:
			return {}
		return Districts.new(self).grow(rush)
	var service := service_needed()
	if service >= 0:
		var spare := origin + Vector2i(5, 1)
		if clear_site(spare, 3, 3):
			return build(G.SERVICES if service < 3 else G.EDUCATION, service % 3, spare + Vector2i.ONE)
	for index: Variant in plan.streets:
		var p := point(int(index))
		for side in [1, 5]:
			var lot := p + Vector2i(side, 1)
			if not clear_site(lot, 3, 3):
				continue
			if service >= 0:
				return build(G.SERVICES if service < 3 else G.EDUCATION, service % 3, lot + Vector2i.ONE)
			var group := zone_type(rush)
			var dense := total >= (4 - level) * 9 and (watered * 3 >= developed or rush or level == 3)
			return build(group, int(dense), lot, lot + Vector2i(2, 2))
	if level == 1 and day / 75 % 4 == 3:
		return {}
	return Districts.new(self).grow(rush)


func service_needed() -> int:
	if surplus < 100 or city.funds() < reserve() + 1000:
		return -1
	# A second department can consume the whole annual surplus of a
	# small land buyer. Keep earning enough for the next renewal even
	# after its annual funding, including simultaneous replacements.
	if owner and city.population() < 5000 and goal == "endless":
		var upkeep := ToolCatalog.tool(G.POWER, CityToolIds.Power.COAL).cost / 50
		if surplus < 100 + upkeep and city.funds() < reserve() + 5000:
			return -1
	var ids := [B.FIRE_STATION, B.POLICE_STATION, B.SCHOOL, B.HOSPITAL]
	for i in ids.size():
		var count := city.document.misc_u32(Sc2MiscLayout.TILE_COUNTS + int(ids[i]) * 4) / 9
		var required: int = (i + 1) * (1100 - 120 * level) + count * int([10000, 6000, 4000, 6500][i])
		if city.document.misc_u32(Sc2MiscLayout.NORMAL_POPULATION) >= required:
			return [1, 0, 3, 2][i]
	return -1


func zone_type(rush: bool) -> int:
	if zones.x == 0:
		return G.RESIDENTIAL
	if zones.z == 0:
		return G.INDUSTRIAL
	var demand := city.rci_demand()
	if zones.x < zones.y + zones.z or (rush and zones.x < zones.y + zones.z + level * 9):
		return G.RESIDENTIAL
	if zones.z > 650 and zones.y < zones.z * 2 and own.engine.industry_connections == 0 and Sites.new(self).tiles(B.CRANE) == 0 and Sites.new(self).tiles(B.RUNWAY) >= 5:
		return G.COMMERCIAL
	if zones.y == 0 or demand.y - zones.y * 5 > demand.z - zones.z * 5:
		return G.COMMERCIAL
	return G.INDUSTRIAL


func regional() -> Dictionary:
	if not world is RegionWorld or world.campaign == null:
		return {}
	var campaign: RegionCampaign = world.campaign
	if plan.has("switch_cell"):
		var id := int(plan.switch_cell)
		return {"kind": "region_switch", "cell": [id / campaign.edge, id % campaign.edge]}
	if plan.has("quote_cell"):
		var id := int(plan.quote_cell)
		return {"kind": "region_buy", "cell": [id / campaign.edge, id % campaign.edge],
			"quote_revision": int(plan.get("quote_revision", -1))}
	if not plan.has("full") or goal == "wealth" or day < int(plan.get("review", 0)):
		return {}
	var cost := RegionRules.ANNUAL_ADMINISTRATION * campaign.own_count(actor)
	if city.population() < 500 or city.funds() < reserve() + 6000 + cost * 3:
		return {}
	plan.review = day + CityCalendar.DAYS_PER_YEAR
	for n in campaign.edge * campaign.edge:
		var id := (n + int(plan.get("area", 0))) % (campaign.edge * campaign.edge)
		var cell := Vector2i(id / campaign.edge, id % campaign.edge)
		if campaign.available_to(actor, cell):
			plan.area = id + 1
			return {"kind": "region_offer", "cell": [cell.x, cell.y]}
	return {}


# A single click exits south. At the end of a quay the native road tool
# may therefore ask for a bridge beyond the intended dry tile. Drag back
# onto an existing street instead, without changing the shoreline.
func coastal_end(p: Vector2i) -> Vector2i:
	if tile(p) < 0 or tile(p + Vector2i.DOWN) < 0 or not city.is_water(p.x, p.y + 1):
		return p
	var preview := NetworkCommand.apply(CityState.copy_for_edit(city), G.ROADS, 0, p, p, -1, 0)
	if not preview.bridge_selection_required:
		return p
	for axis: Vector2i in [Vector2i.UP, Vector2i.LEFT, Vector2i.RIGHT]:
		var q := p + axis
		if not road_at(q) or (owner != 0 and world.owners[tile(q)] != owner):
			continue
		var copy := CityState.copy_for_edit(city)
		var trial := NetworkCommand.apply(copy, G.ROADS, 0, p, q, -1, 0)
		if trial.ok and not trial.bridge_built and not trial.stopped_early and trial.cost > 0 and p in trial.dry_points:
			return q
	return Vector2i(-1, -1)


func build(group: int, tool: int, start: Vector2i, finish := Vector2i(-1, -1)) -> Dictionary:
	if finish.x < 0:
		finish = start
	if group == G.ROADS and tool == CityToolIds.Roads.ROAD and start == finish:
		finish = coastal_end(start)
		if finish.x < 0:
			return {}
	var catalog := ToolCatalog.tool(group, tool)
	if catalog == null or not ToolAvailability.is_available(city, group, tool):
		return {}
	var cost := catalog.cost * (absi(finish.x - start.x) + 1) * (absi(finish.y - start.y) + 1)
	if owner != 0:
		var size := maxi(1, catalog.area)
		var site := BuildingSites.footprint(start, size)
		var corner := site.position if size > 2 else start.min(finish)
		var extent := site.size if size > 1 else start.max(finish) - corner + Vector2i.ONE
		if not acquire(corner, extent, cost):
			return {}
		if not purchase.is_empty():
			return purchase
	if cost > city.funds() and group != G.DISPATCH:
		return {}
	return {"kind": "build", "group": group, "tool": tool, "start": [start.x, start.y],
		"finish": [finish.x, finish.y], "path": [], "dragged": start != finish, "connection": 0}


static func trend(series: PackedInt64Array) -> int:
	if series.size() != Sc2GraphLayout.DECADE_COUNT:
		return 0
	var change := 0
	for years in [1, 5, 10]:
		var total := 0
		for i in 2 * years:
			total += series[i]
		change += series[0] - total / (2 * int(years))
	return change


func complete(command: Dictionary, result: Dictionary) -> void:
	if not result.ok:
		plan.erase("spur")
		plan.erase("tip")
		if plan.has("outpost"):
			Frontier.new(self).cancel()
		if plan.has("rebuild"):
			plan.rebuild_due = day
		if command.get("group") == G.POWER and command.get("tool", 0) >= 2:
			plan.site_scan = (int(plan.get("site_scan", 0)) + Sites.SLICE) % city.buildings.size()
			plan.declined_site = tile(Vector2i(command.start[0], command.start[1]))
			plan.reassess = day + 3000
		if command.kind == "decision" and command.get("accept") == true:
			plan.decline = 1
			plan.next = day
			return
		if command.get("group") == G.BULLDOZER and not plan.has("rebuild") and plan.has("routes") and not plan.routes.is_empty() and not plan.routes.back()[Corridors.DONE]:
			plan.routes.pop_back()
		if command.get("group") == G.BULLDOZER and plan.has("survey"):
			plan.erase("terrace")
		if command.get("group") == G.LANDSCAPE:
			plan.skip_pond = tile(Vector2i(command.start[0], command.start[1]))
		plan.erase("quote_cell")
		var signature := hash([command.kind, command.get("start"), command.get("group"), command.get("tool")]) & 0x7fffffff
		var failures := int(plan.get("failures", 0)) + 1 if plan.get("failure") == signature else 1
		plan.failure = signature
		plan.failures = mini(failures, 6)
		plan.next = day + 50 * int(plan.failures)
		return
	if plan.has("rebuild") and command.get("group") in [G.REWARDS, G.SERVICES, G.EDUCATION, G.RECREATION, G.ROADS, G.INDUSTRIAL, G.RESIDENTIAL, G.COMMERCIAL]:
		if command.group == G.REWARDS and command.tool in [5, 6, 7, 8]:
			plan.reused = int(plan.get("reused", 0)) + 1
			plan.erase("dense_kind")
			plan.erase("group_retry")
			plan.erase("lot_tries")
		plan.erase("rebuild")
		plan.erase("retired_tower")
		plan.erase("site_scan")
		plan.erase("site_buy")
		plan.renew_due = day + 75
		plan.erase("survey_due")
	if command.kind == "sign":
		plan.marker = 1
	if command.kind == "build" and command.group == G.LANDSCAPE and command.tool in [CityToolIds.Landscape.FOREST, CityToolIds.Landscape.TREES]:
		plan.groves = int(plan.get("groves", 0)) + 1
	if command.kind == "mayor_poll":
		plan.poll = day / CityCalendar.DAYS_PER_YEAR
		plan.approval = own.engine.mayor_approval
		plan.support = (int(plan.get("support", 100 * int(plan.approval))) * 9 + int(plan.approval) * 100) / 10
		if day >= 3000:
			var crime := city.graph_series(7)
			var pollution := city.graph_series(5)
			if crime and pollution:
				# Half-year samples, most recent first. Require several
				# horizons so one seasonal reading cannot drive capital works.
				plan.safety_trend = trend(crime.decade)
				plan.smoke_trend = trend(pollution.decade)
		plan.next = day
	if command.kind == "build" and command.group == G.BULLDOZER and not plan.has("origin") and plan.has("terrace"):
		plan.erase("survey")
		plan.origin = plan.terrace
		plan.streets = [int(plan.origin) + 4]
	if command.kind == "build" and command.group == G.POWER and developed > 0:
		plan.verify = day + 15
	if command.kind == "region_offer":
		var campaign: RegionCampaign = world.campaign
		var offer: Dictionary = result.region_offer
		var count := campaign.own_count(actor)
		var check := RegionRules.purchase_check(campaign.own_funds(actor), campaign.own_debt(actor),
			campaign.commitments(actor), offer.price, count)
		var threshold: int = reserve() + 6000 + 2 * count * RegionRules.ANNUAL_ADMINISTRATION
		if check.ok and check.available - check.required >= threshold and offer.flat >= 256:
			plan.quote_cell = int(plan.area) - 1
			plan.quote_revision = offer.quote_revision
	elif command.kind == "region_buy":
		plan.switch_cell = plan.quote_cell
		plan.erase("quote_cell")
	elif command.kind == "region_switch":
		plan.clear()
