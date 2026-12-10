class_name CoopLobby
extends RefCounted

const PHASE := "lobby:0"

var _room_id: String
var _host := 1
var _revision := 0
var _catalog: ContentDB
var _character_ids: Array
var _seats := {}
# Membership replacement gets a new generation even when a vacant seat is reused.
var _generation := 0
var _receipts := {}
var _leave_receipts := {}
var _match: CoopRun
var _roster: Array[int] = []
var _started_at_ms := 0
var _pause_reason := ""
var _paused_since := 0
var _suspended_at := -1
var _remaining_ms := -1
var _suspend_votes := {}
var _event_revision := -1


func _init(room_id: String, catalog: ContentDB) -> void:
	_room_id = room_id
	_catalog = catalog
	_character_ids = catalog.get_info().enabled.character


func join(account_id: String, nickname: String) -> Dictionary:
	var existing := _seat_for(account_id)
	if existing != 0:
		return {"accepted": true, "seat_no": existing, "revision": _revision}
	if _match != null:
		return CoopProtocol.failure("ROOM_ALREADY_STARTED", _revision)
	if _host == 0:
		return CoopProtocol.failure("ROOM_CLOSED", _revision)
	for seat_no in range(1, CoopProtocol.MAX_SEATS + 1):
		if _seats.has(seat_no):
			continue
		_seats[seat_no] = {
			"account_id": account_id, "nickname": nickname,
			"character_id": "", "ready": false, "online": false,
			"generation": 0, "seat_revision": 0,
		}
		_leave_receipts.erase(account_id)
		_revision += 1
		return {"accepted": true, "seat_no": seat_no, "revision": _revision}
	return CoopProtocol.failure("ROOM_FULL", _revision)


func attach(account_id: String, now: int) -> Dictionary:
	var seat_no := _seat_for(account_id)
	if seat_no == 0:
		return CoopProtocol.failure("NOT_ROOM_MEMBER", _revision)
	_generation += 1
	_seats[seat_no].generation = _generation
	if not _seats[seat_no].online:
		_seats[seat_no].online = true
		_sync_presence(now)
		_revision += 1
	# Attach receipts are persisted verbatim in the journal. Presentation additions
	# belong to the live snapshot rather than to the replayable receipt.
	return {"accepted": true, "generation": _generation, "snapshot": snapshot(account_id, -1, false)}


func detach(account_id: String, generation: int, now: int) -> Dictionary:
	var seat_no := _seat_for(account_id)
	if seat_no == 0:
		return CoopProtocol.failure("NOT_ROOM_MEMBER", _revision)
	if _seats[seat_no].generation != generation:
		return CoopProtocol.failure("SEAT_TAKEN_OVER", _revision)
	if _seats[seat_no].online:
		_seats[seat_no].online = false
		_sync_presence(now)
		_revision += 1
	return {"accepted": true, "revision": _revision}


func submit(
	account_id: String, generation: int, command: Dictionary, now: int, start: Dictionary,
	report_replay: bool = false
) -> Dictionary:
	var seat_no := _seat_for(account_id)
	# A final leave must remain retryable even after this account vacates its seat.
	var current: bool = seat_no != 0 and _seats[seat_no].generation == generation
	var left: Dictionary = _leave_receipts.get(account_id, {})
	var command_id: Variant = command.get("command_id")
	var response: Dictionary
	var retry_leave: bool = seat_no == 0 and left.get("generation") == generation and left.get("command_id") == command_id
	if not current and not retry_leave:
		return _reply(command_id, CoopProtocol.failure(
			"NOT_ROOM_MEMBER" if seat_no == 0 else "SEAT_TAKEN_OVER", _revision
		))
	if not CoopProtocol.valid_envelope(command) or command.room_id != _room_id:
		response = CoopProtocol.failure("INVALID_COMMAND", _revision)
	elif command.protocol_version != CoopProtocol.VERSION:
		response = CoopProtocol.failure("VERSION_MISMATCH", _revision)
	else:
		# Retries from the current device also find receipts accepted before takeover.
		var fingerprint := JSON.stringify(command).sha256_text()
		var record: Dictionary = left if retry_leave else _receipts.get(account_id, {}).get(command_id, {})
		if not record.is_empty():
			response = record.response.duplicate(true) if record.fingerprint == fingerprint else (
				CoopProtocol.failure("COMMAND_ID_CONFLICT", _revision)
			)
			if report_replay and response.accepted:
				response["_replayed"] = true
		elif not current or not _seats[seat_no].online:
			response = CoopProtocol.failure("NOT_CONNECTED", _revision)
		else:
			response = _apply_command(seat_no, command, now, start)
			if response.accepted:
				var accepted := {
					"fingerprint": fingerprint, "response": response.duplicate(true),
				}
				if command.action in ["lobby.leave", "lobby.close"]:
					accepted.merge({"generation": generation, "command_id": command_id})
					_leave_receipts[account_id] = accepted
					_receipts.erase(account_id)
				else:
					if not _receipts.has(account_id):
						_receipts[account_id] = {}
					_receipts[account_id][command_id] = accepted
	return _reply(command_id, response)


