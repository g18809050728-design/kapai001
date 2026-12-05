extends SceneTree

const MAX_LINE_BYTES := 4 * 1024 * 1024


func _initialize() -> void:
	var loaded := GameSession.load_production_content()
	if not loaded.ok:
		printerr(JSON.stringify(loaded.error.to_dictionary()))
		quit(1)
		return
	var authority := CoopAuthority.new(loaded.data)
	while true:
		var line := OS.read_string_from_stdin(MAX_LINE_BYTES + 2)
		if line.is_empty():
			break
		if line.to_utf8_buffer().size() > MAX_LINE_BYTES:
			printerr("Rule request exceeds the internal frame limit")
			quit(1)
			return
		var parsed: Variant = JSON.parse_string(line)
		var response := CoopProtocol.failure("INVALID_REQUEST")
		if parsed is Dictionary:
			response = authority.handle(RunCodec.normalize_numbers(parsed))
		print("COOP\t", JSON.stringify(response))
	quit(0)
