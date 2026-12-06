extends RefCounted

const CELL_SHIFT := 7
var cells := {}
var count := 0

static func _cell(point: Vector2i) -> Vector2i:
	return Vector2i(point.x >> CELL_SHIFT, point.y >> CELL_SHIFT)

func track(key: Vector3i, area: Rect2i, adding: bool) -> void:
	var first := _cell(area.position)
	var last := _cell(area.end - Vector2i.ONE)
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			var cell := Vector2i(x, y)
			if adding:
				if not cells.has(cell):
					cells[cell] = {}
				cells[cell][key] = true
			elif cells.has(cell):
				cells[cell].erase(key)
				if cells[cell].is_empty():
					cells.erase(cell)
	count += 1 if adding else -1

func intersecting(bounds: Dictionary, changes: Array[Rect2i]) -> Dictionary:
	if count != bounds.size():
		cells.clear()
		count = 0
		for key: Vector3i in bounds:
			track(key, bounds[key], true)
	var hits := {}
	for area in changes:
		if not area.has_area():
			continue
		var first := _cell(area.position)
		var last := _cell(area.end - Vector2i.ONE)
		var span := last - first + Vector2i.ONE
		if span.x * span.y >= cells.size():
			for key in bounds:
				if area.intersects(bounds[key]):
					hits[key] = true
			continue
		for y in range(first.y, last.y + 1):
			for x in range(first.x, last.x + 1):
				var cell := Vector2i(x, y)
				if cells.has(cell):
					for key in cells[cell]:
						if not hits.has(key) and area.intersects(bounds[key]):
							hits[key] = true
	return hits