func _reply(command_id: Variant, data: Dictionary) -> Dictionary:
	data["type"] = "receipt"
	data["command_id"] = command_id if CoopProtocol.uuid(command_id) else null
	return data


func _apply_command(seat_no: int, command: Dictionary, now: int, start: Dictionary) -> Dictionary:
	if _match != null:
		return _apply_match_command(seat_no, command, now)
	if command.match_id != null or command.phase_id != PHASE:
		return CoopProtocol.failure("STALE_PHASE", _revision)
	var seat: Dictionary = _seats[seat_no]
	if (
		command.expected_revision > _revision
		or command.expected_seat_revision != seat.seat_revision
		or (command.action == "lobby.start" and command.expected_revision != _revision)
	):
		return CoopProtocol.failure("STALE_REVISION", _revision)
	var working := seat.duplicate()
	var payload: Dictionary = command.payload
	match command.action:
		"lobby.set_character":
			if payload.size() != 1 or not _character_ids.has(payload.get("character_id")):
				return CoopProtocol.failure("INVALID_TARGET", _revision)
			if working.character_id != payload.character_id:
				working.character_id = payload.character_id
				working.ready = false
		"lobby.set_ready":
			if payload.size() != 1 or not payload.get("ready") is bool:
				return CoopProtocol.failure("INVALID_COMMAND", _revision)
			if payload.ready and working.character_id.is_empty():
				return CoopProtocol.failure("CHARACTER_REQUIRED", _revision)
			working.ready = payload.ready
		"lobby.leave":
			if not payload.is_empty():
				return CoopProtocol.failure("INVALID_COMMAND", _revision)
			_seats.erase(seat_no)
			if _host == seat_no:
				_host = 0 if _seats.is_empty() else _seats.keys().min()
			_revision += 1
			return {"accepted": true, "revision": _revision}
		"lobby.remove_offline", "lobby.close":
			return _manage_lobby(seat_no, command)
		"lobby.start":
			if not payload.is_empty():
				return CoopProtocol.failure("INVALID_COMMAND", _revision)
			var blocked := _start_blocked(seat_no)
			if not blocked.is_empty():
				return CoopProtocol.failure(blocked, _revision)
			return _start(start, now)
		_:
			return CoopProtocol.failure("ACTION_UNAVAILABLE", _revision)
	if working != seat:
		working.seat_revision += 1
		_seats[seat_no] = working
		_revision += 1
	return {"accepted": true, "revision": _revision}


func _manage_lobby(seat_no: int, command: Dictionary) -> Dictionary:
	if seat_no != _host:
		return CoopProtocol.failure("HOST_REQUIRED", _revision)
	if command.action == "lobby.close":
		if not command.payload.is_empty():
			return CoopProtocol.failure("INVALID_COMMAND", _revision)
		_seats.clear()
		_receipts.clear()
		_leave_receipts.clear()
		_host = 0
	else:
		var target: Variant = command.payload.get("seat_no")
		if command.payload.size() != 1 or not target is int or target == seat_no or not _seats.has(target):
			return CoopProtocol.failure("INVALID_TARGET", _revision)
		if command.expected_revision != _revision:
			return CoopProtocol.failure("STALE_REVISION", _revision)
		if _seats[target].online:
			return CoopProtocol.failure("PLAYER_ONLINE", _revision)
		_receipts.erase(_seats[target].account_id)
		_seats.erase(target)
	_revision += 1
	return {"accepted": true, "revision": _revision}


