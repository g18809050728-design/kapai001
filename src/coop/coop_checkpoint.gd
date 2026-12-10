class_name CoopCheckpoint
extends RefCounted

const SCHEMA := 1
const ROOM_FIELDS := [
	"_revision", "_host", "_seats", "_generation", "_receipts", "_leave_receipts",
	"_roster", "_started_at_ms", "_pause_reason", "_paused_since", "_suspended_at", "_remaining_ms", "_suspend_votes",
]
const RUN_FIELDS := [
	"match_id", "phase", "phase_id", "deadline_at", "_rng", "_roster", "_serial",
	"_votes", "_confirmation", "_care_targets", "_branch", "_last_vote", "_last_care", "_preview_secret",
]
const BATTLE_FIELDS := ["_shared", "_seats", "_rng_state", "_ended", "_intent_targets", "_erosion_owners", "_outcome"]


static func capture(room: CoopLobby, room_id: String, catalog: ContentDB) -> Dictionary:
	var run := room._match
	if run != null and run._battle != null and run._battle._pending_seat != 0:
		return {}
	var state := _fields(room, ROOM_FIELDS)
	state["match"] = null
	if run != null:
		var run_state := _fields(run, RUN_FIELDS)
		run_state["random_targets"] = run._random_targets
		run_state["end_action_version"] = run._end_action_version
		if run._relic_capacity_version != 1:
			run_state["relic_capacity_version"] = run._relic_capacity_version
		run_state["vote_stream"] = {"seed": str(run._vote_seed), "state": str(run._vote_state)}
		run_state["runs"] = run._seats.map(func(seat):
			return {"run": seat.to_dictionary(), "used_services": seat.coop_used_services}
		)
		run_state["battle"] = _fields(run._battle, BATTLE_FIELDS) if run._battle != null else null
		state.match = run_state
	var record := {
		"schema_version": SCHEMA, "room_id": room_id, "rules_version": CoopProtocol.RULES_VERSION,
		"content_hash": catalog.get_info().content_hash, "state": _wire_keys(state),
	}
	record["checksum"] = JSON.stringify(record).sha256_text()
	return record


static func restore_room(record: Dictionary, room_id: String, catalog: ContentDB) -> GameResult:
	if (
		record.get("room_id") != room_id or record.get("schema_version") != SCHEMA
		or record.get("rules_version") != CoopProtocol.RULES_VERSION
		or record.get("content_hash") != catalog.get_info().content_hash
	):
		return GameResult.failure(ApiError.new(&"VERSION_MISMATCH", "coop.checkpoint.version"))
	var body := record.duplicate()
	body.erase("checksum")
	if record.get("checksum") != JSON.stringify(body).sha256_text() or not record.get("state") is Dictionary:
		return RunCodec.corrupt(["coop checkpoint checksum differs"])
	var state: Dictionary = record.state
	if not state.has_all(ROOM_FIELDS + ["match"]):
		return RunCodec.corrupt(["coop checkpoint room fields missing"])
	var room := CoopLobby.new(room_id, catalog)
	for field in ROOM_FIELDS:
		if field != "_roster":
			room.set(field, state[field])
	room._seats = _numeric_keys(state._seats)
	room._suspend_votes = _numeric_keys(state._suspend_votes)
	room._roster.assign(state._roster)
	if state.match != null:
		var loaded := _reload_run(state.match, catalog)
		if not loaded.ok:
			return loaded
		room._match = loaded.data
	return GameResult.success(room)


static func _reload_run(data: Dictionary, catalog: ContentDB) -> GameResult:
	if not data.has_all(RUN_FIELDS + ["vote_stream", "runs", "battle"]):
		return RunCodec.corrupt(["coop checkpoint run fields missing"])
	var run := CoopRun.new(catalog)
	for field in RUN_FIELDS:
		match field:
			"_rng", "_roster", "_care_targets", "_last_care":
				run.get(field).assign(data[field])
			"_votes", "_confirmation":
				run.set(field, _numeric_keys(data[field]))
			_:
				run.set(field, data[field])
	if (
		not data.vote_stream.seed.is_valid_int()
		or not data.vote_stream.state.is_valid_int()
		or data.runs.size() != run._roster.size()
		or data.runs.size() != run._rng.size()
	):
		return RunCodec.corrupt(["coop checkpoint RNG or roster differs"])
	run._random_targets = data.get("random_targets") == true
	run._end_action_version = int(data.get("end_action_version", 1))
	run._relic_capacity_version = int(data.get("relic_capacity_version", 1))
	if run._relic_capacity_version not in [1, 2]:
		return RunCodec.corrupt(["unknown relic capacity capability"])
	if run._end_action_version not in [1, 2]:
		return RunCodec.corrupt(["unknown end action capability"])
	run._vote_seed = int(data.vote_stream.seed)
	run._vote_state = int(data.vote_stream.state)
	for index in data.runs.size():
		var wrapped: Dictionary = data.runs[index]
		var decoded := RunCodec.decode(wrapped.run, catalog, wrapped.used_services)
		if not decoded.ok:
			return decoded
		if decoded.data.relic_capacity_version != run._relic_capacity_version:
			return RunCodec.corrupt(["seat relic capacity differs from frozen match"])
		var random_validation := RandomSource.new().restore_state(run._rng[index])
		if not random_validation.ok:
			return random_validation
		run._seats.append(decoded.data)
	if data.battle != null:
		if not data.battle.has_all(BATTLE_FIELDS):
			return RunCodec.corrupt(["coop checkpoint battle fields missing"])
		var battle := CoopBattle.new(BattleEngine.new(catalog))
		for field in BATTLE_FIELDS:
			if field != "_seats":
				battle.set(field, data.battle[field])
		battle._random_targets = run._random_targets
		battle._end_action_version = run._end_action_version
		battle._seats.assign(data.battle._seats)
		for index in battle._seats.size():
			var expected_relics: Array = run._seats[index].relics.duplicate(true)
			expected_relics.sort_custom(func(a, b): return int(a.get("slot", 0)) < int(b.get("slot", 0)))
			var expected_ids: Array = expected_relics.map(func(item): return str(item.definition_id))
			if battle._seats[index].relics != expected_ids:
				return RunCodec.corrupt(["checkpoint battle relics differ from equipped run relics"])
		battle._ended = _numeric_keys(data.battle._ended)
		var random_validation := RandomSource.new().restore_state(battle._rng_state)
		if not random_validation.ok:
			return random_validation
		run._battle = battle
	return GameResult.success(run)


static func _fields(object: Object, fields: Array) -> Dictionary:
	var result := {}
	for field in fields:
		result[field] = object.get(field)
	return result


static func _numeric_keys(source: Dictionary) -> Dictionary:
	var result := {}
	for key: String in source:
		result[int(key)] = source[key]
	return result


static func _wire_keys(value: Variant) -> Variant:
	if value is Dictionary:
		var result := {}
		for key in value:
			result[str(key)] = _wire_keys(value[key])
		return result
	if value is Array:
		return value.map(_wire_keys)
	return value
