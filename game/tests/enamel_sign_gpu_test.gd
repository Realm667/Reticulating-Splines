extends "res://tests/support/scene_test_case.gd"


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var map := CityMapControl.new()
	root.add_child(map)
	var entries: Array[CityMapSigns.Entry] = []
	for label in ["Yestonia 7", "München – 서울", "A long connection name", "Yestonia 7"]:
		var entry := CityMapSigns.Entry.new()
		entry.label = label
		entries.append(entry)
	var atlas := map.signs.atlas
	var original_size := Vector2i.ZERO
	for density in [1, 2, 1]:
		map.signs.set_high_resolution(density == 2)
		atlas.prepare(map, entries, 2, density, map.signs._get_sign_font())
		for frame in 3:
			await RenderingServer.frame_post_draw
		assert(atlas.slots.size() == 3, "Repeated labels share one rasterized sign")
		var slot: CitySignAtlas.Slot = atlas.slots["Yestonia 7"]
		var pixels := atlas.pages[slot.page].get_texture().get_image().get_region(slot.region)
		assert(not pixels.is_invisible(), "The complete sign must reach the GPU atlas")
		if density == 1:
			original_size = pixels.get_size()
		else:
			assert(pixels.get_size() == original_size * 2, "HD increases density without changing placement")
		for y in pixels.get_height():
			for x in pixels.get_width():
				var color := pixels.get_pixel(x, y)
				if x == 0 or y == 0 or x == pixels.get_width() - 1 or y == pixels.get_height() - 1:
					assert(color.a == 0.0, "The sheared board and post must not touch the cell boundary")
				if density == 1:
					assert(color.a == 0.0 or color.a == 1.0, "SC2000 signs retain a hard pixel grid")
				assert(color.r < 0.8 or color.a == 0.0, "Lettering must not be baked into the pixelated board")
		var count := atlas.build_count
		var page := atlas.pages[0]
		atlas.prepare(map, entries, 2, density, map.signs._get_sign_font())
		assert(atlas.build_count == count and atlas.pages[0] == page, "Scrolling reuses rendered pages")
		page.get_child(0).modulate = Color.RED
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		assert(page.get_texture().get_image().get_region(slot.region).get_data() == pixels.get_data(),
			"Prepared pages must not render again every frame")
		var text_view := SubViewport.new()
		text_view.size = Vector2i(600, 400)
		text_view.transparent_bg = true
		text_view.render_target_update_mode = SubViewport.UPDATE_ONCE
		root.add_child(text_view)
		var text := Lettering.new()
		text.signs = map.signs
		text.entry = entries[0]
		text.slot = slot
		text_view.add_child(text)
		for frame in 3:
			await RenderingServer.frame_post_draw
		var lettering := text_view.get_texture().get_image()
		var smooth_pixels := 0
		for y in lettering.get_height():
			for x in lettering.get_width():
				var alpha := lettering.get_pixel(x, y).a
				if alpha > 0.01 and alpha < 0.99:
					smooth_pixels += 1
		assert(smooth_pixels > 100, "Both packs draw smooth screen-resolution text separately from the board")
		text_view.queue_free()
	entries[0].label = "Edited name"
	atlas.prepare(map, entries, 2, 1, map.signs._get_sign_font())
	assert(atlas.slots.has("Edited name"), "Editing text refreshes its cached artwork")
	atlas.prepare(map, [], 2, 1, map.signs._get_sign_font())
	assert(atlas.pages.is_empty() and atlas.slots.is_empty(), "A city without signs releases atlas pages")
	await _check_player_callouts()
	map.queue_free()
	await process_frame
	print("PASS: enamel boards retain bounds and GPU pages; lettering uses independent screen resolution")
	quit()


class Lettering extends Node2D:
	var signs: CityMapSigns
	var entry: CityMapSigns.Entry
	var slot: CitySignAtlas.Slot


	func _draw() -> void:
		signs.draw_text(self, entry, slot, Vector2(200, 350), 4.0, 2)


func _check_player_callouts() -> void:
	var view := SubViewport.new()
	view.size = Vector2i(320, 180)
	view.transparent_bg = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var sample := PlayerLabel.new()
	view.add_child(sample)
	var reference_image := PackedByteArray()
	var fade_image := PackedByteArray()
	var previous_alpha := 0.0
	for zoom in [0.00625, 0.0125, 0.025, 0.05, 0.1, 0.175, 0.25, 0.5, 1.0, 2.0, 3.0, 4.0]:
		sample.zoom = zoom
		for anchor in [Vector2(2, 2), Vector2(318, 178), Vector2(128, 104)]:
			sample.anchor = anchor
			sample.queue_redraw()
			await process_frame
			await RenderingServer.frame_post_draw
			var image := view.get_texture().get_image()
			var bounds := image.get_used_rect()
			if zoom <= 0.1:
				assert(not bounds.has_area(), "Hidden signs leave no panel, text or leader")
				continue
			var layout := sample.callout.paragraph
			var last_line := layout.get_line_count() - 1
			assert(last_line > 0 and layout.get_line_range(last_line).y == sample.label.length(),
				"The complete unbroken name is shaped at every zoom")
			assert(bounds.size.x > 65 and bounds.size.y > 10, "The callout must reach the GPU")
			assert(bounds.grow(3).has_point(Vector2i(anchor)), "The leader must reach the tile center")
			if anchor == Vector2(128, 104):
				if zoom in [0.175, 0.25]:
					var alpha := sample.callout.panel_style.bg_color.a
					assert(alpha > previous_alpha and is_equal_approx(alpha, 0.5 if zoom == 0.175 else 1.0))
					previous_alpha = alpha
					if zoom == 0.175:
						fade_image = image.get_data()
				if zoom == 1.0:
					reference_image = image.get_data()
				elif zoom > 1.0:
					assert(image.get_data() == reference_image, "Zooming closer keeps the 100% artwork")
	assert(CityMapSigns.Callout.display_factor(0.25) == 0.5)
	assert(CityMapSigns.Callout.display_factor(0.5) == 0.75)
	sample.zoom = 0.175
	sample.queue_redraw()
	await process_frame
	await RenderingServer.frame_post_draw
	assert(view.get_texture().get_image().get_data() == fade_image, "The same zoom renders identically in both directions")
	sample.zoom = 1.0
	sample.callout = CityMapSigns.Callout.new()
	sample.callout.is_connection = true
	sample.queue_redraw()
	await process_frame
	await RenderingServer.frame_post_draw
	var connection_image := view.get_texture().get_image()
	assert(connection_image.get_data() != reference_image, "The connection stripe distinguishes otherwise identical signs")
	view.queue_free()


class PlayerLabel extends Node2D:
	var callout := CityMapSigns.Callout.new()
	var label := "W".repeat(64)
	var anchor := Vector2(128, 104)
	var zoom := 1.0

	func _draw() -> void:
		callout.draw(self, label, anchor, Rect2(0, 0, 320, 180), zoom)
