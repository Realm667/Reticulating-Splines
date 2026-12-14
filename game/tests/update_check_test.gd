extends SceneTree
## Covers the optional release check without network access.

const Check = preload("res://src/platform/release_update_check.gd")
const SettingsScene = preload("res://src/ui/settings/app_settings_dialog.tscn")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	AppLocalization.select("en")
	_check_versions()
	AppLocalization.select("de")
	var translated := Check.status_text(1790345100, "GitHub has no published Reticulating Splines release.", 0)
	assert(translated.contains("25.09.2026 14:05") and not translated.contains("Last check") and not translated.contains("GitHub has no"))
	AppLocalization.select("en")
	_check_responses()
	_check_mac_assets()
	await _check_windows_update()
	var path := "user://update_check_%d.cfg" % OS.get_process_id()
	_check_store(path)
	await _check_dialog()
	await _check_controller(path)
	await _check_mac_update(path)
	await _check_settings_dialog()
	await _check_help_menu()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	print(("PASS: release version rules, GitHub responses and rate limits, stored update state, "
		+ "dialog actions, daily and manual checks, settings and Help menu"))
	quit()


func _check_windows_update() -> void:
	var version := "1.0.0-beta.5"
	for arch in ["x64", "arm64"]:
		var cpu := "x86_64" if arch == "x64" else "arm64"
		var entry := _release("v" + version)
		entry.assets = []
		for file in ["ReticulatingSplines-windows-%s.json" % arch, "ReticulatingSplines-%s-windows-%s.zip" % [version, arch]]:
			entry.assets.append({"name": file, "state": "uploaded",
				"browser_download_url": Check.DOWNLOAD_PREFIX + "v" + version + "/" + file})
		assert(Check._windows_assets(entry, version, cpu))
		assert(not Check._windows_assets(entry, version, "arm64" if arch == "x64" else "x86_64"))
		assert(not Check._windows_assets(entry, version, "x86_32"))
		assert(not Check._windows_assets(entry, "1.0.0-beta.6", cpu))
		entry.assets[0].browser_download_url = "https://example.org/other.json"
		assert(not Check._windows_assets(entry, version, cpu))
		entry.assets.pop_front()
		assert(not Check._windows_assets(entry, version, cpu))
	var dialog := UpdateCheckDialog.new()
	root.add_child(dialog)
	var session := ApplicationUpdates.WindowsUpdate.new()
	session.folder = ProjectSettings.globalize_path("user://rs-update-%d" % OS.get_process_id())
	assert(DirAccess.make_dir_absolute(session.folder) == OK)
	session.guard = func() -> bool: return true
	session._show_panel(dialog, version)
	assert(session.panel.get_ok_button().disabled)
	var file := FileAccess.open(session.folder.path_join("notes"), FileAccess.WRITE)
	file.store_string("Signed notes")
	file.close()
	session._poll()
	assert(session.notes.text == "Signed notes" and not session.panel.get_ok_button().disabled)
	session._confirm()
	assert(session.downloading and FileAccess.file_exists(session.folder.path_join("download")))
	assert(session.panel.get_ok_button().disabled)
	assert(session._signal_helper("ready"))
	session._poll()
	assert(session.ready and session.progress.value == 100)
	assert(not FileAccess.file_exists(session.folder.path_join("install")))
	session.guard = func() -> bool: return false
	session._confirm()
	assert(not session.failure.is_empty() and not session.committed)
	session.panel.free()
	session._cleanup()
	dialog.free()
	await process_frame


func _mac_release(version: String) -> Dictionary:
	var entry := _release("v" + version)
	entry.assets = []
	for file in [Check.MAC_FEED, "ReticulatingSplines-%s-macos-universal.dmg" % version]:
		entry.assets.append({"name": file, "state": "uploaded",
			"browser_download_url": Check.DOWNLOAD_PREFIX + "v" + version + "/" + file})
	return entry


