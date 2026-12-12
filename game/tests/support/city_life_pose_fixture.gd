extends RefCounted
## Feed the same reference dictionaries to native compatibility and typed GPU tests.


static func convert(entries: Array[Dictionary], canvas: CityLifeCanvas = null) -> Array[CityLifeGpu.Pose]:
	var poses: Array[CityLifeGpu.Pose] = []
	for entry in entries:
		var pose := CityLifeGpu.Pose.new()
		pose.figure = entry.figure
		var tile := pose.figure.tile
		pose.lane = Vector3i(tile.x, tile.y, pose.figure.enter % 2)
		pose.sprite = entry.sprite
		pose.origin = entry.origin
		pose.opacity = entry.opacity
		pose.shear = entry.get("shear", 0.0)
		pose.occluders = entry.get("occluders", [])
		if canvas != null and not pose.occluders.is_empty():
			pose.mask_origin = canvas._occluder_bounds[pose.lane].position - Vector2i(32, 32)
		poses.append(pose)
	return poses
