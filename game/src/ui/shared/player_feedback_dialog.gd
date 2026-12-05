class_name PlayerFeedbackDialog
extends QolDialog

const ERROR_STYLE := &"ErrorLabel"

var app: CityApplication
var endpoint := FeedbackReport.ENDPOINT
var draft_path := ""
var draft := {}
var payload := {}
var screenshot := PackedByteArray()
var diagnostics := ""
var logs := ""
var sending := false
var capturing := false
var type_tabs: TabBar
var title_input: LineEdit
var body_input: TextEdit
var body_caption: Label
var steps_input: TextEdit
var expected_input: TextEdit
var bug_options: VBoxContainer
var diagnostics_input: CheckBox
var logs_input: CheckBox
var add_image: Button
var remove_image: Button
var scroll: ScrollContainer
var form: VBoxContainer
var review: VBoxContainer
var review_text: Label
var screenshot_view: TextureRect
var status: Label
var back_button: Button
var preview_button: Button
var send_button: Button
var close_button: Button
var draft_timer: Timer
var request: HTTPRequest


func _ready() -> void:
	title = "Feedback"
	wrap_controls = false
	min_size = Vector2i(320, 300)
	# The form scrolls on small screens. Actions stay in view.
	scroll = ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)
	form = VBoxContainer.new()
	form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var content := VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(content)
	content.add_child(form)
	type_tabs = TabBar.new()
	type_tabs.add_tab("Report a bug")
	type_tabs.add_tab("Suggest a feature")
	type_tabs.tab_changed.connect(_refresh_type)
	form.add_child(type_tabs)
	_caption(form, "Short title")
	title_input = LineEdit.new()
	title_input.max_length = 100
	title_input.accessibility_name = "Short title"
	form.add_child(title_input)
	body_caption = _caption(form, "What happened?")
	body_input = _text_field(form, "What happened?", 110)
	bug_options = VBoxContainer.new()
	form.add_child(bug_options)
	_caption(bug_options, "Steps to reproduce (optional)")
	steps_input = _text_field(bug_options, "Steps to reproduce (optional)", 64)
	_caption(bug_options, "Expected result (optional)")
	expected_input = _text_field(bug_options, "Expected result (optional)", 64)
	diagnostics_input = _checkbox("Include graphics diagnostics")
	logs_input = _checkbox("Include a log excerpt")
	var attachments := HFlowContainer.new()
	bug_options.add_child(attachments)
	add_image = button(attachments, "Capture screenshot", _capture_screenshot)
	remove_image = button(attachments, "Remove screenshot", _remove_screenshot)

	review = VBoxContainer.new()
	review.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_child(review)
	var review_heading := Label.new()
	review_heading.text = "Review your submission"
	review_heading.add_theme_font_size_override("font_size", 20)
	review.add_child(review_heading)
	var private_notice := _caption(review, "Only the Reticulating Splines team can see this submission.")
	private_notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	private_notice.theme_type_variation = &"HelpLabel"
	review_text = Label.new()
	review_text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	review_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	review_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	review.add_child(review_text)
	screenshot_view = TextureRect.new()
	screenshot_view.custom_minimum_size.y = 160
	screenshot_view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	screenshot_view.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	review.add_child(screenshot_view)

	status = Label.new()
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	column.add_child(status)
	var actions := HFlowContainer.new()
	actions.alignment = FlowContainer.ALIGNMENT_END
	column.add_child(actions)
	back_button = button(actions, "Edit", _show_form)
	preview_button = button(actions, "Preview submission", _preview)
	send_button = button(actions, "Send feedback", _send)
	close_button = button(actions, "Close", hide)

	draft_timer = Timer.new()
	draft_timer.one_shot = true
	draft_timer.wait_time = 0.45
	draft_timer.timeout.connect(_persist_form)
	add_child(draft_timer)
	title_input.text_changed.connect(func(_value: String) -> void: _queue_draft())
	for input: TextEdit in [body_input, steps_input, expected_input]:
		input.text_changed.connect(_queue_draft)
	for check: CheckBox in [diagnostics_input, logs_input]:
		check.toggled.connect(func(_on: bool) -> void: _queue_draft())
	visibility_changed.connect(_save_on_hide)

	request = HTTPRequest.new()
	request.timeout = 20
	request.body_size_limit = 8192
	request.max_redirects = 0
	request.request_completed.connect(_request_complete)
	add_child(request)
	if draft_path.is_empty():
		draft_path = AppPaths.path("feedback-draft.json")
	_restore_draft()
	_show_form()


func open() -> void:
	if capturing or visible:
		return
	theme = AppUiTheme.current()
	popup_centered(_preferred_size())
	if form.visible:
		title_input.grab_focus()


