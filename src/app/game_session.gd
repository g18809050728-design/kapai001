class_name GameSession
extends Node

signal checkpoint_saved(slot: String, snapshot: Dictionary)
signal checkpoint_priority
signal run_recorded(kind: String, run: Dictionary, detail: Dictionary)

const BATTLE_ACTIONS := [&"play_card", &"end_turn", &"confirm_choice", &"set_ally_target"]
const NEW_RUN_MANIFEST := RelicPilot.ROSTER
const PRODUCTION_MANIFESTS := ["campus_mvp", "campus_v3", "campus_four_year", RelicPilot.ROSTER]
const MANIFEST_ROOTS := {
	"campus_mvp": "res://data",
	"campus_v3": "res://data/v3",
	"campus_four_year": "res://data/four_year",
	RelicPilot.MANIFEST: "res://data/four_year",
	RelicPilot.ROSTER: "res://data/four_year",
}
const EVENT_LOG_LIMIT := 1000
const FIRST_PLAY_TUTORIAL := "first_play_tutorial_started"

var _catalog: ContentDB
var _run_service: RunService
var _battle_engine: BattleEngine
var _state: SessionState
var _store: SaveStore
var _device_store: SaveStore
var _catalog_factory: Callable
var _autosave: bool = true
var _audio_settings := {"Master": 100, "Music": 70, "Ambience": 50, "SFX": 80, "UI": 70, "muted": false}
var _presentation := {"text_scale": 100, "reduced_motion": false, "animation_speed": 1}
var _settings_error: ApiError
var _last_receipt: SaveReceipt
var _profile_status: Dictionary = {}
var _relic_pilot := false
var replacement_record_sink: Callable
var record_scope := ""


func _init(store: SaveStore = null, catalog_factory: Callable = Callable(), relic_pilot: bool = false) -> void:
	_relic_pilot = relic_pilot
	_store = store if store != null else SaveStore.new("user://relic_pilot/saves" if relic_pilot else "user://saves")
	_device_store = _store
	_catalog_factory = catalog_factory
	var settings := _store.load("settings")
	if settings.ok:
		var decoded := SnapshotCodec.decode_document(settings.data, "settings")
		if decoded.ok and _valid_settings(decoded.data.payload):
			_autosave = decoded.data.payload.autosave
			_audio_settings = decoded.data.payload.get("audio", _audio_settings).duplicate(true)
			_presentation = decoded.data.payload.get("presentation", _presentation).duplicate(true)
		else:
			_settings_error = (
				decoded.error
				if not decoded.ok
				else ApiError.new(GameConstants.ERROR_SAVE_CORRUPT, "error.settings.invalid")
			)
	elif settings.error.code != GameConstants.ERROR_SAVE_NOT_FOUND:
		_settings_error = settings.error
	else:
		var backup := _store.load_backup("settings")
		if backup.ok:
			_settings_error = ApiError.new(
				GameConstants.ERROR_SAVE_CORRUPT, "error.settings.backup_requires_recovery"
			)
		elif backup.error.code != GameConstants.ERROR_SAVE_NOT_FOUND:
			_settings_error = backup.error


func is_relic_pilot() -> bool:
	return _relic_pilot


func _is_manifest_allowed(manifest_id: String) -> bool:
	return manifest_id == RelicPilot.MANIFEST if _relic_pilot else PRODUCTION_MANIFESTS.has(manifest_id)


static func load_production_content(manifest_id: String = NEW_RUN_MANIFEST) -> GameResult:
	if not MANIFEST_ROOTS.has(manifest_id):
		return GameResult.failure(ApiError.new(GameConstants.ERROR_VERSION_MISMATCH, "error.run.manifest"))
	var catalog := ContentDB.new(str(MANIFEST_ROOTS[manifest_id]))
	var loaded := catalog.load(manifest_id)
	return GameResult.success(catalog) if loaded.ok else loaded


func _load_catalog(manifest_id: String, legacy_relic_pool: bool = false) -> GameResult:
	if not _is_manifest_allowed(manifest_id):
		return _failure(GameConstants.ERROR_VERSION_MISMATCH, "error.run.manifest")
	if not legacy_relic_pool and not _catalog_factory.is_valid():
		return load_production_content(manifest_id)
	var candidate: ContentDB = (
		_catalog_factory.call()
		if _catalog_factory.is_valid()
		else ContentDB.new(str(MANIFEST_ROOTS.get(manifest_id, "res://data")))
	)
	var loaded := candidate.load_legacy_relic_catalog(manifest_id) if legacy_relic_pool else candidate.load(manifest_id)
	return GameResult.success(candidate) if loaded.ok else loaded


func _decode_saved_run(snapshot: Dictionary) -> GameResult:
	var id: String = snapshot.manifest_id
	var version := RelicPilot.legacy_version(id)
	var loaded := _load_catalog(id, not version.is_empty() and snapshot.content_version == version)
	if not loaded.ok:
		return loaded
	var decoded := SnapshotCodec.decode_session(snapshot, loaded.data)
	return GameResult.success({"catalog": loaded.data, "state": decoded.data}) if decoded.ok else decoded


func start_run(request: StartRunRequest) -> ActionResult:
	if _state != null:
		return _reject(GameConstants.ERROR_RUN_ACTIVE, "error.run.active")
	if (
		request == null
		or not _is_manifest_allowed(request.manifest_id)
		or request.difficulty not in [&"relaxed", &"normal", &"hard"]
	):
		return _reject(GameConstants.ERROR_INVALID_ARGUMENT, "error.run.manifest")
	var previous := _store.load("current_run")
	if previous.ok:
		var previous_session := _decode_saved_run(previous.data)
		if not previous_session.ok:
			return ActionResult.rejected(previous_session.error, get_view())
		if (
			previous_session.data.state.terminal_summary == null
			or previous_session.data.state.profile_merge_pending
		):
			return _reject(GameConstants.ERROR_RUN_ACTIVE, "error.run.saved_active")
	elif previous.error.code != GameConstants.ERROR_SAVE_NOT_FOUND:
		return ActionResult.rejected(previous.error, get_view())
	else:
		var backup := _store.load_backup("current_run")
		if backup.ok:
			return _reject(GameConstants.ERROR_RUN_ACTIVE, "error.run.backup_requires_choice")
		if backup.error.code != GameConstants.ERROR_SAVE_NOT_FOUND:
			return ActionResult.rejected(backup.error, get_view())
	var prepared := _prepare_run(request)
	if not prepared.ok:
		return ActionResult.rejected(prepared.error, get_view())
	var recovered := recover_replaced_run()
	if not recovered.ok:
		return ActionResult.rejected(recovered.error, get_view())
	_activate_run(prepared.data)
	return _accepted(prepared.data.events, {}, true)