func _start(allocation: Dictionary, now: int) -> Dictionary:
	var roster: Array[int] = []
	roster.assign(_seats.keys())
	roster.sort()
	var characters: Array[String] = []
	for seat_no in roster:
		characters.append(_seats[seat_no].character_id)
	var started := CoopRun.start(_catalog, allocation.match_id, allocation.seed, characters, roster, allocation.get("random_targets") == true, int(allocation.get("end_action_version", 1)), int(allocation.get("relic_capacity_version", 1)))
	if not started.ok:
		return CoopProtocol.failure(str(started.error.code), _revision)
	_match = started.data
	_roster = roster
	_started_at_ms = now
	_revision += 1
	for number in _roster:
		_seats[number].seat_revision = 0
	return {"accepted": true, "revision": _revision}


func _apply_match_command(seat_no: int, command: Dictionary, now: int) -> Dictionary:
	if _match.deadline_at != 0 and now >= _match.deadline_at:
		return CoopProtocol.failure("DEADLINE_ELAPSED", _revision)
	if command.match_id != _match.match_id or command.phase_id != _match.phase_id:
		return CoopProtocol.failure("STALE_PHASE", _revision)
	var seat: Dictionary = _seats[seat_no]
	if (
		command.expected_revision > _revision
		or command.expected_seat_revision != seat.seat_revision
		or (
			command.action == "battle.confirm_choice"
			and command.expected_revision != _revision
		)
	):
		return CoopProtocol.failure("STALE_REVISION", _revision)
	if command.action in ["room.suspend_offline", "room.abandon"]:
		return _manage_match(seat_no, command.action, command.payload, now)
	if not _pause_reason.is_empty():
		if command.action != "room.resume" or not command.payload.is_empty():
			return CoopProtocol.failure("ROOM_SUSPENDED", _revision)
		if _needs_battle_players():
			return CoopProtocol.failure("PLAYERS_OFFLINE", _revision)
		_resume(now)
		seat.seat_revision += 1
		_revision += 1
		return {"accepted": true, "revision": _revision}
	if command.action == "room.suspend_confirm":
		if not command.payload.is_empty() or _match.phase == "settled":
			return CoopProtocol.failure("INVALID_COMMAND", _revision)
		if _suspend_votes.has(seat_no):
			return CoopProtocol.failure("ALREADY_CONFIRMED", _revision)
		_suspend_votes[seat_no] = true
		if _suspend_votes.size() == _roster.size():
			_pause("manual", now)
		seat.seat_revision += 1
		_revision += 1
		return {"accepted": true, "revision": _revision}
	var index := _roster.find(seat_no) + 1
	var payload: Dictionary = command.payload.duplicate(true)
	if command.action == "battle.action" and command.expected_revision != _revision 			and not (_match._end_action_version >= 2 and command.payload.get("type") in ["end_turn", "cancel_end_turn"]):
		var quote := _match.preview(index, payload)
		if (
			not quote.ok or not quote.data.can_submit or payload.get("preview_id") != quote.data.preview_id
		):
			return CoopProtocol.failure("STALE_REVISION", _revision)
	if command.action == "battle.action":
		payload.erase("preview_id")
	var previous_phase := _match.phase_id
	var applied := _match.submit(index, command.action, payload, now)
	if not applied.ok:
		return CoopProtocol.failure(str(applied.error.code), _revision)
	_match = applied.data
	_sync_presence(now)
	_revision += 1
	_event_revision = _revision
	if previous_phase != _match.phase_id:
		for number in _roster:
			_seats[number].seat_revision = 0
	else:
		seat.seat_revision += 1
	return {"accepted": true, "revision": _revision}