func _preferred_size() -> Vector2i:
	var area := Vector2(get_parent().get_viewport().get_visible_rect().size)
	var parent_window := get_parent().get_window() as Window
	if parent_window != null:
		area = Vector2(parent_window.size) / maxf(parent_window.content_scale_factor, 0.001)
	var height := 645 if type_tabs.current_tab == 0 else (460 if review.visible else 365)
	return Vector2i(610, height).min((Vector2i(area) - Vector2i(28, 54)).max(min_size))


func _fit_window() -> void:
	if not visible:
		return
	var preferred := _preferred_size()
	if size != preferred:
		var center := Vector2(position) + Vector2(size) * 0.5
		size = preferred
		position = Vector2i(center - Vector2(size) * 0.5)


func _caption(parent: Control, text: String) -> Label:
	var label := Label.new()
	label.text = text
	parent.add_child(label)
	return label


func _text_field(parent: Control, hint: String, height: int) -> TextEdit:
	var field := TextEdit.new()
	field.accessibility_name = hint
	field.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	field.custom_minimum_size.y = height
	parent.add_child(field)
	return field


func _checkbox(text: String) -> CheckBox:
	var field := CheckBox.new()
	field.text = text
	bug_options.add_child(field)
	return field


func _refresh_type(_selection: int = 0) -> void:
	var bug := type_tabs.current_tab == 0
	var hint := "What happened?" if bug else "What would you like to improve?"
	body_caption.text = hint
	body_input.accessibility_name = hint
	bug_options.visible = bug
	_message("")
	_fit_window()
	_queue_draft()


func _show_form() -> void:
	form.show()
	review.hide()
	_set_buttons()
	_refresh_type()


func _set_buttons() -> void:
	preview_button.visible = form.visible
	back_button.visible = review.visible
	send_button.visible = review.visible
	send_button.disabled = sending
	back_button.disabled = sending
	remove_image.visible = not screenshot.is_empty()
	add_image.disabled = capturing


func _queue_draft() -> void:
	if draft_timer != null:
		draft_timer.start()


func _save_on_hide() -> void:
	if not visible and not capturing:
		_persist_form()


func _persist_form() -> bool:
	draft_timer.stop()
	if title_input.text.is_empty() and body_input.text.is_empty() and steps_input.text.is_empty() \
			and expected_input.text.is_empty() and screenshot.is_empty() and not diagnostics_input.button_pressed \
			and not logs_input.button_pressed and type_tabs.current_tab == 0 and draft.is_empty():
		return true
	draft.merge({
		"kind": "bug" if type_tabs.current_tab == 0 else "suggestion",
		"title": title_input.text, "body": body_input.text.left(8000),
		"steps": steps_input.text.left(4000), "expected": expected_input.text.left(2000),
		"include_diagnostics": diagnostics_input.button_pressed, "include_log": logs_input.button_pressed,
		"diagnostics": diagnostics, "log": logs,
		"screenshot": Marshalls.raw_to_base64(screenshot) if not screenshot.is_empty() else "",
	}, true)
	return FeedbackReport.save_draft(draft_path, draft)


func _restore_draft() -> void:
	draft = FeedbackReport.read_draft(draft_path)
	type_tabs.current_tab = 1 if draft.get("kind") == "suggestion" else 0
	title_input.text = str(draft.get("title", ""))
	body_input.text = str(draft.get("body", ""))
	steps_input.text = str(draft.get("steps", ""))
	expected_input.text = str(draft.get("expected", ""))
	diagnostics_input.set_pressed_no_signal(bool(draft.get("include_diagnostics", false)))
	logs_input.set_pressed_no_signal(bool(draft.get("include_log", false)))
	diagnostics = str(draft.get("diagnostics", ""))
	logs = str(draft.get("log", ""))
	var encoded := str(draft.get("screenshot", ""))
	screenshot = Marshalls.base64_to_raw(encoded) if not encoded.is_empty() else PackedByteArray()


func _capture_screenshot() -> void:
	if capturing:
		return
	capturing = true
	var position_before := position
	hide()
	await get_tree().process_frame
	var captured := PackedByteArray()
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		captured = FeedbackReport.screenshot_png(get_parent().get_viewport().get_texture().get_image())
	if not captured.is_empty():
		screenshot = captured
	capturing = false
	position = position_before
	show()
	_set_buttons()
	if captured.is_empty():
		_message(tr("Could not capture a screenshot."), true)
	else:
		_message(tr("Screenshot attached. You can review it before sending."))
	_persist_form()


func _remove_screenshot() -> void:
	screenshot.clear()
	_set_buttons()
	_message("")
	_persist_form()