func restart_run(request: StartRunRequest, confirmed: bool = false) -> ActionResult:
	if not confirmed:
		return _reject(GameConstants.ERROR_INVALID_ARGUMENT, "error.run.restart_confirmation")
	var prepared := _prepare_run(request)
	if not prepared.ok:
		return ActionResult.rejected(prepared.error, get_view())
	var recovered := recover_replaced_run()
	if not recovered.ok:
		return ActionResult.rejected(recovered.error, get_view())
	var previous := _previous_run_for_restart()
	if not previous.ok:
		return ActionResult.rejected(previous.error, get_view())
	var old: SessionState = previous.data.get("state")
	if old != null and old.profile_merge_pending:
		var merged := _merge_run_summary(old.terminal_summary)
		if not merged.ok:
			return ActionResult.rejected(merged.error, get_view())
	if old != null and old.terminal_summary == null and not _relic_pilot:
		var old_catalog: ContentDB = previous.data.catalog
		var summary := RunService.new(old_catalog).summarize_replacement(old.run)
		if old.battle != null:
			summary.statistics["vitality"] = int(old.battle.player.vitality)
		var prepared_state: SessionState = prepared.data.state
		var staged := _save_replacement_record({
			"replacement_run_id": str(prepared_state.run.run_id),
			"scope": record_scope,
			"run": _record_identity(old.run, old_catalog.get_info()),
			"summary": summary.to_dictionary(),
			"finish": _finish_record(old.run, summary, "", old.battle),
		})
		if not staged.ok:
			return ActionResult.rejected(staged.error, get_view())
	# Persist the replacement before publishing either record. Pending choice
	# state is read for its run summary without serializing the old battle.
	var saved := _save_state(prepared.data.state, prepared.data.catalog)
	if not saved.ok:
		return ActionResult.rejected(saved.error, get_view())
	_activate_run(prepared.data)
	_last_receipt = saved.data
	var result := ActionResult.new(get_view())
	result.accepted = true
	result.events.assign(prepared.data.events)
	result.persistence = GameConstants.PERSISTENCE_SAVED
	result.archived_save_path = str(previous.data.get("archived_path", ""))
	var recorded := recover_replaced_run()
	if not recorded.ok:
		result.profile_merge = &"pending"
		result.profile_error = recorded.error
	_record_run_events(result.events, true)
	return result


func _prepare_run(request: StartRunRequest) -> GameResult:
	if (
		request == null
		or not _is_manifest_allowed(request.manifest_id)
		or request.difficulty not in [&"relaxed", &"normal", &"hard"]
	):
		return _failure(GameConstants.ERROR_INVALID_ARGUMENT, "error.run.manifest")
	# The old four-year ID remains readable but never starts a legacy pool.
	var manifest_id := NEW_RUN_MANIFEST if request.manifest_id == RelicPilot.BASE else request.manifest_id
	var loaded := _load_catalog(manifest_id)
	if not loaded.ok:
		return loaded
	var candidate: ContentDB = loaded.data
	var service := RunService.new(candidate)
	var created := (
		service
		. create(
			{
				"character_id": request.character_id,
				"difficulty": String(request.difficulty),
				"manifest_id": manifest_id,
				"seed": request.seed,
			},
			{"unlocked_ids": []}
		)
	)
	if not created.ok:
		return created
	var working := SessionState.new()
	_publish_run_step(working, created.data)
	return GameResult.success(
		{"catalog": candidate, "service": service, "state": working, "events": created.data.events}
	)


func _activate_run(prepared: Dictionary) -> void:
	_catalog = prepared.catalog
	_run_service = prepared.service
	_battle_engine = BattleEngine.new(_catalog)
	_state = prepared.state
	_last_receipt = null
	_profile_status = {}


func _previous_run_for_restart() -> GameResult:
	if _state != null:
		return GameResult.success({"state": _state, "catalog": _catalog})
	var loaded := _store.load("current_run")
	if not loaded.ok and loaded.error.code == GameConstants.ERROR_SAVE_NOT_FOUND:
		loaded = _store.load_backup("current_run")
	if not loaded.ok and loaded.error.code == GameConstants.ERROR_SAVE_NOT_FOUND:
		return GameResult.success({})
	var decoded := _decode_saved_run(loaded.data) if loaded.ok else loaded
	if decoded.ok:
		return decoded
	var archived := _archive_unreadable_run(decoded)
	return GameResult.success({"archived_path": archived.data}) if archived.ok else archived


func _merge_run_summary(summary: RunSummary) -> GameResult:
	var profile := _read_profile()
	if not profile.ok:
		return profile
	var merged := ProfileMerge.merge(profile.data, summary)
	if not merged.ok:
		return merged
	var encoded := SnapshotCodec.encode_document("profile", merged.data)
	return _write_checkpoint("profile", encoded.data) if encoded.ok else encoded


func _save_replacement_record(data: Dictionary) -> GameResult:
	var encoded := SnapshotCodec.encode_document("replacement_record", data)
	return _store.save("replacement_record", encoded.data) if encoded.ok else encoded


func recover_replaced_run() -> GameResult:
	var stored := _store.load("replacement_record")
	if not stored.ok:
		return GameResult.success(true) if stored.error.code == GameConstants.ERROR_SAVE_NOT_FOUND else stored
	var payload: Dictionary = stored.data.payload
	if payload.is_empty():
		return GameResult.success(true)
	var current := _store.load("current_run")
	if not current.ok or current.data.run_id != payload.replacement_run_id:
		# A failed replacement may leave a prepared record beside the old save.
		return GameResult.success(true)
	var merged := _merge_run_summary(RunSummary.new(payload.summary))
	if not merged.ok:
		return merged
	if not OS.has_feature("web"):
		var archived := _archive_run_record(payload.run, payload.finish)
		if not archived.ok:
			return archived
	elif payload.scope == record_scope:
		if not replacement_record_sink.is_valid() or replacement_record_sink.call(
			payload.run, payload.finish, str(payload.replacement_run_id)
		) != true:
			return _failure(GameConstants.ERROR_SAVE_IO_ERROR, "error.records.queue_pending")
	return _save_replacement_record({})


func _archive_unreadable_run(result: GameResult) -> GameResult:
	if (
		result.error.code
		not in [GameConstants.ERROR_SAVE_CORRUPT, GameConstants.ERROR_VERSION_MISMATCH]
	):
		return result
	return _store.archive_current_run()


func continue_run() -> GameResult:
	return _restore(false)


func get_view() -> SessionView:
	var view := SessionView.new()
	if _state == null:
		return view
	view.run_id = _state.run.run_id
	view.revision = _state.revision
	view.run = _run_service.make_view(_state.run)
	view.screen = StringName(view.run.screen)
	view.node = view.run.get("node")
	view.battle = _battle_view(_state.battle) if _state.battle != null else null
	view.pending_choice = _state.pending_choice.copy() if _state.pending_choice != null else null
	view.can_save = _state.pending_choice == null
	view.terminal_summary = (
		_state.terminal_summary.to_dictionary() if _state.terminal_summary != null else null
	)
	view.event_log.assign(_state.event_log.duplicate(true))
	view.profile_commit_status = _profile_status.duplicate(true)
	return view


