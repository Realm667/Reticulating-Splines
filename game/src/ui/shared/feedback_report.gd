class_name FeedbackReport
extends RefCounted
## Report data is assembled from an explicit list of fields. Attachments are opt-in.

const ENDPOINT := "https://rs.realm667.com/feedback/api/v1/reports"
const MAX_PNG_BYTES := 512000
const DRAFT_MAX_BYTES := 800000
const FIELD_LIMITS := {"title": 400, "body": 8000, "steps": 4000, "expected": 2000}
const NEW_TOKEN_SIZE := 16


static func read_draft(path: String) -> Dictionary:
	for candidate in [path, path + ".bak"]:
		var file := FileAccess.open(candidate, FileAccess.READ)
		if file == null or file.get_length() > DRAFT_MAX_BYTES:
			continue
		var json := JSON.new()
		if json.parse(file.get_as_text()) == OK and json.data is Dictionary:
			return json.data
	return {}


static func save_draft(path: String, data: Dictionary) -> bool:
	if not CloudQueue.atomic_bytes(path, JSON.stringify(data).to_utf8_buffer()):
		return false
	if FileAccess.file_exists(path + ".bak"):
		DirAccess.remove_absolute(path + ".bak")
	return true


static func request_token(data: Dictionary, previous: Dictionary) -> String:
	var fingerprint := checksum(data)
	var old: String = str(previous.get("token", ""))
	if previous.get("fingerprint") == fingerprint and old.length() == 32 and old.is_valid_hex_number(false):
		return old
	return Crypto.new().generate_random_bytes(NEW_TOKEN_SIZE).hex_encode()


static func checksum(data: Dictionary) -> String:
	return JSON.stringify(data, "", true).sha256_text()


static func short_value(value: String, length: int) -> String:
	return value.replace("\r", " ").replace("\n", " ").strip_edges().left(length)


static func diagnostics(app: CityApplication) -> String:
	var city_renderer := ""
	var cache := app.render_caches.region_cache
	if cache != null and app.document_state.city != null:
		city_renderer = "GPU" if cache.gpu_enabled else "CPU"
	var fields := [
		["OS", OS.get_version()],
		["GPU", RenderingServer.get_video_adapter_name()],
		["Backend", RenderingServer.get_current_rendering_driver_name()],
		["Rendering method", RenderingServer.get_current_rendering_method()],
		["City renderer", city_renderer],
	]
	if app.asset_state.asset_source != null:
		fields.append(["Graphics pack", app.asset_state.asset_source.graphics_name])
	var result := PackedStringArray()
	for field: Array in fields:
		var value := short_value(str(field[1]), 46)
		if not value.is_empty() and not ("/" in value or "\\" in value or "@" in value):
			result.append("%s: %s" % [field[0], value])
	return "\n".join(result)


static func log_excerpt(entries: Array[ConsoleLog.Entry]) -> String:
	var blocked := RegEx.create_from_string("(?i)[/\\\\@]|\\b(?:password|passwd|token|secret|cookie|bearer|authorization|api.?key)\\b|\\b[\\da-f]{20,}\\b|\\b\\d{1,3}(?:\\.\\d{1,3}){3}\\b")
	var result := PackedStringArray()
	for index in range(entries.size() - 1, -1, -1):
		var entry := entries[index]
		if entry.level not in [ConsoleLog.Level.WARNING, ConsoleLog.Level.ERROR, ConsoleLog.Level.ERROR_OUTPUT]:
			continue
		for source: String in entry.text.split("\n"):
			var line := source.strip_edges()
			if line.is_empty() or blocked.search(line) != null:
				continue
			result.append(line.left(80))
			if result.size() == 12:
				break
		if result.size() == 12:
			break
	result.reverse()
	return "\n".join(result)


static func screenshot_png(capture: Image) -> PackedByteArray:
	if capture == null or capture.is_empty():
		return PackedByteArray()
	var image := capture.duplicate() as Image
	if image.is_compressed() and image.decompress() != OK:
		return PackedByteArray()
	image.convert(Image.FORMAT_RGB8)
	var extent := Vector2(image.get_size())
	var scale := minf(1.0, 1200.0 / maxf(extent.x, extent.y))
	while extent.x * scale >= 100.0 and extent.y * scale >= 70.0:
		var size := Vector2i(extent * scale)
		if size != image.get_size():
			image.resize(size.x, size.y, Image.INTERPOLATE_LANCZOS)
		var bytes := image.save_png_to_buffer()
		if not bytes.is_empty() and bytes.size() <= MAX_PNG_BYTES:
			return bytes
		scale *= 0.75
	return PackedByteArray()
