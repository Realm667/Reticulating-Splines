class_name CityQueryDialog
extends ColorRect

signal close_requested(commit_rename: bool)
signal upgrade_requested
signal action_requested
signal growth_requested

const NeighborhoodPreview = preload("res://src/ui/tools/query_neighborhood_preview.gd")

var title_label: Label
var name_input: LineEdit
var tabs: TabContainer
var summary_rows: VBoxContainer
var details_grid: Tree
var things_grid: Tree
var neighborhood_view: NeighborhoodPreview
var _image_frame: PanelContainer
var rename_button: Button
var action_button: Button
var ok_button: Button
var growth_button: Button
var upgrade_button: Button


func _ready() -> void:
	hide()
	var title_bar: DialogTitleBar = $Center/QueryDialog/Content/TitleBar
	title_label = title_bar.title_label
	title_label.text = "Query"
	title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_image_frame = $Center/QueryDialog/Content/Body/ImageFrame
	title_bar.close_requested.connect(func() -> void:
		close_requested.emit(false))
	name_input = get_node("Center/QueryDialog/Content/Body/Text/NameInput")
	tabs = get_node("Center/QueryDialog/Content/Body/Text/Tabs")
	summary_rows = get_node("Center/QueryDialog/Content/Body/Text/Tabs/Overview/Summary/Rows")
	details_grid = get_node("Center/QueryDialog/Content/Body/Text/Tabs/Technical details")
	things_grid = get_node("Center/QueryDialog/Content/Body/Text/Tabs/Object details")
	neighborhood_view = get_node("Center/QueryDialog/Content/Body/ImageFrame/Column/Preview")
	rename_button = get_node("Center/QueryDialog/Content/Buttons/Rename")
	action_button = get_node("Center/QueryDialog/Content/Buttons/Action")
	ok_button = get_node("Center/QueryDialog/Content/Buttons/OK")
	growth_button = Button.new()
	growth_button.text = "What needs attention here?"
	growth_button.pressed.connect(growth_requested.emit)
	ok_button.get_parent().add_child(growth_button)
	ok_button.get_parent().move_child(growth_button, 0)
	upgrade_button = Button.new()
	upgrade_button.text = "Upgrade building"
	upgrade_button.pressed.connect(upgrade_requested.emit)
	ok_button.get_parent().add_child(upgrade_button)
	ok_button.get_parent().move_child(upgrade_button, 0)
	upgrade_button.hide()
	resized.connect(_fit)
	rename_button.pressed.connect(_enable_rename)
	action_button.pressed.connect(action_requested.emit)
	ok_button.pressed.connect(func() -> void:
		close_requested.emit(true))

	for grid in [details_grid, things_grid]:
		for index in 4:
			grid.set_column_title(index, ["Field", "Decimal", "Text", "Hex"][index])
			grid.set_column_custom_minimum_width(index, [150, 70, 160, 80][index])
			grid.set_column_expand(index, index == 2)


func show_query(
	query_title: String,
	initial_name: String,
	is_specific: bool,
	details_text: String,
	action_text: String,
	info: QueryResult = null,
	neighborhood_texture: Texture2D = null,
	animation_palette: Sc2Palette = null,
	animation_ticks: int = 0,
	selection_texture: Texture2D = null,
) -> void:
	title_label.text = tr("Query — %s") % (query_title if is_specific else tr(query_title))
	title_label.tooltip_text = title_label.text
	name_input.visible = is_specific
	name_input.text = initial_name if is_specific else ""
	name_input.editable = false
	rename_button.visible = is_specific
	action_button.visible = not action_text.is_empty()
	action_button.text = action_text
	growth_button.visible = info != null and info.zone_id >= 1 and info.zone_id <= 6
	if growth_button.visible:
		growth_button.text = "Why is this zone not developing?" if info.tile_id < BuildingTileIds.DEVELOPED_FIRST else "What needs attention here?"
	_populate_summary(details_text, info)
	_populate_details(info)
	tabs.current_tab = 0
	neighborhood_view.configure_animation(animation_palette, animation_ticks)
	neighborhood_view.zoom = QueryNeighborhood.zoom_for_tile(info.tile_id if info != null else 0)
	neighborhood_view.fit_width = 0.0
	if info != null and info.tile_id >= 256 and info.tile_id < 256 + ExpandedRules.NAMES.size():
		var kind := info.tile_id - 256
		neighborhood_view.fit_width = 320.0 if kind == ExpandedRules.MALL else ExpandedRules.AREAS[kind] * 32.0
	neighborhood_view.texture = neighborhood_texture
	neighborhood_view.selection_texture = selection_texture
	neighborhood_view.visible = neighborhood_texture != null
	show()
	_fit()
	ok_button.grab_focus()


