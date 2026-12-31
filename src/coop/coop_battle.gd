class_name CoopBattle
extends RefCounted

const SHARED_FIELDS := [
	"battle_id", "encounter_id", "node_id", "difficulty", "exam_flags", "tasks",
	"round_index", "phase", "ddl", "next_creation_order", "next_instance_seq", "source_registry",
]

var _engine: BattleEngine
var _shared := {}
var _seats: Array[Dictionary] = []
var _rng_state := {}
var _ended := {}
var _end_action_version := 1
var _intent_targets := {}
var _random_targets := false
var _erosion_owners := {}
var _pending_seat := 0
var _outcome := {}
# Derived per battle revision. Never serialized or copied into a write draft.
var _hand_views := {}


func _init(engine: BattleEngine) -> void:
	_engine = engine


static func begin(catalog: ContentDB, inputs: Array[Dictionary], random_targets: bool = true) -> GameResult:
	if inputs.size() < CoopProtocol.MIN_SEATS or inputs.size() > CoopProtocol.MAX_SEATS:
		return _error(&"INVALID_ROSTER", "coop.battle.roster")
	var battle := CoopBattle.new(BattleEngine.new(catalog))
	battle._random_targets = random_targets
	var first: Dictionary = inputs[0]
	var rng_state: Variant = first.get("rng_state")
	var events: Array[RuleEvent] = []
	for index in inputs.size():
		var input := inputs[index].duplicate(true)
		for field in ["battle_id", "node_id", "encounter_id", "difficulty", "member_ids", "power_percent"]:
			if input.get(field) != first.get(field):
				return _error(&"INVALID_ROSTER", "coop.battle.shared_input")
		input.rng_state = rng_state
		var shared := BattleState.new(battle._shared) if index > 0 else null
		var begun := battle._engine.begin(input, shared)
		if not begun.ok:
			return begun
		var step: BattleStep = begun.data
		rng_state = step.rng_state
		battle._seats.append({})
		battle._capture(index + 1, step.state)
		events.append_array(step.events)
	battle._rng_state = rng_state
	battle._refresh_targets(events)
	for index in events.size():
		events[index].index = index
	return GameResult.success({"battle": battle, "events": events})


func preview(seat_no: int, draft: ActionDraft) -> GameResult:
	var gate := _gate(seat_no, draft)
	if not gate.ok:
		return gate
	return _engine.preview(_project(seat_no), draft)


func submit(seat_no: int, draft: ActionDraft) -> GameResult:
	var gate := _gate(seat_no, draft)
	if not gate.ok:
		return gate
	var work := _copy()
	var events: Array[RuleEvent] = []
	var applied := work._apply(seat_no, draft, events)
	if not applied.ok:
		return applied
	for index in events.size():
		events[index].index = index
	return GameResult.success({"battle": work, "events": events})


func _apply(seat_no: int, draft: ActionDraft, events: Array[RuleEvent]) -> GameResult:
	var state := _project(seat_no)
	if draft.type == &"cancel_end_turn":
		_ended.erase(seat_no)
		_engine._add_event(events, "seat_resumed_action", state.player.entity_id, [], {"seat_no": seat_no})
		return GameResult.success(null)
	if draft.type == GameConstants.ACTION_END_TURN:
		if _end_action_version >= 2 and draft.payload.has("confirm_round_end") and not draft.payload.confirm_round_end is bool:
			return _error(&"INVALID_COMMAND", "coop.battle.confirm_type")
		if _end_action_version >= 2 and _last_to_end(seat_no) and draft.payload.get("confirm_round_end") != true:
			return _error(&"ROUND_END_CONFIRMATION_REQUIRED", "coop.battle.confirm_round_end")
		var rules := _engine._loaded_ruleset()
		if not rules.ok:
			return rules
		var retention_payload := draft.payload.duplicate(true)
		if _end_action_version >= 2:
			retention_payload.erase("confirm_round_end")
		var retained := _engine._end_turn_retention(state, retention_payload, rules.data)
		if not retained.ok:
			return retained
		_ended[seat_no] = retained.data
		_engine._add_event(events, "seat_ended_action", state.player.entity_id, [], {"seat_no": seat_no})
	else:
		var applied := _engine.apply(state, draft, _rng_state)
		if not applied.ok:
			return applied
		var step: BattleStep = applied.data
		_rng_state = step.rng_state
		_pending_seat = 0 if step.pending_choice == null else seat_no
		events.append_array(step.events)
		_capture(seat_no, step.state)
		_apply_shared_triggers(seat_no, step.events)
		if not _outcome.is_empty():
			return _settle(seat_no, events)
	if _pending_seat != 0:
		return GameResult.success(null)
	_refresh_targets(events)
	for active in _living():
		if not _ended.has(active):
			return GameResult.success(null)
	return _run_round(events)


