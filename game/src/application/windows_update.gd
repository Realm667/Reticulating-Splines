extends RefCounted
## One review/download/install session. The helper owns network and file checks.
## A normal game exit by itself never authorizes replacement.

const HELPER := "RSUpdater.exe"
const FAILED := "The update could not be installed. Check the installation folder and try again."
const UNSAFE := "Save your city, leave multiplayer and check for updates again from the main menu."

var folder := ""
var pid := -1
var panel: ConfirmationDialog
var notes: TextEdit
var progress: ProgressBar
var canceled := false
var committed := false
var downloading := false
var ready := false
var failure := ""
var guard: Callable
var confirm_restart: Callable


static func available() -> bool:
	if not OS.has_feature("windows") or OS.has_feature("editor"):
		return false
	var root := OS.get_executable_path().get_base_dir()
	# Project-managed development installations have a separate release owner.
	return FileAccess.file_exists(root.path_join(HELPER)) and FileAccess.file_exists(root.path_join("SHA256SUMS.txt")) \
		and not FileAccess.file_exists(root.path_join("LOCAL-BUILD.json"))


func _launch(version: String) -> bool:
	var root := OS.get_executable_path().get_base_dir()
	folder = root.path_join(".rs-update-" + Crypto.new().generate_random_bytes(16).hex_encode())
	if DirAccess.make_dir_absolute(folder) != OK:
		folder = ""
		return false
	var copy := folder.path_join(HELPER)
	if DirAccess.copy_absolute(root.path_join(HELPER), copy) != OK:
		return false
	pid = OS.create_process(copy, [version, str(OS.get_process_id())])
	return pid > 0


func run(dialog: UpdateCheckDialog, version: String, allowed: Callable, restart: Callable) -> String:
	guard = allowed
	confirm_restart = restart
	if not _launch(version):
		_cleanup()
		return tr(FAILED)
	_show_panel(dialog, version)
	while OS.is_process_running(pid):
		if committed:
			return ""
		if canceled or not failure.is_empty():
			_signal_helper("cancel")
			panel.hide()
		else:
			_poll()
		await dialog.get_tree().create_timer(0.2).timeout
		if not is_instance_valid(dialog) or not is_instance_valid(panel):
			_signal_helper("cancel")
			return ""
	panel.hide()
	panel.queue_free()
	if FileAccess.file_exists(folder.path_join("conflict")):
		failure = tr("Local files have changed. The update stopped to protect your files.")
	_cleanup()
	if canceled:
		return ""
	return failure if not failure.is_empty() else tr(FAILED)


func _show_panel(dialog: UpdateCheckDialog, version: String) -> void:
	panel = ConfirmationDialog.new()
	panel.theme = dialog.theme
	panel.title = "Reticulating Splines " + version
	panel.exclusive = true
	panel.dialog_hide_on_ok = false
	panel.get_ok_button().text = "Download"
	panel.get_ok_button().disabled = true
	panel.get_cancel_button().text = "Cancel"
	panel.canceled.connect(func() -> void: canceled = true)
	panel.confirmed.connect(_confirm)
	var box := VBoxContainer.new()
	panel.add_child(box)
	notes = TextEdit.new()
	notes.editable = false
	notes.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	notes.custom_minimum_size = Vector2(460, 210)
	notes.size_flags_vertical = Control.SIZE_EXPAND_FILL
	notes.text = tr("Checking the update signature…")
	box.add_child(notes)
	progress = ProgressBar.new()
	progress.hide()
	box.add_child(progress)
	dialog.popup_above(panel)


func _poll() -> void:
	if not downloading and panel.get_ok_button().disabled and FileAccess.file_exists(folder.path_join("notes")):
		notes.text = FileAccess.get_file_as_string(folder.path_join("notes"))
		panel.get_ok_button().disabled = notes.text.is_empty()
	if not downloading or ready:
		return
	if FileAccess.file_exists(folder.path_join("progress")):
		progress.value = FileAccess.get_file_as_string(folder.path_join("progress")).to_int()
	if FileAccess.file_exists(folder.path_join("ready")):
		progress.value = 100
		ready = true
		panel.get_ok_button().text = "Install and restart"
		panel.get_ok_button().disabled = false


func _confirm() -> void:
	if canceled or committed or not failure.is_empty() or panel.get_ok_button().disabled:
		return
	if not guard.is_valid() or not guard.call():
		failure = tr(UNSAFE)
	elif not downloading:
		if not _signal_helper("download"):
			failure = tr(FAILED)
			return
		downloading = true
		progress.show()
		panel.get_ok_button().disabled = true
	elif ready:
		# Let the existing cloud queue confirmation run before signaling the helper.
		confirm_restart.call(_commit, panel)


func _commit() -> bool:
	if canceled or committed or not ready or not OS.is_process_running(pid):
		return false
	if not guard.is_valid() or not guard.call():
		failure = tr(UNSAFE)
		return false
	committed = _signal_helper("install")
	if committed:
		panel.hide()
	else:
		failure = tr(FAILED)
	return committed


func _signal_helper(name: String) -> bool:
	var marker := FileAccess.open(folder.path_join(name), FileAccess.WRITE)
	if marker == null:
		return false
	marker.close()
	return true


func _cleanup() -> void:
	if folder.is_empty():
		return
	for name in [HELPER, "notes", "progress", "ready", "cancel", "download", "conflict"]:
		var file := folder.path_join(name)
		if FileAccess.file_exists(file):
			DirAccess.remove_absolute(file)
	DirAccess.remove_absolute(folder)