func _check_mac_assets() -> void:
	var entry := _mac_release("1.0.0-beta.5")
	var current := "1.0.0-beta.4"
	assert(Check.select_release([entry], current).mac_update)
	assert(not Check.select_release([entry, _release("v1.0.0-beta.6")], current).mac_update)
	for asset in entry.assets:
		var url: String = asset.browser_download_url
		asset.browser_download_url = url.replace("beta.5", "beta.6")
		assert(not Check.select_release([entry], current).mac_update)
		asset.browser_download_url = url.replace("github.com", "example.org")
		assert(not Check.select_release([entry], current).mac_update)
		asset.browser_download_url = url
		asset.state = "starter"
		assert(not Check.select_release([entry], current).mac_update)
		asset.state = "uploaded"
	entry.assets.pop_back()
	assert(not Check.select_release([entry], current).mac_update)


func _check_mac_update(path: String) -> void:
	var preferences := AppPreferences.new()
	preferences.settings_path = path
	var updates := MacUpdates.new(preferences)
	var dialog := UpdateCheckDialog.new()
	root.add_child(dialog)
	updates.bind_ui(root, dialog, updates.can_restart)
	var result := Check.select_release([_mac_release("1.3.0")], "1.2.3")
	for locale in ["de", "es", "fr", "it", "ko", "pt_BR", "en"]:
		AppLocalization.select(locale)
		updates.finish(result)
		assert(dialog.dialog_text.contains("1.3.0") and dialog.dialog_text.contains("1.2.3"))
		assert((dialog.dialog_text.contains("Review the changes")) == (locale == "en"))
		dialog.hide()
	updates.finish(result)
	dialog.get_ok_button().pressed.emit()
	await process_frame
	assert(updates.launched.is_empty() and dialog.visible)
	dialog.hide()
	updates.safe = true
	updates.helper = "/Volumes/Test/RSUpdater"
	updates._start_mac_update("1.3.0")
	assert(updates.launched.is_empty())
	dialog.hide()
	updates.helper = "/Applications/Test/RSUpdater"
	updates._start_mac_update("1.2.3")
	assert(updates.launched.is_empty())
	updates.finish(result)
	dialog.get_ok_button().pressed.emit()
	await process_frame
	assert(updates.launched == [[updates.helper, "1.3.0"]])
	assert(updates.opened.is_empty() and preferences.update_skipped_version.is_empty())
	assert(dialog.visible and not dialog.skip_button.visible)
	dialog.free()
	await process_frame


