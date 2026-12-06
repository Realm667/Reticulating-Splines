class_name GraphicsSourceLoad
extends RefCounted
## Decode a private source on a worker. Only the main thread publishes assets.

var thread := Thread.new()
var _mutex := Mutex.new()
var _fraction := 0.0
var startup_selection := PackedStringArray()


static func select_startup(mode: String, folder: String) -> PackedStringArray:
	var override_folder := OS.get_environment("OPENSC2K_GRAPHICS_PACK")
	if not override_folder.is_empty():
		return PackedStringArray(["folder", override_folder])
	var override_mode := OS.get_environment("OPENSC2K_ASSET_SOURCE")
	return PackedStringArray([mode if override_mode.is_empty() else override_mode, folder])


func start_startup(mode: String, folder: String) -> Error:
	startup_selection = select_startup(mode, folder)
	return start(DataPack.default_folder(), startup_selection[0], startup_selection[1])


func start(reference: String, mode: String, folder: String) -> Error:
	return thread.start(func() -> GameAssetSource:
		return GameAssetSource.load_source(reference, mode, folder, "", _report))


func _report(value: float) -> void:
	_mutex.lock()
	_fraction = value
	_mutex.unlock()


func fraction() -> float:
	_mutex.lock()
	var value := _fraction
	_mutex.unlock()
	return value


func finish() -> GameAssetSource:
	return thread.wait_to_finish() as GameAssetSource