func preview_action(draft: ActionDraft) -> GameResult:
	if _state == null:
		return _failure(GameConstants.ERROR_RUN_NOT_FOUND, "error.run.not_found")
	if draft == null:
		return _failure(GameConstants.ERROR_INVALID_ARGUMENT, "error.command.missing")
	if _state.pending_choice != null and draft.type != &"confirm_choice":
		return _failure(GameConstants.ERROR_CHOICE_PENDING, "error.choice.pending")
	var result: GameResult
	if _state.battle != null:
		if draft.type in BATTLE_ACTIONS and draft.type != &"play_card":
			# apply uses independent state and RNG copies; discard the simulated step.
			# Only validity is exposed, never future draws or resolution outcomes.
			var checked := _battle_engine.apply(_state.battle, draft, _state.random_snapshot)
			var preview := ActionPreview.new()
			preview.can_submit = checked.ok
			if not checked.ok:
				preview.blocking_errors.append(checked.error)
			result = GameResult.success(preview)
		else:
			result = _battle_engine.preview(_state.battle, draft)
	else:
		result = _run_service.preview(_state.run, draft)
	if result.ok:
		result.data.revision = _state.revision
	return result


func submit(context: CommandContext, action: GameAction) -> ActionResult:
	if _state == null:
		return _reject(GameConstants.ERROR_RUN_NOT_FOUND, "error.run.not_found")
	if context == null or action == null:
		return _reject(GameConstants.ERROR_INVALID_ARGUMENT, "error.command.missing")
	if context.run_id != _state.run.run_id or context.expected_revision != _state.revision:
		return _reject(GameConstants.ERROR_STALE_STATE, "error.command.stale")
	if _state.pending_choice != null and action.type != &"confirm_choice":
		return _reject(GameConstants.ERROR_CHOICE_PENDING, "error.choice.pending")
	var working := _state.copy_for_write()
	var events: Array[RuleEvent] = []
	var labels := _capture_labels(_state)
	if working.battle != null:
		if not BATTLE_ACTIONS.has(action.type):
			return _reject(GameConstants.ERROR_WRONG_PHASE, "error.battle.active")
		var battle_result := _battle_engine.apply(
			working.battle, ActionDraft.new(action.type, action.payload), working.random_snapshot
		)
		if not battle_result.ok:
			return ActionResult.rejected(battle_result.error, get_view())
		var battle_step: BattleStep = battle_result.data
		working.battle = battle_step.state
		labels.merge(_capture_labels(working), true)
		working.random_snapshot = battle_step.rng_state.duplicate(true)
		working.pending_choice = _choice(battle_step.pending_choice)
		events.append_array(battle_step.events)
		if battle_step.outcome != null:
			var settled := _run_service.settle_battle(
				working.run, battle_step.outcome, working.random_snapshot
			)
			if not settled.ok:
				return ActionResult.rejected(settled.error, get_view())
			_publish_run_step(working, settled.data)
			working.battle = null
			working.pending_choice = null
			events.append_array(settled.data.events)
	else:
		var run_result := _run_service.apply(working.run, action, working.random_snapshot)
		if not run_result.ok:
			return ActionResult.rejected(run_result.error, get_view())
		var run_step: RunStep = run_result.data
		_publish_run_step(working, run_step)
		events.append_array(run_step.events)
		if run_step.battle_input != null:
			var begun := _battle_engine.begin(run_step.battle_input)
			if not begun.ok:
				return ActionResult.rejected(begun.error, get_view())
			working.battle = begun.data.state
			working.random_snapshot = begun.data.rng_state.duplicate(true)
			working.pending_choice = _choice(begun.data.pending_choice)
			events.append_array(begun.data.events)
	working.revision += 1
	labels.merge(_capture_labels(working), true)
	_state = working
	return _accepted(events, labels)


func save_current(immediate: bool = true) -> GameResult:
	if _state == null:
		return _failure(GameConstants.ERROR_RUN_NOT_FOUND, "error.run.not_found")
	if _state != null and _state.pending_choice != null:
		return _failure(GameConstants.ERROR_CHOICE_PENDING, "error.choice.pending")
	var saved := _save_state(_state)
	if not saved.ok:
		return saved
	_last_receipt = saved.data
	var committed := _commit_pending_profile()
	if not committed.ok:
		return committed
	var result := SessionSaveResult.new()
	result.current_run_receipt = _last_receipt
	result.profile_merge = StringName(committed.data.profile_merge)
	result.profile_cleanup = StringName(committed.data.profile_cleanup)
	result.profile_error = committed.data.profile_error
	result.cleanup_error = committed.data.cleanup_error
	if immediate:
		recover_replaced_run()
		checkpoint_priority.emit()
	return GameResult.success(result)


func has_unsaved_progress() -> bool:
	if _state == null:
		return false
	if _state.pending_choice != null or _state.profile_merge_pending:
		return true
	var encoded := SnapshotCodec.encode_session(_state, _catalog.get_info())
	var saved := _store.load("current_run")
	return not encoded.ok or not saved.ok or not SnapshotCodec.checksum_matches(saved.data) or encoded.data.checksum != saved.data.checksum


func get_game_records() -> GameResult:
	var recovered := recover_replaced_run()
	if not recovered.ok:
		return recovered
	var profile := _read_profile()
	var records := _read_record_archive()
	if not records.ok:
		return records
	var combined: Dictionary = profile.data.summaries_by_run_id.duplicate(true) if profile.ok else {}
	combined.merge(records.data, true)
	if combined.is_empty() and not profile.ok:
		return profile
	var rows := combined.values()
	rows.reverse()
	rows.sort_custom(func(a, b): return str(a.get("finished_at", "")) > str(b.get("finished_at", "")))
	return GameResult.success(rows)


func _read_record_archive() -> GameResult:
	var loaded := _store.load("records")
	if not loaded.ok:
		return GameResult.success({}) if loaded.error.code == GameConstants.ERROR_SAVE_NOT_FOUND else loaded
	var decoded := SnapshotCodec.decode_document(loaded.data, "records")
	return GameResult.success(decoded.data.payload) if decoded.ok else decoded


func _archive_run_record(run: Dictionary, finish: Dictionary) -> GameResult:
	var archive := _read_record_archive()
	if not archive.ok:
		return archive
	if archive.data.has(run.run_id):
		return GameResult.success(true)
	var row := run.duplicate()
	row.merge(finish)
	row["finished_at"] = Time.get_datetime_string_from_system(true) + "Z"
	archive.data[run.run_id] = row
	var encoded := SnapshotCodec.encode_document("records", archive.data)
	return _store.save("records", encoded.data) if encoded.ok else encoded