func _check_versions() -> void:
	assert(Check.parse_version("v1.2.3") == [1, 2, 3])
	assert(Check.parse_version("1.2.3") == [1, 2, 3])

	for invalid in ["", "v1.2", "1.2.3.4", "01.2.3", "1.2.3-beta", "nightly-20260925-1-1", "1.2.65536", "+1.2.3"]:
		assert(Check.parse_version(invalid).is_empty(), invalid)

	assert(Check.normalized_version(" v0.10.0 ") == "0.10.0")
	assert(Check.is_newer("v0.10.0", "0.9.9"))
	assert(Check.is_newer("1.0.0", "0.99.99"))
	assert(not Check.is_newer("v0.1.0", "0.1.0"))
	assert(not Check.is_newer("0.1.0", "0.2.0"))
	assert(not Check.is_newer("invalid", "0.1.0"))
	assert(not Check.is_newer("1.0.0", "invalid"))
	for pair in [["0.3.0-rs.10", "0.3.0-rs.9"], ["0.3.0-rs.6", "0.3.0-rs.6-dev.2"],
			["0.3.0-rs.6-dev.10", "0.3.0-rs.6-dev.9"], ["0.3.0-rs.7-dev.1", "0.3.0-rs.6"],
			["0.3.0", "0.3.0-rs.99"], ["0.3.1-rs.1", "0.3.0"]]:
		assert(Check.is_newer(pair[0], pair[1]), str(pair))
		assert(not Check.is_newer(pair[1], pair[0]), str(pair))
		assert(not Check.is_newer(pair[0], pair[0]), str(pair))
	assert(Check.normalized_version(" v0.3.0-rs.6-dev.2 ") == "0.3.0-rs.6-dev.2")
	assert(Check.parse_version("v1.0.0-rc.1") == [1, 0, 0, 0, 1])
	assert(Check.normalized_version(" v1.0.0-rc.1 ") == "1.0.0-rc.1")
	for pair in [["1.0.0-beta.1", "0.3.0-rs.9"], ["1.0.0-beta.10", "1.0.0-beta.2"],
			["1.0.0-rc.1", "1.0.0-beta.99"], ["1.0.0", "1.0.0-beta.1"], ["1.0.0-rc.1", "0.3.0-rs.9"], ["1.0.0-rc.10", "1.0.0-rc.9"],
			["1.0.0", "1.0.0-rc.65535"], ["1.0.1-rc.1", "1.0.0"]]:
		assert(Check.is_newer(pair[0], pair[1]), str(pair))
		assert(not Check.is_newer(pair[1], pair[0]), str(pair))
		assert(not Check.is_newer(pair[0], pair[0]), str(pair))
	for invalid in ["1.0.0-beta.0", "1.0.0-beta.01", "1.0.0-beta.65536", "1.0.0-rc", "1.0.0-rc.0", "1.0.0-rc.01", "1.0.0-rc.65536",
			"01.0.0-rc.1", "1.0.65536-rc.1", "1.0.0-rc.1-rs.1"]:
		assert(Check.parse_version(invalid).is_empty(), invalid)
	for invalid in ["0.3.0-rs.0", "0.3.0-rs.01", "0.3.0-rs.65536", "0.3.0-rs.1-dev.0",
			"0.3.0-rs.1-dev.02", "0.3.0-rs.1-dev.65536", "0.3.0-rs.1-beta", "0.3.0-rs.1-rs.2"]:
		assert(Check.parse_version(invalid).is_empty(), invalid)

	# 2026-09-25 14:05 UTC, shown in local time
	assert(Check.status_text(1790345100, "", 0).contains("9/25/2026 2:05 PM"))
	assert(Check.status_text(1790345100, "", -300).contains("9/25/2026 9:05 AM"))
	assert(Check.status_text(1790345100, "GitHub is down.", 0).contains("GitHub is down."))

	var day := Check.CHECK_INTERVAL_SECONDS
	assert(Check.is_due(0, 1000))
	assert(not Check.is_due(1000, 1000 + day - 1))
	assert(Check.is_due(1000, 1000 + day))
	assert(Check.is_due(1000 + day, 1000), "A clock that moved back must allow a check")


func _release_body(tag: String, page: String) -> PackedByteArray:
	return JSON.stringify([_release(tag, page)]).to_utf8_buffer()


func _release(tag: String, page := "") -> Dictionary:
	return { "tag_name": tag, "html_url": page if not page.is_empty() else Check.RELEASE_PAGE_PREFIX + tag,
		"draft": false, "prerelease": tag.contains("-"), "published_at": "2026-10-21T07:00:00Z" }