func _fit() -> void:
	var panel: PanelContainer = $Center/QueryDialog
	var body: HBoxContainer = $Center/QueryDialog/Content/Body
	# Narrow layouts scroll the preview with the overview, never the actions.
	var compact := size.x < 860 or size.y < 360
	var parent := summary_rows.get_parent() if compact else body
	if _image_frame.get_parent() != parent:
		_image_frame.reparent(parent, false)
	_image_frame.visible = not compact or neighborhood_view.visible
	panel.custom_minimum_size = Vector2(minf(860, size.x - 16), minf(600, size.y - 24))
	panel.reset_size()


func rename_is_enabled() -> bool:
	return name_input.editable


func facility_name() -> String:
	return name_input.text


func close_query() -> void:
	hide()
	neighborhood_view.configure_animation(null, 0)
	neighborhood_view.texture = null
	neighborhood_view.selection_texture = null


func _populate_summary(details: String, info: QueryResult) -> void:
	for child in summary_rows.get_children():
		summary_rows.remove_child(child)
		child.queue_free()

	var lines := details.split("\n")

	if info != null and info.point.x >= 0:
		var point: Vector2i = info.point
		lines.insert(1, "Location: X: %d, Y: %d, Z: %d" % [point.x, point.y, int(info.altitude_raw) & 0x1f])

	for index in range(1, lines.size()):
		var line := lines[index].strip_edges()

		if line.begins_with("Running at ") and line.ends_with("% of Capacity"):
			line = "Capacity: " + line.trim_prefix("Running at ").trim_suffix(" of Capacity")

		if line == "Advanced tile data":
			break

		if line.is_empty() or ((info != null and info.point.x >= 0) and line.begins_with("Tile: ")):
			continue

		var card := PanelContainer.new()
		summary_rows.add_child(card)
		var split := line.find(":")

		if split > 0:
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", 14)
			card.add_child(row)
			var label := Label.new()
			label.text = tr(line.left(split))
			label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			label.custom_minimum_size.x = 145
			label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.add_child(label)
			var value := _summary_label(line.substr(split + 1).strip_edges())
			value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			value.size_flags_stretch_ratio = 0.85
			row.add_child(value)
		else:
			card.add_child(_summary_label(line))


func _populate_details(info: QueryResult) -> void:
	_populate_grid(details_grid, QueryPresentation.advanced_rows(info))
	var objects := QueryPresentation.thing_rows(info)
	_populate_grid(things_grid, objects)
	tabs.set_tab_hidden(things_grid.get_index(), objects.is_empty())


func _populate_grid(grid: Tree, rows: Array[PackedStringArray]) -> void:
	grid.clear()
	var root := grid.create_item()

	for row in rows:
		var item := grid.create_item(root)

		for column in 4:
			item.set_text(column, row[column])
			item.set_tooltip_text(column, row[column])


func _summary_label(value: String) -> Label:
	var label := Label.new()
	label.text = tr(value)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	return label


func _enable_rename() -> void:
	name_input.editable = true
	name_input.grab_focus()
	name_input.select_all()


# SC2 and SCN names are shorter than SC2X version 4 names. See Sc2File.name_limit.
func set_max_length(value: int) -> void:
	name_input.max_length = value
