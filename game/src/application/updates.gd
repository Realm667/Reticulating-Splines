class_name ApplicationUpdates
extends RefCounted
## Runs the optional check for a newer published release. The automatic check
## shows only a new release that the player did not skip. A check that the
## player requests shows every result.

signal running_changed(running: bool)
signal status_changed(checked_at: int, error: String)

const SettingsStore = preload("res://src/ui/settings/app_settings_store.gd")
const WindowsUpdate = preload("res://src/application/windows_update.gd")

var preferences: AppPreferences
var host: Node
var dialog: UpdateCheckDialog
var request: HTTPRequest
var current_version := ReleaseUpdateCheck.current_version()
var running := false
var show_all_outcomes := false
var release_page := 1
var releases: Array = []
var mac_version := ""
var windows_version := ""
var windows_session: WindowsUpdate
var confirm_windows_restart: Callable
var updater_pid := -1
var restart_allowed: Callable
const MAX_RELEASE_PAGES := 10


func _init(app_preferences: AppPreferences) -> void:
	preferences = app_preferences


func bind_ui(request_host: Node, update_dialog: UpdateCheckDialog, can_restart := Callable()) -> void:
	host = request_host
	restart_allowed = can_restart
	dialog = update_dialog
	dialog.download_requested.connect(_download_release)
	dialog.skip_requested.connect(_skip_release)
	if "--rs-update-failed" in OS.get_cmdline_user_args():
		dialog.show_failure.call_deferred(tr("The update could not be installed. Check the installation folder and try again."))


# check at startup, not more than one time each day
func check_on_startup(now := int(Time.get_unix_time_from_system())) -> void:
	if not preferences.check_for_updates or not ReleaseUpdateCheck.is_due(preferences.update_last_check, now):
		return

	preferences.update_last_check = now
	_save_update_state()
	_start(false)


func check_now() -> void:
	_start(true)


func _start(manual: bool) -> void:
	if updater_pid > 0 or windows_session != null:
		return
	# a manual request during an automatic check shows that check's result
	show_all_outcomes = show_all_outcomes or manual

	if running:
		return

	release_page = 1
	releases.clear()
	var error := _send_request()

	if error != OK:
		finish(ReleaseUpdateCheck.failed("Cannot start the update check (error %d)." % error))

		return

	running = true
	running_changed.emit(true)


func _send_request() -> Error:
	if request == null:
		request = HTTPRequest.new()
		request.name = "UpdateCheckRequest"
		request.timeout = ReleaseUpdateCheck.TIMEOUT_SECONDS
		request.body_size_limit = ReleaseUpdateCheck.BODY_SIZE_LIMIT
		request.request_completed.connect(_on_request_completed)
		host.add_child(request)

	var url := ReleaseUpdateCheck.LATEST_RELEASE_API + "&page=%d" % release_page
	return request.request(url, PackedStringArray(ReleaseUpdateCheck.REQUEST_HEADERS))


func _on_request_completed(result: int, response_code: int, headers: PackedStringArray, body: PackedByteArray) -> void:
	var now := int(Time.get_unix_time_from_system())
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		finish(ReleaseUpdateCheck.read_response(result, response_code, headers, body, current_version, now), now)
		return
	var json := JSON.new()
	if json.parse(body.get_string_from_utf8()) != OK or not json.data is Array:
		finish(ReleaseUpdateCheck.failed("GitHub returned release information that Reticulating Splines cannot read."), now)
		return
	releases.append_array(json.data)
	var link := ReleaseUpdateCheck.header_value(headers, "link")
	if link.contains('; rel="next"'):
		# Construct our own next URL; never follow a URL from response headers.
		# Fail explicitly on a truncated list instead of claiming it is up to date.
		if release_page >= MAX_RELEASE_PAGES:
			finish(ReleaseUpdateCheck.failed("GitHub returned release information that Reticulating Splines cannot read."), now)
			return
		release_page += 1
		var error := _send_request()
		if error != OK:
			finish(ReleaseUpdateCheck.failed("Cannot start the update check (error %d)." % error), now)
		return
	finish(ReleaseUpdateCheck.select_release(releases, current_version), now)