func _check_responses() -> void:
	assert(Check.LATEST_RELEASE_API == "https://api.github.com/repos/Realm667/Reticulating-Splines/releases?per_page=100")
	var upstream := Check.read_response(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(),
		_release_body("v9.0.0", "https://github.com/nicholas-ochoa/OpenSC2K/releases/tag/v9.0.0"), "1.0.0", 0)
	assert(upstream.url == Check.LATEST_RELEASE_PAGE, "Upstream links must not escape the fork release page")
	var page := Check.RELEASE_PAGE_PREFIX + "v1.3.0"
	var newer := Check.read_response(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), _release_body("v1.3.0", page), "1.2.3", 0)
	assert(newer.status == Check.Status.UPDATE_AVAILABLE and newer.version == "1.3.0" and newer.url == page)

	# Installed RS previews must still discover stable releases.
	for pair in [["v0.3.1", Check.Status.UPDATE_AVAILABLE], ["v0.3.0", Check.Status.UPDATE_AVAILABLE], ["v0.2.9", Check.Status.UP_TO_DATE]]:
		var preview := Check.read_response(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(),
			_release_body(pair[0], Check.RELEASE_PAGE_PREFIX + pair[0]), "0.3.0-rs.1", 0)
		assert(preview.status == pair[1], str(pair))
	var unavailable := Check.read_response(HTTPRequest.RESULT_SUCCESS, 404, PackedStringArray(), PackedByteArray(), "0.3.0-rs.1", 0)
	assert(unavailable.status == Check.Status.FAILED)

	var same := Check.read_response(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), _release_body("v1.2.3", page), "1.2.3", 0)
	assert(same.status == Check.Status.UP_TO_DATE)

	var older := Check.read_response(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), _release_body("v1.0.0", page), "1.2.3", 0)
	assert(older.status == Check.Status.UP_TO_DATE)
	var draft := _release("v9.0.0")
	draft.draft = true
	var unpublished := _release("v8.0.0")
	unpublished.published_at = null
	var entries := [_release("v0.3.0-rs.10"), draft, null, 42, _release("nightly"),
		unpublished, _release("v0.3.0-rs.9"), _release("v0.2.0")]
	var selected := Check.read_response(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(),
		JSON.stringify(entries).to_utf8_buffer(), "0.3.0-rs.9", 0)
	assert(selected.status == Check.Status.UPDATE_AVAILABLE and selected.version == "0.3.0-rs.10")
	assert(selected.url == Check.RELEASE_PAGE_PREFIX + "v0.3.0-rs.10")
	entries.reverse()
	assert(Check.select_release(entries, "0.3.0-rs.10-dev.2").status == Check.Status.UPDATE_AVAILABLE)
	assert(Check.select_release(entries, "0.3.0-rs.11-dev.1").status == Check.Status.UP_TO_DATE)
	assert(Check.select_release(entries, "invalid").status == Check.Status.FAILED)
	assert(Check.select_release([draft, unpublished, {}], "0.3.0-rs.9").status == Check.Status.FAILED)
	assert(Check.select_release([_release("v0.3.0-rs.9")], "1.0.0-rc.1").status == Check.Status.UP_TO_DATE)
	for tag in ["v1.0.0-rc.2", "v1.0.0"]:
		var candidate := Check.select_release([_release(tag)], "1.0.0-rc.1")
		assert(candidate.status == Check.Status.UPDATE_AVAILABLE and candidate.version == tag.trim_prefix("v"))

	# open only a release page of this project
	var foreign := Check.read_response(
		HTTPRequest.RESULT_SUCCESS,
		200,
		PackedStringArray(),
		_release_body("v2.0.0", "https://example.com/"),
		"1.2.3",
		0,
	)
	assert(foreign.status == Check.Status.UPDATE_AVAILABLE and foreign.url == Check.LATEST_RELEASE_PAGE)

	for body in ["not json", "[]", "{}", "{\"tag_name\": 5}", "{\"tag_name\": \"latest\"}"]:
		var outcome := Check.read_response(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), body.to_utf8_buffer(), "1.2.3", 0)
		assert(outcome.status == Check.Status.FAILED and not outcome.message.is_empty(), body)

	var limited := Check.read_response(HTTPRequest.RESULT_SUCCESS, 403,
		PackedStringArray(["X-RateLimit-Remaining: 0", "X-RateLimit-Reset: 1600"]), PackedByteArray(), "1.2.3", 1000)
	assert(limited.status == Check.Status.FAILED)
	assert(Check.retry_seconds(PackedStringArray(["x-ratelimit-remaining: 0", "x-ratelimit-reset: 1600"]), 1000) == 600)
	assert(Check.retry_seconds(PackedStringArray(["Retry-After: 90"]), 1000) == 90)
	assert(Check.retry_seconds(PackedStringArray(["X-RateLimit-Remaining: 12", "X-RateLimit-Reset: 1600"]), 1000) == -1)
	assert(Check.retry_seconds(PackedStringArray(["X-RateLimit-Remaining: 0", "X-RateLimit-Reset: 900"]), 1000) == 0)
	assert(Check.wait_text(0) == Check.wait_text(60))
	assert(Check.wait_text(61) != Check.wait_text(60))

	for code in [403, 404, 429, 500, 502, 503, 301]:
		var outcome := Check.read_response(HTTPRequest.RESULT_SUCCESS, code, PackedStringArray(), PackedByteArray(), "1.2.3", 0)
		assert(outcome.status == Check.Status.FAILED and not outcome.message.is_empty(), str(code))

	for result in [HTTPRequest.RESULT_CANT_CONNECT, HTTPRequest.RESULT_CANT_RESOLVE, HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR,
			HTTPRequest.RESULT_TIMEOUT, HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED]:
		var outcome := Check.read_response(result, 0, PackedStringArray(), PackedByteArray(), "1.2.3", 0)
		assert(outcome.status == Check.Status.FAILED and not outcome.message.is_empty(), str(result))

	# the request identifies the app and sends no engine or system details
	assert(Check.header_value(PackedStringArray(Check.REQUEST_HEADERS), "user-agent") == "ReticulatingSplines")