func _run_round(events: Array[RuleEvent]) -> GameResult:
	var rng := RandomSource.new()
	var restored := rng.restore_state(_rng_state)
	if not restored.ok:
		return restored
	var rules_result := _engine._loaded_ruleset()
	if not rules_result.ok:
		return rules_result
	var rules: Dictionary = rules_result.data
	for seat_no in _living():
		var state := _project(seat_no)
		var mark := events.size()
		var action := _engine._finish_player_action(state, _ended[seat_no], rules, rng, events)
		if not action.ok:
			return action
		_capture(seat_no, state)
		_apply_shared_triggers(seat_no, events.slice(mark))
		if not _outcome.is_empty():
			_rng_state = rng.export_state().to_dictionary()
			return _settle(seat_no, events)
	var enemy := _run_enemy(rng, rules, events)
	if not enemy.ok:
		return enemy
	if not _outcome.is_empty():
		_rng_state = rng.export_state().to_dictionary()
		return enemy
	var living := _living()
	for seat_no in living:
		var state := _project(seat_no)
		var mark := events.size()
		var ended := _engine._finish_player_round(state, rng, events)
		if not ended.ok:
			return ended
		_capture(seat_no, state)
		_apply_shared_triggers(seat_no, events.slice(mark))
		if not _outcome.is_empty():
			_rng_state = rng.export_state().to_dictionary()
			return _settle(seat_no, events)
	var round_owner: int = _living().front()
	var hold_ddl := false
	for seat_no in _living():
		var state := _project(seat_no)
		if _engine._try_hold_ddl(state, events):
			_capture(seat_no, state)
			hold_ddl = true
			break
	var shared := _project(round_owner)
	if not hold_ddl:
		var ddl_before := shared.ddl
		shared.ddl = maxi(0, ddl_before - 1)
		_engine._add_event(events, "ddl_ticked", "", [], {"before": ddl_before, "after": shared.ddl})
	if shared.ddl == 0 and _engine._has_required_task(shared):
		_engine._finish_battle(shared, "lost", "deadline_expired", events)
		_capture(round_owner, shared)
		_rng_state = rng.export_state().to_dictionary()
		return _settle(round_owner, events)
	var previous_round := shared.round_index
	var advanced := _engine._advance_round(shared, rules, events)
	if not advanced.ok:
		return advanced
	_capture(round_owner, shared)
	for seat_no in _living():
		var state := _project(seat_no)
		var mark := events.size()
		var prepared := _engine._run_player_prepare(state, rules, previous_round, rng, events)
		if not prepared.ok:
			return prepared
		_capture(seat_no, state)
		_apply_shared_triggers(seat_no, events.slice(mark))
		if not _outcome.is_empty():
			_rng_state = rng.export_state().to_dictionary()
			return _settle(seat_no, events)
	_ended.clear()
	_intent_targets.clear()
	_refresh_targets(events, rng)
	_rng_state = rng.export_state().to_dictionary()
	return GameResult.success(null)