func _manage_match(seat_no: int, action: String, payload: Dictionary, now: int) -> Dictionary:
	if seat_no != _host:
		return CoopProtocol.failure("HOST_REQUIRED", _revision)
	if not payload.is_empty() or _match.phase == "settled":
		return CoopProtocol.failure("INVALID_COMMAND", _revision)
	if action == "room.abandon":
		_match = _match.abandon("coop_host_abandoned")
		_resume(now)
		_match.deadline_at = 0
		for number in _roster:
			_seats[number].seat_revision = 0
	else:
		if _pause_reason == "manual" or not _seats.values().any(func(seat): return not seat.online):
			return CoopProtocol.failure("OFFLINE_REQUIRED", _revision)
		if _pause_reason.is_empty():
			_pause("manual", now)
		else:
			# The automatic pause has already frozen the deadline.
			_pause_reason = "manual"
			_suspended_at = now
		_seats[seat_no].seat_revision += 1
	_revision += 1
	return {"accepted": true, "revision": _revision}


func _sync_presence(now: int) -> void:
	if _match == null or _match.phase == "settled" or _pause_reason == "manual":
		return
	var needs_player := _needs_battle_players()
	var team_offline := not _seats.values().any(func(seat): return seat.online)
	if _pause_reason.is_empty():
		if needs_player:
			_pause("battle_disconnect", now)
		elif team_offline:
			_pause("team_offline", now)
	elif not needs_player and not team_offline:
		_resume(now)


func _needs_battle_players() -> bool:
	if _match.phase != "battle":
		return false
	for seat_no in _match._battle._living():
		if not _seats[_roster[seat_no - 1]].online:
			return true
	return false


func _pause(reason: String, now: int) -> void:
	_pause_reason = reason
	_paused_since = now
	_suspended_at = -1 if reason == "battle_disconnect" else now
	_remaining_ms = -1 if _match.deadline_at == 0 else maxi(0, _match.deadline_at - now)
	_match.deadline_at = 0


func _resume(now: int) -> void:
	_match.deadline_at = 0 if _remaining_ms < 0 else now + _remaining_ms
	_pause_reason = ""
	_paused_since = 0
	_suspended_at = -1
	_remaining_ms = -1
	_suspend_votes.clear()


func preview(account_id: String, generation: int, payload: Dictionary) -> Dictionary:
	var seat_no := _seat_for(account_id)
	if seat_no == 0:
		return CoopProtocol.failure("NOT_ROOM_MEMBER", _revision)
	if _seats[seat_no].generation != generation or not _seats[seat_no].online:
		return CoopProtocol.failure("SEAT_TAKEN_OVER", _revision)
	if _match == null:
		return CoopProtocol.failure("STALE_PHASE", _revision)
	if not _pause_reason.is_empty():
		return CoopProtocol.failure("ROOM_SUSPENDED", _revision)
	var quote := _match.preview(_roster.find(seat_no) + 1, payload)
	if not quote.ok:
		return CoopProtocol.failure(str(quote.error.code), _revision)
	return {"accepted": true, "revision": _revision, "preview": quote.data}


func stream_view(account_id: String, generation: int, base_revision: int) -> Dictionary:
	var seat_no := _seat_for(account_id)
	if seat_no == 0:
		return CoopProtocol.failure("NOT_ROOM_MEMBER", _revision)
	var seat: Dictionary = _seats[seat_no]
	if seat.generation != generation or not seat.online:
		return CoopProtocol.failure("SEAT_TAKEN_OVER", _revision)
	return {"accepted": true, "revision": _revision,
		"view": snapshot(account_id, base_revision) if base_revision != _revision else null}


func tick(now: int) -> Dictionary:
	if _match == null:
		return {"accepted": true, "revision": _revision}
	if not _pause_reason.is_empty():
		if _suspended_at < 0 and now - _paused_since >= CoopProtocol.BATTLE_DISCONNECT_MS:
			_suspended_at = _paused_since + CoopProtocol.BATTLE_DISCONNECT_MS
			_revision += 1
		if _suspended_at >= 0 and now - _suspended_at >= CoopProtocol.SUSPENSION_EXPIRY_MS:
			_match = _match.abandon()
			_resume(now)
			_match.deadline_at = 0
			_revision += 1
		return {"accepted": true, "revision": _revision}
	var advanced := _match.expire(now)
	if not advanced.ok:
		return CoopProtocol.failure(str(advanced.error.code), _revision)
	if advanced.ok and advanced.data != _match:
		_match = advanced.data
		_sync_presence(now)
		_revision += 1
		_event_revision = _revision
		for number in _roster:
			_seats[number].seat_revision = 0
	return {"accepted": true, "revision": _revision}