func _check_store(path: String) -> void:
	var defaults := AppSettingsStore.load_values(path)
	assert(not defaults.check_for_updates, "Update checks are off by default")
	assert(defaults.update_last_check == 0 and defaults.update_skipped_version.is_empty())
	assert(defaults.update_checked_at == 0 and defaults.update_error.is_empty())
	assert(AppSettingsStore.save_update_state(1234, "1.3.0", 1240, "Failure", path) == OK)
	var update_options := AppSettingsStore.SaveOptions.new()
	update_options.check_for_updates = true
	assert(AppSettingsStore.save_values(0.5, 0.5, false, path, update_options) == OK)
	var loaded := AppSettingsStore.load_values(path)
	assert(loaded.check_for_updates)
	assert(loaded.update_last_check == 1234 and loaded.update_skipped_version == "1.3.0", "Saving settings must keep the update state")
	assert(loaded.update_checked_at == 1240 and loaded.update_error == "Failure")
	# a save that omits the preference keeps it
	assert(AppSettingsStore.save_values(0.5, 0.5, false, path) == OK)
	assert(AppSettingsStore.load_values(path).check_for_updates)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _check_dialog() -> void:
	var dialog := UpdateCheckDialog.new()
	root.add_child(dialog)
	var downloads: Array = []
	var skips: Array = []
	dialog.download_requested.connect(func(version: String, url: String) -> void:
		downloads.append([version, url]))
	dialog.skip_requested.connect(func(version: String) -> void:
		skips.append(version))

	dialog.show_update("1.3.0", "1.2.3", "https://example.com/release")
	assert(dialog.visible and dialog.skip_button.visible and dialog.exclusive)
	dialog.get_ok_button().pressed.emit()
	assert(downloads == [["1.3.0", "https://example.com/release"]] and not dialog.visible)

	dialog.show_update("1.3.0", "1.2.3", "https://example.com/release")
	dialog.skip_button.pressed.emit()
	assert(skips == ["1.3.0"] and not dialog.visible)

	dialog.show_latest("1.2.3")
	assert(dialog.visible and not dialog.skip_button.visible)
	dialog.get_ok_button().pressed.emit()
	assert(downloads.size() == 1, "Closing a notice must not open a release")

	dialog.show_failure("GitHub is not available.")
	assert(dialog.visible and not dialog.skip_button.visible)
	dialog.hide()
	dialog.free()
	await process_frame