func _run_enemy(rng: RandomSource, rules: Dictionary, events: Array[RuleEvent]) -> GameResult:
	var actor: int = _living().front()
	var board := _project(actor)
	_engine._set_phase(board, events, "enemy_prepare")
	for task: Dictionary in board.tasks:
		if not _engine._retains_shield(task):
			task.shield = 0
	_capture(actor, board)
	var erosion_bonus_used: Dictionary = {}
	for task_id: String in _task_ids():
		var owner: int = _erosion_owners.get(task_id, actor)
		var state := _project(owner)
		var mark := events.size()
		var erosion := _engine._v3_erosion_window(
			state, rng, events, task_id, erosion_bonus_used.get(owner, false)
		)
		if not erosion.ok:
			return erosion
		erosion_bonus_used[owner] = erosion.data == true
		_capture(owner, state)
		_apply_shared_triggers(owner, events.slice(mark))
		if not _outcome.is_empty():
			return _settle(owner, events)
	_shared.phase = "enemy_skill"
	var pending_summons: Array[Dictionary] = []
	var pending_transforms: Array[Dictionary] = []
	_refresh_targets(events, rng)
	for task_id: String in _task_ids():
		if not _intent_targets.has(task_id):
			continue
		var seat_no: int = _intent_targets[task_id]
		var state := _project(seat_no)
		var index := _engine._task_index(state, task_id)
		var skill := _engine._execute_intent_skill(
			state, index, state.tasks[index].intent_snapshot, rng, events, pending_summons, pending_transforms
		)
		if not skill.ok:
			return skill
		_capture(seat_no, state)
	_shared.phase = "enemy_pressure"
	for task_id: String in _task_ids():
		if not _intent_targets.has(task_id):
			continue
		var seat_no: int = _intent_targets[task_id]
		var state := _project(seat_no)
		var index := _engine._task_index(state, task_id)
		var task: Dictionary = state.tasks[index]
		var intent: Dictionary = task.intent_snapshot
		var pressure := _pressure(state, task, rules)
		for segment in maxi(1, int(intent.get("pressure_times", 1))):
			if pressure > 0:
				_apply_enemy_pressure(task_id, pressure, bool(intent.get("pressure_all", false)), segment, events)
				if not _outcome.is_empty():
					return _settle(_intent_targets[task_id], events)
				_refresh_targets(events, rng)
			if seat_no != _intent_targets[task_id]:
				seat_no = _intent_targets[task_id]
				pressure = _pressure(_project(seat_no), task, rules)
		if bool(intent.get("self_destruct", false)):
			seat_no = _intent_targets[task_id]
			state = _project(seat_no)
			_engine._self_destruct_task(state, _engine._task_index(state, task_id), events)
			_capture(seat_no, state)
			if not _outcome.is_empty():
				return _settle(seat_no, events)
	actor = _living().front()
	board = _project(actor)
	var finished := _engine._finish_enemy_action(board, pending_transforms, pending_summons, events)
	if not finished.ok:
		return finished
	_capture(actor, board)
	return GameResult.success(null)


func _pressure(state: BattleState, task: Dictionary, rules: Dictionary) -> int:
	var counters := {}
	var unit_count := 0
	for seat: Dictionary in _seats:
		if not seat.retired:
			unit_count += seat.units.size()
		for card_type in task.intent_snapshot.get("pressure_per_card_type", {}):
			var key := BattleState.counter_key(&"battle", "card_type:" + str(card_type), &"played")
			counters[key] = int(counters.get(key, 0)) + int(seat.counters.get(key, 0))
	return _engine.intent_pressure(state, task, rules, {"unit_count": unit_count, "counters": counters})


func _apply_enemy_pressure(task_id: String, amount: int, area: bool, segment: int, events: Array[RuleEvent]) -> void:
	var target: int = _intent_targets[task_id]
	var recipients: Array = _living() if area else [target]
	for seat_no: int in recipients:
		var state := _project(seat_no)
		state.defer_outcome_check = area
		_engine._apply_pressure(state, amount, area, events, segment, task_id)
		_capture(seat_no, state)
	if area:
		var living := _living()
		var representative: int = target if living.is_empty() else living.front()
		var state := _project(representative)
		_engine._check_battle_outcome(state, events)
		_capture(representative, state)
		if not _outcome.is_empty():
			_intent_targets[task_id] = representative