func _record_snapshot(run: RunState, battle_result: String, battle: BattleState) -> Dictionary:
	var cards: Array[Dictionary] = []
	for card in run.cards:
		cards.append({"definition_id": str(card.definition_id), "upgrade_level": int(card.get("upgrade_level", 0))})
	var relics: Array[Dictionary] = []
	for relic in run.relics:
		relics.append({"definition_id": str(relic.definition_id), "slot": int(relic.slot)})
	relics.sort_custom(func(a, b): return a.slot < b.slot)
	var path := run.node_path.duplicate()
	if not run.current_node_id.is_empty() and not path.has(run.current_node_id):
		path.append(run.current_node_id)
	var route: Array[Dictionary] = []
	for id in path:
		var node := run.find_node(id)
		if node == null:
			continue
		var status := "cleared" if node.status == "completed" else "stopped"
		if status == "stopped" and node.context.get("settled", false):
			status = "battle_lost" if battle_result == "lost" else "battle_won"
		var event: Variant = node.context.get("event")
		var event_id := ""
		if event is EventState or event is Dictionary:
			event_id = str(event.definition_id)
		route.append({
			"term": node.term, "layer": node.layer, "kind": node.kind, "status": status,
			"encounter_id": str(node.context.get("encounter_id", "")), "event_id": event_id,
		})
	return {
		"cards": cards, "relics": relics, "route": route, "money": run.money,
		"vitality": int(battle.player.vitality) if battle != null else run.vitality,
		"max_vitality": int(battle.player.max_vitality) if battle != null else run.max_vitality,
		"completed_nodes": run.node_path.size(),
		"settled_battles": run.settled_battle_ids.size(),
	}


func save_and_exit() -> GameResult:
	var saved := save_current()
	if (
		saved.ok
		and saved.data.profile_merge not in [&"failed", &"pending"]
		and saved.data.profile_cleanup not in [&"failed", &"pending"]
	):
		_state = null
		_catalog = null
		_run_service = null
		_battle_engine = null
		_profile_status = {}
	return saved


func get_profile() -> ProfileView:
	var view := ProfileView.new()
	view.autosave = _autosave
	view.audio = _audio_settings.duplicate(true)
	view.settings_error = _settings_error
	var profile := _read_profile()
	if not profile.ok:
		view.error = profile.error
		return view
	view.available = true
	view.unlocked_ids.assign(profile.data.unlocked_ids)
	view.seen_content_ids.assign(profile.data.seen_content_ids)
	view.tutorial_flags = profile.data.tutorial_flags.duplicate(true)
	view.completed_run_ids.assign(profile.data.summaries_by_run_id.keys())
	view.completed_run_ids.sort()
	for id in view.unlocked_ids:
		if id.begins_with("P"):
			view.unlocked_characters.append(id)
		elif id.begins_with("E"):
			view.unlocked_endings.append(id)
	return view


func qualifies_for_first_play_tutorial() -> bool:
	if _state != null or _relic_pilot:
		return false
	# Existing saves (including a recoverable or unreadable one) identify returning players.
	for result in [_store.load("current_run"), _store.load_backup("current_run")]:
		if result.ok or result.error.code != GameConstants.ERROR_SAVE_NOT_FOUND:
			return false
	var profile := _read_profile()
	return profile.ok and profile.data.completed_runs == 0 and not bool(profile.data.tutorial_flags.get(FIRST_PLAY_TUTORIAL, false))


func mark_first_play_tutorial_started() -> bool:
	var profile := _read_profile()
	if not profile.ok:
		return false
	profile.data.tutorial_flags[FIRST_PLAY_TUTORIAL] = true
	var encoded := SnapshotCodec.encode_document("profile", profile.data)
	return encoded.ok and _write_checkpoint("profile", encoded.data).ok


func update_settings(settings: Variant) -> GameResult:
	var patch: Variant = settings.to_dictionary() if settings is SettingsPatch else settings
	if not patch is Dictionary:
		return _failure(GameConstants.ERROR_INVALID_ARGUMENT, "error.settings.invalid")
	for key in patch:
		if key not in ["autosave", "audio", "presentation"] or (key == "autosave" and not patch[key] is bool) or (key == "audio" and not _valid_audio_settings(patch[key])) or (key == "presentation" and not _valid_presentation(patch[key])):
			return _failure(GameConstants.ERROR_INVALID_ARGUMENT, "error.settings.invalid")
	if _settings_error != null:
		return GameResult.failure(_settings_error)
	var candidate := {"autosave": patch.get("autosave", _autosave), "audio": patch.get("audio", _audio_settings).duplicate(true), "presentation": patch.get("presentation", _presentation).duplicate(true)}
	var encoded := SnapshotCodec.encode_document("settings", candidate)
	if not encoded.ok:
		return encoded
	var saved := _device_store.save("settings", encoded.data)
	if not saved.ok:
		return saved
	_autosave = candidate.autosave
	_audio_settings = candidate.audio.duplicate(true)
	_presentation = candidate.presentation.duplicate(true)
	return GameResult.success(get_profile())


func inspect_saves(check_backup: bool = false) -> GameResult:
	var view := SessionStorageView.new()
	view.has_active_session = _state != null and _state.terminal_summary == null
	var formal := _store.inspect("current_run")
	if formal.ok:
		view.has_save = true
		view.save_meta = formal.data.duplicate(true)
		if formal.data.valid:
			var loaded := _store.load("current_run")
			var decoded := _decode_saved_run(loaded.data) if loaded.ok else loaded
			view.can_continue = decoded.ok and decoded.data.state.terminal_summary == null
			if decoded.ok:
				_set_slot_progress(view.save_meta, decoded.data.state)
			else:
				view.save_meta["valid"] = false
				view.save_error = decoded.error
		else:
			view.save_error = ApiError.new(
				GameConstants.ERROR_SAVE_CORRUPT,
				"error.save.corrupt",
				{"issues": formal.data.problems}
			)
	else:
		view.has_save = formal.error.code != GameConstants.ERROR_SAVE_NOT_FOUND
		view.save_error = formal.error
	var backup := _store.inspect_backup("current_run")
	if backup.ok:
		view.backup_meta = backup.data.duplicate(true)
		if backup.data.valid and check_backup:
			var loaded := _store.load_backup("current_run")
			var decoded := _decode_saved_run(loaded.data) if loaded.ok else loaded
			if decoded.ok:
				_set_slot_progress(view.backup_meta, decoded.data.state)
			else:
				view.backup_meta["valid"] = false
				view.backup_error = decoded.error
		elif not backup.data.valid:
			view.backup_error = ApiError.new(
				GameConstants.ERROR_SAVE_CORRUPT,
				"error.save.corrupt",
				{"issues": backup.data.problems}
			)
	else:
		view.backup_error = backup.error
	return GameResult.success(view)


