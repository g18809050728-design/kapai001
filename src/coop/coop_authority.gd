class_name CoopAuthority
extends RefCounted

var _catalog: ContentDB
var _rooms: Dictionary = {}


func _init(catalog: ContentDB) -> void:
	_catalog = catalog


# This boundary is internal. The gateway supplies the authenticated account,
# allocated room ID and connection generation separately from the client command.
func handle(request: Dictionary) -> Dictionary:
	match request.get("op"):
		"info":
			var info := _catalog.get_info()
			return {
				"protocol_version": CoopProtocol.VERSION, "rules_version": CoopProtocol.RULES_VERSION,
				"manifest_id": info.id, "content_version": info.content_version,
				"content_hash": info.content_hash, "map_version": CampaignProgression.MAP_VERSION,
			}
		"create", "join", "attach", "detach", "snapshot", "submit", "preview", "tick", "stream_view":
			var response := _room_request(request)
			if request.get("include_lifecycle") == true and response.get("accepted", false):
				response["_lifecycle"] = _rooms[request.room_id].lifecycle()
			return response
		"checkpoint", "restore", "evict", "lifecycle":
			return _storage_request(request)
		_:
			return CoopProtocol.failure("INVALID_REQUEST")


func _room_request(request: Dictionary) -> Dictionary:
	var room_id: Variant = request.get("room_id")
	var account_id: Variant = request.get("account_id")
	if (
		not CoopProtocol.uuid(room_id)
		or not account_id is String or account_id.is_empty() or account_id.length() > 64
	):
		return CoopProtocol.failure("INVALID_REQUEST")
	if request.op in ["create", "join"]:
		var nickname: Variant = request.get("nickname")
		if not nickname is String or nickname.strip_edges().is_empty() or nickname.length() > 80:
			return CoopProtocol.failure("INVALID_REQUEST")
		if request.op == "create":
			if _rooms.has(room_id):
				return CoopProtocol.failure("ROOM_ALREADY_EXISTS")
			var created := CoopLobby.new(room_id, _catalog)
			var result := created.join(account_id, nickname)
			_rooms[room_id] = created
			return result
	var room: CoopLobby = _rooms.get(room_id)
	if room == null:
		return CoopProtocol.failure("ROOM_NOT_FOUND")
	match request.op:
		"join":
			return room.join(account_id, request.nickname)
		"attach":
			return room.attach(account_id, _accepted_at(request))
		"snapshot":
			return room.snapshot(account_id, int(request.get("base_revision", -1)))
		"tick":
			return room.tick(_accepted_at(request))
		"detach", "submit", "preview", "stream_view":
			var generation: Variant = request.get("generation")
			if not CoopProtocol.revision(generation) or generation == 0:
				return CoopProtocol.failure("INVALID_REQUEST")
			if request.op == "detach":
				return room.detach(account_id, generation, _accepted_at(request))
			if request.op == "stream_view":
				return room.stream_view(account_id, generation, int(request.get("base_revision", -1)))
			if request.op == "preview":
				if not request.get("payload") is Dictionary:
					return CoopProtocol.failure("INVALID_REQUEST")
				return room.preview(account_id, generation, request.payload)
			if request.get("command") is Dictionary:
				var start: Variant = request.get("start", {})
				if not start is Dictionary:
					return CoopProtocol.failure("INVALID_REQUEST")
				if request.command.get("action") == "lobby.start":
					if not CoopProtocol.uuid(start.get("match_id")) or not start.get("seed") is String:
						return CoopProtocol.failure("INVALID_REQUEST")
				return room.submit(
					account_id, generation, request.command, _accepted_at(request), start,
					request.get("report_replay") == true
				)
	return CoopProtocol.failure("INVALID_REQUEST")


func _accepted_at(request: Dictionary) -> int:
	# The journal supplies the original timestamp during replay.
	var at: Variant = request.get("accepted_at_ms")
	return at if CoopProtocol.revision(at) else floori(Time.get_unix_time_from_system() * 1000.0)


func _storage_request(request: Dictionary) -> Dictionary:
	var id: Variant = request.get("room_id")
	if not CoopProtocol.uuid(id):
		return CoopProtocol.failure("INVALID_REQUEST")
	match request.op:
		"restore":
			if not request.get("checkpoint") is Dictionary:
				return CoopProtocol.failure("INVALID_REQUEST")
			var loaded := CoopCheckpoint.restore_room(request.checkpoint, id, _catalog)
			if not loaded.ok:
				return CoopProtocol.failure(str(loaded.error.code))
			_rooms[id] = loaded.data
			return {"accepted": true}
		"checkpoint":
			if not _rooms.has(id):
				return CoopProtocol.failure("ROOM_NOT_FOUND")
			return {"accepted": true, "checkpoint": CoopCheckpoint.capture(_rooms[id], id, _catalog)}
		"lifecycle":
			if not _rooms.has(id):
				return CoopProtocol.failure("ROOM_NOT_FOUND")
			return _rooms[id].lifecycle()
		"evict":
			_rooms.erase(id)
			return {"accepted": true}
	return CoopProtocol.failure("INVALID_REQUEST")