func _check_controller(path: String) -> void:
	var preferences := AppPreferences.new()
	preferences.settings_path = path
	var updates := FakeUpdates.new(preferences)
	var dialog := UpdateCheckDialog.new()
	root.add_child(dialog)
	updates.bind_ui(root, dialog)
	var running_states: Array[bool] = []
	updates.running_changed.connect(func(running: bool) -> void:
		running_states.append(running))
	var statuses: Array = []
	updates.status_changed.connect(func(checked_at: int, error: String) -> void:
		statuses.append([checked_at, error]))
	var now := 10 * Check.CHECK_INTERVAL_SECONDS
	# A newer candidate can be on a later page: publication order is not version order.
	updates.current_version = "0.3.0-rs.9"
	updates.check_now()
	updates._on_request_completed(HTTPRequest.RESULT_SUCCESS, 200,
		PackedStringArray(['Link: <https://example.com/untrusted>; rel="next"']),
		_release_body("v0.3.0-rs.8", Check.RELEASE_PAGE_PREFIX + "v0.3.0-rs.8"))
	assert(updates.running and updates.release_page == 2 and not dialog.visible)
	updates._on_request_completed(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(),
		_release_body("v0.3.0-rs.10", Check.RELEASE_PAGE_PREFIX + "v0.3.0-rs.10"))
	assert(not updates.running and dialog.visible and updates.releases.is_empty())
	dialog.get_ok_button().pressed.emit()
	assert(updates.opened == [Check.RELEASE_PAGE_PREFIX + "v0.3.0-rs.10"])
	updates.check_now()
	updates.release_page = ApplicationUpdates.MAX_RELEASE_PAGES
	updates._on_request_completed(HTTPRequest.RESULT_SUCCESS, 200,
		PackedStringArray(['Link: <ignored>; rel="next"']), _release_body("v0.3.0-rs.8", ""))
	assert(not updates.running and not preferences.update_error.is_empty())
	dialog.hide()
	updates.current_version = "1.2.3"
	updates.sent = 0
	updates.opened.clear()
	running_states.clear()
	statuses.clear()
	preferences.update_skipped_version = ""

	# off by default: the startup check sends nothing
	updates.check_on_startup(now)
	assert(updates.sent == 0 and preferences.update_last_check == 0)

	preferences.check_for_updates = true
	updates.check_on_startup(now)
	assert(updates.sent == 1 and updates.running and running_states == [true])
	assert(AppSettingsStore.load_values(path).update_last_check == now, "The daily check time must persist")
	updates.finish(_outcome(Check.Status.UP_TO_DATE))
	assert(not dialog.visible, "An automatic check with no update shows nothing")
	assert(not updates.running and running_states == [true, false])

	updates.check_on_startup(now + Check.CHECK_INTERVAL_SECONDS - 1)
	assert(updates.sent == 1, "Check not more than one time each day")

	updates.check_on_startup(now + Check.CHECK_INTERVAL_SECONDS)
	updates.finish(_outcome(Check.Status.FAILED), now + 5)
	assert(not dialog.visible, "An automatic check does not show a failure dialog")
	assert(statuses.back() == [now + 5, "Failure"], "An automatic failure is kept for settings")
	var stored := AppSettingsStore.load_values(path)
	assert(stored.update_checked_at == now + 5 and stored.update_error == "Failure")

	updates._start(false)
	updates.finish(_outcome(Check.Status.UP_TO_DATE), now + 6)
	assert(statuses.back() == [now + 6, ""], "A successful check clears the failure")
	assert(AppSettingsStore.load_values(path).update_error.is_empty())

	updates._start(false)
	updates.finish(_outcome(Check.Status.UPDATE_AVAILABLE, "1.3.0"))
	assert(dialog.visible and dialog.skip_button.visible)
	dialog.skip_button.pressed.emit()
	assert(preferences.update_skipped_version == "1.3.0")
	assert(AppSettingsStore.load_values(path).update_skipped_version == "1.3.0")

	updates._start(false)
	updates.finish(_outcome(Check.Status.UPDATE_AVAILABLE, "1.3.0"))
	assert(not dialog.visible, "An automatic check does not show a skipped release")

	updates._start(false)
	updates.finish(_outcome(Check.Status.UPDATE_AVAILABLE, "1.4.0"))
	assert(dialog.visible, "A newer release than the skipped one shows again")
	dialog.get_ok_button().pressed.emit()
	assert(updates.opened == [Check.RELEASE_PAGE_PREFIX + "v1.4.0"])
	assert(AppSettingsStore.load_values(path).update_skipped_version == "1.4.0", "Download also dismisses this release")

	# a manual check shows every result, also with the setting off
	preferences.check_for_updates = false
	updates.check_now()
	updates.finish(_outcome(Check.Status.UP_TO_DATE))
	assert(dialog.visible and not dialog.skip_button.visible)
	dialog.hide()

	updates.check_now()
	updates.finish(_outcome(Check.Status.FAILED))
	assert(dialog.visible and not dialog.skip_button.visible)
	dialog.hide()

	updates.check_now()
	updates.finish(_outcome(Check.Status.UPDATE_AVAILABLE, "1.4.0"))
	assert(dialog.visible and dialog.skip_button.visible, "A manual check shows a skipped release")
	dialog.hide()

	# a manual request during an automatic check reuses that request and shows its result
	var sent := updates.sent
	updates._start(false)
	updates.check_now()
	assert(updates.sent == sent + 1)
	updates.finish(_outcome(Check.Status.UP_TO_DATE))
	assert(dialog.visible)
	dialog.hide()

	updates.send_error = ERR_BUSY
	updates.check_now()
	assert(dialog.visible and not updates.running, "A request that cannot start reports an error")
	dialog.hide()
	dialog.free()
	await process_frame