func _set_slot_progress(slot: Dictionary, saved: SessionState) -> void:
	slot["unfinished"] = saved.terminal_summary == null
	slot["term"] = saved.run.term


func generate_run_seed() -> GameResult:
	# Entropy for a new run only; never draw from any gameplay stream.
	var bytes := Crypto.new().generate_random_bytes(8)
	if bytes.size() != 8:
		return _failure(GameConstants.ERROR_INVALID_ARGUMENT, "error.seed.entropy_unavailable")
	return GameResult.success(str(bytes.decode_u64(0) & 0x7fffffffffffffff))


func get_compendium() -> GameResult:
	# Use a separate production catalogue; viewing never switches an active run.
	var loaded := _load_catalog(RelicPilot.MANIFEST if _relic_pilot else NEW_RUN_MANIFEST)
	if not loaded.ok:
		return loaded
	return CompendiumView.build(loaded.data)


func get_text_library() -> GameResult:
	var loaded := _load_catalog(RelicPilot.MANIFEST if _relic_pilot else NEW_RUN_MANIFEST)
	return TextEntityLibrary.build(loaded.data) if loaded.ok else loaded


func get_setup_options() -> GameResult:
	var options := SetupOptions.new()
	var manifest_id := RelicPilot.MANIFEST if _relic_pilot else NEW_RUN_MANIFEST
	var loaded := load_production_content(manifest_id)
	if not loaded.ok:
		return loaded
	var catalog: ContentDB = loaded.data
	var info := catalog.get_info()
	var view_service := RunService.new(catalog)
	var rules: Dictionary = catalog.get_definition("ruleset", str(info.enabled.ruleset[0])).data
	options.manifests.append({
		"id": info.id,
		"content_version": info.content_version,
		"content_hash": info.content_hash,
	})
	for id in info.enabled.character:
		var definition: Dictionary = catalog.get_definition("character", id).data
		options.characters.append({
			"id": id,
			"name_key": definition.name_key,
			"starter_cards": definition.starter_cards,
			"starter_relic_id": definition.starter_relic_id,
			"passive_id": str(definition.get("passive", {}).get("id", "")),
			"locked": false,
			"reason": null,
		})
		var starter_details: Array = []
		for card_id in definition.starter_cards:
			starter_details.append({"definition_id": card_id, "card_id": card_id, "detail": view_service._reward_candidate_view("card", str(card_id), rules)})
		options.characters[-1].starter_details = starter_details
	for id in [&"relaxed", &"normal", &"hard"]:
		if rules.difficulty_overrides.has(String(id)):
			options.difficulties.append(id)
	options.difficulty_details = rules.difficulty_overrides.duplicate(true)
	return GameResult.success(options)


func restore_backup() -> GameResult:
	return _restore(true)


func _restore(backup: bool) -> GameResult:
	if _state != null:
		return _failure(GameConstants.ERROR_RUN_ACTIVE, "error.run.active")
	var loaded := _store.load_backup("current_run") if backup else _store.load("current_run")
	if not loaded.ok:
		return loaded
	var decoded := _decode_saved_run(loaded.data)
	if not decoded.ok:
		return decoded
	var active_catalog: ContentDB = decoded.data.catalog
	var restored: SessionState = decoded.data.state
	var id := restored.run.manifest_id
	if id == RelicPilot.BASE or (RelicPilot.expanded(id) and loaded.data.content_version == RelicPilot.legacy_version(id)):
		var current := _load_catalog(NEW_RUN_MANIFEST if id == RelicPilot.BASE else id)
		if not current.ok:
			return current
		var upgraded := SnapshotCodec.upgrade_relic_catalog(restored, current.data)
		if not upgraded.ok:
			return upgraded
		active_catalog = current.data
		restored = upgraded.data
	_catalog = active_catalog
	_run_service = RunService.new(_catalog)
	_battle_engine = BattleEngine.new(_catalog)
	_state = restored
	_last_receipt = null
	# A backup is already durable, so merging is safe. Its marker stays pending
	# until an explicit save; restoring never replaces the formal current_run.
	if _state.profile_merge_pending:
		_commit_pending_profile(backup)
	if _state.terminal_summary == null and not _relic_pilot and run_recorded.has_connections():
		run_recorded.emit("resume", _record_identity(_state.run, _catalog.get_info()), {})
	return GameResult.success(get_view())


func _save_state(state: SessionState, catalog: ContentDB = null) -> GameResult:
	if catalog == null:
		catalog = _catalog
	var encoded := SnapshotCodec.encode_session(state, catalog.get_info())
	if not encoded.ok:
		return encoded
	var checked := SnapshotCodec.decode_session(encoded.data, catalog)
	if not checked.ok:
		return checked
	return _write_checkpoint("current_run", encoded.data)


func _write_checkpoint(slot: String, snapshot: Dictionary) -> GameResult:
	var result := _store.save(slot, snapshot)
	if result.ok and checkpoint_saved.has_connections():
		checkpoint_saved.emit(slot, snapshot)
	return result


func _record_identity(run: RunState, info: ContentInfo) -> Dictionary:
	return {
		"run_id": str(run.run_id),
		"character_id": str(run.character_id),
		"difficulty": str(run.difficulty),
		"manifest_id": info.id,
		"game_version": info.content_version,
	}


func _finish_record(run: RunState, summary: RunSummary, battle_result: String, battle: BattleState = null) -> Dictionary:
	return {
		"result": summary.result,
		"reason": summary.reason,
		"ending_id": summary.ending_id,
		"term": summary.term,
		"detail": _record_snapshot(run, battle_result, battle),
	}


func _record_run_events(events: Array[RuleEvent], starting: bool = false) -> void:
	if _relic_pilot or has_test_room():
		return
	var run := _record_identity(_state.run, _catalog.get_info())
	if starting:
		run_recorded.emit("start", run, {})
	var battle_result := ""
	for event in events:
		match event.type:
			&"battle_finished":
				battle_result = str(event.data.result)
				if _state.run.settled_battle_ids.size() == 1:
					run_recorded.emit("first_battle", run, {"result": event.data.result})
			&"run_finished":
				if _state.terminal_summary != null:
					var finish := _finish_record(_state.run, _state.terminal_summary, battle_result)
					if not OS.has_feature("web"):
						var archived := _archive_run_record(run, finish)
						if not archived.ok:
							push_warning("Could not archive game record: %s" % str(archived.error.to_dictionary()))
					run_recorded.emit("finish", run, finish)
			&"node_completed", &"year_reward_created", &"year_advanced":
				run_recorded.emit("checkpoint", run, {})


func use_account_storage(account_id: String) -> bool:
	if _state != null or has_test_room() or _relic_pilot:
		return false
	_store = _device_store if account_id.is_empty() else SaveStore.new("user://accounts/%s/saves" % account_id, true)
	_last_receipt = null
	_profile_status = {}
	return true