func _gate(seat_no: int, draft: ActionDraft) -> GameResult:
	if seat_no < 1 or seat_no > _seats.size():
		return _error(&"INVALID_SEAT", "coop.battle.seat")
	if not _outcome.is_empty():
		return _error(&"BATTLE_FINISHED", "coop.battle.finished")
	if draft == null:
		return _error(&"INVALID_ACTION", "coop.battle.action")
	if _pending_seat != 0:
		if _pending_seat != seat_no or draft.type != GameConstants.ACTION_CONFIRM_CHOICE:
			return _error(&"CHOICE_PENDING", "coop.battle.choice_pending")
		return GameResult.success(null)
	if draft.type == GameConstants.ACTION_CONFIRM_CHOICE:
		return _error(&"STALE_PHASE", "coop.battle.no_choice")
	if draft.type == &"cancel_end_turn":
		if not draft.payload.is_empty():
			return _error(&"INVALID_COMMAND", "coop.battle.cancel_payload")
		if _end_action_version < 2 or not _ended.has(seat_no) or not seat_no in _living():
			return _error(&"SEAT_ACTION_CLOSED", "coop.battle.cancel_closed")
		return GameResult.success(null)
	if int(_seats[seat_no - 1].player.vitality) == 0 or _ended.has(seat_no):
		return _error(&"SEAT_ACTION_CLOSED", "coop.battle.seat_closed")
	return GameResult.success(null)


func _last_to_end(seat_no: int) -> bool:
	for number in _living():
		if number != seat_no and not _ended.has(number):
			return false
	return true


func _settle(resolved_by: int, events: Array[RuleEvent]) -> GameResult:
	for seat_no in range(1, _seats.size() + 1):
		if seat_no == resolved_by:
			continue
		var state := _project(seat_no)
		if _outcome.result == "won" and int(state.player.vitality) > 0:
			_engine._run_victory_bonus(state, events)
			_capture(seat_no, state)
	return GameResult.success(null)


func result_for_seat(seat_no: int) -> Dictionary:
	if seat_no < 1 or seat_no > _seats.size() or _outcome.is_empty():
		return {}
	var state := _project(seat_no)
	var vitality := int(state.player.vitality)
	return {
		"battle_id": state.battle_id, "result": _outcome.result, "reason": _outcome.reason,
		"remaining_vitality": maxi(1, vitality) if _outcome.result == "won" else vitality,
		"summary": {"rx_rescue": true} if BattleRelicPilot.used(state, "RX-C39") > 0 else {},
	}


func _task_ids() -> Array:
	return _shared.tasks.map(func(task): return task.task_id)


func _refresh_targets(events: Array[RuleEvent], round_rng: RandomSource = null) -> void:
	var living := _living()
	if living.is_empty():
		return
	var eligible: Array = _shared.tasks.filter(func(task): return task.eligible_round <= _shared.round_index)
	var local_rng: RandomSource
	var targets := {}
	for task: Dictionary in eligible:
		var chosen: int = _intent_targets.get(task.task_id, 0)
		if not living.has(chosen):
			if _random_targets:
				if round_rng == null and local_rng == null:
					local_rng = RandomSource.new()
					local_rng.restore_state(_rng_state)
				var rng := round_rng if round_rng != null else local_rng
				chosen = living[rng.draw_int("battle", 0, living.size() - 1).data]
			else:
				chosen = _legacy_target(living)
			_engine._add_event(events, "intent_target_changed", task.task_id, [], {"seat_no": chosen})
		targets[task.task_id] = chosen
	_intent_targets = targets
	if local_rng != null:
		_rng_state = local_rng.export_state().to_dictionary()


func _legacy_target(living: Array[int]) -> int:
	var chosen: int = living.front()
	for seat_no in living:
		var candidate: Dictionary = _seats[seat_no - 1].player
		var incumbent: Dictionary = _seats[chosen - 1].player
		if candidate.vitality * incumbent.max_vitality < incumbent.vitality * candidate.max_vitality:
			chosen = seat_no
	return chosen


func _living() -> Array[int]:
	var result: Array[int] = []
	for index in _seats.size():
		if not _seats[index].get("retired", false) and int(_seats[index].player.vitality) > 0:
			result.append(index + 1)
	return result


