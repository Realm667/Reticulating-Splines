class_name CityAchievementProfile
extends RefCounted
## Device profile for achievements already reached in a played city.

const SECTION := "achievements"

var _path: String
var _records := ConfigFile.new()
var _known_keys: PackedStringArray
var _writable := true
var _dirty := false


func _init(path: String) -> void:
	_path = path
	_known_keys = PackedStringArray(CityAchievementLedger.IDS)
	_known_keys.remove_at(0)
	for stage in CityAchievementLedger.POPULATION_GOALS.size():
		_known_keys.append(key_for("growth", stage))
	var result := _records.load(_path)
	if result != OK:
		_records.clear()
		var backup := _records.load(_path + ".bak")
		_writable = backup == OK or (result == ERR_FILE_NOT_FOUND and backup == ERR_FILE_NOT_FOUND)
		if backup != OK:
			_records.clear()


static func key_for(id: String, stage := -1) -> String:
	return "growth_%d" % stage if id == "growth" else id


func first_city(key: String) -> String:
	return str(_record(key).get("name", ""))


func earned(key: String) -> bool:
	return not _record(key).is_empty()


func earned_elsewhere(key: String, city_key: String) -> bool:
	var record := _record(key)
	return not record.is_empty() and (record.city != city_key or record.get("other_city") == true)


func record_city(ledger: CityAchievementLedger, city_name: String) -> void:
	if not ledger.writable or ledger.city_key.is_empty():
		return
	var changed := false
	for id: String in ledger.earned:
		changed = _record_city(id, ledger.city_key, city_name) or changed
	for stage in ledger.growth_days.size():
		changed = _record_city(key_for("growth", stage), ledger.city_key, city_name) or changed
	_dirty = changed or _dirty
	_save()


func record_scenario(key: String) -> int:
	if not CityAchievementLedger.valid_city_key(key):
		return 0
	var wins := _records.get_section_keys("scenarios") if _records.has_section("scenarios") else PackedStringArray()
	if key not in wins and wins.size() < 128:
		_records.set_value("scenarios", key, true)
		wins.append(key)
		_dirty = true
	_save()
	return wins.size()


func _save() -> void:
	if _dirty and _writable:
		if DirAccess.make_dir_recursive_absolute(_path.get_base_dir()) != OK \
				or not CloudQueue.atomic_bytes(_path, _records.encode_to_text().to_utf8_buffer()):
			push_warning("Could not write the city achievements profile.")
		else:
			_dirty = false


func _record(key: String) -> Dictionary:
	var value: Variant = _records.get_value(SECTION, key, {})
	if not value is Dictionary or not CityAchievementLedger.valid_city_key(value.get("city")) \
			or not value.get("name") is String:
		return {}
	return value


func _record_city(key: String, city_key: String, city_name: String) -> bool:
	if key not in _known_keys:
		return false
	var record := _record(key)
	if record.is_empty():
		_records.set_value(SECTION, key, {"city": city_key, "name": city_name.replace("\n", " ").strip_edges().left(128)})
		return true
	if record.city != city_key and record.get("other_city") != true:
		record.other_city = true
		_records.set_value(SECTION, key, record)
		return true
	return false
