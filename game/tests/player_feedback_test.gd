extends SceneTree
## Validate the consent and draft flow without connecting to a production service.


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.gui_embed_subwindows = true
	var path := "user://feedback-test-%d.json" % OS.get_process_id()
	var dialog := PlayerFeedbackDialog.new()
	dialog.draft_path = path
	root.add_child(dialog)
	dialog.open()
	dialog.title_input.text = "Draft before attaching a screenshot"
	assert(dialog._persist_form())
	assert(FeedbackReport.read_draft(path).screenshot == "")
	dialog.title_input.text = ""
	dialog._preview()
	assert(dialog.form.visible and dialog.status.visible and dialog.payload.is_empty())

	dialog.title_input.text = "Grey buildings"
	dialog.body_input.text = "The city is grey."
	dialog.steps_input.text = "Open a city"
	dialog.expected_input.text = "Show colors"
	dialog.diagnostics = "Renderer: CPU"
	dialog.diagnostics_input.set_pressed_no_signal(true)
	dialog.logs_input.set_pressed_no_signal(true)
	dialog.logs = "Could not render a sprite"
	var image := Image.create_empty(160, 100, false, Image.FORMAT_RGB8)
	image.fill(Color.BEIGE)
	dialog.screenshot = FeedbackReport.screenshot_png(image)
	assert(not dialog.screenshot.is_empty())
	dialog._preview()
	assert(dialog.review.visible and dialog.screenshot_view.visible)
	assert(dialog.payload.kind == "bug")
	assert(dialog.payload.get("steps") == "Open a city")
	assert(dialog.payload.get("diagnostics") == dialog.diagnostics and dialog.payload.has("log"))
	assert(dialog.payload.has("screenshot"))
	assert(dialog.payload.get("platform") == OS.get_name())
	var first := dialog.payload.duplicate()

	var token := FeedbackReport.request_token(first, {})
	var attempt := {"token": token, "fingerprint": FeedbackReport.checksum(first)}
	assert(FeedbackReport.request_token(first, attempt) == token)
	assert(FeedbackReport.request_token({"changed": true}, attempt) != token)
	dialog.draft.merge(attempt, true)
	assert(dialog._persist_form())
	dialog._request_complete(HTTPRequest.RESULT_CANT_CONNECT, 0, PackedStringArray(), PackedByteArray())
	assert(dialog.review.visible and dialog.status.visible and not dialog.send_button.disabled)
	dialog.hide()
	dialog.free()

	dialog = PlayerFeedbackDialog.new()
	dialog.draft_path = path
	root.add_child(dialog)
	dialog.open()
	dialog._preview()
	assert(dialog.payload == first and FeedbackReport.request_token(dialog.payload, dialog.draft) == token)
	dialog._show_form()
	dialog.type_tabs.current_tab = 1
	dialog._preview()
	assert(dialog.payload.kind == "suggestion")
	for key in ["platform", "steps", "expected", "diagnostics", "log", "screenshot"]:
		assert(not dialog.payload.has(key))
	assert(not dialog.screenshot_view.visible)
	dialog._request_complete(HTTPRequest.RESULT_SUCCESS, 201, PackedStringArray(), '{"report":"RS-31"}'.to_utf8_buffer())
	assert(dialog.form.visible and dialog.status.visible and dialog.status.text.contains("RS-31"))
	assert(FeedbackReport.read_draft(path).is_empty())
	dialog.hide()
	dialog.free()

	var entries: Array[ConsoleLog.Entry] = [
		ConsoleLog.Entry.new(0, ConsoleLog.Level.ERROR, "The renderer stopped\n at: C:\\Users\\someone\\file.txt", 0),
		ConsoleLog.Entry.new(1, ConsoleLog.Level.WARNING, "token: sample-secret", 0),
		ConsoleLog.Entry.new(2, ConsoleLog.Level.INPUT, "raw user input", 0),
		ConsoleLog.Entry.new(3, ConsoleLog.Level.WARNING, "Tile lookup failed", 0),
	]
	var excerpt := FeedbackReport.log_excerpt(entries)
	assert(excerpt.contains("The renderer stopped") and excerpt.contains("Tile lookup failed"))
	assert(not excerpt.contains("sample-secret") and not excerpt.contains("someone") and not excerpt.contains("raw user input"))
	DirAccess.remove_absolute(path)
	for argument: String in OS.get_cmdline_user_args():
		if argument.begins_with("--feedback-endpoint="):
			await _submit_through_http(argument.trim_prefix("--feedback-endpoint="), path)
	print("PASS feedback preview, attachment consent, draft recovery and receipts")
	quit()


func _submit_through_http(url: String, path: String) -> void:
	var dialog := PlayerFeedbackDialog.new()
	dialog.draft_path = path
	dialog.endpoint = url
	root.add_child(dialog)
	dialog.open()
	dialog.title_input.text = "Loopback test"
	dialog.body_input.text = "The city is grey."
	dialog.preview_button.pressed.emit()
	dialog.send_button.pressed.emit()
	assert(dialog.sending)
	var deadline := Time.get_ticks_msec() + 5000
	while dialog.sending and Time.get_ticks_msec() < deadline:
		await process_frame
	assert(not dialog.sending and dialog.status.text.contains("RS-"))
	assert(FeedbackReport.read_draft(path).is_empty())
	dialog.hide()
	dialog.free()
	DirAccess.remove_absolute(path)
	print("PASS feedback submission through HTTP")