func _apply_shared_triggers(seat_no: int, events: Array[RuleEvent]) -> void:
	var advanced := false
	for event in events:
		if event.type == &"status_gained" and event.data.status_definition_id == "erosion" and int(event.data.amount) > 0:
			_erosion_owners[event.target_ids[0]] = seat_no
		if event.type == &"task_advanced":
			advanced = true
	if advanced:
		for observer in _living():
			if observer != seat_no:
				var state := _project(observer)
				_engine._rx_roster.stage(state)
				_capture(observer, state)


func _project(seat_no: int) -> BattleState:
	var personal: Dictionary = _seats[seat_no - 1]
	var joined := _shared.merged(personal)
	joined.statuses = _shared.statuses + personal.statuses
	joined.counters = _shared.counters.merged(personal.counters)
	var state := BattleState.new(joined)
	state.other_living_players = _living().size() - (1 if int(state.player.vitality) > 0 else 0)
	return state


func _capture(seat_no: int, state: BattleState) -> void:
	_hand_views.clear()
	var retired: bool = _seats[seat_no - 1].get("retired", false)
	if retired:
		state.player.vitality = 0
	var personal := state.to_dictionary()
	personal["retired"] = retired or (int(state.player.vitality) == 0 and _pending_seat != seat_no)
	for field in SHARED_FIELDS:
		_shared[field] = personal[field]
		personal.erase(field)
	_shared.statuses = []
	var private_statuses: Array[Dictionary] = []
	for status: Dictionary in personal.statuses:
		if _shared.source_registry.get(status.target_id, {}).get("kind") == "task":
			_shared.statuses.append(status)
		else:
			private_statuses.append(status)
	personal.statuses = private_statuses
	_shared.counters = {}
	var private_counters := {}
	for key: String in personal.counters:
		# The enemy's summon-once flag is scoped to the task across targeted seats.
		if key.ends_with("|summon") and _shared.source_registry.get(key.trim_prefix("battle|").trim_suffix("|summon"), {}).get("kind") == "task":
			_shared.counters[key] = personal.counters[key]
		else:
			private_counters[key] = personal.counters[key]
	personal.counters = private_counters
	_seats[seat_no - 1] = personal
	if state.outcome is Dictionary and _outcome.is_empty():
		_outcome = {"result": state.outcome.result, "reason": state.outcome.reason}


func view(seat_no: int, live: bool = true) -> Dictionary:
	if seat_no < 1 or seat_no > _seats.size():
		return {}
	var state := _project(seat_no)
	var teammates: Array[Dictionary] = []
	for number in range(1, _seats.size() + 1):
		var seat: Dictionary = _seats[number - 1]
		var entry := {
			"seat_no": number, "character_id": seat.character_id,
			"vitality": seat.player.vitality, "max_vitality": seat.player.max_vitality,
			"ended": _ended.has(number), "retired": int(seat.player.vitality) == 0,
		}
		if live:
			entry["relax"] = seat.player.get("relax", 0)
			entry["statuses"] = _display_statuses(seat.statuses, str(seat.player.entity_id))
			if number != seat_no:
				entry["hand"] = _teammate_hand(number)
		teammates.append(entry)
	var personal := {
		"player": state.player, "hand": _own_hand(seat_no, state), "relics": state.relics,
		"units": state.units, "character_state": state.v3,
		"choice": state.resolution.get("choice") if _pending_seat == seat_no and state.resolution is Dictionary else null,
	}
	if live:
		var piles := {}
		for zone in ["draw", "discard", "exhaust"]:
			piles[zone] = _visible_cards(state, zone)
		piles.draw.sort_custom(func(a, b):
			return "%s|%s|%s" % [a.definition_id, a.get("upgrade_level", 0), a.card_id] < "%s|%s|%s" % [b.definition_id, b.get("upgrade_level", 0), b.card_id])
		personal["piles"] = piles
	var tasks: Array[Dictionary] = []
	for raw: Dictionary in state.tasks:
		var task := BattleEngine.task_view(raw, _engine._catalog) if live else raw.duplicate(true)
		task["target_seat_no"] = _intent_targets.get(task.task_id)
		if live:
			task["intent_waiting"] = int(task.get("eligible_round", 1)) > state.round_index
			task["taunting"] = task.get("taunt", false) and not task.intent_waiting and int(task.work_remaining) > 0
			var summon_key := BattleState.counter_key(GameConstants.COUNTER_SCOPE_BATTLE, task.task_id, &"summon")
			task["intent_summon_used"] = int(state.counters.get(summon_key, 0)) > 0
		tasks.append(task)
	var result := {
		"battle_id": state.battle_id, "round_index": state.round_index,
		"ddl": state.ddl, "phase": state.phase, "tasks": tasks, "team": teammates,
		"outcome": _outcome.duplicate(), "pending_seat_no": _pending_seat,
		"personal": personal,
	}
	if live:
		result["end_action_version"] = _end_action_version
		result["can_cancel_end"] = _end_action_version >= 2 and _ended.has(seat_no) and seat_no in _living() and _pending_seat == 0 and _outcome.is_empty()
		result["last_to_end"] = _end_action_version >= 2 and not _ended.has(seat_no) and seat_no in _living() and _last_to_end(seat_no)
		var rules := _engine._loaded_ruleset()
		result["status_rules"] = rules.data.get("statuses", {}) if rules.ok else {}
		result["statuses"] = _display_statuses(_shared.get("statuses", []))
	return result


