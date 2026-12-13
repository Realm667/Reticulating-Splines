extends SceneTree


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var gamepad := CityGamepad.new(null)
	var button := Button.new()
	button.text = "Open City"
	root.add_child(button)
	button.grab_focus()
	var presses := [0]
	button.pressed.connect(func() -> void: presses[0] += 1)

	var accept := InputEventJoypadButton.new()
	accept.device = 2
	accept.button_index = JOY_BUTTON_A
	accept.pressed = true
	root.push_input(accept)
	var release := accept.duplicate() as InputEventJoypadButton
	release.pressed = false
	root.push_input(release)
	assert(presses[0] == 1, "A must activate a focused menu button once")

	var cancel := InputEventJoypadButton.new()
	cancel.device = 2
	cancel.button_index = JOY_BUTTON_B
	cancel.pressed = true
	assert(cancel.is_action_pressed(&"ui_cancel"))
	var enter := InputEventKey.new()
	enter.keycode = KEY_ENTER
	enter.pressed = true
	assert(enter.is_action_pressed(&"ui_accept"))
	gamepad = null
	print("PASS: native gamepad menu actions and keyboard binding")
	quit()