func _preview() -> void:
	var bug := type_tabs.current_tab == 0
	var fields := {"title": title_input.text.strip_edges(), "body": body_input.text.strip_edges()}
	if str(fields.title).is_empty() or str(fields.body).is_empty():
		_message(tr("Enter a title and a description."), true)
		return
	if bug:
		fields["steps"] = steps_input.text.strip_edges()
		fields["expected"] = expected_input.text.strip_edges()
	for key: String in fields:
		if str(fields[key]).to_utf8_buffer().size() > int(FeedbackReport.FIELD_LIMITS[key]):
			_message(tr("Some fields are too long. Shorten the description or steps."), true)
			return
	var current := str(ProjectSettings.get_setting("application/config/version", ""))
	payload = {"kind": "bug" if bug else "suggestion", "version": FeedbackReport.short_value(current, 22)}
	payload.merge(fields)
	if bug:
		payload["platform"] = OS.get_name()
		if diagnostics_input.button_pressed:
			if diagnostics.is_empty() and app != null:
				diagnostics = FeedbackReport.diagnostics(app)
			if not diagnostics.is_empty():
				payload["diagnostics"] = diagnostics
		if logs_input.button_pressed:
			if logs.is_empty():
				logs = FeedbackReport.log_excerpt(ConsoleLog.entries_since(maxi(0, ConsoleLog.latest_serial() - 100)))
			if not logs.is_empty():
				payload["log"] = logs
		if not screenshot.is_empty():
			payload["screenshot"] = Marshalls.raw_to_base64(screenshot)
	var lines := PackedStringArray([str(payload.title), str(payload.body), tr("Game version") + "  " + str(payload.version)])
	if bug:
		lines.append(tr("Platform") + "  " + str(payload.platform))
		for pair: Array in [["steps", "Steps to reproduce (optional)"], ["expected", "Expected result (optional)"],
				["diagnostics", "Include graphics diagnostics"], ["log", "Include a log excerpt"]]:
			if not str(payload.get(pair[0], "")).is_empty():
				lines.append(tr(pair[1]) + "\n" + str(payload[pair[0]]))
		if logs_input.button_pressed and not payload.has("log"):
			lines.append(tr("No shareable log lines were found."))
	review_text.text = "\n\n".join(lines)
	screenshot_view.texture = null
	if payload.has("screenshot"):
		var image := Image.new()
		if image.load_png_from_buffer(screenshot) == OK:
			screenshot_view.texture = ImageTexture.create_from_image(image)
	screenshot_view.visible = screenshot_view.texture != null
	form.hide()
	review.show()
	scroll.set_deferred("scroll_vertical", 0)
	_fit_window()
	_message("")
	_set_buttons()
	_persist_form()


func _send() -> void:
	if sending or payload.is_empty():
		return
	var submission := payload.duplicate()
	submission["token"] = FeedbackReport.request_token(payload, draft)
	draft["token"] = submission.token
	draft["fingerprint"] = FeedbackReport.checksum(payload)
	if not _persist_form():
		_message(tr("Could not save your feedback draft."), true)
		return
	var error := request.request(endpoint, PackedStringArray(["Content-Type: application/json"]),
		HTTPClient.METHOD_POST, JSON.stringify(submission))
	if error != OK:
		_message(tr("Could not send feedback. Your draft is saved. Try again."), true)
		return
	sending = true
	_message(tr("Sending feedback…"))
	_set_buttons()


func _request_complete(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	sending = false
	var receipt := ""
	if result == HTTPRequest.RESULT_SUCCESS and code == 201:
		var json := JSON.new()
		if json.parse(body.get_string_from_utf8()) == OK and json.data is Dictionary:
			receipt = str(json.data.get("report", ""))
	if not receipt.begins_with("RS-") or not receipt.substr(3).is_valid_int() or int(receipt.substr(3)) <= 0:
		var error := tr("Could not send feedback. Your draft is saved. Try again.")
		if code == 429:
			error = tr("Too many reports. Try again later.")
		_message(error, true)
		_set_buttons()
		return
	title_input.clear()
	body_input.text = ""
	steps_input.text = ""
	expected_input.text = ""
	diagnostics_input.set_pressed_no_signal(false)
	logs_input.set_pressed_no_signal(false)
	diagnostics = ""
	logs = ""
	screenshot.clear()
	draft.clear()
	payload.clear()
	type_tabs.current_tab = 0
	FeedbackReport.save_draft(draft_path, {})
	_show_form()
	draft_timer.stop()
	_message(tr("Report %s received.") % receipt)


func _message(text: String, error := false) -> void:
	status.text = text
	status.visible = not text.is_empty()
	status.theme_type_variation = ERROR_STYLE if error else &""
