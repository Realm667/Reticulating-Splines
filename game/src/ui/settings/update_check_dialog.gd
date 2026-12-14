class_name UpdateCheckDialog
extends AcceptDialog
## Shows the result of a check for a newer published release.

signal download_requested(version: String, url: String)
signal skip_requested(version: String)

var skip_button: Button
var release_version := ""
var release_url := ""
var home: Node


func _ready() -> void:
	hide()
	theme = AppUiTheme.current()
	min_size = Vector2i(440, 150)
	exclusive = true
	dialog_autowrap = true
	home = get_parent()
	visibility_changed.connect(_return_home)
	skip_button = add_button("Skip this version", false, "skip")
	confirmed.connect(_on_confirmed)
	custom_action.connect(_on_custom_action)


func show_update(version: String, current_version: String, url: String, install := false) -> void:
	release_version = version
	release_url = url
	title = "Update Available"
	dialog_text = tr("Reticulating Splines %s is available. You have version %s.\n\nDownload the new release from GitHub, then install it.") % [version, current_version]
	get_ok_button().text = "Download"
	if install:
		dialog_text = tr("Reticulating Splines %s is available. You have version %s. Review the changes, then confirm the update and restart.") % [version, current_version]
		get_ok_button().text = "Review update"
	skip_button.show()
	_popup_above_modal()


func show_latest(current_version: String) -> void:
	_show_notice("No Update Available", tr("No newer published release is available. You have version %s.") % current_version)


func show_failure(message: String) -> void:
	_show_notice("Cannot Check for Updates", message)


func _show_notice(notice_title: String, message: String) -> void:
	release_version = ""
	release_url = ""
	title = notice_title
	dialog_text = AppLocalization.message(message)
	get_ok_button().text = "OK"
	skip_button.hide()
	_popup_above_modal()


# a check can finish while another modal window, such as settings, is open.
# a window can have only one exclusive child, so show this dialog as a child
# of the top modal window
func _popup_above_modal() -> void:
	popup_above(self)


func popup_above(window: Window) -> void:
	var parent_window: Node = home
	var windows := get_tree().root.get_embedded_subwindows()

	for index in range(windows.size() - 1, -1, -1):
		if windows[index] != window and windows[index] != self and windows[index].exclusive:
			parent_window = windows[index]

			break

	if window.get_parent() == null:
		parent_window.add_child(window)
	elif window.get_parent() != parent_window:
		window.reparent(parent_window, false)

	window.popup_centered()


# keep the dialog when a temporary parent window closes
func _return_home() -> void:
	if not visible and home != null and get_parent() != home:
		reparent.call_deferred(home, false)


func _on_confirmed() -> void:
	if not release_version.is_empty():
		download_requested.emit(release_version, release_url)


func _on_custom_action(action: StringName) -> void:
	if action == &"skip":
		hide()
		skip_requested.emit(release_version)