func finish(outcome: ReleaseUpdateCheck.Outcome, now := int(Time.get_unix_time_from_system())) -> void:
	var manual := show_all_outcomes
	show_all_outcomes = false
	releases.clear()

	if running:
		running = false
		running_changed.emit(false)

	# keep the last result for settings. only a manual check shows a failure
	preferences.update_checked_at = now
	preferences.update_error = outcome.message if outcome.status == ReleaseUpdateCheck.Status.FAILED else ""
	_save_update_state()
	status_changed.emit(preferences.update_checked_at, preferences.update_error)

	match outcome.status:
		ReleaseUpdateCheck.Status.UPDATE_AVAILABLE:
			if manual or outcome.version != preferences.update_skipped_version:
				mac_version = outcome.version if outcome.mac_update and not _mac_helper().is_empty() else ""
				windows_version = outcome.version if outcome.windows_update and WindowsUpdate.available() else ""
				dialog.show_update(outcome.version, current_version, outcome.url, not mac_version.is_empty() or not windows_version.is_empty())
		ReleaseUpdateCheck.Status.UP_TO_DATE:
			if manual:
				dialog.show_latest(current_version)
		_:
			if manual:
				dialog.show_failure(outcome.message)


func _download_release(version: String, url: String) -> void:
	if not windows_version.is_empty() and version == windows_version:
		_start_windows_update.call_deferred(version)
		return
	if not mac_version.is_empty() and version == mac_version:
		_start_mac_update.call_deferred(version)
		return
	_open_url(url)
	_skip_release(version)


func _start_windows_update(version: String) -> void:
	if windows_session != null or version != windows_version or not ReleaseUpdateCheck.is_newer(version, current_version):
		return
	if not _safe_to_restart() or not confirm_windows_restart.is_valid():
		dialog.show_failure(tr("Save your city, leave multiplayer and check for updates again from the main menu."))
		return
	windows_session = WindowsUpdate.new()
	running_changed.emit(true)
	var error := await windows_session.run(dialog, version, restart_allowed, confirm_windows_restart)
	windows_session = null
	running_changed.emit(false)
	if not error.is_empty():
		dialog.show_failure(error)


func _mac_helper() -> String:
	if not OS.has_feature("macos") or OS.has_feature("editor"):
		return ""
	# Sparkle 2.11 requires macOS 12. The Intel game can still run on 11.
	if OS.get_version().get_slice(".", 0).to_int() < 12:
		return ""
	var contents := OS.get_executable_path().get_base_dir().get_base_dir()
	var helper := contents.path_join("Helpers/RSUpdater.app/Contents/MacOS/RSUpdater")
	return helper if FileAccess.file_exists(helper) else ""


func _safe_to_restart() -> bool:
	return restart_allowed.is_valid() and restart_allowed.call()


func _start_mac_update(version: String) -> void:
	if version != mac_version or not ReleaseUpdateCheck.is_newer(version, current_version):
		return
	if updater_pid > 0:
		return
	if not _safe_to_restart():
		dialog.show_failure(tr("Save your city, leave multiplayer and check for updates again from the main menu."))
		return
	var helper := _mac_helper()
	if helper.begins_with("/Volumes/") or helper.contains("/AppTranslocation/"):
		dialog.show_failure(tr("Move Reticulating Splines to Applications and open it there to install updates."))
		return
	updater_pid = _launch_updater(helper, version)
	if updater_pid > 0:
		running_changed.emit(true)
		while OS.is_process_running(updater_pid):
			await host.get_tree().create_timer(0.5).timeout
			if not is_instance_valid(host) or not host.is_inside_tree():
				return
		var status := OS.get_process_exit_code(updater_pid)
		updater_pid = -1
		running_changed.emit(false)
		# Sparkle displays its own download and verification errors.
		if status <= 0:
			return
	if is_instance_valid(dialog):
		dialog.show_failure(tr("Could not start the updater. Try again or download the release from GitHub."))


func _launch_updater(helper: String, version: String) -> int:
	return OS.create_process(helper, [version]) if not helper.is_empty() else -1


func _open_url(url: String) -> void:
	OS.shell_open(url)


# do not show this release again. a newer release has a different version
func _skip_release(version: String) -> void:
	preferences.update_skipped_version = version
	_save_update_state()


func _save_update_state() -> void:
	SettingsStore.save_update_state(preferences.update_last_check, preferences.update_skipped_version,
		preferences.update_checked_at, preferences.update_error, preferences.settings_path)
