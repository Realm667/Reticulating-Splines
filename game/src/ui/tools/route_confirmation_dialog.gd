class_name RouteConfirmationDialog
extends ConfirmationDialog

var _title_key: String
var _confirm_key: String
var _cancel_key: String


func configure(
	dialog_title: String,
	prompt_text: String,
	confirm_text: String,
	cancel_text: String,
	dialog_size := Vector2i(520, 210)
) -> void:
	theme = AppUiTheme.current()
	_title_key = dialog_title
	_confirm_key = confirm_text
	_cancel_key = cancel_text
	min_size = dialog_size
	exclusive = true
	set_message(tr(prompt_text))


func set_message(message_text: String, cancel_text := "") -> void:
	title = tr(_title_key)
	dialog_text = message_text
	get_ok_button().text = tr(_confirm_key)
	get_cancel_button().text = tr(_cancel_key) if cancel_text.is_empty() else cancel_text


func show_message(message_text: String, cancel_text := "") -> void:
	set_message(message_text, cancel_text)
	popup_centered()