func snapshot(account_id: String, base_revision: int = -1, live: bool = true) -> Dictionary:
	var seat_no := _seat_for(account_id)
	if seat_no == 0:
		return CoopProtocol.failure("NOT_ROOM_MEMBER", _revision)
	var seats: Array = []
	for number in range(1, CoopProtocol.MAX_SEATS + 1):
		if not _seats.has(number):
			continue
		var seat: Dictionary = _seats[number]
		seats.append({
			"seat_no": number, "nickname": seat.nickname, "character_id": seat.character_id,
			"ready": seat.ready, "online": seat.online,
		})
	var view := {
		"type": "room_snapshot", "protocol_version": CoopProtocol.VERSION,
		"room_id": _room_id, "match_id": null, "phase_id": PHASE, "status": "lobby",
		"revision": _revision, "seat_revision": _seats[seat_no].seat_revision,
		"seat_no": seat_no, "host_seat_no": _host, "seats": seats,
		"start_blocked": _start_blocked(seat_no), "character_ids": _character_ids.duplicate(),
	}
	if _match == null and live:
		var passives := {}
		for id: String in _character_ids:
			var character := _catalog.get_definition("character", id)
			if character.ok:
				passives[id] = str(character.data.get("passive", {}).get("id", ""))
		view["character_passives"] = passives
	if _match != null:
		view.merge({
			"match_id": _match.match_id, "phase_id": _match.phase_id,
			"status": "settled" if _match.phase == "settled" else "running",
		}, true)
		if not _pause_reason.is_empty():
			view.status = "suspended" if _suspended_at >= 0 else "running"
			view["pause_reason"] = _pause_reason
			view["remaining_ms"] = _remaining_ms
		view["suspend_confirmed_seats"] = _suspend_votes.keys()
		view.merge(_match.view(_roster.find(seat_no) + 1, live))
		if live and not _pause_reason.is_empty():
			view["resume_blocked"] = _needs_battle_players()
	if base_revision == _revision - 1 and base_revision >= 0:
		view["base_revision"] = base_revision
		view.type = "room_update"
		var events: Array[Dictionary] = []
		if _match != null and _event_revision == _revision:
			events.assign(_match._public_events.duplicate(true))
			for index in events.size():
				events[index]["event_index"] = index
		view["events"] = events
	return view


func lifecycle() -> Dictionary:
	var state := "closed" if _seats.is_empty() else "lobby"
	var alarm := 0
	var phase_id := PHASE
	if _match != null:
		phase_id = _match.phase_id
		if _match.phase == "settled":
			state = "settled"
		elif _suspended_at >= 0:
			state = "suspended"
			alarm = _suspended_at + CoopProtocol.SUSPENSION_EXPIRY_MS
		else:
			state = "running"
			alarm = (
				_paused_since + CoopProtocol.BATTLE_DISCONNECT_MS
				if _pause_reason == "battle_disconnect" else _match.deadline_at
			)
	return {"state": state, "alarm": alarm, "revision": _revision, "phase_id": phase_id}


func _seat_for(account_id: String) -> int:
	for seat_no: int in _seats:
		if _seats[seat_no].account_id == account_id:
			return seat_no
	return 0


func _start_blocked(seat_no: int) -> String:
	if _match != null:
		return "ROOM_ALREADY_STARTED"
	if _host != seat_no:
		return "HOST_REQUIRED"
	if _seats.size() < CoopProtocol.MIN_SEATS:
		return "NOT_ENOUGH_PLAYERS"
	for seat: Dictionary in _seats.values():
		if not seat.online or not seat.ready:
			return "PLAYERS_NOT_READY"
	return ""