func cloud_snapshot(slot: String, guest: bool = false, backup: bool = false) -> GameResult:
	var store := _device_store if guest else _store
	return store.load_backup(slot) if backup else store.load(slot)


func restore_cloud_snapshot(slot: String, snapshot: Dictionary) -> GameResult:
	if _state != null or _store == _device_store or _relic_pilot:
		return _failure(GameConstants.ERROR_INVALID_ARGUMENT, "error.save.cloud_session_active")
	if slot == "current_run":
		var check := _decode_saved_run(snapshot)
		if not check.ok:
			return check
	elif slot == "profile":
		var check := SnapshotCodec.decode_document(snapshot, "profile")
		if not check.ok:
			return check
		if not ProfileMerge.validate(check.data.payload).is_empty():
			return _failure(GameConstants.ERROR_SAVE_CORRUPT, "error.profile.invalid")
	else:
		return _failure(GameConstants.ERROR_INVALID_ARGUMENT, "error.save.cloud_slot")
	var original := _store.load(slot)
	if not original.ok and original.error.code != GameConstants.ERROR_SAVE_NOT_FOUND:
		return original
	var saved := _store.save(slot, snapshot)
	if saved.ok:
		_last_receipt = null
	return saved


func _read_profile() -> GameResult:
	var loaded := _store.load("profile")
	if not loaded.ok:
		if loaded.error.code != GameConstants.ERROR_SAVE_NOT_FOUND:
			return loaded
		var backup := _store.load_backup("profile")
		if backup.ok:
			return _failure(
				GameConstants.ERROR_SAVE_CORRUPT, "error.profile.backup_requires_recovery"
			)
		if backup.error.code != GameConstants.ERROR_SAVE_NOT_FOUND:
			return backup
		return GameResult.success(ProfileMerge.default_profile())
	var decoded := SnapshotCodec.decode_document(loaded.data, "profile")
	if not decoded.ok:
		return decoded
	var issues := ProfileMerge.validate(decoded.data.payload)
	if not issues.is_empty():
		return GameResult.failure(
			ApiError.new(
				GameConstants.ERROR_SAVE_CORRUPT, "error.profile.invalid", {"issues": Array(issues)}
			)
		)
	return GameResult.success(decoded.data.payload)


func _commit_pending_profile(defer_cleanup: bool = false) -> GameResult:
	var status := {
		"profile_merge": "not_pending",
		"profile_cleanup": "not_needed",
		"profile_error": null,
		"cleanup_error": null
	}
	if not _state.profile_merge_pending:
		_set_profile_status(status)
		return GameResult.success(status)
	status.profile_merge = "failed"
	status.profile_cleanup = "pending"
	var profile := _read_profile()
	var merged: GameResult = (
		ProfileMerge.merge(profile.data, _state.terminal_summary) if profile.ok else profile
	)
	if merged.ok:
		var encoded := SnapshotCodec.encode_document("profile", merged.data)
		merged = _write_checkpoint("profile", encoded.data) if encoded.ok else encoded
	if not merged.ok:
		status.profile_error = merged.error
		_set_profile_status(status)
		return GameResult.success(status)
	status.profile_merge = "merged"
	if not defer_cleanup:
		var working := _state.copy_for_write()
		working.profile_merge_pending = false
		var cleaned := _save_state(working)
		if cleaned.ok:
			_state = working
			_last_receipt = cleaned.data
			status.profile_cleanup = "cleared"
		else:
			status.profile_cleanup = "failed"
			status.cleanup_error = cleaned.error
	_set_profile_status(status)
	return GameResult.success(status)


func _set_profile_status(status: Dictionary) -> void:
	_profile_status = status.duplicate(true)
	for key in ["profile_error", "cleanup_error"]:
		if _profile_status[key] is ApiError:
			_profile_status[key] = _profile_status[key].to_dictionary()


func _valid_settings(payload: Dictionary) -> bool:
	for key in payload:
		if key not in ["autosave", "audio", "presentation"]:
			return false
	return payload.get("autosave") is bool and (not payload.has("audio") or _valid_audio_settings(payload.audio)) and (not payload.has("presentation") or _valid_presentation(payload.presentation))


func _valid_presentation(value: Variant) -> bool:
	return value is Dictionary and value.size() == 3 and value.get("text_scale") is int and value.text_scale in [100, 125, 150] and value.get("reduced_motion") is bool and value.get("animation_speed") is int and value.animation_speed in [0, 1, 2, 4]


func get_presentation_settings() -> Dictionary:
	return _presentation.duplicate(true)


func _valid_audio_settings(value: Variant) -> bool:
	if not value is Dictionary or value.size() != 6 or not value.get("muted") is bool:
		return false
	for bus in ["Master", "Music", "Ambience", "SFX", "UI"]:
		if not value.get(bus) is int or value[bus] < 0 or value[bus] > 100:
			return false
	return true


func get_audio_settings() -> Dictionary:
	return _audio_settings.duplicate(true)


func _publish_run_step(working: SessionState, step: RunStep) -> void:
	working.run = step.state
	working.random_snapshot = step.rng_states.duplicate(true)
	if step.run_summary != null:
		working.terminal_summary = step.run_summary.copy()
		working.profile_merge_pending = true


func _accepted(events: Array[RuleEvent], labels: Dictionary = {}, starting: bool = false) -> ActionResult:
	for index in events.size():
		var event := events[index]
		event.index = index
		_state.event_log.append(
			{
				"run_id": _state.run.run_id,
				"revision": _state.revision,
				"index": index,
				"type": String(event.type),
				"source_id": event.source_id,
				"target_ids": event.target_ids.duplicate(),
				"data": event.data.duplicate(true),
				"source_label": labels.get(event.source_id, _label(event.source_id)),
				"target_labels": event.target_ids.map(func(id): return labels.get(id, _label(id))),
			}
		)
	while _state.event_log.size() > EVENT_LOG_LIMIT:
		_state.event_log.pop_front()
	var result := ActionResult.new(get_view())
	result.accepted = true
	result.events.assign(events)
	result.stable = _state.pending_choice == null
	result.profile_merge = &"pending" if _state.profile_merge_pending else &"not_pending"
	result.profile_cleanup = &"pending" if _state.profile_merge_pending else &"not_needed"
	if result.stable and _autosave:
		var saved := save_current(false)
		if saved.ok:
			result.persistence = GameConstants.PERSISTENCE_SAVED
			result.profile_merge = saved.data.profile_merge
			result.profile_error = saved.data.profile_error
			result.profile_cleanup = saved.data.profile_cleanup
			result.cleanup_error = saved.data.cleanup_error
		else:
			result.persistence = GameConstants.PERSISTENCE_FAILED
			result.save_error = saved.error
		result.view = get_view()
	_record_run_events(events, starting)
	return result