func _display_statuses(statuses: Array, target: String = "") -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for status: Dictionary in statuses:
		if target.is_empty() or status.target_id == target:
			result.append({"target_id": status.target_id if target.is_empty() else "", "status_id": status.status_id, "stacks": status.stacks})
	return result


func _own_hand(seat_no: int, state: BattleState) -> Array[Dictionary]:
	_ensure_hand_views(seat_no, state)
	return _hand_views[seat_no].owner.duplicate(true)


func _teammate_hand(seat_no: int) -> Array[Dictionary]:
	if not _hand_views.has(seat_no):
		_ensure_hand_views(seat_no, _project(seat_no))
	return _hand_views[seat_no].teammate.duplicate(true)


func _ensure_hand_views(seat_no: int, state: BattleState) -> void:
	if _hand_views.has(seat_no):
		return
	var owner := _visible_cards(state, "hand")
	var teammate: Array[Dictionary] = []
	for card in owner:
		var visible := {"definition_id": card.definition_id, "upgrade_level": card.get("upgrade_level", 0)}
		if card.has("face"):
			var face: Dictionary = card.face.duplicate(true)
			face.erase("card_instance_id")
			face.erase("origin_card_id")
			visible.face = face
		if card.has("effective_cost"):
			visible.effective_cost = card.effective_cost
			visible.effective_vitality_cost = card.effective_vitality_cost
		teammate.append(visible)
	_hand_views[seat_no] = {"owner": owner, "teammate": teammate}


func _visible_cards(state: BattleState, zone: String) -> Array[Dictionary]:
	var cards: Array[Dictionary] = []
	for card_id: String in state.zones.get(zone, []):
		var card: Dictionary = state.card_by_id[card_id].duplicate(true)
		var face := _engine.resolve_face(state, card_id)
		var cost := _engine.calculate_cost(state, card_id)
		if face.ok:
			card.face = face.data
		if cost.ok:
			card.effective_cost = cost.data.cost
			card.effective_vitality_cost = cost.data.vitality_cost
		cards.append(card)
	return cards


func _copy() -> CoopBattle:
	var work := CoopBattle.new(_engine)
	work._shared = _shared.duplicate(true)
	work._seats.assign(_seats.duplicate(true))
	work._rng_state = _rng_state.duplicate(true)
	work._ended = _ended.duplicate(true)
	work._end_action_version = _end_action_version
	work._intent_targets = _intent_targets.duplicate()
	work._random_targets = _random_targets
	work._erosion_owners = _erosion_owners.duplicate()
	work._pending_seat = _pending_seat
	work._outcome = _outcome.duplicate()
	return work


static func _error(code: StringName, key: String) -> GameResult:
	return GameResult.failure(ApiError.new(code, key))
