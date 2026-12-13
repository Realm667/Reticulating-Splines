class_name DisplayNumberFormat
extends RefCounted


static func format(value: int) -> String:
	var negative := value < 0
	var digits := str(value).trim_prefix("-")
	var output := ""
	var language := TranslationServer.get_locale().get_slice("_", 0)
	var separator := ","
	match language:
		"de", "es", "it", "pt": separator = "."
		"fr": separator = "\u202f"
	if language == "es" and digits.length() == 4:
		return str(value)

	while digits.length() > 3:
		output = separator + digits.right(3) + output
		digits = digits.left(digits.length() - 3)

	output = digits + output

	return "-" + output if negative else output