func _capture_labels(state: SessionState) -> Dictionary:
	var labels := {}
	for card in state.run.cards:
		labels[card.card_id] = "card.%s.name" % card.definition_id
	if state.battle != null:
		for id in state.battle.source_registry:
			var source: Dictionary = state.battle.source_registry[id]
			labels[id] = "%s.%s.name" % [source.get("kind", ""), source.get("definition_id", "")]
	return labels


func _label(instance_id: String) -> String:
	if instance_id.is_empty():
		return ""
	if _state.battle != null:
		var source: Dictionary = _state.battle.source_registry.get(instance_id, {})
		if not source.is_empty():
			return "%s.%s.name" % [source.get("kind", ""), source.get("definition_id", "")]
	for card in _state.run.cards:
		if card.get("card_id", "") == instance_id:
			return "card.%s.name" % card.definition_id
	return instance_id


func _choice(value: Variant) -> ChoiceRequest:
	if value == null:
		return null
	var candidates: Array[ChoiceOption] = []
	for option in value.get("candidates", []):
		candidates.append(
			ChoiceOption.new(option.id, option.get("label_key", ""), option.get("preview", {}))
		)
	return ChoiceRequest.new(
		value.choice_id,
		StringName(value.kind),
		candidates,
		value.get("min_count", 0),
		value.get("max_count", 0),
		value.get("prompt_key", ""),
		value.get("source_card_id"),
		value.get("effect_amount")
	)


func _battle_view(
	battle: BattleState,
	catalog_override: ContentDB = null,
	engine_override: BattleEngine = null,
	character_id: String = ""
) -> Dictionary:
	var hand: Array[Dictionary] = []
	for id in battle.zones.get("hand", []):
		hand.append(_card_view(battle, id, engine_override))
	var zones_public := {}
	for zone in ["draw", "discard", "exhaust"]:
		var cards: Array[Dictionary] = []
		for id in battle.zones.get(zone, []):
			cards.append(_card_view(battle, id, engine_override))
		if zone == "draw":
			# Publish membership only. Never leak the actual extraction sequence.
			cards.sort_custom(func(a, b):
				return "%s|%s|%s" % [a.definition_id, a.get("upgrade_level", 0), a.card_id] < "%s|%s|%s" % [b.definition_id, b.get("upgrade_level", 0), b.card_id])
		zones_public[zone] = cards
	var counts := {}
	for zone in battle.zones:
		counts[zone] = battle.zones[zone].size()
	var effect_sources := {battle.character_id: str(battle.player.get("entity_id", ""))}
	# Initial runtime cards need not have entries in source_registry. They still
	# have an explicit player owner; expose that read-only presentation mapping.
	for card_id in battle.card_by_id:
		effect_sources[str(card_id)] = str(battle.player.get("entity_id", ""))
	for ability in battle.v3.get("abilities", []):
		if ability is Dictionary:
			effect_sources[str(ability.get("ability_id", ""))] = str(battle.player.get("entity_id", ""))
	for id in battle.source_registry:
		var source: Dictionary = battle.source_registry[id]
		match str(source.get("kind", "")):
			"card", "character":
				effect_sources[id] = str(battle.player.get("entity_id", ""))
			"task", "unit":
				effect_sources[id] = str(id)
	var engine := engine_override if engine_override != null else _battle_engine
	var status_catalog := catalog_override if catalog_override != null else _catalog
	var status_rules := {}
	if status_catalog != null and status_catalog.get_info() != null:
		var rules := status_catalog.get_definition("ruleset", status_catalog.get_info().ruleset_id)
		if rules.ok:
			status_rules = rules.data.get("statuses", {}).duplicate(true)
	var tasks: Array = []
	var intent_previews := engine.preview_enemy_intents(battle)
	for task in battle.tasks:
		var item := _task_view(task, status_catalog)
		item.merge(intent_previews.get(str(task.get("task_id", "")), {}), true)
		item.intent_waiting = int(item.get("eligible_round", 1)) > battle.round_index
		var intent: Dictionary = item.get("intent_snapshot", {})
		if status_catalog != null and intent.has("add_card"):
			var card := status_catalog.get_definition("card", str(intent.add_card.get("card", "")))
			item.intent_adds_burden = card.ok and (card.data.get("type") == "burden" or card.data.get("unplayable", false))
		var summon_key := BattleState.counter_key(
			GameConstants.COUNTER_SCOPE_BATTLE, str(item.get("task_id", "")), &"summon"
		)
		item.intent_summon_used = int(battle.counters.get(summon_key, 0)) > 0
		item.taunting = (
			bool(item.get("taunt", false))
			and int(item.get("work_remaining", 0)) > 0
			and int(item.get("eligible_round", 1)) <= battle.round_index
		)
		tasks.append(item)
	return {
		"battle_id": battle.battle_id,
		"node_id": battle.node_id,
		"encounter_id": battle.encounter_id,
		"phase": battle.phase,
		"round_index": battle.round_index,
		"ddl": battle.ddl,
		"player": battle.player.duplicate(true),
		"v3": battle.v3.duplicate(true),
		"character_info": _character_info(battle, character_id),
		"hand": hand,
		"units": battle.units.duplicate(true),
		"tasks": tasks,
		"statuses": battle.statuses.duplicate(true),
		"status_rules": status_rules,
		"scene": battle.scene.duplicate(true) if battle.scene is Dictionary else null,
		"zone_counts": counts,
		"zones_public": zones_public,
		"effect_sources": effect_sources,
	}


func _test_battle_view(battle: BattleState) -> Dictionary:
	var service := test_service()
	return _battle_view(battle, service.catalog, service.engine, battle.character_id)


func _character_info(battle: BattleState, character_id: String = "") -> Dictionary:
	var turn: Dictionary = battle.v3.get("turn", {})
	var id := character_id
	if id.is_empty() and _state != null:
		id = str(_state.run.character_id)
	if id.is_empty():
		id = battle.character_id
	var result := {"character_id": id, "previous_type": str(turn.get("previous_card_type", "")), "abilities": battle.v3.get("abilities", []).size()}
	match id:
		"P01":
			result.passive_available = not bool(turn.get("retrieved_strategy", false))
		"P03":
			result.passive_available = not bool(turn.get("compound_used", false))
		"P04":
			result.passive_available = not bool(turn.get("p04_passive_used", false))
			result.synergy = int(battle.v3.get("synergy", 0))
		"P02":
			result.paper = battle.v3.get("paper", {}).duplicate(true)
	return result