func _outcome(status: Check.Status, version := "") -> Check.Outcome:
	var outcome := Check.Outcome.new()
	outcome.status = status
	outcome.version = version
	outcome.url = Check.RELEASE_PAGE_PREFIX + "v" + version
	outcome.message = "Failure"

	return outcome


func _check_settings_dialog() -> void:
	var dialog := SettingsScene.instantiate() as AppSettingsDialog
	root.add_child(dialog)
	assert(not dialog.check_for_updates_check.button_pressed, "The setting is off by default")
	assert(not dialog.selected_values().check_for_updates)
	dialog.check_for_updates_check.button_pressed = true
	assert(dialog.selected_values().check_for_updates)
	var requests := [0]
	dialog.update_check_requested.connect(func() -> void:
		requests[0] += 1)
	dialog.check_updates_now_button.pressed.emit()
	assert(requests[0] == 1)
	dialog.set_update_check_running(true)
	assert(dialog.check_updates_now_button.disabled)
	dialog.set_update_check_running(false)
	assert(not dialog.check_updates_now_button.disabled)
	assert(not dialog.update_status_label.visible, "No status before the first check")
	dialog.set_update_status(1790345100, "GitHub is down.")
	assert(dialog.update_status_label.visible and dialog.update_status_label.theme_type_variation == &"ErrorLabel")
	dialog.set_update_status(1790345100, "")
	assert(dialog.update_status_label.visible and dialog.update_status_label.theme_type_variation == &"HelpLabel")
	# the dark underground option is on the Graphics tab
	assert(dialog.tabs.get_node("Graphics").is_ancestor_of(dialog.dark_underground_check))
	dialog.free()
	await process_frame


func _check_help_menu() -> void:
	var menu_bar := CityMenuBar.new()
	root.add_child(menu_bar)
	var help: MenuButton

	for menu in menu_bar.find_children("*", "MenuButton", true, false):
		if (menu as MenuButton).text == "Help":
			help = menu

	var popup := help.get_popup()
	for id in [CityMenuBar.MENU_KNOWLEDGE, CityMenuBar.MENU_CHECK_FOR_UPDATES, CityMenuBar.MENU_ABOUT]:
		var index := popup.get_item_index(id)
		assert(index >= 0 and not popup.is_item_disabled(index))
	var requested: Array[int] = []
	menu_bar.help_menu_requested.connect(func(id: int) -> void:
		requested.append(id))
	popup.id_pressed.emit(CityMenuBar.MENU_CHECK_FOR_UPDATES)
	assert(requested == [CityMenuBar.MENU_CHECK_FOR_UPDATES])
	popup.id_pressed.emit(CityMenuBar.MENU_KNOWLEDGE)
	assert(requested == [CityMenuBar.MENU_CHECK_FOR_UPDATES, CityMenuBar.MENU_KNOWLEDGE])
	menu_bar.free()
	await process_frame


class MacUpdates extends FakeUpdates:
	var safe := false
	var helper := "/Applications/Test/RSUpdater"
	var launched: Array = []

	func _mac_helper() -> String:
		return helper

	func can_restart() -> bool:
		return safe

	func _launch_updater(binary: String, version: String) -> int:
		launched.append([binary, version])
		return -1


class FakeUpdates extends ApplicationUpdates:
	var sent := 0
	var send_error := OK
	var opened: Array[String] = []

	func _init(app_preferences: AppPreferences) -> void:
		super(app_preferences)
		current_version = "1.2.3"

	func _open_url(url: String) -> void:
		opened.append(url)

	func _send_request() -> Error:
		sent += 1

		return send_error