func _task_view(task: Dictionary, catalog_override: ContentDB = null) -> Dictionary:
	var view := task.duplicate(true)
	var source := catalog_override if catalog_override != null else _catalog
	if source == null:
		return view
	var definition := source.get_definition("task", str(task.get("definition_id", "")))
	if not definition.ok:
		return view
	if bool(definition.data.get("taunt", false)):
		view["taunt"] = true
	var traits := {}
	for key in [
		"victory_required", "shield_persistent", "self_copy_every_round",
		"self_copy_interval", "self_copy_work_percent", "draw_reduction",
		"first_card_cost_bonus", "discard_on_first_card", "max_vitality_reduction",
		"on_complete_effects",
	]:
		if definition.data.has(key):
			traits[key] = definition.data[key]
	view["traits"] = traits
	var phases: Array = definition.data.get("phases", [])
	view["phase_count"] = phases.size()
	for index in phases.size():
		if str(phases[index].get("phase_key", "")) == str(task.get("phase_key", "")):
			view["phase_index"] = index + 1
			view["intent_phase"] = phases[index]
			break
	return view


func _card_view(battle: BattleState, card_id: String, engine_override: BattleEngine = null) -> Dictionary:
	var card: Dictionary = battle.card_by_id[card_id].duplicate(true)
	var engine_ref := engine_override if engine_override != null else _battle_engine
	if engine_ref == null:
		return card
	var face := engine_ref.resolve_face(battle, card_id)
	card["effective_card"] = face.data if face.ok else null
	card["face"] = face.data.duplicate(true) if face.ok else {}
	var quote := engine_ref.calculate_cost(battle, card_id)
	card["effective_cost"] = quote.data.cost if quote.ok else 0
	card["effective_vitality_cost"] = quote.data.vitality_cost if quote.ok else 0
	return card


func _reject(code: StringName, key: String) -> ActionResult:
	return ActionResult.rejected(ApiError.new(code, key), get_view())


func _failure(code: StringName, key: String) -> GameResult:
	return GameResult.failure(ApiError.new(code, key))


## Test room (isolated battle sandbox). These entries never touch formal saves.

var _test_service: TestRoomService


func test_service() -> TestRoomService:
	if _test_service == null:
		_test_service = TestRoomService.new(TestStore.new("user://relic_pilot/test_room" if _relic_pilot else "user://test_room"), Callable(self, "_test_battle_view"), RelicPilot.MANIFEST if _relic_pilot else NEW_RUN_MANIFEST)
	return _test_service


func has_test_room() -> bool:
	return _test_service != null and _test_service.active()


func get_test_room_options(include_details: bool = false) -> GameResult:
	return GameResult.success(test_service().options(include_details))


func get_test_compendium() -> GameResult:
	var loaded := test_service().read_catalogue()
	return CompendiumView.build(loaded.data, true) if loaded.ok else loaded


func get_test_node_options(seed: String) -> Array[Dictionary]:
	return test_service().node_options(seed)


func get_test_view() -> Dictionary:
	if _test_service == null or not _test_service.active():
		return {"screen": "closed"}
	return _test_service.view()


func start_test_room(config: Variant) -> ActionResult:
	var pilot_events: Array[RuleEvent] = []
	var started := test_service().start(config, pilot_events)
	if not started.ok:
		return ActionResult.rejected(started.error, get_view())
	var result := _test_accepted()
	result.events.assign(pilot_events)
	return result


func begin_test_edit(context: Variant) -> ActionResult:
	return test_service().begin_edit(context)


func cancel_test_edit(context: Variant) -> ActionResult:
	return test_service().cancel_edit(context)


func preview_test_patch(context: Variant, patch: Variant) -> GameResult:
	return test_service().preview_patch(context, patch)


func apply_test_patch(context: Variant, patch: Variant) -> ActionResult:
	return test_service().apply_patch(context, patch)


func set_test_switch(context: Variant, key: String, value: bool) -> ActionResult:
	var patch := _test_patch(context, [{"op": "set_switch", "key": key, "value": value}])
	return test_service().apply_patch(context, patch)


func submit_test_action(context: Variant, draft: Variant) -> ActionResult:
	return test_service().submit_action(context, draft)


func preview_test_action(context: Variant, draft: Variant) -> GameResult:
	return test_service().preview_action(context, draft)


func restore_test_checkpoint(context: Variant, checkpoint_id: String) -> ActionResult:
	return test_service().restore_checkpoint(context, checkpoint_id)


func step_test_history(context: Variant, direction: String) -> ActionResult:
	return test_service().step_history(context, direction)


func set_test_outcome(context: Variant, value: String) -> ActionResult:
	return test_service().set_outcome(context, value)


func restart_test_battle(
	context: Variant, origin: String, seed_mode: String, seed: String = ""
) -> ActionResult:
	return test_service().restart(context, origin, seed_mode, seed)


func finish_test_step(context: Variant) -> ActionResult:
	return test_service().submit_action(context, {"type": "end_turn", "payload": {}})


func pause_test_room(value: bool) -> bool:
	return test_service().pause(value)


func save_test_preset(name: String) -> GameResult:
	return test_service().save_preset(name)


func save_test_snapshot(name: String) -> GameResult:
	return test_service().save_snapshot(name)


func save_test_snapshot_with_patch(context: Variant, patch: Variant, name: String) -> GameResult:
	return test_service().save_snapshot_with_patch(context, patch, name)


func save_test_record(name: String) -> GameResult:
	return test_service().save_record(name)


func list_test_files(kind: String) -> Array[Dictionary]:
	return test_service().list_files(kind)


func load_test_preset(preset_id: String) -> ActionResult:
	return test_service().load_preset(preset_id)


func load_test_snapshot(snapshot_id: String) -> ActionResult:
	return test_service().load_snapshot(snapshot_id)


func delete_test_snapshot(snapshot_id: String) -> GameResult:
	return test_service().delete_snapshot(snapshot_id)


func load_test_record(record_id: String) -> ActionResult:
	return test_service().load_record(record_id)


func close_test_room(action: String = "discard") -> ActionResult:
	if _test_service == null or not _test_service.active():
		return ActionResult.rejected(
			ApiError.new(GameConstants.ERROR_TEST_ROOM_NOT_ACTIVE, "test.room.inactive"), get_view()
		)
	_test_service.close()
	var result := ActionResult.new(get_view())
	result.accepted = true
	return result


func _test_patch(context: Variant, ops: Array) -> Dictionary:
	var patch := {
		"schema_version": 1,
		"resolution_policy": "rollback",
		"ops": ops,
	}
	if typeof(context) == TYPE_DICTIONARY:
		patch["test_id"] = str(context.get("test_id", ""))
		patch["branch_id"] = int(context.get("branch_id", 0))
		patch["expected_revision"] = int(context.get("expected_revision", 0))
	return patch


func _test_accepted() -> ActionResult:
	var test_view := get_test_view()
	var session_view := SessionView.new()
	var test_state: Dictionary = test_view.get("test", {})
	session_view.revision = int(test_state.get("revision", 0))
	session_view.screen = GameConstants.SCREEN_BATTLE
	session_view.battle = test_view.get("battle", {})
	var result := ActionResult.new(session_view)
	result.accepted = true
	result.stable = test_view.get("pending_choice") == null
	return result
