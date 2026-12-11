class_name BattleEngine
extends RefCounted

var _catalog: ContentDB
var _card_rules: BattleCardRules
var _rx_roster: BattleRelicRoster


func _init(catalog: ContentDB = null) -> void:
	_catalog = catalog
	_card_rules = BattleCardRules.new(catalog)
	_rx_roster = BattleRelicRoster.new(self)


func set_catalog(catalog: ContentDB) -> void:
	_catalog = catalog
	_card_rules.set_catalog(catalog)


func resolve_face(state: BattleState, card_id: String) -> GameResult:
	return _card_rules.resolve_face(state, card_id)


func calculate_cost(state: BattleState, card_id: String) -> GameResult:
	var result := _card_rules.calculate_cost(state, card_id)
	if result.ok and _test_switch("no_cost"):
		var quote: Dictionary = result.data.duplicate(true)
		quote["cost"] = 0
		quote["vitality_cost"] = 0
		return GameResult.success(quote)
	return result


func _test_switch(key: String) -> bool:
	return _catalog is TestContent and bool((_catalog as TestContent).battle_switches.get(key, false))


func preview(state: BattleState, draft: ActionDraft) -> GameResult:
	if _catalog == null or _catalog.get_info() == null:
		return _failure(
			GameConstants.ERROR_ENGINE_NOT_READY,
			"battle.catalog.not_ready",
			{"operation": "preview"}
		)
	if state == null or draft == null:
		return _invalid_input("preview requires state and draft", {"path": "preview"})
	if not _is_known_battle_action(draft.type):
		return _invalid_input(
			"draft.type is unknown", {"path": "draft.type", "type": String(draft.type)}
		)
	if draft.type != GameConstants.ACTION_PLAY_CARD:
		return _failure(
			GameConstants.ERROR_ENGINE_NOT_READY,
			"battle.action.preview_not_ready",
			{"type": String(draft.type)}
		)

	var payload: Dictionary = draft.payload
	for key in payload:
		if key not in ["card_instance_id", "target_ids", "replace_unit_id"]:
			return _invalid_input(
				"draft.payload.%s is unknown" % key, {"path": "draft.payload.%s" % key}
			)
	if (
		not payload.has("card_instance_id")
		or typeof(payload.card_instance_id) != TYPE_STRING
		or payload.card_instance_id.is_empty()
	):
		return _invalid_input(
			"draft.payload.card_instance_id is required", {"path": "draft.payload.card_instance_id"}
		)
	var target_ids: Array[String] = []
	if payload.has("target_ids"):
		if typeof(payload.target_ids) != TYPE_ARRAY:
			return _invalid_input(
				"draft.payload.target_ids must be an array", {"path": "draft.payload.target_ids"}
			)
		for index in payload.target_ids.size():
			if typeof(payload.target_ids[index]) != TYPE_STRING:
				return _invalid_input(
					"draft.payload.target_ids items must be strings",
					{"path": "draft.payload.target_ids[%d]" % index}
				)
			target_ids.append(payload.target_ids[index])
	if (
		payload.has("replace_unit_id")
		and payload.replace_unit_id != null
		and typeof(payload.replace_unit_id) != TYPE_STRING
	):
		return _invalid_input(
			"draft.payload.replace_unit_id must be a string or null",
			{"path": "draft.payload.replace_unit_id"}
		)
	var replace_unit_id := ""
	if payload.has("replace_unit_id") and payload.replace_unit_id != null:
		replace_unit_id = payload.replace_unit_id

	var result := ActionPreview.new()
	var card_id: String = payload.card_instance_id
	var hand: Array = state.zones.get("hand", [])
	if not hand.has(card_id) or not state.card_by_id.has(card_id):
		_add_preview_error(
			result,
			GameConstants.ERROR_INVALID_TARGET,
			"error.play.card_not_in_hand",
			{"card_instance_id": card_id}
		)
		return _finish_preview(result)

	var face_result := _card_rules.resolve_face(state, card_id)
	if not face_result.ok:
		return face_result
	var face: Dictionary = face_result.data
	result.effective_card = face.duplicate(true)
	result.known_effects = _visible_effects(face)
	if bool(face.get("v3", false)):
		# A task card without a selection checks each candidate below. A selected
		# target must come from this draft, before a resolution has been created.
		if (str(face.get("target", "")) != "task" or not target_ids.is_empty()) and not _v3_requirements_met(state, face, target_ids):
			_add_preview_error(
				result,
				GameConstants.ERROR_INVALID_TARGET,
				"error.play.requirement_invalid",
				{"card_instance_id": card_id}
			)
		var per_turn := int(face.get("limits", {}).get("per_instance_per_turn", 0))
		if per_turn > 0 and not _test_switch("ignore_limits"):
			var limit_key := BattleState.counter_key(
				GameConstants.COUNTER_SCOPE_INSTANCE_ROUND, card_id, &"v3_play"
			)
			if int(state.counters.get(limit_key, 0)) >= per_turn:
				_add_preview_error(
					result,
					GameConstants.ERROR_LIMIT_REACHED,
					"error.battle.v3_card_limit",
					{"card_instance_id": card_id}
				)
		if state.character_id == "P02":
			var preview_name := str(face.get("name_key", face.get("id", "")))
			if _v3_paper(state).turn_names.has(preview_name) and not _test_switch("ignore_limits"):
				var preview_origin := str(
					state.card_by_id.get(card_id, {}).get("origin_card_id", "")
				)
				var preview_reuse := false
				for entry: Variant in _v3_paper(state).chapters:
					if (
						typeof(entry) == TYPE_DICTIONARY
						and str(entry.get("card_id", "")) == preview_origin
					):
						preview_reuse = true
						break
				if not preview_reuse:
					_add_preview_error(
						result,
						GameConstants.ERROR_INVALID_TARGET,
						"error.play.paper_name_used_turn",
						{"name": preview_name}
					)
		if bool(face.get("flags", {}).get("same_name_once_per_turn", false)) and not _test_switch("ignore_limits"):
			var played_name_key := BattleState.counter_key(
				GameConstants.COUNTER_SCOPE_ROUND,
				"played:" + str(face.get("id", "")),
				&"played"
			)
			if int(state.counters.get(played_name_key, 0)) > 0:
				_add_preview_error(
					result,
					GameConstants.ERROR_LIMIT_REACHED,
					"error.play.same_name_once_per_turn",
					{"definition_id": str(face.get("id", ""))}
				)
	result.costs = _preview_costs(state, card_id)
	if result.costs.is_empty():
		return _failure(
			GameConstants.ERROR_RESOLUTION_ERROR,
			"battle.cost.quote_failed",
			{"card_instance_id": card_id}
		)

	if state.phase == "awaiting_choice" or state.resolution != null:
		_add_preview_error(
			result, GameConstants.ERROR_CHOICE_PENDING, "error.battle.choice_pending", {}
		)
	elif state.phase != "player_action":
		_add_preview_error(
			result,
			GameConstants.ERROR_WRONG_PHASE,
			"error.battle.wrong_phase",
			{"phase": state.phase}
		)

	if bool(face.get("unplayable", false)):
		_add_preview_error(
			result,
			GameConstants.ERROR_UNPLAYABLE,
			"error.play.unplayable",
			{"card_instance_id": card_id, "definition_id": face.id}
		)

	if not _test_switch("ignore_limits"):
		_validate_preview_limit(result, state, face)
	_validate_preview_targets(result, state, face, target_ids, replace_unit_id)
	_validate_preview_resources(result, state, card_id)
	return _finish_preview(result)


func _is_known_battle_action(action_type: StringName) -> bool:
	return (
		action_type
		in [
			GameConstants.ACTION_PLAY_CARD,
			GameConstants.ACTION_END_TURN,
			GameConstants.ACTION_CONFIRM_CHOICE,
			GameConstants.ACTION_SET_ALLY_TARGET,
		]
	)


func _visible_effects(face: Dictionary) -> Array[Dictionary]:
	var effects: Array[Dictionary] = []
	for effect: Dictionary in face.get("pre_effects", []):
		effects.append(effect.duplicate(true))
	for effect: Dictionary in face.get("effects", []):
		effects.append(effect.duplicate(true))
	return effects


func _preview_costs(state: BattleState, card_id: String) -> Dictionary:
	var quote_result := calculate_cost(state, card_id)
	if not quote_result.ok:
		return {}
	var quote: Dictionary = quote_result.data
	return {
		"focus": quote.cost,
		"vitality": quote.vitality_cost,
		"quote": quote.duplicate(true),
	}


func _validate_preview_resources(
	result: ActionPreview, state: BattleState, card_id: String
) -> void:
	var quote_result := calculate_cost(state, card_id)
	if not quote_result.ok:
		return
	var quote: Dictionary = quote_result.data
	var available_focus: int = int(state.player.get("focus", 0))
	if not _test_switch("infinite_focus") and available_focus < int(quote.cost):
		_add_preview_error(
			result,
			GameConstants.ERROR_INSUFFICIENT_RESOURCE,
			"error.play.not_enough_focus",
			{"required": quote.cost, "available": available_focus}
		)
	var available_vitality: int = int(state.player.get("vitality", 0))
	var minimum_vitality := 1
	var info: ContentInfo = _catalog.get_info()
	var ruleset_result := _catalog.get_definition("ruleset", info.ruleset_id)
	if ruleset_result.ok:
		minimum_vitality = int(ruleset_result.data.battle.get("minimum_vitality_after_payment", 1))
	var payment: int = int(quote.vitality_cost)
	if not _test_switch("no_cost") and available_vitality - payment < minimum_vitality:
		_add_preview_error(
			result,
			GameConstants.ERROR_INSUFFICIENT_RESOURCE,
			"error.play.not_enough_vitality",
			{
				"required": payment,
				"available": available_vitality,
				"must_keep": minimum_vitality,
			}
		)


func _validate_preview_limit(result: ActionPreview, state: BattleState, face: Dictionary) -> void:
	var limit: Variant = face.get("limit")
	if typeof(limit) != TYPE_DICTIONARY:
		return
	var origin_card_id := str(face.get("origin_card_id", ""))
	var owner_key := origin_card_id if not origin_card_id.is_empty() else str(face.card_instance_id)
	var scope := StringName(str(limit.get("per", "")))
	var key := BattleState.counter_key(scope, owner_key, &"play_card")
	var used: int = int(state.counters.get(key, 0))
	if used >= int(limit.get("times", 0)):
		_add_preview_error(
			result,
			GameConstants.ERROR_LIMIT_REACHED,
			"error.play.limit_reached",
			{"card_instance_id": face.card_instance_id, "limit": limit.duplicate(true)}
		)


func _validate_preview_targets(
	result: ActionPreview,
	state: BattleState,
	face: Dictionary,
	target_ids: Array[String],
	replace_unit_id: String
) -> void:
	var target := str(face.get("target", ""))
	var area_primary := target == "all_tasks" and not _rx_area_primary_rule(state, face, result.costs.quote).is_empty()
	if area_primary:
		# The selected target only designates the relic bonus; the card still hits all tasks.
		target = "task"
	if target == "self" and _catalog.get_info().id == RelicPilot.ROSTER and _has_effect(face, "summon_partner"):
		_validate_summon_replacement(result, state, face, target_ids, replace_unit_id)
		return
	if target in ["self", "all_tasks"]:
		if not target_ids.is_empty() or not replace_unit_id.is_empty():
			_add_preview_error(
				result,
				GameConstants.ERROR_INVALID_TARGET,
				"error.play.unexpected_target",
				{"target": target, "target_ids": target_ids, "replace_unit_id": replace_unit_id}
			)
		return
	if target not in ["task", "unit"]:
		_add_preview_error(
			result,
			GameConstants.ERROR_CONTENT_INVALID,
			"battle.card.target_invalid",
			{"definition_id": face.get("id", ""), "target": target}
		)
		return

	if target == "unit" and _has_effect(face, "summon_unit"):
		_validate_summon_replacement(result, state, face, target_ids, replace_unit_id)
		return
	if not replace_unit_id.is_empty():
		_add_preview_error(
			result,
			GameConstants.ERROR_INVALID_TARGET,
			"error.play.unexpected_replacement",
			{"replace_unit_id": replace_unit_id}
		)
	var candidates := _target_candidates(state, target, not area_primary)
	var had_candidates := not candidates.is_empty()
	if str(face.get("target", "")) == "task" and bool(face.get("v3", false)):
		candidates = candidates.filter(func(candidate: Dictionary) -> bool:
			return _v3_requirements_met(state, face, [str(candidate.id)])
		)
	if target_ids.is_empty():
		if candidates.is_empty():
			_add_preview_error(
				result,
				GameConstants.ERROR_INVALID_TARGET,
				"error.play.requirement_invalid" if had_candidates else "error.play.no_target",
				{"target": target}
			)
		else:
			(
				result
				. required_selections
				. append(
					{
						"field": "target_ids",
						"kind": target,
						"candidates": candidates.duplicate(true),
						"min_count": 1,
						"max_count": 1,
					}
				)
			)
			_add_preview_error(
				result,
				GameConstants.ERROR_INVALID_TARGET,
				"error.play.relic_primary_required" if area_primary else "error.play.target_required",
				{"field": "target_ids", "target": target}
			)
		return
	if target_ids.size() != 1 or not _candidate_ids(candidates).has(target_ids[0]):
		_add_preview_error(
			result,
			GameConstants.ERROR_INVALID_TARGET,
			"error.play.invalid_target",
			{"target": target, "target_ids": target_ids}
		)


func _validate_summon_replacement(
	result: ActionPreview,
	state: BattleState,
	face: Dictionary,
	target_ids: Array[String],
	replace_unit_id: String
) -> void:
	if not target_ids.is_empty():
		_add_preview_error(
			result,
			GameConstants.ERROR_INVALID_TARGET,
			"error.play.unexpected_target",
			{"target_ids": target_ids}
		)
		return
	var slot_limit := 0
	var info: ContentInfo = _catalog.get_info()
	var ruleset_result := _catalog.get_definition("ruleset", info.ruleset_id)
	if ruleset_result.ok:
		slot_limit = int(ruleset_result.data.battle.get("unit_slots", 0))
	var candidates := _target_candidates(state, "unit")
	if candidates.size() < slot_limit:
		if not replace_unit_id.is_empty():
			_add_preview_error(
				result,
				GameConstants.ERROR_INVALID_TARGET,
				"error.play.unexpected_replacement",
				{"replace_unit_id": replace_unit_id}
			)
		return
	if replace_unit_id.is_empty():
		(
			result
			. required_selections
			. append(
				{
					"field": "replace_unit_id",
					"kind": "unit_replacement",
					"candidates": candidates.duplicate(true),
					"min_count": 1,
					"max_count": 1,
				}
			)
		)
		_add_preview_error(
			result,
			GameConstants.ERROR_INVALID_TARGET,
			"error.play.replacement_required",
			{"field": "replace_unit_id", "card_instance_id": face.card_instance_id}
		)
	elif not _candidate_ids(candidates).has(replace_unit_id):
		_add_preview_error(
			result,
			GameConstants.ERROR_INVALID_TARGET,
			"error.play.invalid_replacement",
			{"replace_unit_id": replace_unit_id}
		)


func _has_effect(face: Dictionary, op: String) -> bool:
	for effect: Dictionary in _visible_effects(face):
		if effect.get("op") == op:
			return true
	return false


func _target_candidates(state: BattleState, target: String, respect_taunt: bool = true) -> Array[Dictionary]:
	var candidates: Array[Dictionary] = []
	if target == "task":
		var has_taunt := respect_taunt and _has_taunting_task(state)
		for task: Dictionary in state.tasks:
			if int(task.get("work_remaining", 0)) <= 0:
				continue
			if int(task.get("eligible_round", 1)) > state.round_index:
				continue
			if has_taunt and not _task_has_taunt(state, str(task.get("task_id", ""))):
				continue
			var definition_result := _catalog.get_definition(
				"task", str(task.get("definition_id", ""))
			)
			var label_key := str(task.get("definition_id", ""))
			if definition_result.ok:
				label_key = str(definition_result.data.get("name_key", label_key))
			(
				candidates
				. append(
					{
						"id": str(task.get("task_id", "")),
						"label_key": label_key,
						"preview":
						{
							"work_remaining": int(task.get("work_remaining", 0)),
							"shield": int(task.get("shield", 0)),
						},
					}
				)
			)
	elif target == "unit":
		for unit: Dictionary in state.units:
			if int(unit.get("vitality", 1)) <= 0:
				continue
			var definition_result := _catalog.get_definition(
				"unit", str(unit.get("definition_id", ""))
			)
			var label_key := str(unit.get("definition_id", ""))
			if definition_result.ok:
				label_key = str(definition_result.data.get("name_key", label_key))
			(
				candidates
				. append(
					{
						"id": str(unit.get("unit_id", "")),
						"label_key": label_key,
						"preview": {"vitality": int(unit.get("vitality", 0))},
					}
				)
			)
	return candidates


func _candidate_ids(candidates: Array[Dictionary]) -> Array[String]:
	var ids: Array[String] = []
	for candidate: Dictionary in candidates:
		ids.append(str(candidate.get("id", "")))
	return ids


func _add_preview_error(
	result: ActionPreview, code: StringName, message_key: String, details: Dictionary
) -> void:
	result.blocking_errors.append(ApiError.new(code, message_key, details))


func _finish_preview(result: ActionPreview) -> GameResult:
	result.can_submit = result.required_selections.is_empty() and result.blocking_errors.is_empty()
	return GameResult.success(result)


func apply(state: BattleState, action: ActionDraft, rng_state: Dictionary) -> GameResult:
	if state == null or action == null:
		return _invalid_input("apply requires state and action", {"path": "apply"})
	if typeof(rng_state) != TYPE_DICTIONARY:
		return _invalid_input("rng_state must be a complete snapshot", {"path": "rng_state"})
	if (
		action.type
		not in [
			GameConstants.ACTION_PLAY_CARD,
			GameConstants.ACTION_CONFIRM_CHOICE,
			GameConstants.ACTION_END_TURN,
			GameConstants.ACTION_SET_ALLY_TARGET,
		]
	):
		return _failure(
			GameConstants.ERROR_ENGINE_NOT_READY,
			"battle.action.apply_not_ready",
			{"type": String(action.type)}
		)
	if action.type == GameConstants.ACTION_PLAY_CARD:
		var preview_result := preview(state, action)
		if not preview_result.ok:
			return preview_result
		var preview_value: ActionPreview = preview_result.data
		if not preview_value.can_submit:
			var error: ApiError = preview_value.blocking_errors[0]
			return GameResult.failure(error)
	elif action.type == GameConstants.ACTION_CONFIRM_CHOICE:
		if state.phase != "awaiting_choice" or typeof(state.resolution) != TYPE_DICTIONARY:
			return _failure(
				GameConstants.ERROR_WRONG_PHASE,
				"error.battle.no_pending_choice",
				{"phase": state.phase}
			)

	var rng := RandomSource.new("battle_apply")
	var restored := rng.restore_state(rng_state)
	if not restored.ok:
		return restored
	var working := state.copy()
	var events: Array[RuleEvent] = []
	var pending_choice: Variant = null
	if action.type == GameConstants.ACTION_PLAY_CARD:
		var started := _start_card_resolution(working, action.payload, rng, events)
		if not started.ok:
			return started
	elif action.type == GameConstants.ACTION_CONFIRM_CHOICE:
		var confirmed := _confirm_effect_choice(working, action.payload, events)
		if not confirmed.ok:
			return confirmed
	var continued: GameResult
	if action.type == GameConstants.ACTION_END_TURN:
		continued = _end_turn(working, action.payload, rng, events)
	elif action.type == GameConstants.ACTION_SET_ALLY_TARGET:
		continued = _set_ally_target(working, action.payload, events)
	else:
		continued = _continue_resolution(working, rng, events)
	if not continued.ok:
		return continued
	pending_choice = continued.data
	var result_snapshot: RandomSnapshot = rng.export_state()
	return GameResult.success(
		BattleStep.new(
			working,
			events,
			pending_choice,
			working.outcome,
			pending_choice == null,
			result_snapshot.to_dictionary()
		)
	)


func _start_card_resolution(
	state: BattleState, payload: Dictionary, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	var card_id: String = payload.card_instance_id
	var preview_result := preview(state, ActionDraft.new(GameConstants.ACTION_PLAY_CARD, payload))
	if not preview_result.ok or not preview_result.data.can_submit:
		return preview_result
	var quote_result := calculate_cost(state, card_id)
	if not quote_result.ok:
		return quote_result
	var quote: Dictionary = quote_result.data
	var face_result := _card_rules.resolve_face(state, card_id)
	if not face_result.ok:
		return face_result
	var face: Dictionary = face_result.data
	var card: Dictionary = state.card_by_id[card_id]
	if bool(face.get("v3", false)) and state.character_id == "P02":
		var paper_turn_name := str(face.get("name_key", face.get("id", "")))
		if _v3_paper(state).turn_names.has(paper_turn_name) and not _test_switch("ignore_limits"):
			var reuse_origin := str(card.get("origin_card_id", ""))
			var is_chapter_reuse := false
			for entry: Variant in _v3_paper(state).chapters:
				if (
					typeof(entry) == TYPE_DICTIONARY
					and str(entry.get("card_id", "")) == reuse_origin
				):
					is_chapter_reuse = true
					break
			if not is_chapter_reuse:
				return GameResult.failure(
					ApiError.new(
						GameConstants.ERROR_INVALID_TARGET,
						"error.play.paper_name_used_turn",
						{"name": paper_turn_name}
					)
				)
	var focus_before: int = int(state.player.get("focus", 0))
	var vitality_before: int = int(state.player.get("vitality", 0))
	state.player.focus = focus_before if _test_switch("infinite_focus") else focus_before - int(quote.cost)
	state.player.vitality = vitality_before - int(quote.vitality_cost)
	if state.player.focus != focus_before:
		_add_event(
			events,
			"focus_changed",
			str(state.player.get("entity_id", "")),
			[str(state.player.get("entity_id", ""))],
			{
				"before": focus_before,
				"after": state.player.focus,
				"delta": state.player.focus - focus_before,
				"reason": "card_payment",
			}
		)
	if int(quote.vitality_cost) > 0:
		_add_event(
			events,
			"vitality_changed",
			str(state.player.get("entity_id", "")),
			[str(state.player.get("entity_id", ""))],
			{
				"before": vitality_before,
				"after": state.player.vitality,
				"delta": state.player.vitality - vitality_before,
				"reason": "payment",
			}
		)
	var rx := {}
	if BattleRelicPilot.has_any(state):
		var declared: Array = payload.get("target_ids", [])
		var main := str(declared.front()) if not declared.is_empty() else ""
		var main_index := _task_index(state, main) if not main.is_empty() else -1
		var origin := str(card.get("origin_card_id", ""))
		rx = {
			"main": main if main_index >= 0 else "",
			"main_phase": _rx_task_phase(state, main),
			"main_order": int(state.tasks[main_index].entered_order) if main_index >= 0 else 0,
			"weak_at_play": _status_stacks(state,"weakness",main) > 0 if main_index >= 0 else false,
			"is_chapter": not face.get("chapter",{}).is_empty(),
			"main_debuff_kinds": _v3_debuff_kinds(state, main).size() if main_index >= 0 else 0,
			"base_cost": int(quote.base), "paid": int(quote.cost),
			"exam": face.get("exam", {}).get("condition") == "independent_answer" and state.exam_flags.has("independent_answer"),
			"paid_chapter_reuse": state.character_id == "P02" and int(quote.cost) > 0 and not origin.is_empty()
				and _v3_paper(state).chapters.any(func(entry): return entry is Dictionary and entry.get("card_id") == origin),
			"chapter_ran_naturally": int(state.counters.get(BattleState.counter_key(&"round", origin, &"rx_chapter_ran"), 0)) > 0,
			"check_work_search": face.get("type") == "strategy" and BattleRelicPilot.eligible(state, "RX-P01-15", 1)
				and not state.zones.hand.any(func(id): return _rx_card_type(state, str(id)) == "work"),
		}
		rx["area_primary_relic"] = _rx_area_primary_rule(state, face, quote)
		var phases := {}
		if state.character_id == "P03":
			for task in state.tasks:
				phases[str(task.task_id)] = _rx_task_phase(state, str(task.task_id))
		rx["phases"] = phases
	state.zones.hand.erase(card_id)
	state.zones.resolving.append(card_id)
	var owner_key := str(card.get("origin_card_id", ""))
	if owner_key.is_empty():
		owner_key = card_id
	var limit: Variant = face.get("limit")
	if typeof(limit) == TYPE_DICTIONARY:
		var counter_key := BattleState.counter_key(
			StringName(str(limit.get("per", ""))), owner_key, &"play_card"
		)
		state.counters[counter_key] = int(state.counters.get(counter_key, 0)) + 1
	var played_key := BattleState.counter_key(
		GameConstants.COUNTER_SCOPE_ROUND, "played:" + str(face.get("id", "")), &"played"
	)
	state.counters[played_key] = int(state.counters.get(played_key, 0)) + 1
	var any_played_key := BattleState.counter_key(
		GameConstants.COUNTER_SCOPE_ROUND, "played:any", &"played"
	)
	state.counters[any_played_key] = int(state.counters.get(any_played_key, 0)) + 1
	if int(state.counters[any_played_key]) == 1:
		var discard_result := _random_discard(state, _task_first_card_discard(state), rng, events)
		if not discard_result.ok:
			return discard_result
	var played_type := str(face.get("type", ""))
	if not played_type.is_empty():
		var type_key := BattleState.counter_key(
			GameConstants.COUNTER_SCOPE_BATTLE, "card_type:" + played_type, &"played"
		)
		state.counters[type_key] = int(state.counters.get(type_key, 0)) + 1
	if str(face.get("type", "")) == "work":
		var work_played_key := BattleState.counter_key(
			GameConstants.COUNTER_SCOPE_ROUND, "played:work", &"played"
		)
		state.counters[work_played_key] = int(state.counters.get(work_played_key, 0)) + 1
	for source: Dictionary in quote.get("sources", []):
		var counter_key := str(source.get("counter_key", ""))
		if counter_key.is_empty():
			continue # RX adjustments have their own committed receipt and counters.
		state.counters[counter_key] = int(state.counters.get(counter_key, 0)) + 1
		_add_event(
			events,
			"relic_triggered",
			str(source.get("relic_id", "")),
			[card_id],
			{
				"relic_id": str(source.get("relic_id", "")),
				"hook_index": int(source.get("hook_index", 0)),
				"at": "cost_quote",
			},
		)
	var target_ids: Array[String] = []
	if face.get("target") != "all_tasks":
		for target_id in payload.get("target_ids", []):
			target_ids.append(str(target_id))
	if face.get("target") == "all_tasks":
		for task: Dictionary in state.tasks:
			var task_id := str(task.get("task_id", ""))
			if (
				int(task.get("eligible_round", 1)) <= state.round_index
				and not target_ids.has(task_id)
			):
				target_ids.append(task_id)
	var effects := _visible_effects(face)
	var v3_enabled := bool(face.get("v3", false))
	var v3_turn: Dictionary = _v3_turn(state) if v3_enabled else {}
	var v3_battle: Dictionary = _v3_battle(state) if v3_enabled else {}
	var v3_discount := _v3_cost_discount_applies(state, face) if v3_enabled else 0
	var v3_paper_name := ""
	var v3_paper_name_was_used := false
	if v3_enabled and state.character_id == "P02":
		var paper_snapshot := _v3_paper(state)
		var face_definition := _catalog.get_definition("card", str(face.get("id", "")))
		if face_definition.ok:
			v3_paper_name = str(face_definition.data.get("name_key", face.get("id", "")))
			v3_paper_name_was_used = paper_snapshot.used_names.has(v3_paper_name)
	var induced_snapshot: Array = []
	var target_induced: Dictionary = {}
	if v3_enabled:
		for task: Dictionary in state.tasks:
			var task_id := str(task.get("task_id", ""))
			var induced := _status_stacks(state, "induced", task_id)
			if induced > 0:
				induced_snapshot.append({"task_id": task_id, "stacks": induced})
			if target_ids.has(task_id):
				target_induced[task_id] = induced > 0
	state.resolution = {
		"card_instance_id": card_id,
		"definition_id": str(face.get("id", "")),
		"card_type": str(face.get("type", "")),
		"v3": v3_enabled,
		"v3_compound_candidates": [],
		"v3_induced_snapshot": induced_snapshot,
		"v3_target_induced_snapshot": target_induced,
		"v3_link":
		(
			str(face.get("type", "")) == "work"
			and str(v3_turn.get("previous_card_type", "")) == "strategy"
		),
		"v3_previous_card_type": str(v3_turn.get("previous_card_type", "")),
		"v3_previous_card_instance_id": str(v3_turn.get("previous_card_instance_id", "")),
		"v3_previous_card_definition_id": str(v3_turn.get("previous_card_definition_id", "")),
		"v3_instance_was_played_before":
		int(v3_battle.get("instance_plays", {}).get(card_id, 0)) > 0,
		"v3_played_type_counts":
		v3_turn.get("played_types", {}).duplicate(true) if v3_enabled else {},
		"v3_link_work_count": int(v3_turn.get("link_work_count", 0)),
		"v3_base_cost": int(face.get("cost", 0)),
		"v3_cost_discount_applied": v3_discount,
		"v3_paper_name_was_used": v3_paper_name_was_used,
		"v3_paper_name": v3_paper_name,
		"first_work_card":
		(
			str(face.get("type", "")) == "work"
			and (
				int(
					state.counters.get(
						BattleState.counter_key(
							GameConstants.COUNTER_SCOPE_ROUND, "played:work", &"played"
						),
						0
					)
				)
				== 1
			)
		),
		"effects": effects,
		"cursor": 0,
		"target_ids": target_ids,
		"choice": null,
		"choice_counts": {},
		"exhaust": bool(face.get("exhaust", false)) or face.get("type") == "ability",
		"discarded_in_resolution": [],
		"replace_unit_id": str(payload.get("replace_unit_id", "")),
		"all_tasks": face.get("target") == "all_tasks",
		"locked_target_ids": target_ids.duplicate(),
	}
	_add_event(
		events,
		"card_played",
		card_id,
		[card_id],
		{
			"definition_id": str(face.get("id", "")),
			"focus_cost": int(quote.cost),
			"vitality_cost": int(quote.vitality_cost),
		}
	)
	if not rx.is_empty():
		state.resolution["rx"] = rx
		_rx_roster.charge_quote(state,quote,rx,events)
	if bool(face.get("v3", false)) and face.has("ability"):
		var ability_result := _register_v3_ability(state, face, events)
		if not ability_result.ok:
			return ability_result
	return GameResult.success(true)


func _end_turn(
	state: BattleState, payload: Dictionary, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	var ruleset_result := _loaded_ruleset()
	if not ruleset_result.ok:
		return ruleset_result
	var retained := _end_turn_retention(state, payload, ruleset_result.data)
	if not retained.ok:
		return retained
	var personal := _finish_player_action(state, retained.data, ruleset_result.data, rng, events)
	if not personal.ok or state.phase == "finished":
		return personal
	var phase_result := _set_phase(state, events, "enemy_prepare")
	if not phase_result.ok:
		return phase_result
	for task: Dictionary in state.tasks:
		if not _retains_shield(task):
			task.shield = 0
	var erosion_window := _v3_erosion_window(state, rng, events)
	if not erosion_window.ok:
		return erosion_window
	if state.phase == "finished":
		return GameResult.success(null)
	phase_result = _set_phase(state, events, "enemy_skill")
	if not phase_result.ok:
		return phase_result
	var pending_summons: Array[Dictionary] = []
	var pending_transforms: Array[Dictionary] = []
	var enemy_count := 0 if _test_switch("freeze_enemy") else state.tasks.size()
	for task_index in enemy_count:
		var task: Dictionary = state.tasks[task_index]
		if int(task.get("eligible_round", 1)) > state.round_index:
			continue
		var intent: Dictionary = task.get("intent_snapshot", {})
		var skill_result := _execute_intent_skill(
			state, task_index, intent, rng, events, pending_summons, pending_transforms
		)
		if not skill_result.ok:
			return skill_result
		if state.phase == "finished":
			return GameResult.success(null)
	phase_result = _set_phase(state, events, "enemy_pressure")
	if not phase_result.ok:
		return phase_result
	var pressure_index := 0
	while not _test_switch("freeze_enemy") and pressure_index < state.tasks.size():
		var task: Dictionary = state.tasks[pressure_index]
		if int(task.get("eligible_round", 1)) <= state.round_index:
			var task_id := str(task.get("task_id", ""))
			var intent: Dictionary = task.get("intent_snapshot", {})
			var pressure := intent_pressure(state, task, ruleset_result.data)
			var times := maxi(1, int(intent.get("pressure_times", 1)))
			for segment_index in times:
				if pressure > 0:
					_apply_pressure(
						state,
						pressure,
						bool(intent.get("pressure_all", false)),
						events,
						segment_index,
						task_id
					)
					if state.phase == "finished":
						return GameResult.success(null)
			if bool(intent.get("self_destruct", false)):
				_self_destruct_task(state, pressure_index, events)
				if state.phase == "finished":
					return GameResult.success(null)
				continue
		pressure_index += 1
	var enemy := _finish_enemy_action(state, pending_transforms, pending_summons, events)
	if not enemy.ok:
		return enemy
	var round_end := _finish_player_round(state, rng, events)
	if not round_end.ok or state.phase == "finished":
		return round_end
	var ddl_before := state.ddl
	if not _try_hold_ddl(state, events) and not _test_switch("freeze_ddl"):
		state.ddl = maxi(0, state.ddl - 1)
		_add_event(events, "ddl_ticked", "", [], {"before": ddl_before, "after": state.ddl})
	if state.ddl == 0 and not state.tasks.is_empty() and not _test_switch("freeze_outcome") and not _test_switch("freeze_ddl"):
		_finish_battle(state, "lost", "deadline_expired", events)
		return GameResult.success(null)
	var previous_round := state.round_index
	var advanced := _advance_round(state, ruleset_result.data, events)
	if not advanced.ok:
		return advanced
	return _run_player_prepare(state, ruleset_result.data, previous_round, rng, events)


func _end_turn_retention(state: BattleState, payload: Dictionary, rules: Dictionary) -> GameResult:
	if state.phase != "player_action":
		return _failure(
			GameConstants.ERROR_WRONG_PHASE,
			"error.battle.end_turn_wrong_phase",
			{"phase": state.phase},
		)
	for key in payload:
		if key != "retained_card_ids":
			return _invalid_input(
				"end_turn payload has an unknown field", {"path": "payload.%s" % key}
			)
	if payload.get("retained_card_ids", []) is not Array:
		return _invalid_input(
			"retained_card_ids must be an array", {"path": "payload.retained_card_ids"}
		)
	var retained: Array = []
	for card_id in state.retained_card_ids:
		if state.zones.hand.has(card_id):
			retained.append(card_id)
	var selected_retained: Array = []
	for card_id in payload.get("retained_card_ids", []):
		if (
			typeof(card_id) != TYPE_STRING
			or not state.zones.hand.has(card_id)
			or retained.has(card_id)
			or selected_retained.has(card_id)
		):
			return _failure(
				GameConstants.ERROR_INVALID_TARGET,
				"error.battle.retained_card_invalid",
				{"card_id": str(card_id)},
			)
		selected_retained.append(card_id)
	if selected_retained.size() > int(rules.battle.get("base_retention_count", 0)):
		return _failure(GameConstants.ERROR_INVALID_TARGET, "error.battle.retention_limit", {})
	retained.append_array(selected_retained)
	return GameResult.success(retained)


func _finish_player_action(
	state: BattleState, retained: Array, rules: Dictionary, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	var rx_enabled := BattleRelicPilot.has_any(state)
	if rx_enabled:
		var bonus := _rx_roster.action_end(state,rng,events)
		if not bonus.ok or state.phase == "finished": return bonus
	var cooperating := 0
	var phase_result := _set_phase(state, events, "ally_action")
	if not phase_result.ok:
		return phase_result
	_clear_expiring_statuses(state, "player_action_end", events)
	var acting_unit_ids := _ordered_unit_ids(state)
	for unit_id in acting_unit_ids:
		var unit_index := _unit_index(state, unit_id)
		if unit_index < 0:
			continue
		var unit: Dictionary = state.units[unit_index]
		var extra_partner_cost := 0
		var support_result := _apply_unit_support(state, unit, events)
		if not support_result.ok:
			return support_result
		if not bool(unit.get("support_replaces_cooperation", false)):
			var task_id := str(unit.get("target_id", ""))
			var task_index := _task_index(state, task_id)
			if (
				task_index < 0
				or int(state.tasks[task_index].get("eligible_round", 1)) > state.round_index
			):
				task_id = _first_eligible_task(state)
				task_index = _task_index(state, task_id)
			if task_index >= 0:
				var task: Dictionary = state.tasks[task_index]
				var before := int(task.work_remaining)
				var shield_before := int(task.get("shield", 0))
				var cooperation := int(unit.get("cooperation", 0))
				if rx_enabled and cooperation > 0:
					cooperating += 1
					var adjusted := _rx_roster.cooperation(state,unit,task_id,cooperation,events)
					cooperation = adjusted[0]
					extra_partner_cost = adjusted[1]
				var shield_loss := mini(shield_before, cooperation)
				task.shield = shield_before - shield_loss
				task.work_remaining = maxi(0, before - (cooperation - shield_loss))
				_add_event(
					events,
					"completion_applied",
					unit_id,
					[task_id],
					{
						"amount": cooperation,
						"shield_before": shield_before,
						"shield_after": int(task.get("shield", 0)),
						"work_before": before,
						"work_after": int(task.work_remaining),
						"segment_index": 0,
					}
				)
				if int(task.work_remaining) == 0:
					var advanced := _advance_or_remove_task(state, task_index, events, rng)
					if not advanced.ok:
						return advanced
					if (
						state.phase != "finished"
						and int(state.player.get("vitality", 0)) > 0
						and not _has_required_task(state)
					):
						var winning_unit_relics := _run_relic_hooks(
							state, "unit_action_completed", {}, rng, events
						)
						if not winning_unit_relics.ok:
							return winning_unit_relics
				_check_battle_outcome(state, events)
				if state.phase == "finished":
					return GameResult.success(null)
		unit_index = _unit_index(state, unit_id)
		if unit_index < 0:
			continue
		unit = state.units[unit_index]
		unit.actions_taken = int(unit.get("actions_taken", 0)) + 1
		var vitality_before := int(unit.get("vitality", 0))
		var unit_vitality_cost := int(
			rules.battle.get("unit_action_vitality_cost", 1)
		)
		unit.vitality = maxi(0, vitality_before - unit_vitality_cost - extra_partner_cost)
		if unit.vitality == 0:
			if rx_enabled: _rx_roster.partner_departed(state)
			state.units.remove_at(unit_index)
			_remove_holder_statuses(state, unit_id)
			_add_event(
				events,
				"unit_departed",
				unit_id,
				[unit_id],
				{"definition_id": str(unit.definition_id), "reason": "exhausted"}
			)
		var unit_relics := _run_relic_hooks(state, "unit_action_completed", {}, rng, events)
		if not unit_relics.ok:
			return unit_relics
		_check_battle_outcome(state, events)
		if state.phase == "finished":
			return GameResult.success(null)
	if cooperating >= 2 and BattleRelicRoster.available(state,"RX-P04-04",2,1) and not state.exam_flags.has("independent_answer"):
		_v3_gain_synergy(state,1,events,"RX-P04-04")
		_rx_relax(state,"RX-P04-04","two_partners",3,2,events)
	phase_result = _set_phase(state, events, "discard")
	if not phase_result.ok:
		return phase_result
	for card_id in state.zones.hand.duplicate():
		if retained.has(card_id) or _test_switch("keep_hand"):
			continue
		state.zones.hand.erase(card_id)
		state.zones.discard.append(card_id)
		_add_event(
			events,
			"card_discarded",
			"",
			[card_id],
			{
				"definition_id": str(state.card_by_id[card_id].definition_id),
				"from_zone": "hand",
				"to_zone": "discard"
			}
		)
	state.retained_card_ids.clear()
	return GameResult.success(null)


func _finish_enemy_action(
	state: BattleState, pending_transforms: Array[Dictionary], pending_summons: Array[Dictionary],
	events: Array[RuleEvent]
) -> GameResult:
	_tick_pressure_window_statuses(state, events)
	for pending: Dictionary in pending_transforms:
		var transform_result := _transform_task(
			state, str(pending.get("task_id", "")), pending.get("spec", {}), events
		)
		if not transform_result.ok:
			return transform_result
	for pending: Dictionary in pending_summons:
		var summon_result := _summon_tasks(
			state, str(pending.get("source_id", "")), pending.get("spec", {}), events
		)
		if not summon_result.ok:
			return summon_result
	return GameResult.success(null)


func _finish_player_round(state: BattleState, rng: RandomSource, events: Array[RuleEvent]) -> GameResult:
	var phase := _set_phase(state, events, "round_end")
	if not phase.ok:
		return phase
	if state.scene is Dictionary:
		var scene_definition := _catalog.get_definition(
			"scene", str(state.scene.get("definition_id", ""))
		)
		if scene_definition.ok:
			var scene_effects: Array = scene_definition.data.get("round_end_effects", [])
			var scene_result := _execute_effect_list(
				state, scene_effects, str(state.scene.get("scene_id", "")), [], rng, events
			)
			if not scene_result.ok:
				return scene_result
		_clear_expiring_statuses(state, "round_end", events)
		_check_battle_outcome(state, events)
		if state.phase == "finished":
			return GameResult.success(null)
	return GameResult.success(null)


func _try_hold_ddl(state: BattleState, events: Array[RuleEvent]) -> bool:
	if state.ddl == 1 and BattleRelicRoster.available(state,"RX-C35") and BattleRelicRoster.value(state,"RX-C35","paid_strategy","round") > 0 and int(state.counters.get("round|played:work|played",0)) == 0:
		_rx_roster.pulse(state,"RX-C35","pause_ddl",1,1,events,[],true,"保留 DDL")
		return true
	return false


func _advance_round(state: BattleState, rules: Dictionary, events: Array[RuleEvent]) -> GameResult:
	state.round_index += 1
	for unit: Dictionary in state.units:
		var relax_before := int(unit.get("relax", 0))
		unit.relax = 0
		_resource_event(state, events, "relax", relax_before, 0, "round_reset", str(unit.get("unit_id", "")), str(unit.get("unit_id", "")))
	for task: Dictionary in state.tasks:
		if int(task.get("eligible_round", 1)) >= state.round_index:
			continue
		var definition := _catalog.get_definition("task", str(task.get("definition_id", "")))
		if definition.ok:
			var phase := _phase_definition(definition.data, str(task.get("phase_key", "")))
			var intents: Array = phase.get("intents", [])
			if not intents.is_empty():
				var cursor := int(task.get("intent_cursor", 0)) + 1
				if str(phase.get("intent_loop", "cycle")) == "clamp":
					cursor = mini(cursor, intents.size() - 1)
				else:
					cursor = cursor % intents.size()
				task.intent_cursor = cursor
				task.intent_snapshot = intents[cursor].duplicate(true)
				task.shield = (_scaled_shield(
					state,
					rules,
					str(task.get("task_id", "")),
					int(task.intent_snapshot.get("shield", 0))
				))
	var self_copy_pending: Array[Dictionary] = []
	for task: Dictionary in state.tasks.duplicate(true):
		var self_copy_def := _catalog.get_definition("task", str(task.get("definition_id", "")))
		if self_copy_def.ok and bool(self_copy_def.data.get("self_copy_every_round", false)):
			var copy_interval := maxi(1, int(self_copy_def.data.get("self_copy_interval", 1)))
			if state.round_index % copy_interval != 0:
				continue
			var copy_percent := clampi(
				int(self_copy_def.data.get("self_copy_work_percent", 100)), 1, 100
			)
			self_copy_pending.append(
				{
					"source_id": str(task.get("task_id", "")),
					"spec":
					{"task": str(task.get("definition_id", "")), "count": 1, "work_percent": copy_percent}
				}
			)
	for pending: Dictionary in self_copy_pending:
		var copy_result := _summon_tasks(state, pending.source_id, pending.spec, events, false)
		if not copy_result.ok:
			return copy_result
	_add_event(events, "round_started", "", [], {"round_index": state.round_index})
	return GameResult.success(null)


func _execute_effect_list(
	state: BattleState,
	effects: Array,
	source_id: String,
	target_ids: Array,
	rng: RandomSource,
	events: Array[RuleEvent],
) -> GameResult:
	var previous_resolution: Variant = state.resolution
	var stable_targets: Array[String] = []
	for target_id in target_ids:
		stable_targets.append(str(target_id))
	state.resolution = {
		"card_instance_id": source_id,
		"definition_id": "",
		"effects": [],
		"cursor": 0,
		"target_ids": stable_targets,
		"choice": null,
		"choice_counts": {},
		"discarded_in_resolution": [],
		"all_tasks": false,
		"context_target_id": str(target_ids.front()) if not target_ids.is_empty() else "",
	}
	for effect: Dictionary in effects:
		var result := _execute_card_effect(state, effect, rng, events)
		if not result.ok:
			state.resolution = previous_resolution
			return result
		if typeof(result.data) == TYPE_DICTIONARY:
			state.resolution = previous_resolution
			return _failure(
				GameConstants.ERROR_ENGINE_NOT_READY,
				"battle.effect.choice_context_not_ready",
				{"source_id": source_id, "op": str(effect.get("op", ""))},
			)
		if state.phase == "finished":
			break
	state.resolution = previous_resolution
	return GameResult.success(null)


static func task_view(task: Dictionary, source: ContentDB) -> Dictionary:
	var view := task.duplicate(true)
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


## Forecast from the public state and the skills already shown for this round.
## Later pressure hits and reactions can still alter the board before a task acts.
func preview_enemy_intents(state: BattleState) -> Dictionary:
	var loaded := _loaded_ruleset()
	if not loaded.ok:
		return {}
	var rules: Dictionary = loaded.data
	var max_reduction := 0
	for task in state.tasks:
		if int(task.get("eligible_round", 1)) <= state.round_index:
			max_reduction += maxi(0, int(task.get("intent_snapshot", {}).get("player_reduce_max_vitality", 0)))
	var vitality := int(state.player.get("vitality", 0))
	if max_reduction > 0:
		vitality = mini(vitality, maxi(1, int(state.player.get("max_vitality", 0)) - max_reduction))
	var previews := {}
	for task in state.tasks:
		if int(task.get("eligible_round", 1)) > state.round_index:
			continue
		var task_id := str(task.get("task_id", ""))
		var intent: Dictionary = task.get("intent_snapshot", {})
		var shield_gain := _scaled_shield(state, rules, task_id, int(intent.shield)) if intent.has("shield") else 0
		var shield := 0
		if intent.has("pressure_when_shield") and int(task.get("shield", 0)) > 0 and _retains_shield(task):
			shield = int(task.shield)
		var brainstorm := _status_stacks(state, "brainstorm", task_id)
		var gain: Dictionary = intent.get("gain_status", {})
		if gain.get("target") == "task" and gain.get("status") == "brainstorm":
			brainstorm = _capped_status_stacks(rules.statuses.get("brainstorm", {}), brainstorm, int(gain.get("stacks", 1)))
		previews[task_id] = {
			"effective_pressure": intent_pressure(state, task, rules, {
				"shield": shield + shield_gain, "vitality": vitality,
				"brainstorm": brainstorm,
			}),
			"intent_shield_gain": shield_gain,
		}
	return previews


func _retains_shield(task: Dictionary) -> bool:
	var definition := _catalog.get_definition("task", str(task.get("definition_id", "")))
	return definition.ok and bool(definition.data.get("shield_persistent", false))


func intent_pressure(state: BattleState, task: Dictionary, rules: Dictionary = {}, projected: Dictionary = {}) -> int:
	if rules.is_empty():
		var loaded := _loaded_ruleset()
		if not loaded.ok:
			return 0
		rules = loaded.data
	var intent: Dictionary = task.get("intent_snapshot", {})
	var task_id := str(task.get("task_id", ""))
	var brainstorm_rules: Dictionary = rules.statuses.get("brainstorm", {})
	var pressure := int(intent.get("pressure", 0))
	var brainstorm := int(projected.get("brainstorm", _status_stacks(state, "brainstorm", task_id)))
	pressure += brainstorm * int(brainstorm_rules.get("pressure_per_stack", 0))
	var unit_count := int(projected.get("unit_count", state.units.size()))
	var per_unit := int(intent.get("pressure_per_unit", 0))
	if per_unit > 0:
		var scaled := per_unit * unit_count
		var scaled_cap := int(intent.get("pressure_per_unit_cap", scaled))
		pressure += mini(scaled, maxi(0, scaled_cap))
	var per_vitality := int(intent.get("pressure_per_vitality", 0))
	if per_vitality > 0:
		var step := int(intent.get("pressure_vitality_step", 10))
		pressure += per_vitality * int(int(projected.get("vitality", state.player.get("vitality", 0))) / maxi(1, step))
	if int(projected.get("shield", task.get("shield", 0))) > 0:
		pressure += int(intent.get("pressure_when_shield", 0))
	var counters: Dictionary = projected.get("counters", state.counters)
	var per_card_type: Variant = intent.get("pressure_per_card_type", {})
	if per_card_type is Dictionary:
		for card_type in per_card_type:
			var played_key := BattleState.counter_key(
				GameConstants.COUNTER_SCOPE_BATTLE, "card_type:" + str(card_type), &"played"
			)
			pressure += (
				int(per_card_type[card_type]) * int(counters.get(played_key, 0))
			)
	if unit_count == 0:
		var no_unit_mult := int(intent.get("pressure_no_unit_mult", 100))
		if no_unit_mult != 100:
			pressure = int(ceil(pressure * no_unit_mult / 100.0))
	else:
		var has_unit_mult := int(intent.get("pressure_has_unit_mult", 100))
		if has_unit_mult != 100:
			pressure = int(ceil(pressure * has_unit_mult / 100.0))
	var power_percent := int(task.get("power_percent", 100))
	if power_percent != 100:
		pressure = int(ceil(pressure * power_percent / 100.0))
	pressure = DifficultyRules.scale_pressure(pressure, state.difficulty, rules)
	var feeble := _status_stacks(state, "feebleness", task_id)
	if feeble > 0:
		var flat := int(
			rules.statuses.get("feebleness", {}).get("pressure_flat", 1)
		)
		pressure = maxi(0, pressure - feeble * flat)
	if _status_stacks(state, "weakness", task_id) > 0:
		var weakness_percent := int(
			rules.statuses.get("weakness", {}).get("pressure_percent", 75)
		)
		pressure = int(floor(pressure * weakness_percent / 100.0))
	return pressure


func _execute_intent_skill(
	state: BattleState,
	task_index: int,
	intent: Dictionary,
	rng: RandomSource,
	events: Array[RuleEvent],
	pending_summons: Array[Dictionary],
	pending_transforms: Array[Dictionary],
) -> GameResult:
	var task_id := str(state.tasks[task_index].get("task_id", ""))
	var task := state.tasks[task_index]
	var ruleset := _loaded_ruleset()
	if not ruleset.ok:
		return ruleset
	if intent.has("shield"):
		task.shield = (
			int(task.get("shield", 0))
			+ _scaled_shield(state, ruleset.data, task_id, int(intent.shield))
		)
	if intent.has("player_gain_focus"):
		var cap := int(ruleset.data.battle.focus_cap)
		var focus_before := int(state.player.get("focus", 0))
		state.player.focus = mini(cap, focus_before + int(intent.player_gain_focus))
		if state.player.focus != focus_before:
			_add_event(
				events,
				"focus_changed",
				task_id,
				[str(state.player.get("entity_id", ""))],
				{
					"before": focus_before,
					"after": state.player.focus,
					"delta": state.player.focus - focus_before,
					"reason": "intent",
				}
			)
	if intent.has("player_reduce_focus"):
		var reduce_before := int(state.player.get("focus", 0))
		state.player.focus = maxi(0, reduce_before - int(intent.player_reduce_focus))
		if state.player.focus != reduce_before:
			_add_event(
				events,
				"focus_changed",
				task_id,
				[str(state.player.get("entity_id", ""))],
				{
					"before": reduce_before,
					"after": state.player.focus,
					"delta": state.player.focus - reduce_before,
					"reason": "intent",
				}
			)
	if intent.has("player_reduce_max_vitality"):
		var max_before := int(state.player.get("max_vitality", 0))
		var max_after := maxi(1, max_before - maxi(0, int(intent.player_reduce_max_vitality)))
		if max_after != max_before:
			state.player.max_vitality = max_after
			state.player.vitality = mini(int(state.player.get("vitality", 0)), max_after)
	if intent.has("work_restore"):
		var before := int(task.get("work_remaining", 0))
		task.work_remaining = mini(
			int(task.get("work_max", before)), before + int(intent.work_restore)
		)
		_add_event(
			events,
			"work_restored",
			task_id,
			[task_id],
			{"before": before, "after": int(task.work_remaining)},
		)
	if intent.has("gain_status"):
		var status: Dictionary = intent.gain_status
		var target_id := str(state.player.get("entity_id", ""))
		match str(status.get("target", "")):
			"task":
				target_id = task_id
			"unit":
				return _failure(
					GameConstants.ERROR_ENGINE_NOT_READY,
					"battle.intent.unit_target_not_ready",
					{"task_id": task_id}
				)
		var gained := _gain_status_on_target(
			state,
			{
				"status": str(status.get("status", "")),
				"stacks": int(status.get("stacks", 1)),
				"target": str(status.target)
			},
			target_id,
			events,
		)
		if not gained.ok:
			return gained
	if intent.has("add_card"):
		var add_result := _add_intent_cards(state, task_id, intent.add_card, events)
		if not add_result.ok:
			return add_result
	if intent.has("summon_tasks"):
		var summon_key := BattleState.counter_key(
			GameConstants.COUNTER_SCOPE_BATTLE, task_id, &"summon"
		)
		if int(state.counters.get(summon_key, 0)) == 0:
			state.counters[summon_key] = 1
			for spec: Variant in intent.summon_tasks:
				if typeof(spec) != TYPE_DICTIONARY:
					continue
				pending_summons.append({"source_id": task_id, "spec": spec})
	if intent.has("ddl_bonus"):
		var ddl_before := state.ddl
		state.ddl += int(intent.ddl_bonus)
		_add_event(
			events,
			"ddl_adjusted",
			task_id,
			[task_id],
			{"before": ddl_before, "after": state.ddl, "reason": "intent"},
		)
	if intent.has("transform_task"):
		pending_transforms.append({"task_id": task_id, "spec": intent.transform_task})
	_add_event(
		events,
		"enemy_skill",
		task_id,
		[task_id],
		{"intent_index": int(intent.get("index", 0)), "text_key": str(intent.get("text_key", ""))},
	)
	return GameResult.success(null)


func _scaled_shield(state: BattleState, ruleset: Dictionary, task_id: String, amount: int) -> int:
	var per_stack := int(
		ruleset.get("statuses", {}).get("confusion", {}).get("shield_per_stack", 0)
	)
	if per_stack > 0:
		amount += _status_stacks(state, "confusion", task_id) * per_stack
	if _status_stacks(state, "brittle", task_id) > 0:
		var percent := int(ruleset.get("statuses", {}).get("brittle", {}).get("shield_percent", 50))
		amount = int(floor(amount * percent / 100.0))
	return amount


func _summon_tasks(
	state: BattleState,
	source_id: String,
	spec: Dictionary,
	events: Array[RuleEvent],
	starts_next_round: bool = true,
) -> GameResult:
	var definition_id := str(spec.get("task", ""))
	var definition_result := _catalog.get_definition("task", definition_id)
	if not definition_result.ok:
		return _content_reference_error("task", definition_id, "intent.summon_tasks[].task")
	var phases: Array = definition_result.data.get("phases", [])
	if phases.is_empty():
		return _failure(
			GameConstants.ERROR_CONTENT_INVALID,
			"battle.task.phase_missing",
			{"definition_id": definition_id}
		)
	var phase: Dictionary = phases[0]
	var intents: Array = phase.get("intents", [])
	if intents.is_empty():
		return _failure(
			GameConstants.ERROR_CONTENT_INVALID,
			"battle.task.intent_missing",
			{"definition_id": definition_id}
		)
	var source_power := 100
	var source_index := _task_index(state, source_id)
	if source_index >= 0:
		source_power = int(state.tasks[source_index].get("power_percent", 100))
	var work_percent := clampi(int(spec.get("work_percent", 100)), 1, 100)
	var summon_taunt := bool(spec.get("taunt", false))
	for _index in maxi(1, int(spec.get("count", 1))):
		var cursor := 0
		var intent: Dictionary = intents[cursor].duplicate(true)
		var task_id := _new_instance_id(state, "t")
		var summoned_work := maxi(
			1,
			int(ceil(int(phase.get("work_max", 1)) * source_power * work_percent / 10000.0))
		)
		var summoned_shield := maxi(
			0,
			int(ceil(int(intent.get("shield", 0)) * source_power * work_percent / 10000.0))
		)
		var summoned := {
			"task_id": task_id,
			"definition_id": definition_id,
			"phase_key": str(phase.get("phase_key", "")),
			"work_remaining": summoned_work,
			"work_max": summoned_work,
			"shield": summoned_shield,
			"intent_cursor": cursor,
			"intent_snapshot": intent,
			"entered_order": state.next_creation_order,
			"eligible_round": state.round_index + (1 if starts_next_round else 0),
			"power_percent": source_power,
		}
		if summon_taunt:
			summoned["taunt"] = true
		_register_source(state, task_id, "task", definition_id)
		state.tasks.append(summoned)
		_add_event(
			events,
			"task_summoned",
			source_id,
			[task_id],
			{
				"definition_id": definition_id,
				"phase_key": str(phase.get("phase_key", "")),
				"work_remaining": int(summoned.work_remaining),
			},
		)
	return GameResult.success(null)


func _transform_task(
	state: BattleState, task_id: String, spec: Dictionary, events: Array[RuleEvent]
) -> GameResult:
	var task_index := _task_index(state, task_id)
	if task_index < 0:
		return GameResult.success(null)
	var definition_id := str(spec.get("task", ""))
	var definition_result := _catalog.get_definition("task", definition_id)
	if not definition_result.ok:
		return _content_reference_error("task", definition_id, "intent.transform_task.task")
	var phases: Array = definition_result.data.get("phases", [])
	if phases.is_empty():
		return _failure(
			GameConstants.ERROR_CONTENT_INVALID,
			"battle.task.phase_missing",
			{"definition_id": definition_id}
		)
	var phase: Dictionary = phases[0]
	var intents: Array = phase.get("intents", [])
	if intents.is_empty():
		return _failure(
			GameConstants.ERROR_CONTENT_INVALID,
			"battle.task.intent_missing",
			{"definition_id": definition_id}
		)
	var task: Dictionary = state.tasks[task_index]
	var previous_definition := str(task.get("definition_id", ""))
	var previous_phase := str(task.get("phase_key", ""))
	var power_percent := int(task.get("power_percent", 100))
	var work_max := maxi(
		1, int(ceil(int(phase.get("work_max", 1)) * power_percent / 100.0))
	)
	var work_remaining := clampi(int(task.get("work_remaining", work_max)), 1, work_max)
	var cursor := 0
	var intent: Dictionary = intents[cursor].duplicate(true)
	_remove_holder_statuses(state, task_id)
	task.definition_id = definition_id
	task.phase_key = str(phase.get("phase_key", ""))
	task.work_max = work_max
	task.work_remaining = work_remaining
	task.intent_cursor = cursor
	task.intent_snapshot = intent
	task.shield = maxi(
		0, int(ceil(int(intent.get("shield", 0)) * power_percent / 100.0))
	)
	task.power_percent = power_percent
	task.eligible_round = state.round_index + 1
	if state.source_registry.has(task_id):
		state.source_registry[task_id]["definition_id"] = definition_id
	_add_event(
		events,
		"task_transformed",
		task_id,
		[task_id],
		{
			"from_definition_id": previous_definition,
			"to_definition_id": definition_id,
			"from_phase_key": previous_phase,
			"to_phase_key": str(phase.get("phase_key", "")),
			"work_remaining": work_remaining,
		},
	)
	return GameResult.success(null)


func _self_destruct_task(state: BattleState, task_index: int, events: Array[RuleEvent]) -> void:
	if task_index < 0 or task_index >= state.tasks.size():
		return
	var task: Dictionary = state.tasks[task_index]
	var task_id := str(task.get("task_id", ""))
	_remove_holder_statuses(state, task_id)
	state.tasks.remove_at(task_index)
	_add_event(
		events,
		"task_self_destructed",
		task_id,
		[task_id],
		{"definition_id": str(task.get("definition_id", ""))},
	)
	_check_battle_outcome(state, events)


func _add_intent_cards(
	state: BattleState, source_id: String, spec: Dictionary, events: Array[RuleEvent]
) -> GameResult:
	var definition_id := str(spec.get("card", ""))
	var definition_result := _catalog.get_definition("card", definition_id)
	if not definition_result.ok:
		return _content_reference_error("card", definition_id, "intent.add_card.card")
	var ruleset := _loaded_ruleset()
	if not ruleset.ok:
		return ruleset
	var zone := str(spec.get("zone", "discard"))
	for _index in int(spec.get("count", 0)):
		var card_id := _new_instance_id(state, "c")
		var card := {
			"card_id": card_id,
			"definition_id": definition_id,
			"origin_card_id": "",
			"upgrade_level": 0,
			"temporary_modifiers": {},
		}
		state.card_by_id[card_id] = card
		var destination := zone
		if zone == "hand" and state.zones.hand.size() >= int(ruleset.data.battle.hand_limit):
			destination = "discard"
		state.zones[destination].append(card_id)
		_add_event(
			events,
			"card_drawn" if destination == "hand" else "card_discarded",
			source_id,
			[card_id],
			{"definition_id": definition_id, "from_zone": "generated", "to_zone": destination},
		)
	return GameResult.success(null)


func _run_player_prepare(
	state: BattleState,
	ruleset: Dictionary,
	previous_round: int,
	rng: RandomSource,
	events: Array[RuleEvent]
) -> GameResult:
	var phase_result := _set_phase(state, events, "player_prepare")
	if not phase_result.ok:
		return phase_result
	if state.round_index != previous_round:
		_reset_round_counters(state)
		if not state.v3.is_empty():
			_reset_v3_turn(state)
	var relax_before := int(state.player.get("relax", 0))
	state.player.relax = 0
	_resource_event(state, events, "relax", relax_before, 0, "player_prepare", str(state.player.get("entity_id", "")))
	var max_reduction := _task_max_vitality_reduction(state)
	if max_reduction > 0:
		var max_before := int(state.player.get("max_vitality", 0))
		state.player.max_vitality = maxi(1, max_before - max_reduction)
		state.player.vitality = mini(
			int(state.player.get("vitality", 0)), state.player.max_vitality
		)
	var anxiety := _status_stacks(state, "anxiety", "player")
	var focus_before := int(state.player.get("focus", 0))
	var focus_amount := maxi(0, int(ruleset.battle.focus_per_round) - anxiety)
	state.player.focus = mini(int(ruleset.battle.focus_cap), focus_amount)
	_add_event(
		events,
		"focus_changed",
		str(state.player.get("entity_id", "")),
		[str(state.player.get("entity_id", ""))],
		{
			"before": focus_before,
			"after": state.player.focus,
			"delta": state.player.focus - focus_before,
			"reason": "player_prepare"
		},
	)
	if BattleRelicPilot.has_any(state):
		_rx_roster.prepare(state, anxiety, int(ruleset.battle.focus_per_round), events)
	_clear_expiring_statuses(state, "prepare", events)
	var chapter_window := _v3_run_chapter_window(state, rng, events)
	if not chapter_window.ok:
		return chapter_window
	if state.phase == "finished":
		return GameResult.success(null)
	var relic_result := _run_relic_hooks(state, "round_start", {}, rng, events)
	if not relic_result.ok:
		return relic_result
	for unit: Dictionary in state.units:
		var unit_relax_before := int(unit.get("relax", 0))
		unit.relax = 0
		_resource_event(state, events, "relax", unit_relax_before, 0, "player_prepare", str(unit.unit_id), str(unit.unit_id))
	if (
		state.scene is Dictionary
		and int(state.scene.get("established_round", previous_round)) < state.round_index
	):
		var scene_result := _run_scene_prepare(state, rng, events)
		if not scene_result.ok:
			return scene_result
	var prepare_trigger := _v3_run_ability_trigger(
		state, "prepare", {"prepare_window": true}, rng, events
	)
	if not prepare_trigger.ok:
		return prepare_trigger
	if state.phase == "finished":
		return GameResult.success(null)
	var phase_to_draw := _set_phase(state, events, "draw")
	if not phase_to_draw.ok:
		return phase_to_draw
	var draw_amount := maxi(
		0,
		(
			int(ruleset.battle.draw_per_round)
			- _status_stacks(state, "procrastination", "player")
			- _task_draw_reduction(state)
		)
	)
	_clear_expiring_statuses(state, "draw", events)
	_draw_cards(state, draw_amount, rng, events)
	if BattleRelicPilot.has_any(state):
		_rx_roster.base_draw(state,rng,events)
	if state.phase == "finished": return GameResult.success(null)
	relic_result = _run_relic_hooks(state, "draw", {}, rng, events)
	if not relic_result.ok:
		return relic_result
	return _set_phase(state, events, "player_action")


func _run_scene_prepare(
	state: BattleState, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	var scene_id := str(state.scene.get("scene_id", ""))
	var definition_id := str(state.scene.get("definition_id", ""))
	var definition_result := _catalog.get_definition("scene", definition_id)
	if not definition_result.ok:
		return _content_reference_error("scene", definition_id, "battle.scene.definition_id")
	var definition: Dictionary = definition_result.data
	var counter_key := BattleState.counter_key(
		GameConstants.COUNTER_SCOPE_BATTLE, definition_id, &"prepare"
	)
	var trigger_count := int(state.counters.get(counter_key, 0))
	var limit := int(definition.get("battle_limit", 2147483647))
	if trigger_count >= limit:
		return GameResult.success(null)
	state.counters[counter_key] = trigger_count + 1
	var effects: Array = definition.get("prepare_effects", [])
	if definition.has("prepare_random"):
		var pending: Variant = state.scene.get("pending_random_result")
		if typeof(pending) != TYPE_ARRAY:
			return _failure(
				GameConstants.ERROR_RESOLUTION_ERROR,
				"battle.scene.random_preview_missing",
				{"scene_id": scene_id}
			)
		effects = pending
	var effect_result := _execute_effect_list(state, effects, scene_id, [], rng, events)
	if not effect_result.ok:
		return effect_result
	if definition.has("prepare_random"):
		var next_result := _draw_scene_prepare_result(definition, rng)
		if not next_result.ok:
			return next_result
		state.scene.pending_random_result = next_result.data
	var anxiety_every := int(definition.get("anxiety_after_every", 0))
	if anxiety_every > 0 and (trigger_count + 1) % anxiety_every == 0:
		var status_result := _gain_status_on_target(
			state,
			{"status": "anxiety", "stacks": 1, "target": "player"},
			str(state.player.get("entity_id", "")),
			events,
		)
		if not status_result.ok:
			return status_result
	return GameResult.success(null)


func _draw_scene_prepare_result(definition: Dictionary, rng: RandomSource) -> GameResult:
	var options: Array = definition.get("prepare_random", {}).get("options", [])
	if options.is_empty():
		return _failure(
			GameConstants.ERROR_CONTENT_INVALID, "battle.scene.random_options_empty", {}
		)
	var result := rng.draw_int(GameConstants.RNG_STREAM_BATTLE, 0, options.size() - 1)
	if not result.ok:
		return result
	return GameResult.success(options[int(result.data)].duplicate(true))


func _absorb_cooperation(
	state: BattleState,
	encounter: Dictionary,
	ruleset: Dictionary,
	rng: RandomSource,
	events: Array[RuleEvent],
) -> GameResult:
	if not encounter.has("absorb_cooperation"):
		return GameResult.success(null)
	var spec: Dictionary = encounter.absorb_cooperation
	var absorbed: Array[String] = []
	for zone in ["draw", "hand", "discard"]:
		for card_id in state.zones.get(zone, []).duplicate():
			var card: Dictionary = state.card_by_id.get(card_id, {})
			var definition := _catalog.get_definition("card", str(card.get("definition_id", "")))
			if not definition.ok or str(definition.data.get("type", "")) != "cooperation":
				continue
			state.zones[zone].erase(card_id)
			state.zones.exhaust.append(card_id)
			absorbed.append(str(card_id))
			_add_event(
				events,
				"card_absorbed",
				"",
				[card_id],
				{
					"definition_id": str(definition.data.get("id", "")),
					"from_zone": zone,
					"to_zone": "exhaust",
				},
			)
	if absorbed.is_empty():
		return GameResult.success(null)
	var focus_per_card := int(spec.get("focus_per_card", 0))
	var draw_per_card := int(spec.get("draw_per_card", 0))
	var focus_before := int(state.player.get("focus", 0))
	var focus_cap := int(ruleset.battle.get("focus_cap", focus_before))
	state.player.focus = mini(focus_cap, focus_before + absorbed.size() * focus_per_card)
	if state.player.focus != focus_before:
		_add_event(
			events,
			"focus_changed",
			str(state.player.get("entity_id", "")),
			[str(state.player.get("entity_id", ""))],
			{
				"before": focus_before,
				"after": state.player.focus,
				"delta": state.player.focus - focus_before,
				"reason": "absorbed_cooperation",
			},
		)
	_draw_cards(state, absorbed.size() * draw_per_card, rng, events)
	return GameResult.success(null)


func _ordered_unit_ids(state: BattleState) -> Array[String]:
	var units: Array = state.units.duplicate(true)
	units.sort_custom(
		func(a: Dictionary, b: Dictionary):
			return int(a.get("entered_order", 0)) < int(b.get("entered_order", 0))
	)
	var result: Array[String] = []
	for unit: Dictionary in units:
		result.append(str(unit.get("unit_id", "")))
	return result


func _set_ally_target(
	state: BattleState, payload: Dictionary, events: Array[RuleEvent]
) -> GameResult:
	for key in payload:
		if key not in ["unit_instance_id", "task_instance_id"]:
			return _invalid_input(
				"set_ally_target has an unknown field", {"path": "payload.%s" % key}
			)
	if not payload.has_all(["unit_instance_id", "task_instance_id"]):
		return _invalid_input("set_ally_target requires unit and task", {"path": "payload"})
	if state.phase != "player_action" or state.resolution != null:
		return _failure(
			GameConstants.ERROR_WRONG_PHASE,
			"error.battle.target_wrong_phase",
			{"phase": state.phase}
		)
	var unit_index := _unit_index(state, str(payload.unit_instance_id))
	var task_index := _task_index(state, str(payload.task_instance_id))
	if unit_index < 0 or task_index < 0:
		return _failure(GameConstants.ERROR_INVALID_TARGET, "error.battle.ally_target_invalid", {})
	state.units[unit_index].target_id = str(payload.task_instance_id)
	_add_event(
		events,
		"coop_target_set",
		str(payload.unit_instance_id),
		[str(payload.task_instance_id)],
		{"task_id": str(payload.task_instance_id)}
	)
	return GameResult.success(null)


func _apply_unit_support(
	state: BattleState, unit: Dictionary, events: Array[RuleEvent]
) -> GameResult:
	var player_relax_before := int(state.player.get("relax", 0))
	var unit_relax_before := int(unit.get("relax", 0))
	var support: Dictionary = unit.get("support", {"kind": "none"})
	var kind := str(support.get("kind", "none"))
	var amount := int(support.get("amount", 0))
	match kind:
		"none":
			return GameResult.success(null)
		"relax":
			state.player.relax = int(state.player.get("relax", 0)) + amount
		"self_relax":
			unit.relax = int(unit.get("relax", 0)) + amount
		"heal":
			var before := int(state.player.get("vitality", 0))
			state.player.vitality = mini(int(state.player.get("max_vitality", 0)), before + amount)
			_add_event(
				events,
				"vitality_changed",
				str(unit.unit_id),
				[str(state.player.get("entity_id", ""))],
				{
					"before": before,
					"after": state.player.vitality,
					"delta": state.player.vitality - before,
					"reason": "heal"
				}
			)
		"cleanse_or_relax":
			var player_id := str(state.player.get("entity_id", ""))
			var status_id := str(support.get("status", ""))
			var status_index := _status_index(state, status_id, player_id)
			if status_index >= 0:
				state.statuses.remove_at(status_index)
			else:
				state.player.relax = (
					int(state.player.get("relax", 0)) + int(support.get("fallback_relax", 0))
				)
		"gain_status_on_actions":
			var every := maxi(1, int(support.get("every", 1)))
			if (int(unit.get("actions_taken", 0)) + 1) % every == 0:
				var status := _gain_status_on_target(
					state,
					{"status": support.status, "stacks": support.stacks},
					str(unit.unit_id),
					events
				)
				if not status.ok:
					return status
		_:
			return _failure(
				GameConstants.ERROR_ENGINE_NOT_READY,
				"battle.unit.support_not_ready",
				{"kind": kind}
			)
	_resource_event(state, events, "relax", player_relax_before, int(state.player.get("relax", 0)), "partner_support", str(unit.unit_id))
	_resource_event(state, events, "relax", unit_relax_before, int(unit.get("relax", 0)), "partner_support", str(unit.unit_id), str(unit.unit_id))
	return GameResult.success(null)


func _clear_expiring_statuses(state: BattleState, timing: String, events: Array[RuleEvent]) -> void:
	var ids: Array = (
		{
			"player_action_end": ["drowsiness", "induced"],
			"round_end": ["inspiration"],
			"prepare": ["anxiety"],
			"draw": ["procrastination"],
		}
		. get(timing, [])
	)
	for index in range(state.statuses.size() - 1, -1, -1):
		var status: Dictionary = state.statuses[index]
		if ids.has(str(status.get("status_id", ""))):
			_add_event(
				events,
				"status_removed",
				"",
				[str(status.get("target_id", ""))],
				{
					"status_definition_id": str(status.status_id),
					"before": int(status.get("stacks", 0)),
					"after": 0,
					"amount": int(status.get("stacks", 0)),
					"reason": timing
				}
			)
			state.statuses.remove_at(index)


func _phase_definition(task_definition: Dictionary, phase_key: String) -> Dictionary:
	for phase: Dictionary in task_definition.get("phases", []):
		if str(phase.get("phase_key", "")) == phase_key:
			return phase
	return {}


func _apply_pressure(
	state: BattleState, amount: int, all_targets: bool, events: Array[RuleEvent], segment_index: int, source: String = ""
) -> void:
	if all_targets:
		_apply_pressure_to_player(state, amount, events, segment_index, source)
		for unit: Dictionary in state.units.duplicate(true):
			var index := _unit_index(state, str(unit.unit_id))
			if index >= 0:
				var before := int(state.units[index].vitality)
				state.units[index].vitality = maxi(0, before - amount)
				if int(state.units[index].vitality) == 0:
					_rx_roster.partner_departed(state)
					var unit_id := str(state.units[index].unit_id)
					var definition_id := str(state.units[index].definition_id)
					state.units.remove_at(index)
					_remove_holder_statuses(state, unit_id)
					_add_event(
						events,
						"unit_departed",
						unit_id,
						[unit_id],
						{"definition_id": definition_id, "reason": "exhausted"}
					)
		_check_battle_outcome(state, events)
		return
	var target := _first_guard(state)
	if not target.is_empty():
		var index := _unit_index(state, target)
		var before := int(state.units[index].vitality)
		state.units[index].vitality = maxi(0, before - amount)
		_add_event(
			events,
			"pressure_applied",
			source,
			[target],
			{
				"amount": amount,
				"vitality_before": before,
				"vitality_after": int(state.units[index].vitality),
				"segment_index": segment_index
			}
		)
		if state.units[index].vitality == 0:
			_rx_roster.partner_departed(state)
			_remove_holder_statuses(state, target)
			state.units.remove_at(index)
			_add_event(
				events,
				"unit_departed",
				target,
				[target],
				{"definition_id": "", "reason": "exhausted"}
			)
	else:
		_apply_pressure_to_player(state, amount, events, segment_index, source)


func _apply_pressure_to_player(
	state: BattleState, amount: int, events: Array[RuleEvent], segment_index: int, source: String = ""
) -> void:
	if amount > 0 and _task_index(state, source) >= 0 and BattleRelicPilot.eligible(state, "RX-C17", 1):
		_rx_relax(state, "RX-C17", "player_pressure", 5, 1, events)
	var task_pressure := amount > 0 and _task_index(state, source) >= 0
	if task_pressure and BattleRelicRoster.available(state,"RX-P03-10",2,1) and _status_stacks(state,"weakness",source) > 0 and _status_stacks(state,"feebleness",source) > 0:
		_rx_relax(state,"RX-P03-10","mixed_pressure",3,2,events)
	var relax_before := int(state.player.get("relax", 0))
	var absorbed := mini(relax_before, amount)
	state.player.relax = relax_before - absorbed
	_resource_event(state, events, "relax", relax_before, state.player.relax, "pressure_absorbed", source)
	var vitality_before := int(state.player.get("vitality", 0))
	state.player.vitality = maxi(0, vitality_before - (amount - absorbed))
	if task_pressure and int(state.player.vitality) == 0 and vitality_before > 0 and BattleRelicRoster.available(state,"RX-C39") and BattleRelicRoster.value(state,"RX-C39","from_run") == 0:
		state.player.vitality = 1
		_rx_roster.pulse(state,"RX-C39","lethal_pressure_saved",1,1,events,[],true,"保留精力")
	_add_event(
		events,
		"pressure_applied",
		source,
		[str(state.player.get("entity_id", ""))],
		{
			"amount": amount,
			"relax_before": relax_before,
			"relax_after": state.player.relax,
			"vitality_before": vitality_before,
			"vitality_after": state.player.vitality,
			"segment_index": segment_index
		}
	)
	if task_pressure:
		_rx_roster.after_pressure(state, vitality_before - int(state.player.vitality),events)
	_check_battle_outcome(state, events)


func _first_guard(state: BattleState) -> String:
	var guards: Array[String] = []
	for status: Dictionary in state.statuses:
		var unit_id := str(status.get("target_id", ""))
		if status.get("status_id") == "guard" and _unit_index(state, unit_id) >= 0:
			guards.append(unit_id)
	guards.sort_custom(
		func(a: String, b: String):
			return (
				int(state.units[_unit_index(state, a)].get("entered_order", 0))
				< int(state.units[_unit_index(state, b)].get("entered_order", 0))
			)
	)
	return guards.front() if not guards.is_empty() else ""


func _continue_resolution(
	state: BattleState, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	while typeof(state.resolution) == TYPE_DICTIONARY:
		if state.phase == "finished":
			return _finalize_card_resolution(state, rng, events)
		var resolution: Dictionary = state.resolution
		var effects: Array = resolution.get("effects", [])
		var cursor: int = int(resolution.get("cursor", 0))
		if cursor >= effects.size():
			var finalized := _finalize_card_resolution(state, rng, events)
			if not finalized.ok:
				return finalized
			if state.phase == "awaiting_choice":
				return finalized
			continue
		var effect: Variant = effects[cursor]
		if typeof(effect) != TYPE_DICTIONARY:
			return _resolution_error("effect must be an object", {"effect_index": cursor})
		resolution.cursor = cursor + 1
		var outcome := _execute_card_effect(state, effect, rng, events)
		if not outcome.ok:
			return outcome
		if typeof(outcome.data) == TYPE_DICTIONARY:
			var choice: Dictionary = outcome.data
			resolution.choice = choice
			state.phase = "awaiting_choice"
			_add_event(
				events,
				"choice_requested",
				str(resolution.get("card_instance_id", "")),
				[],
				{
					"choice_id": choice.choice_id,
					"kind": choice.kind,
					"min_count": choice.min_count,
					"max_count": choice.max_count,
				}
			)
			return GameResult.success(choice.duplicate(true))
	return GameResult.success(null)


func _execute_v3_card_effect(
	state: BattleState, effect: Dictionary, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	if effect.has("condition") and not _v3_condition(state, effect.condition):
		return GameResult.success(null)
	var op := str(effect.get("op", ""))
	match op:
		"complete":
			var completion := {"op": "complete", "amount": int(effect.get("amount", 0))}
			var per_link := int(effect.get("per_link_work", 0))
			if per_link > 0 and typeof(state.resolution) == TYPE_DICTIONARY:
				var link_count := mini(
					int(effect.get("cap", 3)), int(state.resolution.get("v3_link_work_count", 0))
				)
				completion["amount"] = int(completion.amount) + per_link * link_count
			var bonus: Variant = effect.get("bonus")
			if (
				typeof(bonus) == TYPE_DICTIONARY
				and _v3_condition(state, bonus.get("condition", {}))
			):
				completion["amount"] = int(completion.amount) + int(bonus.get("amount", 0))
			var per_partner := int(effect.get("per_partner", 0))
			if per_partner > 0:
				var partner_count := mini(int(effect.get("cap", 3)), state.units.size())
				completion["amount"] = int(completion.amount) + per_partner * partner_count
			var per_spent := int(effect.get("per_spent", 0))
			if per_spent > 0 and typeof(state.resolution) == TYPE_DICTIONARY:
				completion["amount"] = (
					int(completion.amount)
					+ per_spent * int(state.resolution.get("v3_last_synergy_spent", 0))
				)
			var per_other_chapter := int(effect.get("per_other_chapter", 0))
			if per_other_chapter > 0 and typeof(state.resolution) == TYPE_DICTIONARY:
				completion["amount"] = (
					int(completion.amount)
					+ (
						per_other_chapter
						* mini(
							int(effect.get("cap", 2)),
							int(state.resolution.get("v3_other_chapter_count", 0))
						)
					)
				)
			var per_kind := int(effect.get("per_debuff_kind", 0))
			if per_kind > 0:
				var kind_cap := int(effect.get("cap", 6))
				if bool(effect.get("per_target", false)):
					completion["per_debuff_kind"] = per_kind
					completion["per_debuff_cap"] = kind_cap
					completion["per_target"] = true
				else:
					var ids := _v3_effect_target_ids(state, effect)
					if not ids.is_empty():
						var kinds := mini(kind_cap, _v3_debuff_kinds(state, ids.front()).size())
						completion["amount"] = int(completion.amount) + per_kind * kinds
			return _apply_completion(state, completion, rng, events)
		"relax":
			var relax_amount := maxi(0, int(effect.get("amount", 0)))
			var relax_bonus: Variant = effect.get("bonus")
			if (
				typeof(relax_bonus) == TYPE_DICTIONARY
				and _v3_condition(state, relax_bonus.get("condition", {}))
			):
				relax_amount += int(relax_bonus.get("amount", 0))
			var relax_per_spent := int(effect.get("per_spent", 0))
			if relax_per_spent > 0 and typeof(state.resolution) == TYPE_DICTIONARY:
				relax_amount += (
					relax_per_spent * int(state.resolution.get("v3_last_synergy_spent", 0))
				)
			relax_amount += _v3_card_amplify(state, events)
			var relax_before := int(state.player.get("relax", 0))
			state.player.relax = relax_before + relax_amount
			_resource_event(state, events, "relax", relax_before, state.player.relax, "card_effect")
			return GameResult.success(null)
		"heal":
			var maximum := int(state.player.get("max_vitality", 0))
			var vitality_before := int(state.player.get("vitality", 0))
			var heal_amount := maxi(0, int(effect.get("amount", 0))) + _v3_card_amplify(state, events)
			state.player.vitality = mini(maximum, vitality_before + heal_amount)
			if state.player.vitality != vitality_before:
				_add_event(
					events,
					"vitality_changed",
					str(state.resolution.get("card_instance_id", "")),
					[str(state.player.get("entity_id", ""))],
					{
						"before": vitality_before,
						"after": state.player.vitality,
						"delta": state.player.vitality - vitality_before,
						"reason": "v3_effect",
					}
				)
			return GameResult.success(null)
		"draw":
			var draw_amount: Variant = effect.get("amount", 0)
			if typeof(draw_amount) == TYPE_DICTIONARY:
				draw_amount = int(state.resolution.get("v3_discarded_count", 0))
			var draw_total := maxi(0, int(draw_amount)) + _v3_card_amplify(state, events)
			_draw_cards(state, draw_total, rng, events)
			return GameResult.success(null)
		"discard":
			return _start_card_choice(state, effect, "discard")
		"retain":
			return _start_card_choice(state, effect, "retain_hand_card")
		"retrieve":
			return _start_card_choice(state, effect, "recall_from_discard")
		"exhaust_other":
			return _start_card_choice(state, effect, "exhaust_other")
		"remove_status":
			return _start_card_choice(state, effect, "remove_status")
		"work_bonus_next":
			_v3_add_work_bonus(state, int(effect.get("amount", 0)))
			return GameResult.success(null)
		"cost_discount_next":
			_v3_add_cost_discount(
				state, int(effect.get("amount", 0)), int(effect.get("min_base_cost", 2))
			)
			return GameResult.success(null)
		"gain_focus":
			var ruleset := _loaded_ruleset()
			if not ruleset.ok:
				return ruleset
			var focus_cap := int(ruleset.data.battle.focus_cap)
			var focus_before := int(state.player.get("focus", 0))
			var focus_amount := maxi(0, int(effect.get("amount", 0))) + _v3_card_amplify(state, events)
			state.player.focus = mini(focus_cap, focus_before + focus_amount)
			_resource_event(state, events, "focus", focus_before, state.player.focus, "card_effect")
			return GameResult.success(null)
		"apply_status":
			var stacks_value: Variant = effect.get("stacks", 1)
			if (
				typeof(stacks_value) == TYPE_DICTIONARY
				and str(stacks_value.get("op", "")) == "source_stacks"
			):
				stacks_value = _v3_source_stacks(state, stacks_value)
			return _v3_apply_status_batch(
				state,
				str(effect.get("status", "")),
				int(stacks_value),
				_v3_effect_target_ids(state, effect),
				true,
				true,
				events,
				not BattleRelicPilot.card_context(state).is_empty()
			)
		"trigger_erosion":
			for target_id in _v3_effect_target_ids(state, effect):
				var erosion_stacks := _status_stacks(state, "erosion", target_id)
				if erosion_stacks <= 0:
					continue
				var deferred := _v3_status_complete_task(
					state, target_id, erosion_stacks, rng, events
				)
				if not deferred.ok:
					return deferred
				if not bool(effect.get("decay", true)):
					continue
				var erosion_index := _status_index(state, "erosion", target_id)
				if erosion_index >= 0:
					var status: Dictionary = state.statuses[erosion_index]
					var before := int(status.get("stacks", 0))
					if before <= 1:
						state.statuses.remove_at(erosion_index)
					else:
						status.stacks = before - 1
			return GameResult.success(null)
		"trigger_induced":
			var induced_targets := _v3_effect_target_ids(state, effect)
			if state.relics.has("RX-P03-07"):
				induced_targets.sort_custom(func(a: String, b: String) -> bool: return _rx_task_order(state, a) < _rx_task_order(state, b))
			for target_id in induced_targets:
				var induced_stacks := _status_stacks(state, "induced", target_id)
				if induced_stacks <= 0:
					continue
				var triggered := _v3_induced_trigger_target(
					state, target_id, induced_stacks, rng, events
				)
				if not triggered.ok:
					return triggered
			return GameResult.success(null)
		"status_complete":
			for target_id in _v3_effect_target_ids(state, effect):
				var completed := _v3_status_complete_task(
					state, target_id, int(effect.get("amount", 0)), rng, events
				)
				if not completed.ok:
					return completed
				if state.phase == "finished":
					break
			return GameResult.success(null)
		"extend_timed_debuffs":
			for target_id in _v3_effect_target_ids(state, effect):
				for status_id in ["vulnerability", "weakness", "brittle"]:
					var status_index := _status_index(state, status_id, target_id)
					if status_index < 0:
						continue
					var status: Dictionary = state.statuses[status_index]
					var before := int(status.get("stacks", 0))
					status.stacks = mini(3, before + int(effect.get("amount", 1)))
					_add_event(
						events,
						"status_changed",
						str(state.resolution.get("card_instance_id", "")),
						[target_id],
						{
							"status_definition_id": status_id,
							"before": before,
							"after": status.stacks,
							"amount": status.stacks - before,
							"reason": "extend_timed_debuff",
						}
					)
			return GameResult.success(null)
		"arm_erosion_on_next_draws":
			_v3_turn(state).erosion_draws = maxi(
				int(_v3_turn(state).erosion_draws), int(effect.get("amount", 0))
			)
			return GameResult.success(null)
		"modify_erosion_window":
			return GameResult.success(null)
		"remove_shield":
			var shield_targets := _v3_effect_target_ids(state, effect)
			var remaining := maxi(0, int(effect.get("amount", 0)))
			for target_id in shield_targets:
				var task_index := _task_index(state, target_id)
				if task_index < 0:
					continue
				var task: Dictionary = state.tasks[task_index]
				var before := int(task.get("shield", 0))
				var removed := mini(before, remaining)
				task.shield = before - removed
				remaining -= removed
				if removed > 0 and not BattleRelicPilot.card_context(state).is_empty():
					state.resolution.rx["shield_removed"] = true
				_add_event(
					events,
					"shield_changed",
					str(state.resolution.get("card_instance_id", "")),
					[target_id],
					{"before": before, "after": task.shield, "reason": "v3_effect"}
				)
			return GameResult.success(null)
		"paper_open":
			_v3_open_paper(state, events)
			return GameResult.success(null)
		"paper_progress":
			var progress_amount := maxi(0, int(effect.get("amount", 0)))
			if not bool((state.resolution as Dictionary).get("v3_auto", false)):
				progress_amount += _v3_consume_amplify(state, events)
			var paper := _v3_paper(state)
			var before := int(paper.progress)
			paper.progress = mini(10, before + progress_amount)
			_resource_event(state, events, "progress", before, paper.progress, "paper_effect")
			return GameResult.success(null)
		"paper_citation":
			var citation_amount := maxi(0, int(effect.get("amount", 0)))
			if not bool((state.resolution as Dictionary).get("v3_auto", false)):
				citation_amount += _v3_consume_amplify(state, events)
			_v3_gain_citation(state, citation_amount, rng, events)
			return GameResult.success(null)
		"paper_modifier":
			var before := int(_v3_paper(state).modifier)
			_v3_paper(state).modifier = before + int(effect.get("amount", 0))
			_resource_event(state, events, "modifier", before, _v3_paper(state).modifier, "paper_effect")
			return GameResult.success(null)
		"paper_amplify":
			var paper_state := _v3_paper(state)
			var before := int(paper_state.amplify)
			paper_state.amplify = mini(
				5, int(paper_state.amplify) + maxi(0, int(effect.get("amount", 0)))
			)
			_resource_event(state, events, "amplify", before, paper_state.amplify, "paper_effect")
			return GameResult.success(null)
		"paper_publish":
			return _v3_paper_publish(state, state.resolution, rng, events)
		"spend_citation":
			var paper_spend := _v3_paper(state)
			if int(paper_spend.citations) < int(effect.get("amount", 1)):
				return _failure(
					GameConstants.ERROR_INSUFFICIENT_RESOURCE,
					"error.play.citation_insufficient",
					{"required": int(effect.get("amount", 1))}
				)
			var before := int(paper_spend.citations)
			paper_spend.citations = before - int(effect.get("amount", 1))
			_resource_event(state, events, "citations", before, paper_spend.citations, "citation_payment")
			return GameResult.success(null)
		"change_topic":
			return _start_card_choice(state, effect, op)
		"chapter_deploy":
			var deployed := _v3_chapter_deploy(
				state, str(state.resolution.get("card_instance_id", "")), events
			)
			if not deployed.ok:
				return deployed
			if typeof(deployed.data) == TYPE_DICTIONARY:
				return deployed
			if (
				deployed.data is bool
				and deployed.data
				and typeof(state.resolution) == TYPE_DICTIONARY
			):
				state.resolution["v3_chapter_deploy"] = true
			return GameResult.success(null)
		"chapter_run":
			return _v3_chapter_run(state, int(effect.get("amount", 1)), rng, events)
		"chapter_return":
			var returned := _v3_chapter_return(state, int(effect.get("amount", 1)), events)
			if effect.has("modifier_per_chapter"):
				var before := int(_v3_paper(state).modifier)
				_v3_paper(state).modifier = (
					int(_v3_paper(state).modifier) + returned * int(effect.modifier_per_chapter)
				)
				_resource_event(state, events, "modifier", before, _v3_paper(state).modifier, "chapter_return")
			return GameResult.success(null)
		"swap_chapter_slots":
			_v3_swap_chapter_slots(state, events)
			return GameResult.success(null)
		"search_draw_for_type":
			return _v3_search_draw_chapter(state, rng, events)
		"copy_chapter_to_hand":
			var paper_copy := _v3_paper(state)
			if not paper_copy.chapters.is_empty():
				var source_id := str(paper_copy.chapters[0].get("card_id", ""))
				var source_card: Dictionary = state.card_by_id.get(source_id, {})
				var copy_id := _new_instance_id(state, "c")
				state.card_by_id[copy_id] = {
					"card_id": copy_id,
					"definition_id": str(source_card.get("definition_id", "")),
					"origin_card_id": source_id,
					"upgrade_level": int(source_card.get("upgrade_level", 0)),
					"temporary_modifiers": {},
				}
				if state.zones.hand.size() < 10:
					state.zones.hand.append(copy_id)
				else:
					state.zones.discard.append(copy_id)
			return GameResult.success(null)
		"generate_card":
			var generated_id := str(effect.get("card", ""))
			var generated_count := maxi(1, int(effect.get("amount", 1)))
			for _index in generated_count:
				var new_card_id := _new_instance_id(state, "c")
				state.card_by_id[new_card_id] = {
					"card_id": new_card_id,
					"definition_id": generated_id,
					"origin_card_id": "",
					"upgrade_level": 0,
					"temporary_modifiers": {},
				}
				if str(effect.get("zone", "hand")) == "hand" and state.zones.hand.size() < 10:
					state.zones.hand.append(new_card_id)
				else:
					state.zones.discard.append(new_card_id)
			return GameResult.success(null)
		"shuffle_draw":
			var shuffled_draw := rng.shuffle(GameConstants.RNG_STREAM_BATTLE, state.zones.draw)
			if not shuffled_draw.ok:
				return shuffled_draw
			state.zones.draw = shuffled_draw.data
			return GameResult.success(null)
		"lose_vitality":
			var vitality_loss := maxi(0, int(effect.get("amount", 0)))
			var lost_before := int(state.player.get("vitality", 0))
			state.player.vitality = maxi(0, lost_before - vitality_loss)
			_add_event(
				events,
				"vitality_changed",
				str(state.resolution.get("card_instance_id", "")),
				[str(state.player.get("entity_id", ""))],
				{
					"before": lost_before,
					"after": state.player.vitality,
					"delta": state.player.vitality - lost_before,
					"reason": "effect",
				}
			)
			_check_battle_outcome(state, events)
			return GameResult.success(null)
		"publication_cost_discount":
			state.v3["publication_discount"] = maxi(0, int(effect.get("amount", 1)))
			return GameResult.success(null)
		"establish_scene":
			return _establish_scene(state, effect, rng, events)
		"summon_partner":
			return _v3_summon_partner(state, effect, rng, events)
		"gain_synergy":
			_v3_gain_synergy(state, int(effect.get("amount", 0)), events)
			return GameResult.success(null)
		"spend_synergy":
			var optional := bool(effect.get("optional", false))
			var spent := _v3_spend_synergy(state, int(effect.get("amount", 0)), optional, events)
			if spent < 0:
				return _failure(
					GameConstants.ERROR_INSUFFICIENT_RESOURCE,
					"error.play.synergy_insufficient",
					{"required": int(effect.get("amount", 0))}
				)
			if spent == 0 and optional:
				return GameResult.success(null)
			if typeof(state.resolution) == TYPE_DICTIONARY:
				state.resolution["v3_last_synergy_spent"] = spent
				_rx_record_synergy(state,spent)
			if effect.has("then"):
				var then_result := _v3_execute_effects(state, effect.then, rng, events)
				if not then_result.ok or typeof(then_result.data) == TYPE_DICTIONARY:
					return then_result
			if effect.has("if_spent"):
				return _v3_execute_effects(state, effect.if_spent, rng, events)
			return GameResult.success(null)
		"spend_synergy_up_to":
			var available := _v3_synergy(state)
			var spend_up_to := mini(maxi(0, int(effect.get("amount", 0))), available)
			_v3_spend_synergy(state, spend_up_to, false, events)
			if typeof(state.resolution) == TYPE_DICTIONARY:
				state.resolution["v3_last_synergy_spent"] = spend_up_to
				_rx_record_synergy(state,spend_up_to)
			if effect.has("then"):
				var up_result := _v3_execute_effects(state, effect.then, rng, events)
				if not up_result.ok or typeof(up_result.data) == TYPE_DICTIONARY:
					return up_result
			if effect.has("after"):
				return _v3_execute_effects(state, effect.after, rng, events)
			return GameResult.success(null)
		"spend_all_synergy":
			var all_spent := _v3_synergy(state)
			_v3_spend_synergy(state, all_spent, false, events)
			if typeof(state.resolution) == TYPE_DICTIONARY:
				state.resolution["v3_last_synergy_spent"] = all_spent
				_rx_record_synergy(state,all_spent)
			if effect.has("then"):
				return _v3_execute_effects(state, effect.then, rng, events)
			return GameResult.success(null)
		"partner_heal":
			return _v3_partner_heal(state, effect, events)
		"partner_retreat":
			return _v3_partner_retreat(state, effect, events)
		"partner_extra_action":
			return _v3_partner_extra_action(state, effect, rng, events)
		"add_work_bonus":
			_v3_add_work_bonus(state, int(effect.get("amount", 0)))
			return GameResult.success(null)
		_:
			return _failure(
				GameConstants.ERROR_ENGINE_NOT_READY, "battle.v3.effect_not_ready", {"op": op}
			)


func _v3_effect_target_ids(state: BattleState, effect: Dictionary) -> Array[String]:
	var result: Array[String] = []
	var target_mode := str(effect.get("target", ""))
	if target_mode in ["other_tasks", "adjacent_tasks"]:
		return _relative_task_targets(state, target_mode)
	if target_mode == "all_tasks":
		for task: Dictionary in state.tasks:
			result.append(str(task.get("task_id", "")))
		return result
	if str(effect.get("target", "")) == "earliest_task":
		var earliest := _first_eligible_task(state)
		if not earliest.is_empty():
			result.append(earliest)
		return result
	if typeof(state.resolution) != TYPE_DICTIONARY:
		return result
	if str(effect.get("target", "")) == "other_task":
		var selected: Array = state.resolution.get("target_ids", [])
		for task: Dictionary in state.tasks:
			var task_id := str(task.get("task_id", ""))
			if not selected.has(task_id):
				result.append(task_id)
				break
		return result
	for target_id in state.resolution.get("target_ids", []):
		result.append(str(target_id))
	if result.is_empty():
		var fallback := _first_eligible_task(state)
		if not fallback.is_empty():
			result.append(fallback)
	return result


func _relative_task_targets(state: BattleState, mode: String) -> Array[String]:
	var result: Array[String] = []
	if typeof(state.resolution) != TYPE_DICTIONARY:
		return result
	var source_id := str(state.resolution.get("context_target_id", ""))
	if source_id.is_empty():
		return result
	var source_index := _task_index(state, source_id)
	if source_index < 0:
		return result
	if mode == "adjacent_tasks":
		for index in [source_index - 1, source_index + 1]:
			if index >= 0 and index < state.tasks.size():
				result.append(str(state.tasks[index].get("task_id", "")))
		return result
	for index in state.tasks.size():
		if index != source_index:
			result.append(str(state.tasks[index].get("task_id", "")))
	return result


func _v3_requirements_met(state: BattleState, face: Dictionary, target_ids: Array) -> bool:
	for requirement: Variant in face.get("requirements", []):
		if not _v3_condition(state, requirement, {"target_ids": target_ids}):
			return false
	return true


func _v3_condition_target_ids(state: BattleState, context: Dictionary) -> Array[String]:
	if context.has("target_ids"):
		var targets: Array[String] = []
		targets.assign(context.target_ids)
		return targets
	return _v3_effect_target_ids(state, {})


func _v3_condition(state: BattleState, condition: Variant, context: Dictionary = {}) -> bool:
	if typeof(condition) != TYPE_DICTIONARY:
		return false
	if condition.has("all"):
		for child: Variant in condition.all:
			if not _v3_condition(state, child, context):
				return false
		return true
	if condition.has("any"):
		for child: Variant in condition.any:
			if _v3_condition(state, child, context):
				return true
		return false
	var kind := str(condition.get("kind", ""))
	match kind:
		"ddl_lte":
			return state.ddl <= int(condition.get("value", 0))
		"link":
			return (
				typeof(state.resolution) == TYPE_DICTIONARY
				and bool(state.resolution.get("v3_link", false))
			)
		"prev_card_type_is":
			return (
				typeof(state.resolution) == TYPE_DICTIONARY
				and (
					str(state.resolution.get("v3_previous_card_type", ""))
					== str(condition.get("value", ""))
				)
			)
		"played_type_count_turn":
			var played_types: Dictionary = _v3_turn(state).played_types
			if typeof(state.resolution) == TYPE_DICTIONARY:
				var snapshot: Variant = state.resolution.get("v3_played_type_counts", null)
				if typeof(snapshot) == TYPE_DICTIONARY:
					played_types = snapshot
			return (
				int(played_types.get(str(condition.get("value", "")), 0))
				>= int(condition.get("min", 1))
			)
		"no_strategy_played_turn":
			return int(_v3_turn(state).played_types.get("strategy", 0)) == 0
		"instance_plays_battle":
			var before := bool(context.get("instance_was_played_before", false))
			if typeof(state.resolution) == TYPE_DICTIONARY:
				before = bool(state.resolution.get("v3_instance_was_played_before", before))
			return (
				before
				or (
					typeof(state.resolution) == TYPE_DICTIONARY
					and (
						int(
							_v3_battle(state).instance_plays.get(
								str(state.resolution.get("card_instance_id", "")), 0
							)
						)
						>= int(condition.get("min", 1))
					)
				)
			)
		"instance_played_before":
			if context.has("instance_was_played_before"):
				return bool(context.instance_was_played_before)
			return (
				typeof(state.resolution) == TYPE_DICTIONARY
				and bool(state.resolution.get("v3_instance_was_played_before", false))
			)
		"previous_strategy_plays_min":
			if typeof(state.resolution) != TYPE_DICTIONARY:
				return false
			var previous_id := str(state.resolution.get("v3_previous_card_instance_id", ""))
			return (
				int(_v3_battle(state).instance_plays.get(previous_id, 0))
				>= int(condition.get("value", 1))
			)
		"retrieved_strategy_this_turn":
			return bool(_v3_turn(state).retrieved_strategy)
		"synergy_min":
			return _v3_synergy(state) >= int(condition.get("value", 0))
		"synergy_is_zero":
			return _v3_synergy(state) == 0
		"partner_count_min":
			return state.units.size() >= int(condition.get("value", 1))
		"no_partner":
			return state.units.is_empty()
		"independent_exam":
			return state.exam_flags.has("independent_answer")
		"summoned_partner_turn":
			return bool(_v3_turn(state).summoned_partner)
		"healed_partner_turn":
			return bool(_v3_turn(state).healed_partner)
		"first_cooperation_resolved":
			return bool(_v3_turn(state).first_cooperation)
		"paper_open":
			return bool(_v3_paper(state).open)
		"paper_closed":
			return not bool(_v3_paper(state).open)
		"paper_progress_min":
			return int(_v3_paper(state).progress) >= int(condition.get("value", 0))
		"paper_name_unused":
			if (
				typeof(state.resolution) == TYPE_DICTIONARY
				and state.resolution.has("v3_paper_name_was_used")
			):
				return not bool(state.resolution.v3_paper_name_was_used)
			return false
		"paper_name_used":
			if (
				typeof(state.resolution) == TYPE_DICTIONARY
				and state.resolution.has("v3_paper_name_was_used")
			):
				return bool(state.resolution.v3_paper_name_was_used)
			return false
		"paper_name_turn_unused":
			if typeof(state.resolution) == TYPE_DICTIONARY:
				return not _v3_paper(state).turn_names.has(
					str(state.resolution.get("v3_paper_name", ""))
				)
			return true
		"paper_progress_gained":
			return bool(context.get("paper_progress_gained", false))
		"chapter_count_min":
			return _v3_chapter_count(state) >= int(condition.get("value", 1))
		"other_chapter_ran_window":
			if typeof(state.resolution) == TYPE_DICTIONARY:
				return int(state.resolution.get("v3_other_chapter_count", 0)) > 0
			return false
		"citation_min":
			return int(_v3_paper(state).citations) >= int(condition.get("value", 1))
		"paid_citation_focus_this_turn":
			return bool(_v3_turn(state).paid_citation)
		"fixed_exam_room":
			return state.exam_flags.has("fixed_exam_room")
		"base_cost_min":
			var base_cost := int(context.get("base_cost", 0))
			if typeof(state.resolution) == TYPE_DICTIONARY:
				base_cost = int(state.resolution.get("v3_base_cost", base_cost))
			return base_cost >= int(condition.get("value", 0))
		"card_discarded_this_effect":
			return (
				typeof(state.resolution) == TYPE_DICTIONARY
				and not state.resolution.get("discarded_in_resolution", []).is_empty()
			)
		"passive_retrieve_success":
			return bool(context.get("passive_retrieve_success", false))
		"link_work_resolved":
			return bool(context.get("link_work", false))
		"target_has_status":
			var status_id := str(condition.get("status", ""))
			for target_id in _v3_condition_target_ids(state, context):
				if _status_stacks(state, status_id, target_id) > 0:
					return true
			return false
		"target_still_alive":
			for target_id in _v3_condition_target_ids(state, context):
				if _task_index(state, target_id) >= 0:
					return true
			return false
		"target_status_kinds":
			for target_id in _v3_condition_target_ids(state, context):
				var kinds := _v3_debuff_kinds(state, target_id).size()
				if condition.has("min") and kinds < int(condition.min):
					continue
				if condition.has("max") and kinds > int(condition.max):
					continue
				return true
			return false
		"target_has_any_timed_debuff":
			for target_id in _v3_condition_target_ids(state, context):
				for status_id in ["vulnerability", "weakness", "brittle"]:
					if _status_stacks(state, status_id, target_id) > 0:
						return true
			return false
		"target_has_induced":
			for target_id in _v3_condition_target_ids(state, context):
				if _status_stacks(state, "induced", target_id) > 0:
					return true
			return false
		"target_had_induced_at_play_start":
			if typeof(state.resolution) != TYPE_DICTIONARY:
				return false
			var snapshot: Dictionary = state.resolution.get("v3_target_induced_snapshot", {})
			for target_id in _v3_condition_target_ids(state, context):
				if bool(snapshot.get(target_id, false)):
					return true
			return false
		"any_task_has_induced":
			for task: Dictionary in state.tasks:
				if _status_stacks(state, "induced", str(task.get("task_id", ""))) > 0:
					return true
			return false
		"any_task_debuff_kinds_min":
			for task: Dictionary in state.tasks:
				if (
					_v3_debuff_kinds(state, str(task.get("task_id", ""))).size()
					>= int(condition.get("value", 0))
				):
					return true
			return false
		"two_tasks":
			return state.tasks.size() >= 2
		"erosion_applied_events_min":
			return int(_v3_turn(state).get("erosion_events", 0)) >= int(condition.get("value", 0))
		"first_induced_trigger":
			return bool(context.get("first_induced_trigger", false))
		"compound_reaction_success":
			return bool(context.get("compound_reaction_success", false))
		"prepare_window":
			return bool(context.get("prepare_window", false))
		_:
			return false


func _consume_v3_first_work_bonus(state: BattleState) -> int:
	if not state.v3.has("abilities"):
		return 0
	var total := 0
	var abilities: Array = state.v3.abilities
	for ability: Variant in abilities:
		if typeof(ability) != TYPE_DICTIONARY:
			continue
		if str(ability.get("trigger", "")) != "first_work_card_resolving":
			continue
		if state.round_index < int(ability.get("activate_round", 0)):
			continue
		if int(ability.get("last_round", 0)) == state.round_index:
			continue
		for effect: Variant in ability.get("effects", []):
			if typeof(effect) != TYPE_DICTIONARY or str(effect.get("op", "")) != "add_work_bonus":
				continue
			if effect.has("condition") and not _v3_condition(state, effect.condition):
				continue
			total += maxi(0, int(effect.get("amount", 0)))
			ability.last_round = state.round_index
	return total


func _tick_pressure_window_statuses(state: BattleState, events: Array[RuleEvent]) -> void:
	for index in range(state.statuses.size() - 1, -1, -1):
		var status: Dictionary = state.statuses[index]
		if not ["vulnerability", "weakness", "brittle"].has(str(status.get("status_id", ""))):
			continue
		var before := int(status.get("stacks", 0))
		var after := before - 1
		if after > 0:
			status.stacks = after
			_add_event(
				events,
				"status_changed",
				"",
				[str(status.get("target_id", ""))],
				{
					"status_definition_id": str(status.status_id),
					"before": before,
					"after": after,
					"amount": -1,
					"reason": "pressure_window",
				}
			)
		else:
			_add_event(
				events,
				"status_removed",
				"",
				[str(status.get("target_id", ""))],
				{
					"status_definition_id": str(status.status_id),
					"before": before,
					"after": 0,
					"amount": before,
					"reason": "pressure_window",
				}
			)
			state.statuses.remove_at(index)


func _execute_card_effect(
	state: BattleState, effect: Dictionary, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	if typeof(state.resolution) == TYPE_DICTIONARY and bool(state.resolution.get("v3", false)):
		return _execute_v3_card_effect(state, effect, rng, events)
	var op := str(effect.get("op", ""))
	var amount := int(effect.get("amount", effect.get("stacks", 0)))
	match op:
		"complete":
			return _apply_completion(state, effect, rng, events)
		"relax":
			var before: int = int(state.player.get("relax", 0))
			state.player.relax = before + maxi(0, amount)
			_resource_event(state, events, "relax", before, state.player.relax, "effect")
			return GameResult.success(null)
		"gain_focus":
			var ruleset := _loaded_ruleset()
			if not ruleset.ok:
				return ruleset
			var cap: int = int(ruleset.data.battle.focus_cap)
			var focus_before: int = int(state.player.get("focus", 0))
			state.player.focus = mini(cap, focus_before + maxi(0, amount))
			if state.player.focus != focus_before:
				_add_event(
					events,
					"focus_changed",
					str(state.resolution.get("card_instance_id", "")),
					[str(state.player.get("entity_id", ""))],
					{
						"before": focus_before,
						"after": state.player.focus,
						"delta": state.player.focus - focus_before,
						"reason": "effect",
					}
				)
			return GameResult.success(null)
		"heal":
			var maximum: int = int(state.player.get("max_vitality", 0))
			var vitality_before: int = int(state.player.get("vitality", 0))
			state.player.vitality = mini(maximum, vitality_before + maxi(0, amount))
			if state.player.vitality != vitality_before:
				_add_event(
					events,
					"vitality_changed",
					str(state.resolution.get("card_instance_id", "")),
					[str(state.player.get("entity_id", ""))],
					{
						"before": vitality_before,
						"after": state.player.vitality,
						"delta": state.player.vitality - vitality_before,
						"reason": "heal",
					}
				)
			return GameResult.success(null)
		"lose_vitality":
			var before: int = int(state.player.get("vitality", 0))
			state.player.vitality = maxi(0, before - maxi(0, amount))
			_add_event(
				events,
				"vitality_changed",
				str(state.resolution.get("card_instance_id", "")),
				[str(state.player.get("entity_id", ""))],
				{
					"before": before,
					"after": state.player.vitality,
					"delta": state.player.vitality - before,
					"reason": "loss",
				}
			)
			_check_battle_outcome(state, events)
			return GameResult.success(null)
		"draw":
			var extra_draw := (
				int(effect.get("per_discarded", 0))
				* int(state.resolution.get("choice_counts", {}).get("discard", 0))
			)
			_draw_cards(state, maxi(0, amount + extra_draw), rng, events)
			return GameResult.success(null)
		"discard", "recall_from_discard", "retain_hand_card":
			return _start_card_choice(state, effect, op)
		"remove_status":
			if effect.get("category") == "negative":
				return _start_card_choice(state, effect, op)
			return _remove_status(state, effect, events)
		"summon_unit":
			return _summon_unit(state, effect, rng, events)
		"establish_scene":
			return _establish_scene(state, effect, rng, events)
		"gain_status":
			return _gain_status(state, effect, events)
		"pressure":
			_apply_pressure(state, amount, str(effect.get("target", "player")) == "all", events, 0)
			return GameResult.success(null)
		"reduce_shield":
			for target_id in _v3_effect_target_ids(state, effect):
				var shield_index := _task_index(state, target_id)
				if shield_index < 0:
					continue
				var shielded: Dictionary = state.tasks[shield_index]
				var shield_before := int(shielded.get("shield", 0))
				shielded.shield = maxi(0, shield_before - maxi(0, amount))
				_add_event(
					events,
					"shield_changed",
					str(state.resolution.get("card_instance_id", "")),
					[target_id],
					{"before": shield_before, "after": shielded.shield, "reason": "effect"}
				)
			return GameResult.success(null)
		"reduce_relax":
			var relax_before: int = int(state.player.get("relax", 0))
			state.player.relax = maxi(0, relax_before - maxi(0, amount))
			_add_event(
				events,
				"relax_changed",
				str(state.resolution.get("card_instance_id", "")),
				[str(state.player.get("entity_id", ""))],
				{
					"before": relax_before,
					"after": state.player.relax,
					"delta": state.player.relax - relax_before,
					"reason": "effect",
				}
			)
			return GameResult.success(null)
		"reduce_max_vitality":
			var max_before: int = int(state.player.get("max_vitality", 0))
			state.player.max_vitality = maxi(1, max_before - maxi(0, amount))
			state.player.vitality = mini(
				int(state.player.get("vitality", 0)), state.player.max_vitality
			)
			return GameResult.success(null)
		"restore_max_vitality":
			var max_base: int = int(
				state.player.get("max_vitality_base", state.player.get("max_vitality", 0))
			)
			state.player.max_vitality = mini(
				max_base, int(state.player.get("max_vitality", 0)) + maxi(0, amount)
			)
			return GameResult.success(null)
		"reduce_focus":
			var focus_before: int = int(state.player.get("focus", 0))
			state.player.focus = maxi(0, focus_before - maxi(0, amount))
			_add_event(
				events,
				"focus_changed",
				str(state.resolution.get("card_instance_id", "")),
				[str(state.player.get("entity_id", ""))],
				{
					"before": focus_before,
					"after": state.player.focus,
					"delta": state.player.focus - focus_before,
					"reason": "effect",
				}
			)
			return GameResult.success(null)
		"random_discard":
			return _random_discard(state, maxi(0, amount), rng, events)
		"summon_task":
			return _summon_tasks(
				state,
				str(state.resolution.get("card_instance_id", "")),
				{
					"task": str(effect.get("task", "")),
					"count": maxi(1, int(effect.get("count", 1)))
				},
				events
			)
		_:
			return _failure(
				GameConstants.ERROR_ENGINE_NOT_READY, "battle.effect.not_ready", {"op": op}
			)


func _random_discard(
	state: BattleState, amount: int, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	var hand: Array[String] = []
	for card_id in state.zones.get("hand", []):
		hand.append(str(card_id))
	var resolving := ""
	if typeof(state.resolution) == TYPE_DICTIONARY:
		resolving = str(state.resolution.get("card_instance_id", ""))
	hand.erase(resolving)
	if amount <= 0 or hand.is_empty():
		return GameResult.success(null)
	var shuffled := rng.shuffle(GameConstants.RNG_STREAM_BATTLE, hand)
	if not shuffled.ok:
		return shuffled
	var discarded_count := mini(amount, shuffled.data.size())
	for index in discarded_count:
		var card_id: String = str(shuffled.data[index])
		state.zones.hand.erase(card_id)
		state.zones.discard.append(card_id)
		_add_event(
			events,
			"card_discarded",
			resolving,
			[card_id],
			{
				"definition_id": str(state.card_by_id[card_id].definition_id),
				"from_zone": "hand",
				"to_zone": "discard",
			}
		)
	return GameResult.success(null)


func _task_draw_reduction(state: BattleState) -> int:
	var total := 0
	for task: Dictionary in state.tasks:
		var definition := _catalog.get_definition("task", str(task.get("definition_id", "")))
		if definition.ok:
			total += int(definition.data.get("draw_reduction", 0))
	return total


func _task_first_card_discard(state: BattleState) -> int:
	var total := 0
	for task: Dictionary in state.tasks:
		var definition := _catalog.get_definition("task", str(task.get("definition_id", "")))
		if definition.ok:
			total += int(definition.data.get("discard_on_first_card", 0))
	return total


func _task_max_vitality_reduction(state: BattleState) -> int:
	var total := 0
	for task: Dictionary in state.tasks:
		var definition := _catalog.get_definition("task", str(task.get("definition_id", "")))
		if definition.ok:
			total += int(definition.data.get("max_vitality_reduction", 0))
	return total


func _has_taunting_task(state: BattleState) -> bool:
	for task: Dictionary in state.tasks:
		if int(task.get("work_remaining", 0)) <= 0:
			continue
		if int(task.get("eligible_round", 1)) > state.round_index:
			continue
		if _task_has_taunt(state, str(task.get("task_id", ""))):
			return true
	return false


func _task_has_taunt(state: BattleState, task_id: String) -> bool:
	var task_index := _task_index(state, task_id)
	if task_index < 0:
		return false
	if bool(state.tasks[task_index].get("taunt", false)):
		return true
	var definition := _catalog.get_definition(
		"task", str(state.tasks[task_index].get("definition_id", ""))
	)
	return definition.ok and bool(definition.data.get("taunt", false))


func _apply_completion(
	state: BattleState, effect: Dictionary, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	var resolution: Dictionary = state.resolution
	var targets: Array = resolution.get("target_ids", [])
	var effect_target := str(effect.get("target", ""))
	if effect_target in ["other_tasks", "adjacent_tasks"]:
		targets = _relative_task_targets(state, effect_target)
		if targets.is_empty():
			return GameResult.success(null)
	elif bool(resolution.get("all_tasks", false)):
		targets = resolution.get("locked_target_ids", []).duplicate()
	elif targets.is_empty():
		var fallback := _first_eligible_task(state)
		if not fallback.is_empty():
			targets = [fallback]
	var requested: int = maxi(0, int(effect.get("amount", 0)))
	var segment_index := int(resolution.get("completion_segment_index", 0))
	resolution.completion_segment_index = segment_index + 1
	var applies_work_statuses := (
		str(resolution.get("card_type", "")) == "work" and segment_index == 0
	)
	var ruleset := _loaded_ruleset()
	if ruleset.ok and applies_work_statuses:
		requested += (
			_status_stacks(state, "inspiration", "player")
			* int(ruleset.data.statuses.get("inspiration", {}).get("completion_per_stack", 0))
		)
		requested -= (
			_status_stacks(state, "drowsiness", "player")
			* int(
				ruleset.data.statuses.get("drowsiness", {}).get("completion_penalty_per_stack", 0)
			)
		)
		requested += (
			_status_stacks(state, "work_boost", "player")
			* int(ruleset.data.statuses.get("work_boost", {}).get("completion_per_stack", 0))
		)
		var segment_bonus := _work_segment_relic_bonus(state, segment_index, events)
		if not segment_bonus.ok:
			return segment_bonus
		requested += int(segment_bonus.data)
		if bool(resolution.get("v3", false)) and applies_work_statuses:
			var main_target_bonus := _v3_take_work_bonus(state)
			if bool(resolution.get("first_work_card", false)):
				main_target_bonus += _consume_v3_first_work_bonus(state)
			resolution["v3_main_target_bonus"] = main_target_bonus
		if bool(resolution.get("first_work_card", false)):
			for relic_id in state.relics:
				var relic_result := _catalog.get_definition("relic", relic_id)
				if not relic_result.ok:
					continue
				var relic: Dictionary = relic_result.data
				if not relic.has("modifiers") or not relic.modifiers.has("work_flat_bonus"):
					continue
				var limit: Dictionary = relic.get("limit", {})
				var counter_key := BattleState.counter_key(
					StringName(str(limit.get("per", "round"))),
					"relic_modifier:%s:work_flat_bonus" % relic_id,
					&"modifier"
				)
				if int(state.counters.get(counter_key, 0)) >= int(limit.get("times", 1)):
					continue
				state.counters[counter_key] = int(state.counters.get(counter_key, 0)) + 1
				requested += int(relic.modifiers.work_flat_bonus)
				_add_event(
					events,
					"relic_triggered",
					relic_id,
					[str(resolution.get("card_instance_id", ""))],
					{"relic_id": relic_id, "at": "work_flat_bonus"}
				)
		if state.scene is Dictionary:
			var scene_result := _catalog.get_definition(
				"scene", str(state.scene.get("definition_id", ""))
			)
			if scene_result.ok:
				requested += int(
					scene_result.data.get("modifiers", {}).get("work_first_segment_bonus", 0)
				)
		var inspiration_index := _status_index(
			state, "inspiration", str(state.player.get("entity_id", ""))
		)
		if inspiration_index >= 0:
			var inspiration_before := int(state.statuses[inspiration_index].get("stacks", 0))
			state.statuses.remove_at(inspiration_index)
			_add_event(
				events,
				"status_removed",
				str(resolution.get("card_instance_id", "")),
				[str(state.player.get("entity_id", ""))],
				{
					"status_definition_id": "inspiration",
					"before": inspiration_before,
					"after": 0,
					"amount": inspiration_before,
					"reason": "work_card_resolved",
				},
			)
	requested = maxi(0, requested)
	var bonus_if: Variant = effect.get("bonus_if")
	if typeof(bonus_if) == TYPE_DICTIONARY and _completion_bonus_matches(state, bonus_if):
		requested += maxi(0, int(bonus_if.get("amount", 0)))
	for task_id in targets:
		var task_index := _task_index(state, str(task_id))
		if task_index < 0:
			continue
		var task: Dictionary = state.tasks[task_index]
		var rx_base := int(effect.get("amount", 0))
		if bool(effect.get("per_target", false)) and int(effect.get("per_debuff_kind", 0)) > 0:
			rx_base += int(effect.per_debuff_kind) * mini(int(effect.per_debuff_cap), _v3_debuff_kinds(state, str(task_id)).size())
		var rx_bonus := _rx_work_bonus(state, str(task_id), rx_base, events) if effect_target not in ["other_tasks", "adjacent_tasks"] else 0
		if str(resolution.get("card_type", "")) == "work":
			var immunized: Array = resolution.get("immunized_task_ids", [])
			if not immunized.has(str(task_id)):
				var immunity_index := _status_index(state, "attack_immunity", str(task_id))
				if immunity_index >= 0:
					var immunity: Dictionary = state.statuses[immunity_index]
					var immunity_before := int(immunity.get("stacks", 0))
					if immunity_before > 1:
						immunity.stacks = immunity_before - 1
					else:
						state.statuses.remove_at(immunity_index)
					immunized.append(str(task_id))
					resolution.immunized_task_ids = immunized
					_add_event(
						events,
						"attack_immunized",
						str(resolution.get("card_instance_id", "")),
						[str(task_id)],
						{
							"stacks_before": immunity_before,
							"stacks_after": maxi(0, immunity_before - 1),
						}
					)
			if resolution.get("immunized_task_ids", []).has(str(task_id)):
				continue
		var before_shield: int = int(task.get("shield", 0))
		var before_work: int = int(task.get("work_remaining", 0))
		var requested_for_target := requested + rx_bonus
		if (
			bool(resolution.get("v3", false))
			and int(effect.get("per_debuff_kind", 0)) > 0
			and bool(effect.get("per_target", false))
		):
			var kinds := mini(
				int(effect.get("per_debuff_cap", 6)), _v3_debuff_kinds(state, str(task_id)).size()
			)
			requested_for_target += int(effect.per_debuff_kind) * kinds
		if (
			bool(resolution.get("v3", false))
			and not targets.is_empty()
			and str(task_id) == str(targets.front())
		):
			requested_for_target += int(resolution.get("v3_main_target_bonus", 0))
		if (
			bool(resolution.get("v3", false))
			and ruleset.ok
			and _status_stacks(state, "vulnerability", str(task_id)) > 0
		):
			var percent := int(
				ruleset.data.statuses.get("vulnerability", {}).get("completion_percent", 125)
			)
			requested_for_target = int(floor(requested_for_target * percent / 100.0))
		var shield_loss: int = mini(before_shield, requested_for_target)
		var applied: int = requested_for_target - shield_loss
		task.shield = before_shield - shield_loss
		task.work_remaining = maxi(0, before_work - applied)
		_add_event(
			events,
			"completion_applied",
			str(resolution.get("card_instance_id", "")),
			[str(task_id)],
			{
				"amount": requested_for_target,
				"shield_before": before_shield,
				"shield_after": task.shield,
				"work_before": before_work,
				"work_after": task.work_remaining,
				"segment_index": 0,
			}
		)
		if int(task.work_remaining) == 0:
			var advanced := _advance_or_remove_task(state, task_index, events, rng)
			if not advanced.ok:
				return advanced
			_check_battle_outcome(state, events)
			if state.phase == "finished":
				return GameResult.success(null)
		_check_battle_outcome(state, events)
	return GameResult.success(null)


func _work_segment_relic_bonus(
	state: BattleState, segment_index: int, events: Array[RuleEvent]
) -> GameResult:
	var resolution: Dictionary = state.resolution
	if str(resolution.get("card_type", "")) != "work":
		return GameResult.success(0)
	var bonus := 0
	for relic_id in state.relics:
		var relic_result := _catalog.get_definition("relic", relic_id)
		if not relic_result.ok:
			return relic_result
		var relic: Dictionary = relic_result.data
		if bool(resolution.get("first_work_card", false)) and relic.get("modifiers", {}).has("work_flat_bonus"):
			var modifier_limit: Dictionary = relic.get("limit", {})
			var modifier_key := BattleState.counter_key(
				StringName(str(modifier_limit.get("per", "round"))),
				"relic_modifier:%s:work_flat_bonus" % relic_id, &"modifier"
			)
			if int(state.counters.get(modifier_key, 0)) < int(modifier_limit.get("times", 1)):
				state.counters[modifier_key] = int(state.counters.get(modifier_key, 0)) + 1
				bonus += int(relic.modifiers.work_flat_bonus)
				_add_event(events, "relic_triggered", relic_id,
					[str(resolution.get("card_instance_id", ""))],
					{"relic_id": relic_id, "at": "work_flat_bonus"})
		var hooks: Array = relic.get("hooks", [])
		for hook_index in hooks.size():
			var hook: Dictionary = hooks[hook_index]
			if hook.get("at") != "work_segment":
				continue
			if (bool(hook.get("first_work_card", false)) and not bool(resolution.get("first_work_card", false))
				or segment_index != int(hook.get("segment_index", -1))
				or state.ddl > int(hook.get("max_ddl", 0))):
				continue
			var limit: Dictionary = hook.get("limit", {})
			var key := BattleState.counter_key(
				StringName(str(limit.get("per", "round"))),
				"relic_hook:%s:%d" % [relic_id, hook_index], &"hook"
			)
			if int(state.counters.get(key, 0)) >= int(limit.get("times", 1)):
				continue
			state.counters[key] = int(state.counters.get(key, 0)) + 1
			var added := int(hook.get("completion_bonus", 0))
			bonus += added
			_add_event(events, "relic_triggered", relic_id,
				[str(resolution.get("card_instance_id", ""))], {
					"relic_id": relic_id, "hook_index": hook_index,
					"at": "work_segment", "amount": added
				})
	return GameResult.success(bonus)


func _completion_bonus_matches(state: BattleState, condition: Dictionary) -> bool:
	for key in condition:
		match key:
			"amount":
				continue
			"ddl_lte":
				if state.ddl > int(condition.ddl_lte):
					return false
			"status":
				var required: String = str(condition.status)
				var minimum: int = int(condition.get("min_stacks", 1))
				if _status_stacks(state, required, "player") < minimum:
					return false
			"played_definition":
				var played_key := BattleState.counter_key(
					GameConstants.COUNTER_SCOPE_ROUND,
					"played:" + str(condition.played_definition),
					&"played"
				)
				if int(state.counters.get(played_key, 0)) < 1:
					return false
			"scope", "min_stacks":
				continue
			_:
				return false
	return true


func _run_on_complete_effects(
	state: BattleState, task_id: String, effects: Array, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	if effects.is_empty():
		return GameResult.success(null)
	var previous: Variant = state.resolution
	state.resolution = {
		"card_instance_id": task_id,
		"definition_id": "",
		"effects": [],
		"cursor": 0,
		"target_ids": [],
		"choice": null,
		"choice_counts": {},
		"discarded_in_resolution": [],
		"all_tasks": false,
		"context_target_id": task_id,
	}
	for effect: Dictionary in effects:
		var result := _execute_card_effect(state, effect, rng, events)
		if not result.ok:
			state.resolution = previous
			return result
		if typeof(result.data) == TYPE_DICTIONARY:
			state.resolution = previous
			return _failure(
				GameConstants.ERROR_ENGINE_NOT_READY,
				"battle.on_complete.choice_not_ready",
				{"task_id": task_id, "op": str(effect.get("op", ""))},
			)
		if state.phase == "finished":
			break
	state.resolution = previous
	return GameResult.success(null)


func _advance_or_remove_task(
	state: BattleState, task_index: int, events: Array[RuleEvent], rng: RandomSource = null
) -> GameResult:
	var previous: Dictionary = state.tasks[task_index]
	var definition_result := _catalog.get_definition("task", str(previous.get("definition_id", "")))
	if not definition_result.ok:
		return definition_result
	var phases: Array = definition_result.data.get("phases", [])
	_remove_holder_statuses(state, str(previous.task_id))
	var current_index := -1
	for index in phases.size():
		if str(phases[index].get("phase_key", "")) == str(previous.get("phase_key", "")):
			current_index = index
			break
	if current_index >= 0 and current_index + 1 < phases.size():
		var next_phase: Dictionary = phases[current_index + 1]
		var next_id := _new_instance_id(state, "t")
		var intent: Dictionary = {}
		var intents: Array = next_phase.get("intents", [])
		if not intents.is_empty():
			intent = intents[0].duplicate(true)
		var next_power := int(previous.get("power_percent", 100))
		var next_work := maxi(
			1, int(ceil(int(next_phase.work_max) * next_power / 100.0))
		)
		var next_shield := maxi(
			0, int(ceil(int(intent.get("shield", 0)) * next_power / 100.0))
		)
		var next_task := {
			"task_id": next_id,
			"definition_id": previous.definition_id,
			"phase_key": next_phase.phase_key,
			"work_remaining": next_work,
			"work_max": next_work,
			"shield": next_shield,
			"intent_cursor": 0,
			"intent_snapshot": intent,
			"entered_order": state.next_creation_order,
			"eligible_round": state.round_index,
			"power_percent": next_power,
		}
		state.tasks.remove_at(task_index)
		_register_source(state, next_id, "task", str(previous.definition_id))
		state.tasks.insert(task_index, next_task)
		_add_event(
			events,
			"task_advanced",
			str(previous.task_id),
			[str(previous.task_id), next_id],
			{
				"old_task_id": str(previous.task_id),
				"new_task_id": next_id,
				"phase_key": next_phase.phase_key
			}
		)
		_rx_roster.stage(state)
		return _run_relic_hooks(state, "stage_entered", {}, rng, events)
	var on_complete: Array = definition_result.data.get("on_complete_effects", [])
	if not on_complete.is_empty() and rng != null:
		var completed := _run_on_complete_effects(
			state, str(previous.task_id), on_complete, rng, events
		)
		if not completed.ok:
			return completed
	state.tasks.remove_at(task_index)
	_add_event(
		events,
		"task_completed",
		str(previous.task_id),
		[str(previous.task_id)],
		{"definition_id": str(previous.definition_id), "phase_key": str(previous.phase_key)}
	)
	return GameResult.success(null)


func _check_battle_outcome(state: BattleState, events: Array[RuleEvent]) -> void:
	if state.phase == "finished" or state.defer_outcome_check or _test_switch("freeze_outcome"):
		return
	if int(state.player.get("vitality", 0)) <= 0 and state.other_living_players == 0:
		_finish_battle(state, "lost", "vitality_depleted", events)
	elif not _has_required_task(state):
		_finish_battle(state, "won", "tasks_completed", events)


func _has_required_task(state: BattleState) -> bool:
	for task: Dictionary in state.tasks:
		var definition := _catalog.get_definition("task", str(task.get("definition_id", "")))
		if not definition.ok:
			return true
		if bool(definition.data.get("victory_required", true)):
			return true
	return false


func _summon_unit(
	state: BattleState, effect: Dictionary, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	var definition_id := str(effect.get("unit", ""))
	var definition_result := _catalog.get_definition("unit", definition_id)
	if not definition_result.ok:
		return _content_reference_error("unit", definition_id, "effect.unit")
	var ruleset := _loaded_ruleset()
	if not ruleset.ok:
		return ruleset
	var limit := int(ruleset.data.battle.get("unit_slots", 0))
	var rx_replacement_vitality := 0
	var replacement := str(state.resolution.get("replace_unit_id", ""))
	if state.units.size() >= limit:
		if replacement.is_empty():
			return _failure(
				GameConstants.ERROR_INVALID_TARGET,
				"error.play.replacement_required",
				{"field": "replace_unit_id"},
			)
		var old_index := _unit_index(state, replacement)
		if old_index < 0:
			return _failure(
				GameConstants.ERROR_INVALID_TARGET,
				"error.play.invalid_replacement",
				{"replace_unit_id": replacement},
			)
		var old_unit: Dictionary = state.units[old_index]
		rx_replacement_vitality = int(old_unit.get("vitality",0))
		var rx := BattleRelicPilot.card_context(state)
		if not rx.is_empty():
			rx["partner_switched"] = true
		state.units.remove_at(old_index)
		_remove_holder_statuses(state, replacement)
		_add_event(
			events,
			"unit_departed",
			replacement,
			[replacement],
			{"definition_id": str(old_unit.get("definition_id", "")), "reason": "switch"},
		)
	var unit_id := _new_instance_id(state, "u")
	var unit: Dictionary = definition_result.data.duplicate(true)
	unit["unit_id"] = unit_id
	unit["definition_id"] = definition_id
	unit["vitality"] = int(unit.get("vitality", 1)) + int(effect.get("vitality_bonus", 0))
	if effect.has("vitality_override"):
		unit["vitality"] = int(effect.vitality_override)
	unit["max_vitality"] = (
		int(effect.max_vitality_override)
		if effect.has("max_vitality_override")
		else int(unit["vitality"])
	)
	unit["cooperation"] = int(unit.get("cooperation", 0)) + int(effect.get("cooperation_bonus", 0))
	if effect.has("cooperation_override"):
		unit["cooperation"] = int(effect.cooperation_override)
	unit["entered_order"] = state.next_creation_order
	unit["actions_taken"] = 0
	unit["target_id"] = ""
	state.units.append(unit)
	if rx_replacement_vitality >= 2 and BattleRelicRoster.available(state,"RX-P04-10") and BattleRelicRoster.value(state,"RX-P04-10","first_switch") == 0:
		BattleRelicRoster.mark(state,"RX-P04-10","replacement",int(unit.entered_order),"round")
	if not replacement.is_empty() and rx_replacement_vitality > 0 and state.relics.has("RX-P04-10"):
		BattleRelicRoster.mark(state,"RX-P04-10","first_switch")
	var summon_context := BattleRelicPilot.card_context(state)
	if not summon_context.is_empty() and state.resolution.get("card_type") == "cooperation":
		summon_context["partner_entered"] = true
	_register_source(state, unit_id, "unit", definition_id)
	_add_event(
		events,
		"unit_summoned",
		unit_id,
		[unit_id],
		{"definition_id": definition_id, "entered_order": unit.entered_order},
	)
	if bool(unit.get("guard", false)):
		var guard_result := _gain_status_on_target(
			state, {"status": "guard", "stacks": 1, "target": "unit"}, unit_id, events
		)
		if not guard_result.ok:
			return guard_result
	var entry_result := _execute_effect_list(
		state, unit.get("entry_effects", []), unit_id, [unit_id], rng, events
	)
	if not entry_result.ok:
		return entry_result
	return GameResult.success(null)


func _establish_scene(
	state: BattleState, effect: Dictionary, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	var definition_id := str(effect.get("scene", ""))
	var definition_result := _catalog.get_definition("scene", definition_id)
	if not definition_result.ok:
		return _content_reference_error("scene", definition_id, "effect.scene")
	var definition: Dictionary = definition_result.data
	var scene_id := _new_instance_id(state, "s")
	var pending: Variant = null
	if definition.has("prepare_random"):
		var initial_result := _draw_scene_prepare_result(definition, rng)
		if not initial_result.ok:
			return initial_result
		pending = initial_result.data
	if state.scene != null:
		_add_event(
			events,
			"scene_replaced",
			str(state.scene.get("scene_id", "")),
			[str(state.scene.get("scene_id", "")), scene_id],
			{
				"old_definition_id": str(state.scene.get("definition_id", "")),
				"new_definition_id": definition_id,
			},
		)
	state.scene = {
		"scene_id": scene_id,
		"definition_id": definition_id,
		"established_round": state.round_index,
		"pending_random_result": pending,
	}
	_register_source(state, scene_id, "scene", definition_id)
	_add_event(
		events,
		"scene_established",
		scene_id,
		[scene_id],
		{"definition_id": definition_id, "pending_random_result": pending},
	)
	return GameResult.success(null)


func _unit_index(state: BattleState, unit_id: String) -> int:
	for index in state.units.size():
		if str(state.units[index].get("unit_id", "")) == unit_id:
			return index
	return -1


func _remove_holder_statuses(state: BattleState, holder_id: String) -> void:
	for index in range(state.statuses.size() - 1, -1, -1):
		if str(state.statuses[index].get("target_id", "")) == holder_id:
			state.statuses.remove_at(index)


func _finish_battle(
	state: BattleState, result: String, reason: String, events: Array[RuleEvent]
) -> void:
	if result == "won":
		_run_victory_bonus(state, events)
	var outcome := {
		"battle_id": state.battle_id,
		"result": result,
		"reason": reason,
		"remaining_vitality": int(state.player.get("vitality", 0)),
		"summary": {"rx_rescue": true} if BattleRelicPilot.used(state,"RX-C39") > 0 else {},
	}
	state.outcome = outcome
	state.phase = "finished"
	_add_event(
		events,
		"battle_finished",
		"",
		[],
		{"result": result, "reason": reason, "remaining_vitality": outcome.remaining_vitality}
	)


func _run_victory_bonus(state: BattleState, events: Array[RuleEvent]) -> void:
	if BattleRelicRoster.available(state,"RX-C19") and int(state.player.vitality) * 2 <= int(state.player.max_vitality):
		var gain := _rx_roster.resource(state,"vitality",3,"RX-C19",events)
		if gain > 0: _rx_roster.pulse(state,"RX-C19","won_low_vitality",gain,1,events,[],true,"恢复精力")


func _draw_cards(
	state: BattleState, amount: int, rng: RandomSource, events: Array[RuleEvent], source: String = ""
) -> void:
	var ruleset := _loaded_ruleset()
	if not ruleset.ok:
		return
	var hand_limit: int = int(ruleset.data.battle.hand_limit)
	var recycled := false
	while amount > 0 and state.zones.hand.size() < hand_limit:
		if state.zones.draw.is_empty():
			if state.zones.discard.is_empty():
				break
			var discarded: Array[String] = []
			for card_id in state.zones.discard:
				discarded.append(str(card_id))
			var shuffled := rng.shuffle(GameConstants.RNG_STREAM_BATTLE, discarded)
			if not shuffled.ok:
				return
			state.zones.draw = shuffled.data
			state.zones.discard.clear()
			recycled = true
		var card_id: String = state.zones.draw.pop_front()
		state.zones.hand.append(card_id)
		var card: Dictionary = state.card_by_id[card_id]
		_add_event(
			events,
			"card_drawn",
			source,
			[card_id],
			{"definition_id": str(card.definition_id), "from_zone": "draw", "to_zone": "hand"}
		)
		if BattleRelicRoster.available(state,"RX-C16",2):
			var definition := _catalog.get_definition("card",str(card.definition_id))
			if definition.ok and (definition.data.type == "burden" or definition.data.get("tags", []).has("burden") or (bool(definition.data.get("unplayable", false)) and definition.data.get("tags", []).has("temporary"))):
				_rx_relax(state,"RX-C16","burden_drawn",2,2,events)
		if not state.v3.is_empty():
			var turn := _v3_turn(state)
			if int(turn.get("erosion_draws", 0)) > 0:
				var chain_targets: Array[String] = []
				for task: Dictionary in state.tasks:
					chain_targets.append(str(task.get("task_id", "")))
				var chain := _v3_apply_status_batch(
					state, "erosion", 1, chain_targets, true, false, events
				)
				if not chain.ok:
					return
				turn.erosion_draws = int(turn.erosion_draws) - 1
				var settled := _v3_settle_erosion_events(state, rng, events)
				if not settled.ok or state.phase == "finished":
					return
		amount -= 1
	if recycled and BattleRelicRoster.available(state,"RX-C07"):
		_rx_relax(state,"RX-C07","reshuffle_done",4,1,events)


func _v3_retrieve_allowed(state: BattleState, card_id: String, effect: Dictionary) -> bool:
	var card: Dictionary = state.card_by_id.get(card_id, {})
	var definition := _catalog.get_definition("card", str(card.get("definition_id", "")))
	if not definition.ok:
		return false
	if (
		bool(effect.get("permanent_only", false))
		and not bool(definition.data.get("permanent", true))
	):
		return false
	var card_kind := str(effect.get("card_kind", ""))
	if not card_kind.is_empty() and str(definition.data.get("type", "")) != card_kind:
		return false
	var required_id := str(effect.get("card_id", ""))
	if not required_id.is_empty() and str(definition.data.get("id", "")) != required_id:
		return false
	if int(definition.data.get("cost", 0)) < int(effect.get("base_cost_min", 0)):
		return false
	var owner := str(effect.get("owner", ""))
	if owner.is_empty():
		owner = state.character_id
	if not owner.is_empty() and str(definition.data.get("owner", "")) != owner:
		return false
	return true


func _start_card_choice(state: BattleState, effect: Dictionary, op: String) -> GameResult:
	var resolution: Dictionary = state.resolution
	var candidates: Array = []
	var kind := op
	match op:
		"discard":
			kind = "discard"
			for card_id in state.zones.hand:
				if str(card_id) != str(resolution.get("card_instance_id", "")):
					candidates.append(_card_candidate(state, str(card_id)))
		"recall_from_discard":
			kind = "recall"
			for card_id in state.zones.discard:
				if (
					bool(resolution.get("v3", false))
					and not _v3_retrieve_allowed(state, str(card_id), effect)
				):
					continue
				candidates.append(_card_candidate(state, str(card_id)))
		"exhaust_other":
			kind = "exhaust"
			for card_id in state.zones.hand:
				if str(card_id) != str(resolution.get("card_instance_id", "")):
					candidates.append(_card_candidate(state, str(card_id)))
		"retain_hand_card":
			kind = "retain"
			for card_id in state.zones.hand:
				if str(card_id) != str(resolution.get("card_instance_id", "")):
					candidates.append(_card_candidate(state, str(card_id)))
		"change_topic":
			for name_key: String in _v3_paper(state).used_names:
				candidates.append({"id": name_key, "label_key": name_key})
		"remove_status":
			kind = "remove_status"
			for status: Dictionary in state.statuses:
				if (
					str(status.get("target_id", "")) == str(state.player.get("entity_id", ""))
					and (
						str(status.get("expiry", ""))
						in ["next_prepare", "next_draw", "next_player_action_end"]
					)
					and not candidates.any(
						func(candidate: Dictionary): return candidate.id == status.status_id
					)
				):
					candidates.append(
						{
							"id": str(status.status_id),
							"label_key": "status.%s.name" % status.status_id
						}
					)
	var maximum := mini(int(effect.get("amount", 1)), candidates.size())
	if op == "remove_status":
		maximum = mini(1, candidates.size())
	if op == "exhaust_other" and candidates.is_empty():
		return _failure(
			GameConstants.ERROR_INVALID_TARGET,
			"error.play.no_exhaust_target",
			{"required": int(effect.get("amount", 1))}
		)
	if op == "discard" and bool(effect.get("up_to", false)):
		if candidates.is_empty():
			return GameResult.success(null)
	else:
		maximum = mini(maximum, int(effect.get("amount", 1)))
		if maximum <= 0:
			return GameResult.success(null)
	if op == "recall_from_discard" and maximum < int(effect.get("amount", 1)):
		return _failure(
			GameConstants.ERROR_INVALID_TARGET,
			"error.play.no_recall_target",
			{"required": int(effect.get("amount", 1)), "available": candidates.size()}
		)
	var optional := (op == "discard" and bool(effect.get("up_to", false))) or op == "change_topic"
	var minimum := 0 if optional else maximum
	var choice_id := _new_instance_id(state, "ch")
	return (
		GameResult
		. success(
			{
				"choice_id": choice_id,
				"kind": kind,
				"prompt_key": "choice.battle.%s" % kind,
				"candidates": candidates,
				"min_count": minimum,
				"max_count": maximum,
				"source_card_id": str(resolution.get("card_instance_id", "")),
				"effect_amount": int(effect.get("modifier", -1) if op == "change_topic" else effect.get("amount", 1)),
			}
		)
	)


func _confirm_effect_choice(
	state: BattleState, payload: Dictionary, events: Array[RuleEvent]
) -> GameResult:
	for key in payload:
		if key not in ["choice_id", "selected_ids"]:
			return _invalid_input(
				"confirm_choice payload has an unknown field", {"path": "payload.%s" % key}
			)
	if not payload.has_all(["choice_id", "selected_ids"]):
		return _invalid_input(
			"confirm_choice requires choice_id and selected_ids", {"path": "payload"}
		)
	if typeof(payload.choice_id) != TYPE_STRING or typeof(payload.selected_ids) != TYPE_ARRAY:
		return _invalid_input("confirm_choice field types are invalid", {"path": "payload"})
	var resolution: Dictionary = state.resolution
	var choice: Variant = resolution.get("choice")
	if typeof(choice) != TYPE_DICTIONARY or str(choice.get("choice_id", "")) != payload.choice_id:
		return _failure(
			GameConstants.ERROR_INVALID_TARGET,
			"error.battle.choice_id_invalid",
			{"choice_id": payload.choice_id}
		)
	var selected: Array = payload.selected_ids
	if selected.size() < int(choice.min_count) or selected.size() > int(choice.max_count):
		return _invalid_input(
			"selected_ids count is outside choice bounds", {"path": "payload.selected_ids"}
		)
	var candidate_ids: Array[String] = []
	for candidate in choice.candidates:
		candidate_ids.append(str(candidate.get("id", "")))
	var unique := {}
	for card_id in selected:
		if typeof(card_id) != TYPE_STRING or not candidate_ids.has(card_id) or unique.has(card_id):
			return _failure(
				GameConstants.ERROR_INVALID_TARGET,
				"error.battle.choice_candidate_invalid",
				{"selected_id": str(card_id)}
			)
		unique[card_id] = true
	var kind := str(choice.kind)
	match kind:
		"discard":
			for card_id in selected:
				state.zones.hand.erase(card_id)
				state.zones.discard.append(card_id)
				resolution.discarded_in_resolution.append(card_id)
				_add_event(
					events,
					"card_discarded",
					str(choice.source_card_id),
					[card_id],
					{
						"definition_id": str(state.card_by_id[card_id].definition_id),
						"from_zone": "hand",
						"to_zone": "discard",
					}
				)
			resolution.choice_counts[kind] = selected.size()
		"recall":
			for card_id in selected:
				state.zones.discard.erase(card_id)
				if state.zones.hand.size() < int(_loaded_ruleset().data.battle.hand_limit):
					state.zones.hand.append(card_id)
				else:
					state.zones.discard.append(card_id)
		"exhaust":
			for card_id in selected:
				state.zones.hand.erase(card_id)
				state.zones.exhaust.append(card_id)
				_add_event(
					events,
					"card_exhausted",
					str(choice.source_card_id),
					[card_id],
					{
						"definition_id": str(state.card_by_id[card_id].definition_id),
						"from_zone": "hand",
						"to_zone": "exhaust",
					}
				)
			resolution.choice_counts[kind] = selected.size()
		"retain":
			var retained: Array = resolution.get("retained_card_ids", [])
			retained.append_array(selected)
			resolution.retained_card_ids = retained
		"change_topic":
			if not selected.is_empty():
				var paper := _v3_paper(state)
				if not paper.used_names.has(selected[0]):
					return _failure(GameConstants.ERROR_INVALID_TARGET, "error.battle.choice_candidate_invalid", {"selected_id": selected[0]})
				paper.used_names.erase(selected[0])
				var before := int(paper.modifier)
				paper.modifier = before + int(choice.effect_amount)
				_resource_event(state, events, "modifier", before, paper.modifier, "change_topic")
				if BattleRelicRoster.available(state, "RX-P02-14"):
					_rx_relax(state, "RX-P02-14", "topic_reset", 5, 1, events)
		"retrieve_strategy":
			if not selected.is_empty():
				var retrieved_id := str(selected[0])
				var retrieved_definition := str(
					state.card_by_id.get(retrieved_id, {}).get("definition_id", "")
				)
				var retrieve_ruleset := _loaded_ruleset()
				if (
					retrieve_ruleset.ok
					and state.zones.discard.has(retrieved_id)
					and state.zones.hand.size() < int(retrieve_ruleset.data.battle.hand_limit)
				):
					state.zones.discard.erase(retrieved_id)
					state.zones.hand.append(retrieved_id)
					resolution.v3_passive_retrieve_confirmed = true
					if BattleRelicRoster.available(state,"RX-P01-07"):
						BattleRelicRoster.mark(state,"RX-P01-07","retrieved_"+retrieved_id,1,"round")
					_add_event(
						events,
						"card_retrieved",
						str(choice.get("source_card_id", "")),
						[retrieved_id],
						{"definition_id": retrieved_definition, "reason": "P01_passive"}
					)
					if BattleRelicPilot.eligible(state, "RX-P01-05", 2, 1):
						_rx_relax(state, "RX-P01-05", "passive_retrieve", 4, 2, events)
			else:
				if BattleRelicRoster.available(state,"RX-P01-06") and state.zones.hand.size() < int(_loaded_ruleset().data.battle.hand_limit) and choice.get("candidates",[]).any(func(item): return state.zones.discard.has(str(item.get("id",item.get("card_id",""))))):
					resolution.rx["retrieve_declined"] = true
				_add_event(
					events,
					"passive_retrieve_declined",
					str(choice.get("source_card_id", "")),
					[],
					{"reason": "P01_passive"}
				)
			resolution.choice_counts[kind] = selected.size()
		"remove_status":
			if not selected.is_empty():
				var status_index := _status_index(
					state, str(selected[0]), str(state.player.get("entity_id", ""))
				)
				if status_index >= 0:
					var status: Dictionary = state.statuses[status_index]
					var before := int(status.get("stacks", 0))
					var after := maxi(0, before - int(choice.get("effect_amount", 1)))
					if after == 0:
						state.statuses.remove_at(status_index)
					else:
						status.stacks = after
					_add_event(
						events,
						"status_removed",
						str(choice.get("source_card_id", "")),
						[str(state.player.get("entity_id", ""))],
						{
							"status_definition_id": str(selected[0]),
							"before": before,
							"after": after,
							"amount": before - after,
							"reason": "effect",
						}
					)
		"chapter_replace":
			if selected.is_empty():
				return _failure(
					GameConstants.ERROR_INVALID_TARGET, "error.play.no_chapter_replace", {}
				)
			var removed_id := str(selected[0])
			var paper_replace := _v3_paper(state)
			var removed := false
			for index in paper_replace.chapters.size():
				var entry: Variant = paper_replace.chapters[index]
				if typeof(entry) == TYPE_DICTIONARY and str(entry.get("card_id", "")) == removed_id:
					paper_replace.chapters.remove_at(index)
					removed = true
					break
			if not removed:
				return _failure(
					GameConstants.ERROR_INVALID_TARGET,
					"error.play.no_chapter_replace",
					{"selected_id": removed_id}
				)
			state.zones.discard.append(removed_id)
			var current_id := str(choice.get("source_card_id", ""))
			var current_card: Dictionary = state.card_by_id.get(current_id, {})
			(
				paper_replace
				. chapters
				. append(
					{
						"card_id": current_id,
						"definition_id": str(current_card.get("definition_id", "")),
						"deployed_round": state.round_index,
					}
				)
			)
			resolution.v3_chapter_deploy = true
			resolution.choice_counts[kind] = 1
			_add_event(
				events,
				"chapter_deployed",
				current_id,
				[current_id],
				{
					"definition_id": str(current_card.get("definition_id", "")),
					"replaced": removed_id,
				}
			)
	resolution.choice = null
	state.phase = "player_action"
	_add_event(
		events,
		"choice_confirmed",
		str(choice.source_card_id),
		selected,
		{"choice_id": str(choice.choice_id), "kind": kind, "selected_ids": selected.duplicate()}
	)
	return GameResult.success(true)


func _card_candidate(state: BattleState, card_id: String) -> Dictionary:
	var card: Dictionary = state.card_by_id.get(card_id, {})
	var definition_id := str(card.get("definition_id", ""))
	var label := definition_id
	var definition := _catalog.get_definition("card", definition_id)
	if definition.ok:
		label = str(definition.data.get("name_key", label))
	return {"id": card_id, "label_key": label, "preview": {"definition_id": definition_id}}


func _gain_status(state: BattleState, effect: Dictionary, events: Array[RuleEvent]) -> GameResult:
	var target := str(effect.get("target", "player"))
	var target_id := str(state.player.get("entity_id", ""))
	if target in ["self", "unit", "task"] and typeof(state.resolution) == TYPE_DICTIONARY:
		target_id = str(state.resolution.get("context_target_id", ""))
		if target_id.is_empty():
			target_id = str(state.resolution.get("target_ids", [""]).front())
		if target_id.is_empty() and target == "self":
			target_id = str(state.player.get("entity_id", ""))
	elif target == "task":
		target_id = ""
	return _gain_status_on_target(state, effect, target_id, events)


func _gain_status_on_target(
	state: BattleState, effect: Dictionary, target_id: String, events: Array[RuleEvent], source_id: String = ""
) -> GameResult:
	var status_id := str(effect.get("status", ""))
	var target := str(effect.get("target", "player"))
	var stacks := maxi(1, int(effect.get("stacks", 1)))
	var ruleset := _loaded_ruleset()
	if not ruleset.ok:
		return ruleset
	if status_id not in ["guard", "attack_immunity"] and not ruleset.data.statuses.has(status_id):
		return _failure(
			GameConstants.ERROR_CONTENT_INVALID,
			"battle.status.definition_missing",
			{"status": status_id, "target": target}
		)
	var status_rule: Dictionary = ruleset.data.statuses.get(status_id, {"cap": 1})
	var index := _status_index(state, status_id, target_id)
	var before := 0
	if index >= 0:
		before = int(state.statuses[index].get("stacks", 0))
	var after := _capped_status_stacks(status_rule, before, stacks)
	if status_id == "guard":
		after = 1
	if status_id == "drowsiness" and target_id == str(state.player.get("entity_id", "")):
		var incoming := after - before
		var prevention := _prevent_status_gain(state, status_id, incoming, target_id, events)
		if not prevention.ok:
			return prevention
		after = before + int(prevention.data)
		if incoming > 0 and after == before:
			return GameResult.success(false)
	var source := source_id if not source_id.is_empty() else str(state.resolution.get("card_instance_id", "")) if state.resolution is Dictionary else ""
	if index >= 0:
		state.statuses[index].stacks = after
	else:
		var instance_id := _new_instance_id(state, "st")
		(
			state
			. statuses
			. append(
				{
					"status_id": status_id,
					"instance_id": instance_id,
					"source_id": source,
					"target_id": target_id,
					"stacks": after,
					"expiry": str(status_rule.get("duration_policy", "battle")),
				}
			)
		)
		_register_source(state, instance_id, "status", status_id)
	_add_event(
		events,
		"status_gained",
		source,
		[target_id],
		{
			"status_definition_id": status_id,
			"before": before,
			"after": after,
			"amount": after - before,
			"reason": "effect",
		}
	)
	return GameResult.success(true)


func _capped_status_stacks(rule: Dictionary, before: int, incoming: int) -> int:
	var total := before + maxi(1, incoming)
	return mini(int(rule.get("cap", total)), total)


func _prevent_status_gain(
	state: BattleState, status_id: String, incoming: int, target_id: String,
	events: Array[RuleEvent]
) -> GameResult:
	var remaining := incoming
	for relic_id in state.relics:
		if remaining <= 0:
			break
		var relic := _catalog.get_definition("relic", relic_id)
		if not relic.ok:
			return relic
		for hook_index in relic.data.get("hooks", []).size():
			var hook: Dictionary = relic.data.hooks[hook_index]
			if hook.get("at") != "before_status_gain" or hook.get("status") != status_id:
				continue
			var limit: Dictionary = hook.get("limit", {})
			var key := BattleState.counter_key(
				StringName(str(limit.get("per", "battle"))),
				"relic_hook:%s:%d" % [relic_id, hook_index], &"hook"
			)
			if int(state.counters.get(key, 0)) >= int(limit.get("times", 1)):
				continue
			var prevented := mini(remaining, int(hook.get("prevent_stacks", 0)))
			if prevented <= 0:
				continue
			remaining -= prevented
			state.counters[key] = int(state.counters.get(key, 0)) + 1
			_add_event(events, "relic_triggered", relic_id, [target_id], {
				"relic_id": relic_id, "hook_index": hook_index,
				"at": "before_status_gain", "status_definition_id": status_id,
				"amount": prevented
			})
	return GameResult.success(remaining)


func _task_index(state: BattleState, task_id: String) -> int:
	for index in state.tasks.size():
		if str(state.tasks[index].get("task_id", "")) == task_id:
			return index
	return -1


func _remove_status(state: BattleState, effect: Dictionary, events: Array[RuleEvent]) -> GameResult:
	if effect.get("category") == "negative":
		return _failure(
			GameConstants.ERROR_ENGINE_NOT_READY,
			"battle.effect.status_choice_not_ready",
			{"op": "remove_status", "category": "negative"}
		)
	var status_id := str(effect.get("status", ""))
	var target := str(effect.get("target", "player"))
	var target_id := (
		str(state.player.get("entity_id", ""))
		if target in ["player", "self"]
		else str(state.resolution.get("target_ids", [""]).front())
	)
	var index := _status_index(state, status_id, target_id)
	if index < 0:
		return GameResult.success(true)
	var before: int = int(state.statuses[index].get("stacks", 0))
	var after: int = maxi(0, before - maxi(0, int(effect.get("amount", 0))))
	state.statuses[index].stacks = after
	if after == 0:
		state.statuses.remove_at(index)
	_add_event(
		events,
		"status_removed",
		str(state.resolution.get("card_instance_id", "")),
		[target_id],
		{
			"status_definition_id": status_id,
			"before": before,
			"after": after,
			"amount": before - after,
			"reason": "effect",
		}
	)
	return GameResult.success(true)


func _status_index(state: BattleState, status_id: String, target_id: String) -> int:
	for index in state.statuses.size():
		var status: Dictionary = state.statuses[index]
		if (
			str(status.get("status_id", "")) == status_id
			and str(status.get("target_id", "")) == target_id
		):
			return index
	return -1


func _status_stacks(state: BattleState, status_id: String, target: String) -> int:
	var target_id := str(state.player.get("entity_id", "")) if target == "player" else target
	var index := _status_index(state, status_id, target_id)
	return int(state.statuses[index].get("stacks", 0)) if index >= 0 else 0


func _first_eligible_task(state: BattleState) -> String:
	for task: Dictionary in state.tasks:
		if (
			int(task.get("work_remaining", 0)) > 0
			and int(task.get("eligible_round", 1)) <= state.round_index
		):
			return str(task.get("task_id", ""))
	return ""


func _loaded_ruleset() -> GameResult:
	if _catalog == null or _catalog.get_info() == null:
		return _failure(
			GameConstants.ERROR_ENGINE_NOT_READY,
			"battle.catalog.not_ready",
			{"operation": "ruleset"}
		)
	var info: ContentInfo = _catalog.get_info()
	return _catalog.get_definition("ruleset", info.ruleset_id)


func _finalize_card_resolution(
	state: BattleState, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	var resolution: Dictionary = state.resolution
	var card_id := str(resolution.get("card_instance_id", ""))
	var face := {
		"id": str(resolution.get("definition_id", "")),
		"type": str(resolution.get("card_type", ""))
	}
	if not bool(resolution.get("v3_finalized", false)):
		var definition_id := str(resolution.get("definition_id", ""))
		state.zones.resolving.erase(card_id)
		var destination := "exhaust" if bool(resolution.get("exhaust", false)) else "discard"
		if bool(resolution.get("v3_chapter_deploy", false)):
			destination = "chapters"
		else:
			state.zones[destination].append(card_id)
		for retained_id in resolution.get("retained_card_ids", []):
			if state.zones.hand.has(retained_id) and not state.retained_card_ids.has(retained_id):
				state.retained_card_ids.append(str(retained_id))
		_add_event(
			events,
			"card_resolved",
			card_id,
			[card_id],
			{"definition_id": definition_id, "destination": destination}
		)
		if bool(resolution.get("v3", false)):
			var compound := _v3_apply_compound_reaction(state, rng, events)
			if not compound.ok:
				return compound
			var recorded := _v3_record_card_played(state, resolution, rng, events)
			if not recorded.ok:
				return recorded
			var erosion_settled := _v3_settle_erosion_events(state, rng, events)
			if not erosion_settled.ok:
				return erosion_settled
			var induced := _v3_induced_window(state, rng, events)
			if not induced.ok:
				return induced
			if int(resolution.get("v3_cost_discount_applied", 0)) > 0:
				state.v3["pending_cost_discount"] = {"amount": 0, "min_base_cost": 0}
			if definition_id == "R3-T201":
				state.v3["publication_discount"] = 0
		_rx_roster.resolved(state,rng,events)
		if BattleRelicRoster.available(state,"RX-C35") and resolution.card_type == "strategy" and int(resolution.get("rx",{}).get("paid",0)) > 0:
			BattleRelicRoster.mark(state,"RX-C35","paid_strategy",1,"round")
		resolution.v3_finalized = true
		if state.phase != "finished":
			var pending_retrieve := str(resolution.get("v3_passive_retrieve_pending", ""))
			if not pending_retrieve.is_empty():
				var retrieve_choice := _v3_passive_retrieve_choice(state, pending_retrieve)
				resolution.v3_passive_retrieve_pending = ""
				resolution.choice = retrieve_choice
				state.phase = "awaiting_choice"
				_add_event(
					events,
					"choice_requested",
					card_id,
					[],
					{
						"choice_id": retrieve_choice.choice_id,
						"kind": retrieve_choice.kind,
						"min_count": retrieve_choice.min_count,
						"max_count": retrieve_choice.max_count,
					}
				)
				return GameResult.success(retrieve_choice.duplicate(true))
	if bool(resolution.get("v3_passive_retrieve_confirmed", false)):
		resolution.v3_passive_retrieve_confirmed = false
		var passive_trigger := _v3_run_ability_trigger(
			state, "passive_retrieve_success", {"passive_retrieve_success": true}, rng, events
		)
		if not passive_trigger.ok:
			return passive_trigger
	if resolution.get("rx",{}).get("retrieve_declined",false):
		_rx_roster.draw(state,"RX-P01-06",2,1,rng,events)
	if not resolution.get("rx",{}).is_empty():
		_rx_roster.choice_closed(state,rng,events)
	state.resolution = null
	if state.phase != "finished":
		state.phase = "player_action"
	var relic_result := _run_relic_hooks(state, "card_resolved", face, rng, events)
	if not relic_result.ok:
		return relic_result
	var passive_result := _run_character_passive(state, face, rng, events)
	if not passive_result.ok:
		return passive_result
	return GameResult.success(null)


func _rx_record_synergy(state: BattleState, amount: int) -> void:
	var rx := BattleRelicPilot.card_context(state)
	if not rx.is_empty():
		rx["synergy_paid"] = int(rx.get("synergy_paid",0)) + amount


func _rx_area_primary_rule(state: BattleState, face: Dictionary, quote: Dictionary) -> String:
	# Both cards are otherwise area-only; make their planned main-target
	# relics usable without silently assigning a target or changing other hits.
	if face.id == "R3-P03-29" and int(quote.base) >= 2 and int(quote.cost) > 0 and BattleRelicRoster.available(state, "RX-P03-12"):
		for task: Dictionary in state.tasks:
			var id := str(task.task_id)
			if int(task.eligible_round) <= state.round_index and _status_stacks(state, "weakness", id) > 0 and _v3_debuff_kinds(state, id).size() >= 3:
				return "RX-P03-12"
	if face.id == "R3-P04-40" and BattleRelicRoster.available(state, "RX-P04-14") and state.units.is_empty() and _v3_synergy(state) >= 2:
		return "RX-P04-14"
	return ""


func _rx_task_order(state: BattleState, task_id: String) -> int:
	var index := _task_index(state, task_id)
	return int(state.tasks[index].entered_order) if index >= 0 else BattleRelicRoster.FULL_LIMIT


func _rx_task_phase(state: BattleState, task_id: String) -> String:
	var index := _task_index(state, task_id)
	if index < 0:
		return ""
	var task: Dictionary = state.tasks[index]
	return "%s:%s" % [task.get("definition_id", ""), task.get("phase_key", "")]


func _rx_card_type(state: BattleState, card_id: String) -> String:
	var found := _catalog.get_definition("card", str(state.card_by_id.get(card_id, {}).get("definition_id", "")))
	return str(found.data.get("type", "")) if found.ok else ""


func _rx_trigger(state: BattleState, id: String, at: String, amount: int, limit: int, events: Array[RuleEvent], targets: Array = [], consume: bool = true, resource: String = "") -> void:
	if consume:
		BattleRelicPilot.consume(state, id)
	_add_event(events, "relic_triggered", id, targets, {
		"relic_id": id, "at": at, "resource": resource, "amount": amount,
		"used": BattleRelicPilot.used(state, id),
		"remaining": maxi(0, limit - BattleRelicPilot.used(state, id)),
	})


func _rx_relax(state: BattleState, id: String, at: String, amount: int, limit: int, events: Array[RuleEvent], consume: bool = true) -> void:
	if state.phase == "finished":
		return
	var before := int(state.player.get("relax", 0))
	state.player.relax = before + amount
	_resource_event(state, events, "relax", before, int(state.player.relax), "relic_effect", id)
	_rx_trigger(state, id, at, amount, limit, events, [str(state.player.entity_id)], consume)


func _rx_draw(state: BattleState, id: String, at: String, limit: int, consume: bool, rng: RandomSource, events: Array[RuleEvent]) -> void:
	if state.phase == "finished":
		return
	var start := events.size()
	_draw_cards(state, 1, rng, events, id)
	for index in range(start, events.size()):
		if String(events[index].type) == "card_drawn" and events[index].source_id == id:
			_rx_trigger(state, id, at, 1, limit, events, [], consume)
			break


func _rx_search_draw(state: BattleState, id: String, card_type: String, exclude_basic: bool, at: String, events: Array[RuleEvent]) -> void:
	if state.phase == "finished" or state.zones.hand.size() >= int(_loaded_ruleset().data.battle.hand_limit):
		return
	for index in state.zones.draw.size():
		var instance: String = state.zones.draw[index]
		var card: Dictionary = state.card_by_id[instance]
		var definition_id := str(card.definition_id)
		var found := _catalog.get_definition("card", definition_id)
		var origin := str(card.get("origin_card_id", ""))
		if not found.ok or found.data.get("type") != card_type or not bool(found.data.get("permanent", true)) or origin.is_empty() or state.card_by_id.has(origin):
			continue
		if exclude_basic and (found.data.get("rarity") == "basic" or found.data.get("tags", []).has("basic")):
			continue
		state.zones.draw.remove_at(index)
		state.zones.hand.append(instance)
		_add_event(events, "card_moved", id, [instance], {"definition_id": definition_id, "from_zone": "draw", "to_zone": "hand"})
		_rx_trigger(state, id, at, 1, 1, events, [instance])
		return


func _rx_work_bonus(state: BattleState, task_id: String, base: int, events: Array[RuleEvent]) -> int:
	var rx := BattleRelicPilot.card_context(state)
	if rx.is_empty() or rx.get("direct_written", false) or base <= 0 or state.resolution.get("card_type") != "work":
		return 0
	if not _rx_roster.main_is_current(state, task_id, rx):
		return 0
	# Legacy area attacks still have no primary. The roster variants that
	# explicitly request one share the usual slot-ordered primary budget.
	if state.resolution.get("all_tasks", false) and str(rx.get("area_primary_relic", "")).is_empty():
		return 0
	rx["direct_written"] = true
	return _rx_roster.work(state, task_id, rx, events)


func _run_relic_hooks(
	state: BattleState, at: String, face: Dictionary, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	for relic_id in state.relics:
		var relic_result := _catalog.get_definition("relic", relic_id)
		if not relic_result.ok:
			return relic_result
		var hooks: Array = relic_result.data.get("hooks", [])
		for hook_index in hooks.size():
			var hook: Dictionary = hooks[hook_index]
			if str(hook.get("at", "")) != at:
				continue
			if hook.has("card_type") and str(hook.card_type) != str(face.get("type", "")):
				continue
			if hook.has("definition_id") and str(hook.definition_id) != str(face.get("id", "")):
				continue
			if hook.has("rounds") and not hook.rounds.has(state.round_index):
				continue
			var limit: Variant = hook.get("limit")
			if typeof(limit) == TYPE_DICTIONARY:
				var key := BattleState.counter_key(
					StringName(str(limit.get("per", "battle"))),
					"relic_hook:%s:%d" % [relic_id, hook_index],
					&"hook"
				)
				if int(state.counters.get(key, 0)) >= int(limit.get("times", 1)):
					continue
				state.counters[key] = int(state.counters.get(key, 0)) + 1
			_add_event(
				events,
				"relic_triggered",
				relic_id,
				[],
				{"relic_id": relic_id, "hook_index": hook_index, "at": at}
			)
			var result := _execute_effect_list(
				state,
				hook.get("effects", []),
				"relic:%s:%d" % [relic_id, hook_index],
				[],
				rng,
				events
			)
			if not result.ok:
				return result
	return GameResult.success(null)


func _v3_turn(state: BattleState) -> Dictionary:
	if not state.v3.has("turn") or typeof(state.v3.turn) != TYPE_DICTIONARY:
		state.v3["turn"] = {
			"previous_card_type": "",
			"previous_card_definition_id": "",
			"previous_card_instance_id": "",
			"played_types": {},
			"link_work_count": 0,
			"retrieved_strategy": false,
			"erosion_events": 0,
			"compound_used": false,
			"induced_triggers": {},
			"induced_first": {},
			"erosion_draws": 0,
			"summoned_partner": false,
			"healed_partner": false,
			"first_cooperation": false,
			"partner_extra": {},
			"chapter_window_ran": [],
			"chapter_extra_used": {},
			"paid_citation": false,
			"p04_passive_used": false,
		}
	return state.v3.turn


func _v3_battle(state: BattleState) -> Dictionary:
	if not state.v3.has("battle") or typeof(state.v3.battle) != TYPE_DICTIONARY:
		state.v3["battle"] = {"instance_plays": {}}
	if not state.v3.battle.has("instance_plays"):
		state.v3.battle["instance_plays"] = {}
	return state.v3.battle


func _reset_v3_turn(state: BattleState) -> void:
	state.v3["turn"] = {
		"previous_card_type": "",
		"previous_card_definition_id": "",
		"previous_card_instance_id": "",
		"played_types": {},
		"link_work_count": 0,
		"retrieved_strategy": false,
		"erosion_events": 0,
		"compound_used": false,
		"induced_triggers": {},
		"induced_first": {},
		"erosion_draws": 0,
		"summoned_partner": false,
		"healed_partner": false,
		"first_cooperation": false,
		"partner_extra": {},
		"chapter_window_ran": [],
		"chapter_extra_used": {},
		"paid_citation": false,
		"p04_passive_used": false,
	}
	if state.v3.has("paper") and typeof(state.v3.paper) == TYPE_DICTIONARY:
		state.v3.paper["turn_names"] = []
	state.v3["pending_work_bonus"] = 0
	state.v3["pending_cost_discount"] = {"amount": 0, "min_base_cost": 0}


func _v3_add_work_bonus(state: BattleState, amount: int) -> void:
	var current := int(state.v3.get("pending_work_bonus", 0))
	state.v3["pending_work_bonus"] = mini(12, current + maxi(0, amount))


func _v3_take_work_bonus(state: BattleState) -> int:
	var amount := maxi(0, int(state.v3.get("pending_work_bonus", 0)))
	state.v3["pending_work_bonus"] = 0
	return amount


func _v3_add_cost_discount(state: BattleState, amount: int, min_base_cost: int) -> void:
	var pending: Variant = state.v3.get("pending_cost_discount", {})
	var current := 0
	var current_min := 0
	if typeof(pending) == TYPE_DICTIONARY:
		current = int(pending.get("amount", 0))
		current_min = int(pending.get("min_base_cost", 0))
	var merged_min := min_base_cost
	if current > 0 and current_min > 0:
		merged_min = maxi(current_min, min_base_cost)
	state.v3["pending_cost_discount"] = {
		"amount": mini(1, current + maxi(0, amount)),
		"min_base_cost": merged_min,
	}


func _v3_cost_discount_applies(state: BattleState, face: Dictionary) -> int:
	var pending: Variant = state.v3.get("pending_cost_discount", {})
	if typeof(pending) != TYPE_DICTIONARY:
		return 0
	var amount := int(pending.get("amount", 0))
	if amount <= 0 or str(face.get("type", "")) != "work":
		return 0
	if int(face.get("cost", 0)) < int(pending.get("min_base_cost", 0)):
		return 0
	return amount


func _v3_record_card_played(
	state: BattleState, resolution: Dictionary, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	if not bool(resolution.get("v3", false)):
		return GameResult.success(null)
	var card_id := str(resolution.get("card_instance_id", ""))
	var card_type := str(resolution.get("card_type", ""))
	var definition_id := str(resolution.get("definition_id", ""))
	var turn := _v3_turn(state)
	var battle := _v3_battle(state)
	var plays: Dictionary = battle.instance_plays
	plays[card_id] = int(plays.get(card_id, 0)) + 1
	var definition := _catalog.get_definition("card", definition_id)
	if definition.ok:
		var per_turn := int(definition.data.get("limits", {}).get("per_instance_per_turn", 0))
		if per_turn > 0 and not _test_switch("ignore_limits"):
			var limit_key := BattleState.counter_key(
				GameConstants.COUNTER_SCOPE_INSTANCE_ROUND, card_id, &"v3_play"
			)
			state.counters[limit_key] = int(state.counters.get(limit_key, 0)) + 1
	var paper_recorded := _v3_paper_record(state, resolution, rng, events)
	if not paper_recorded.ok:
		return paper_recorded
	if state.character_id == "P02":
		var played_name := str(resolution.get("v3_paper_name", ""))
		if not played_name.is_empty():
			var paper_turn := _v3_paper(state)
			if not paper_turn.turn_names.has(played_name):
				paper_turn.turn_names.append(played_name)
	var played_types: Dictionary = turn.played_types
	played_types[card_type] = int(played_types.get(card_type, 0)) + 1
	var link_work := card_type == "work" and bool(resolution.get("v3_link", false))
	if link_work:
		turn.link_work_count = int(turn.link_work_count) + 1
	turn.previous_card_type = card_type
	turn.previous_card_definition_id = definition_id
	turn.previous_card_instance_id = card_id
	if card_type == "cooperation" and not bool(turn.first_cooperation):
		turn.first_cooperation = true
		var coop_trigger := _v3_run_ability_trigger(
			state, "first_cooperation_resolved", {"first_cooperation": true}, rng, events
		)
		if not coop_trigger.ok:
			return coop_trigger
	if (
		state.character_id == "P01"
		and card_type == "work"
		and link_work
		and not bool(turn.retrieved_strategy)
	):
		_v3_queue_passive_retrieve(state, resolution, events)
	if link_work:
		var link_trigger := _v3_run_ability_trigger(
			state, "link_work_resolved", {"link_work": true}, rng, events
		)
		if not link_trigger.ok:
			return link_trigger
	if card_type == "work":
		var work_trigger := _v3_run_ability_trigger(
			state,
			"work_resolved",
			{"base_cost": int(resolution.get("v3_base_cost", 0)), "link_work": link_work},
			rng,
			events
		)
		if not work_trigger.ok:
			return work_trigger
	elif card_type == "strategy":
		var strategy_trigger := _v3_run_ability_trigger(
			state,
			"strategy_resolved",
			{
				"instance_was_played_before":
				bool(resolution.get("v3_instance_was_played_before", false))
			},
			rng,
			events
		)
		if not strategy_trigger.ok:
			return strategy_trigger
	return GameResult.success(null)


func _v3_queue_passive_retrieve(
	state: BattleState, resolution: Dictionary, events: Array[RuleEvent]
) -> bool:
	var turn := _v3_turn(state)
	var previous_id := str(resolution.get("v3_previous_card_instance_id", ""))
	var previous_definition := str(resolution.get("v3_previous_card_definition_id", ""))
	if previous_id.is_empty() or previous_definition.is_empty():
		return false
	if not state.zones.discard.has(previous_id):
		return false
	var definition := _catalog.get_definition("card", previous_definition)
	if not definition.ok:
		return false
	if str(definition.data.get("type", "")) != "strategy":
		return false
	if not bool(definition.data.get("permanent", true)):
		return false
	turn.retrieved_strategy = true
	var ruleset := _loaded_ruleset()
	if not ruleset.ok:
		return false
	if state.zones.hand.size() >= int(ruleset.data.battle.hand_limit):
		return false
	resolution.v3_passive_retrieve_pending = previous_id
	_add_event(
		events,
		"passive_retrieve_offered",
		str(resolution.get("card_instance_id", "")),
		[previous_id],
		{"definition_id": previous_definition, "reason": "P01_passive"}
	)
	return true


func _v3_passive_retrieve_choice(state: BattleState, card_id: String) -> Dictionary:
	return {
		"choice_id": _new_instance_id(state, "ch"),
		"kind": "retrieve_strategy",
		"prompt_key": "choice.battle.retrieve_strategy",
		"candidates": [_card_candidate(state, card_id)],
		"min_count": 0,
		"max_count": 1,
		"source_card_id": str(state.resolution.get("card_instance_id", "")),
		"effect_amount": 1,
	}


func _v3_ability_limit(ability: Dictionary) -> int:
	var limit := str(ability.get("limit", ""))
	for effect: Variant in ability.get("effects", []):
		if typeof(effect) == TYPE_DICTIONARY:
			var effect_limit := str(effect.get("limit", ""))
			if effect_limit == "twice_per_turn":
				return 2
			if not effect_limit.is_empty() and limit.is_empty():
				limit = effect_limit
	if limit == "twice_per_turn":
		return 2
	return 1


func _v3_run_ability_trigger(
	state: BattleState,
	trigger: String,
	context: Dictionary,
	rng: RandomSource,
	events: Array[RuleEvent],
) -> GameResult:
	if not state.v3.has("abilities"):
		return GameResult.success(null)
	for ability: Variant in state.v3.abilities:
		if typeof(ability) != TYPE_DICTIONARY:
			continue
		if str(ability.get("trigger", "")) != trigger:
			continue
		if state.round_index < int(ability.get("activate_round", 0)):
			continue
		if (
			typeof(ability.get("condition", {})) == TYPE_DICTIONARY
			and not ability.get("condition", {}).is_empty()
			and not _v3_condition(state, ability.condition, context)
		):
			continue
		if int(ability.get("uses_round", 0)) != state.round_index:
			ability.uses_round = state.round_index
			ability.uses_this_round = 0
		if int(ability.get("uses_this_round", 0)) >= _v3_ability_limit(ability):
			continue
		var applied := false
		for effect: Variant in ability.get("effects", []):
			if typeof(effect) != TYPE_DICTIONARY:
				continue
			if effect.has("condition") and not _v3_condition(state, effect.condition, context):
				continue
			var executed := _v3_execute_ability_effect(state, effect, context, rng, events, str(ability.get("ability_id", "")))
			if not executed.ok:
				return executed
			applied = true
		if applied:
			for effect: Variant in ability.get("extra_effects", []):
				if typeof(effect) != TYPE_DICTIONARY:
					continue
				if effect.has("condition") and not _v3_condition(state, effect.condition, context):
					continue
				var extra := _v3_execute_ability_effect(state, effect, context, rng, events, str(ability.get("ability_id", "")))
				if not extra.ok:
					return extra
			ability.uses_this_round = int(ability.get("uses_this_round", 0)) + 1
			_add_event(
				events,
				"v3_ability_triggered",
				str(ability.get("ability_id", "")),
				[],
				{"definition_id": str(ability.get("definition_id", "")), "trigger": trigger}
			)
	return GameResult.success(null)


func _v3_execute_ability_effect(
	state: BattleState,
	effect: Dictionary,
	context: Dictionary,
	rng: RandomSource,
	events: Array[RuleEvent],
	source: String = "",
) -> GameResult:
	match str(effect.get("op", "")):
		"relax":
			var before := int(state.player.get("relax", 0))
			state.player.relax = before + maxi(0, int(effect.get("amount", 0)))
			_resource_event(state, events, "relax", before, state.player.relax, "ability", source)
			return GameResult.success(null)
		"draw":
			_draw_cards(state, maxi(0, int(effect.get("amount", 0))), rng, events)
			return GameResult.success(null)
		"gain_focus":
			var ruleset := _loaded_ruleset()
			if not ruleset.ok:
				return ruleset
			var before := int(state.player.get("focus", 0))
			state.player.focus = mini(int(ruleset.data.battle.focus_cap), before + maxi(0, int(effect.get("amount", 0))))
			_resource_event(state, events, "focus", before, state.player.focus, "ability", source)
			return GameResult.success(null)
		"add_work_bonus":
			_v3_add_work_bonus(state, int(effect.get("amount", 0)))
			return GameResult.success(null)
		"gain_synergy":
			_v3_gain_synergy(state, int(effect.get("amount", 0)), events, source)
			return GameResult.success(null)
		"apply_status":
			var targets := _v3_ability_targets(state, effect, context)
			return _v3_apply_status_batch(
				state,
				str(effect.get("status", "")),
				int(effect.get("stacks", 1)),
				targets,
				false,
				false,
				events
			)
		"status_complete":
			for target_id in _v3_ability_targets(state, effect, context):
				var completed := _v3_status_complete_task(
					state, target_id, int(effect.get("amount", 0)), rng, events
				)
				if not completed.ok:
					return completed
			return GameResult.success(null)
		"modify_erosion_window":
			return GameResult.success(null)
		_:
			return _failure(
				GameConstants.ERROR_ENGINE_NOT_READY,
				"battle.v3.ability_effect_not_ready",
				{"op": str(effect.get("op", ""))}
			)


func _v3_ability_targets(
	state: BattleState, effect: Dictionary, context: Dictionary
) -> Array[String]:
	var result: Array[String] = []
	var target := str(effect.get("target", ""))
	if target == "all_tasks":
		for task: Dictionary in state.tasks:
			result.append(str(task.get("task_id", "")))
		return result
	if target == "earliest_task":
		var earliest := _first_eligible_task(state)
		if not earliest.is_empty():
			result.append(earliest)
		return result
	var context_target := str(context.get("target_id", ""))
	if not context_target.is_empty():
		result.append(context_target)
		return result
	var fallback := _first_eligible_task(state)
	if not fallback.is_empty():
		result.append(fallback)
	return result


func _v3_execute_effects(
	state: BattleState, effects: Array, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	for effect: Variant in effects:
		if typeof(effect) != TYPE_DICTIONARY:
			continue
		var result := _execute_v3_card_effect(state, effect, rng, events)
		if not result.ok:
			return result
		if typeof(result.data) == TYPE_DICTIONARY:
			return result
		if state.phase == "finished":
			break
	return GameResult.success(null)


func _v3_card_amplify(state: BattleState, events: Array[RuleEvent]) -> int:
	if typeof(state.resolution) == TYPE_DICTIONARY and bool(state.resolution.get("v3_auto", false)):
		return 0
	return _v3_consume_amplify(state, events)


func _v3_paper(state: BattleState) -> Dictionary:
	if not state.v3.has("paper") or typeof(state.v3.paper) != TYPE_DICTIONARY:
		state.v3["paper"] = {
			"open": false,
			"progress": 0,
			"citations": 0,
			"modifier": 0,
			"amplify": 0,
			"used_names": [],
			"publication_id": "",
			"chapters": [],
			"turn_names": [],
		}
	return state.v3.paper


func _v3_chapter_count(state: BattleState) -> int:
	return _v3_paper(state).chapters.size()


func _v3_gain_citation(
	state: BattleState, amount: int, rng: RandomSource, events: Array[RuleEvent]
) -> int:
	var paper := _v3_paper(state)
	var gained := 0
	for _index in maxi(0, amount):
		if int(paper.citations) >= 5:
			break
		var layer := int(paper.citations) + 1
		var cost := maxi(0, layer - 2)
		if int(state.player.get("focus", 0)) < cost:
			_draw_cards(state, 1, rng, events)
			break
		var focus_before := int(state.player.get("focus", 0))
		state.player.focus = focus_before - cost
		_resource_event(state, events, "focus", focus_before, state.player.focus, "citation_payment")
		if cost > 0:
			_v3_turn(state).paid_citation = true
		paper.citations = layer
		_resource_event(state, events, "citations", layer - 1, layer, "citation_gained")
		gained += 1
		if cost > 0 and BattleRelicRoster.available(state,"RX-P02-03"):
			var refund := _rx_roster.resource(state,"focus",1,"RX-P02-03",events)
			if refund > 0: _rx_roster.pulse(state,"RX-P02-03","paid_citation",refund,1,events,[],true,"返还专注")
	return gained


func _v3_consume_amplify(state: BattleState, events: Array[RuleEvent]) -> int:
	var paper := _v3_paper(state)
	var amount := int(paper.get("amplify", 0))
	paper.amplify = 0
	_resource_event(state, events, "amplify", amount, 0, "amplify_consumed")
	return maxi(0, amount)


func _v3_paper_record(
	state: BattleState, resolution: Dictionary, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	if state.character_id != "P02" or not bool(_v3_paper(state).open):
		return GameResult.success(null)
	var definition_id := str(resolution.get("definition_id", ""))
	var definition := _catalog.get_definition("card", definition_id)
	if not definition.ok:
		return GameResult.success(null)
	if not bool(definition.data.get("flags", {}).get("paper_record", true)):
		return GameResult.success(null)
	var paper := _v3_paper(state)
	var name_key := str(definition.data.get("name_key", definition_id))
	var used: Array = paper.used_names
	var was_used := bool(resolution.get("v3_paper_name_was_used", false))
	if not was_used:
		used.append(name_key)
		if state.relics.has("RX-P02-04"):
			var serial := BattleRelicRoster.value(state,"P02","paper_serial") + 1
			if not state.counters.has(BattleRelicRoster.key("RX-P02-04",str(serial) + ":" + name_key,"round")):
				BattleRelicRoster.mark(state,"RX-P02-04",str(serial)+":"+name_key,1,"round")
				var field := "new_names_" + str(serial)
				var seen := BattleRelicRoster.value(state,"RX-P02-04",field,"round") + 1
				BattleRelicRoster.mark(state,"RX-P02-04",field, seen,"round")
				if seen == 3 and BattleRelicRoster.available(state,"RX-P02-04",2) and BattleRelicRoster.value(state,"RX-P02-04","paper") != serial:
					var before := int(paper.modifier)
					paper.modifier += 5
					_resource_event(state,events,"modifier",before,paper.modifier,"relic_effect","RX-P02-04")
					BattleRelicRoster.mark(state,"RX-P02-04","paper",serial)
					_rx_roster.pulse(state,"RX-P02-04","three_names",5,2,events,[],true,"论文修正")
		if int(paper.progress) < 10:
			paper.progress = int(paper.progress) + 1
			_resource_event(state, events, "progress", int(paper.progress) - 1, paper.progress, "paper_record")
			var trigger := _v3_run_ability_trigger(
				state, "paper_progress_gained", {"paper_progress_gained": true}, rng, events
			)
			if not trigger.ok:
				return trigger
			if (
				bool(definition.data.get("permanent", true))
				and not bool(definition.data.get("flags", {}).get("unique", false))
			):
				var unused_trigger := _v3_run_ability_trigger(
					state,
					"first_unused_permanent_card_resolved",
					{"first_unused_permanent_card_resolved": true},
					rng,
					events
				)
				if not unused_trigger.ok:
					return unused_trigger
	else:
		_v3_gain_citation(state, 1, rng, events)
	return GameResult.success(null)


func _v3_open_paper(state: BattleState, events: Array[RuleEvent]) -> void:
	var paper := _v3_paper(state)
	var previous := paper.duplicate(true)
	if BattleRelicPilot.has_any(state):
		BattleRelicRoster.mark(state,"P02","paper_serial",BattleRelicRoster.value(state,"P02","paper_serial")+1)
	paper.open = true
	paper.progress = 0
	paper.citations = 0
	paper.modifier = 0
	paper.amplify = 0
	paper.used_names = []
	_paper_reset_events(state, events, previous, paper, "paper_open")
	if not bool(previous.open) and not BattleRelicPilot.card_context(state).is_empty() and BattleRelicPilot.eligible(state, "RX-P02-01", 1):
		paper.modifier += 4
		_resource_event(state, events, "modifier", 0, int(paper.modifier), "relic_effect", "RX-P02-01")
		_rx_trigger(state, "RX-P02-01", "paper_open", 4, 1, events)
	var publication := ""
	for card_id in state.card_by_id:
		if str(state.card_by_id[card_id].get("definition_id", "")) == "R3-T201":
			publication = str(card_id)
			break
	if publication.is_empty():
		publication = _new_instance_id(state, "c")
		state.card_by_id[publication] = {
			"card_id": publication,
			"definition_id": "R3-T201",
			"origin_card_id": "",
			"upgrade_level": 0,
			"temporary_modifiers": {},
		}
	paper.publication_id = publication
	if state.zones.hand.has(publication):
		return
	for zone in ["draw", "discard"]:
		if state.zones[zone].has(publication):
			state.zones[zone].erase(publication)
			break
	if state.zones.hand.size() < 10:
		state.zones.hand.append(publication)
	else:
		state.zones.discard.append(publication)


func _v3_paper_publish(
	state: BattleState, resolution: Dictionary, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	var paper := _v3_paper(state)
	var progress := int(paper.progress) * 7 + int(paper.citations) * 6 + int(paper.modifier)
	var completion := clampi(progress, 0, 100)
	var rx := BattleRelicPilot.card_context(state)
	var chapters_before := _v3_chapter_count(state)
	var first_rx_publication := not rx.is_empty() and BattleRelicPilot.eligible(state, "RX-P02-02", 1) and not state.counters.has("battle|RX-P02-02|rx_first_publish")
	if first_rx_publication:
		state.counters["battle|RX-P02-02|rx_first_publish"] = 1
	var targets: Array = resolution.get("locked_target_ids", [])
	if targets.is_empty():
		targets = resolution.get("target_ids", [])
	var main_bonus := 0
	if bool(resolution.get("v3", false)) and bool(resolution.get("first_work_card", false)):
		main_bonus += _consume_v3_first_work_bonus(state)
	main_bonus += _v3_take_work_bonus(state)
	var ruleset := _loaded_ruleset()
	for index in targets.size():
		var task_id := str(targets[index])
		var amount := completion + 10 if index == 0 else int(floor(completion / 2.0))
		if completion >= 100:
			amount += 20
		amount = maxi(0,amount-int(rx.get("publish_penalty",0)))
		if index == 0:
			amount += main_bonus
		# Publication itself assigns an unequal main segment (C+10) to index 0.
		# Do not pick a new main task, and do not let other area work borrow it.
		if index == 0 and first_rx_publication and completion >= 50 and completion <= 79 and _task_index(state, task_id) >= 0:
			amount += 8
			_rx_trigger(state, "RX-P02-02", "paper_publish", 8, 1, events, [task_id])
		if (
			bool(resolution.get("v3", false))
			and ruleset.ok
			and _status_stacks(state, "vulnerability", task_id) > 0
		):
			var percent := int(
				ruleset.data.statuses.get("vulnerability", {}).get("completion_percent", 125)
			)
			amount = int(floor(amount * percent / 100.0))
		var completed := _v3_status_complete_task(state, task_id, amount, rng, events)
		if not completed.ok:
			return completed
		if state.phase == "finished":
			break
	var previous := paper.duplicate(true)
	paper.open = false
	paper.progress = 0
	paper.citations = 0
	paper.modifier = 0
	paper.amplify = 0
	paper.used_names = []
	_paper_reset_events(state, events, previous, paper, "paper_publish")
	for entry: Variant in paper.chapters:
		if typeof(entry) == TYPE_DICTIONARY:
			var chapter_id := str(entry.get("card_id", ""))
			if state.card_by_id.has(chapter_id):
				state.zones.discard.append(chapter_id)
				_add_event(
					events,
					"chapter_returned",
					str(resolution.get("card_instance_id", "")),
					[chapter_id],
					{"reason": "publication"}
				)
	paper.chapters = []
	_add_event(events, "paper_published", "", [], {"completion": completion})
	if chapters_before >= 2 and BattleRelicRoster.available(state,"RX-P02-13"):
		_rx_roster.draw(state,"RX-P02-13",2,1,rng,events)
	return GameResult.success(null)


func _v3_chapter_deploy(
	state: BattleState, card_id: String, events: Array[RuleEvent]
) -> GameResult:
	var paper := _v3_paper(state)
	if not bool(paper.open):
		return GameResult.success(null)
	var card: Dictionary = state.card_by_id.get(card_id, {})
	var definition_id := str(card.get("definition_id", ""))
	var origin := str(card.get("origin_card_id", ""))
	for entry: Variant in paper.chapters:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		if str(entry.get("definition_id", "")) == definition_id:
			return GameResult.success(null)
		if not origin.is_empty() and str(entry.get("card_id", "")) == origin:
			return GameResult.success(null)
	if paper.chapters.size() >= 3:
		var candidates: Array = []
		for entry: Variant in paper.chapters:
			if typeof(entry) == TYPE_DICTIONARY:
				candidates.append(_card_candidate(state, str(entry.get("card_id", ""))))
		var choice_id := _new_instance_id(state, "ch")
		return (
			GameResult
			. success(
				{
					"choice_id": choice_id,
					"kind": "chapter_replace",
					"prompt_key": "choice.battle.chapter_replace",
					"candidates": candidates,
					"min_count": 1,
					"max_count": 1,
					"source_card_id": card_id,
					"effect_amount": 1,
				}
			)
		)
	(
		paper
		. chapters
		. append(
			{
				"card_id": card_id,
				"definition_id": definition_id,
				"deployed_round": state.round_index,
			}
		)
	)
	_add_event(events, "chapter_deployed", card_id, [card_id], {"definition_id": definition_id})
	return GameResult.success(true)


func _v3_run_chapter_entry(
	state: BattleState, entry: Dictionary, extra: bool, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	var card_id := str(entry.get("card_id", ""))
	var card: Dictionary = state.card_by_id.get(card_id, {})
	var definition := _catalog.get_definition("card", str(card.get("definition_id", "")))
	if not definition.ok:
		return GameResult.success(null)
	var chapter: Dictionary = definition.data.get("chapter", {})
	var resident: Dictionary = chapter.get("resident", {})
	if int(card.get("upgrade_level", 0)) > 0 and chapter.has("upgraded_resident"):
		resident = chapter.get("upgraded_resident", resident)
	var effects: Array = resident.get("effects", [])
	if effects.is_empty():
		return GameResult.success(null)
	var turn := _v3_turn(state)
	var previous: Variant = state.resolution
	var ran: Array = turn.get("chapter_window_ran", [])
	state.resolution = {
		"card_instance_id": card_id,
		"definition_id": str(card.get("definition_id", "")),
		"card_type": "strategy",
		"v3": true,
		"v3_auto": not extra,
		"v3_other_chapter_count": ran.size(),
		"v3_compound_candidates": [],
		"v3_induced_snapshot": [],
		"v3_target_induced_snapshot": {},
		"effects": effects,
		"cursor": 0,
		"target_ids": [],
		"choice": null,
		"choice_counts": {},
		"discarded_in_resolution": [],
		"all_tasks": false,
		"locked_target_ids": [],
	}
	var result := _v3_execute_effects(state, effects, rng, events)
	state.resolution = previous
	if result.ok and state.phase != "finished":
		ran.append(str(card.get("definition_id", "")))
		turn["chapter_window_ran"] = ran
		if not extra and state.relics.has("RX-P02-15"):
			state.counters[BattleState.counter_key(&"round", card_id, &"rx_chapter_ran")] = 1
		_add_event(
			events,
			"chapter_ran",
			card_id,
			[card_id],
			{"definition_id": str(card.get("definition_id", "")), "extra": extra}
		)
	return result


func _v3_run_chapter_window(
	state: BattleState, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	var paper := _v3_paper(state)
	if paper.chapters.is_empty():
		return GameResult.success(null)
	var ready := 0
	var slots := []
	var c := BattleRelicRoster.paper_value(state)
	var index := -1
	var turn := _v3_turn(state)
	turn["chapter_window_ran"] = []
	for entry: Variant in paper.chapters:
		index += 1
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		if int(entry.get("deployed_round", 0)) >= state.round_index:
			continue
		ready += 1
		var prior: int = turn.chapter_window_ran.size()
		var ran := _v3_run_chapter_entry(state, entry, false, rng, events)
		if not ran.ok:
			return ran
		if turn.chapter_window_ran.size() > prior: slots.append(index)
		if state.phase == "finished":
			return GameResult.success(null)
	var natural_ran: bool = not turn.get("chapter_window_ran", []).is_empty()
	var end_trigger := _v3_run_ability_trigger(
		state, "chapter_window_end", {"chapter_count": paper.chapters.size()}, rng, events
	)
	if not end_trigger.ok:
		return end_trigger
	if natural_ran and BattleRelicPilot.eligible(state, "RX-P02-07", 2):
		_rx_relax(state, "RX-P02-07", "natural_chapter_window", 3, 2, events)
	return _rx_roster.chapters(state,slots,ready,c,rng,events)


func _v3_chapter_run(
	state: BattleState, amount: int, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	var paper := _v3_paper(state)
	var turn := _v3_turn(state)
	var used: Dictionary = turn.get("chapter_extra_used", {})
	var count := 0
	var ran_before: int = turn.chapter_window_ran.size()
	for entry: Variant in paper.chapters:
		if count >= maxi(0, amount):
			break
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var card_id := str(entry.get("card_id", ""))
		if bool(used.get(card_id, false)):
			continue
		var ran := _v3_run_chapter_entry(state, entry, true, rng, events)
		if not ran.ok:
			return ran
		used[card_id] = true
		count += 1
		if state.phase == "finished":
			break
	turn["chapter_extra_used"] = used
	if turn.chapter_window_ran.size() > ran_before and state.resolution is Dictionary and state.resolution.get("definition_id") == "R3-P02-20" and BattleRelicRoster.available(state,"RX-P02-11"):
		_rx_relax(state,"RX-P02-11","extra_chapter",4,1,events)
		_rx_roster.draw(state,"RX-P02-11",1,1,rng,events,false)
	return GameResult.success(null)


func _v3_chapter_return(state: BattleState, amount: int, events: Array[RuleEvent]) -> int:
	var paper := _v3_paper(state)
	var removed := 0
	for index in mini(maxi(0, amount), paper.chapters.size()):
		var entry: Variant = paper.chapters.pop_front()
		if typeof(entry) == TYPE_DICTIONARY:
			state.zones.discard.append(str(entry.get("card_id", "")))
			removed += 1
	return removed


func _v3_swap_chapter_slots(state: BattleState, events: Array[RuleEvent]) -> void:
	var paper := _v3_paper(state)
	if paper.chapters.size() < 2:
		return
	var first: Variant = paper.chapters[0]
	paper.chapters[0] = paper.chapters[1]
	paper.chapters[1] = first
	_add_event(events, "chapter_slots_swapped", "", [], {"count": paper.chapters.size()})


func _v3_search_draw_chapter(
	state: BattleState, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	for card_id in state.zones.draw.duplicate():
		var card: Dictionary = state.card_by_id.get(card_id, {})
		var definition := _catalog.get_definition("card", str(card.get("definition_id", "")))
		if definition.ok and definition.data.has("chapter"):
			state.zones.draw.erase(card_id)
			if state.zones.hand.size() < 10:
				state.zones.hand.append(card_id)
				_add_event(
					events,
					"card_drawn",
					"",
					[card_id],
					{
						"definition_id": str(card.get("definition_id", "")),
						"from_zone": "draw",
						"to_zone": "hand"
					}
				)
			else:
				state.zones.discard.append(card_id)
			var shuffled := rng.shuffle(GameConstants.RNG_STREAM_BATTLE, state.zones.draw)
			if shuffled.ok:
				state.zones.draw = shuffled.data
			return GameResult.success(null)
	_draw_cards(state, 1, rng, events)
	return GameResult.success(null)


func _v3_synergy(state: BattleState) -> int:
	return maxi(0, int(state.v3.get("synergy", 0)))


func _v3_gain_synergy(state: BattleState, amount: int, events: Array[RuleEvent], source: String = "") -> void:
	var before := _v3_synergy(state)
	state.v3["synergy"] = mini(6, before + maxi(0, amount))
	_resource_event(state, events, "synergy", before, _v3_synergy(state), "gain_synergy", source)


func _v3_spend_synergy(state: BattleState, amount: int, optional: bool, events: Array[RuleEvent]) -> int:
	var available := _v3_synergy(state)
	var spend := maxi(0, amount)
	if spend > available:
		if optional:
			return 0
		return -1
	state.v3["synergy"] = available - spend
	_resource_event(state, events, "synergy", available, available - spend, "synergy_payment")
	return spend


func _v3_partner_extra_action(
	state: BattleState, effect: Dictionary, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	var turn := _v3_turn(state)
	var used: Dictionary = turn.partner_extra
	var targets: Array[String] = []
	if str(effect.get("target", "one")) == "all_eligible":
		for unit_id in _ordered_unit_ids(state):
			targets.append(unit_id)
	else:
		if typeof(state.resolution) == TYPE_DICTIONARY:
			for unit_id in state.resolution.get("target_ids", []):
				targets.append(str(unit_id))
		if targets.is_empty():
			for unit_id in _ordered_unit_ids(state):
				targets.append(unit_id)
	var acted := false
	for unit_id in targets:
		if bool(used.get(unit_id, false)):
			continue
		if _unit_index(state, unit_id) < 0:
			continue
		var action := _v3_unit_action(state, unit_id, rng, events)
		if not action.ok:
			return action
		used[unit_id] = true
		acted = true
		if not BattleRelicPilot.card_context(state).is_empty() and BattleRelicPilot.eligible(state, "RX-P04-08", 1) and not state.exam_flags.has("independent_answer"):
			var survivor := _unit_index(state, unit_id)
			if survivor >= 0:
				var unit: Dictionary = state.units[survivor]
				var before := int(unit.vitality)
				if before < int(unit.max_vitality):
					unit.vitality = before + 1
					_add_event(events, "unit_healed", "RX-P04-08", [unit_id], {"before": before, "after": unit.vitality, "amount": 1})
					_rx_trigger(state, "RX-P04-08", "extra_cooperation", 1, 1, events, [unit_id])
		if state.phase == "finished":
			return GameResult.success(null)
		if str(effect.get("target", "one")) != "all_eligible":
			break
	if not acted:
		return _failure(
			GameConstants.ERROR_INVALID_TARGET, "error.play.no_partner_extra_action", {}
		)
	return GameResult.success(null)


func _v3_unit_action(
	state: BattleState, unit_id: String, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	var unit_index := _unit_index(state, unit_id)
	if unit_index < 0:
		return GameResult.success(null)
	var unit: Dictionary = state.units[unit_index]
	var support_result := _apply_unit_support(state, unit, events)
	if not support_result.ok:
		return support_result
	if not bool(unit.get("support_replaces_cooperation", false)):
		var task_id := str(unit.get("target_id", ""))
		var task_index := _task_index(state, task_id)
		if (
			task_index < 0
			or int(state.tasks[task_index].get("eligible_round", 1)) > state.round_index
		):
			task_id = _first_eligible_task(state)
			task_index = _task_index(state, task_id)
		if task_index >= 0:
			var task: Dictionary = state.tasks[task_index]
			var before := int(task.get("work_remaining", 0))
			var shield_before := int(task.get("shield", 0))
			var cooperation := int(unit.get("cooperation", 0))
			var shield_loss := mini(shield_before, cooperation)
			task.shield = shield_before - shield_loss
			task.work_remaining = maxi(0, before - (cooperation - shield_loss))
			_add_event(
				events,
				"completion_applied",
				unit_id,
				[task_id],
				{
					"amount": cooperation,
					"shield_before": shield_before,
					"shield_after": int(task.get("shield", 0)),
					"work_before": before,
					"work_after": int(task.work_remaining),
					"segment_index": 0,
				}
			)
			if int(task.work_remaining) == 0:
				var advanced := _advance_or_remove_task(state, task_index, events, rng)
				if not advanced.ok:
					return advanced
			_check_battle_outcome(state, events)
			if state.phase == "finished":
				return GameResult.success(null)
	unit.actions_taken = int(unit.get("actions_taken", 0)) + 1
	var ruleset := _loaded_ruleset()
	if not ruleset.ok:
		return ruleset
	var vitality_before := int(unit.get("vitality", 0))
	unit.vitality = maxi(
		0, vitality_before - int(ruleset.data.battle.get("unit_action_vitality_cost", 1))
	)
	if unit.vitality == 0:
		_rx_roster.partner_departed(state)
		state.units.remove_at(unit_index)
		_remove_holder_statuses(state, unit_id)
		_add_event(
			events,
			"unit_departed",
			unit_id,
			[unit_id],
			{"definition_id": str(unit.definition_id), "reason": "exhausted"}
		)
	_check_battle_outcome(state, events)
	return GameResult.success(null)


func _v3_summon_partner(
	state: BattleState, effect: Dictionary, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	var summon_effect := {
		"unit": str(effect.get("unit", "")),
		"vitality_bonus": int(effect.get("vitality_bonus", 0)),
		"cooperation_bonus": int(effect.get("cooperation_bonus", 0)),
	}
	if effect.has("vitality"):
		summon_effect["vitality_override"] = int(effect.vitality)
	if effect.has("max_vitality"):
		summon_effect["max_vitality_override"] = int(effect.max_vitality)
	if effect.has("cooperation"):
		summon_effect["cooperation_override"] = int(effect.cooperation)
	var summoned := _summon_unit(state, summon_effect, rng, events)
	if summoned.ok:
		_v3_turn(state).summoned_partner = true
	return summoned


func _v3_partner_heal(
	state: BattleState, effect: Dictionary, events: Array[RuleEvent]
) -> GameResult:
	var targets: Array[String] = []
	if str(effect.get("target", "one")) == "all":
		for unit_id in _ordered_unit_ids(state):
			targets.append(unit_id)
	else:
		if typeof(state.resolution) == TYPE_DICTIONARY:
			for unit_id in state.resolution.get("target_ids", []):
				targets.append(str(unit_id))
		if targets.is_empty():
			for unit_id in _ordered_unit_ids(state):
				targets.append(unit_id)
	var healed := false
	for unit_id in targets:
		var index := _unit_index(state, unit_id)
		if index < 0:
			continue
		var unit: Dictionary = state.units[index]
		var before := int(unit.get("vitality", 0))
		var maximum := int(unit.get("max_vitality", before))
		unit.vitality = mini(maximum, before + maxi(0, int(effect.get("amount", 0))))
		if unit.vitality != before:
			healed = true
			_add_event(
				events,
				"unit_healed",
				str(state.resolution.get("card_instance_id", "")),
				[unit_id],
				{"before": before, "after": unit.vitality}
			)
	if healed:
		_v3_turn(state).healed_partner = true
		if not state.exam_flags.has("independent_answer") and BattleRelicRoster.available(state,"RX-P04-07",3,1):
			_rx_relax(state,"RX-P04-07","actual_partner_heal",2,3,events)
	return GameResult.success(null)


func _v3_partner_retreat(
	state: BattleState, effect: Dictionary, events: Array[RuleEvent]
) -> GameResult:
	var target := ""
	if typeof(state.resolution) == TYPE_DICTIONARY:
		var targets: Array = state.resolution.get("target_ids", [])
		if not targets.is_empty():
			target = str(targets.front())
	if target.is_empty():
		var ordered := _ordered_unit_ids(state)
		if not ordered.is_empty():
			target = ordered.front()
	var index := _unit_index(state, target)
	if index < 0:
		return _failure(GameConstants.ERROR_INVALID_TARGET, "error.play.no_partner_to_retreat", {})
	var unit: Dictionary = state.units[index]
	state.units.remove_at(index)
	_remove_holder_statuses(state, target)
	_add_event(
		events,
		"unit_departed",
		str(state.resolution.get("card_instance_id", "")),
		[target],
		{"definition_id": str(unit.get("definition_id", "")), "reason": "retreat"}
	)
	var rx := BattleRelicPilot.card_context(state)
	if not rx.is_empty():
		rx["partner_switched"] = true
	return GameResult.success(null)


func _v3_debuff_kinds(state: BattleState, task_id: String) -> Array[String]:
	var result: Array[String] = []
	for status_id in ["erosion", "induced", "brittle", "feebleness", "weakness", "vulnerability"]:
		if _status_stacks(state, status_id, task_id) > 0:
			result.append(status_id)
	return result


func _v3_apply_status_batch(
	state: BattleState,
	status_id: String,
	stacks: int,
	target_ids: Array[String],
	count_event: bool,
	allow_compound: bool,
	events: Array[RuleEvent],
	direct_card_body: bool = false,
) -> GameResult:
	var gained_any := false
	var first := ""
	var first_order := 2147483647
	var cap := 0
	if direct_card_body and status_id == "erosion" and BattleRelicPilot.eligible(state, "RX-P03-01", 3, 1):
		cap = int(_loaded_ruleset().data.statuses.erosion.cap)
	for target_id in target_ids:
		var before := _status_stacks(state, status_id, target_id)
		var other_kinds := _v3_debuff_kinds(state, target_id)
		other_kinds.erase(status_id)
		var applied := _gain_status_on_target(
			state,
			{"status": status_id, "stacks": maxi(1, stacks), "target": "task"},
			target_id,
			events
		)
		if not applied.ok:
			return applied
		var after := _status_stacks(state, status_id, target_id)
		if after <= before:
			continue
		if direct_card_body:
			var before_kinds := other_kinds.duplicate()
			if before > 0: before_kinds.append(status_id)
			_rx_roster.status_delta(state,target_id,status_id,before,after,before_kinds)
		gained_any = true
		if after < cap:
			var target_index := _task_index(state, target_id)
			if target_index >= 0 and int(state.tasks[target_index].entered_order) < first_order:
				first = target_id
				first_order = int(state.tasks[target_index].entered_order)
		if allow_compound and before == 0 and not other_kinds.is_empty():
			var task_index := _task_index(state, target_id)
			if task_index >= 0 and typeof(state.resolution) == TYPE_DICTIONARY:
				var candidates: Array = state.resolution.get("v3_compound_candidates", [])
				(
					candidates
					. append(
						{
							"task_id": target_id,
							"status_id": status_id,
							"order": candidates.size(),
							"entered_order": int(state.tasks[task_index].get("entered_order", 0)),
						}
					)
				)
				state.resolution.v3_compound_candidates = candidates
	if not first.is_empty() and state.phase != "finished":
		var added := _gain_status_on_target(state, {"status": "erosion", "stacks": 1, "target": "task"}, first, events, "RX-P03-01")
		if not added.ok:
			return added
		_rx_trigger(state, "RX-P03-01", "direct_erosion", 1, 3, events, [first])
	if count_event and status_id == "erosion" and gained_any:
		var turn := _v3_turn(state)
		turn.erosion_events = int(turn.erosion_events) + 1
	return GameResult.success(null)


func _v3_source_stacks(state: BattleState, spec: Dictionary) -> int:
	if typeof(state.resolution) != TYPE_DICTIONARY:
		return 0
	var targets: Array = state.resolution.get("target_ids", [])
	if targets.is_empty():
		return 0
	var stacks := _status_stacks(state, str(spec.get("status", "")), str(targets.front()))
	stacks = mini(stacks, int(spec.get("cap", stacks)))
	stacks += int(spec.get("bonus", 0))
	return maxi(0, stacks)


func _v3_apply_compound_reaction(
	state: BattleState, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	if state.character_id != "P03":
		return GameResult.success(null)
	if typeof(state.resolution) != TYPE_DICTIONARY:
		return GameResult.success(null)
	var turn := _v3_turn(state)
	if bool(turn.compound_used):
		return GameResult.success(null)
	var candidates: Array = state.resolution.get("v3_compound_candidates", [])
	if candidates.is_empty():
		return GameResult.success(null)
	candidates.sort_custom(
		func(a: Dictionary, b: Dictionary):
			if int(a.entered_order) != int(b.entered_order):
				return int(a.entered_order) < int(b.entered_order)
			return int(a.order) < int(b.order)
	)
	var ruleset := _loaded_ruleset()
	if not ruleset.ok:
		return ruleset
	for candidate: Dictionary in candidates:
		var task_id := str(candidate.get("task_id", ""))
		var status_id := str(candidate.get("status_id", ""))
		if _task_index(state, task_id) < 0:
			continue
		var status_index := _status_index(state, status_id, task_id)
		if status_index < 0:
			continue
		var status: Dictionary = state.statuses[status_index]
		var before := int(status.get("stacks", 0))
		var cap := int(ruleset.data.statuses.get(status_id, {}).get("cap", before + 1))
		var after := mini(cap, before + 1)
		if after <= before:
			continue
		status.stacks = after
		turn.compound_used = true
		_add_event(
			events,
			"v3_compound_reaction",
			str(state.resolution.get("card_instance_id", "")),
			[task_id],
			{"status_id": status_id, "before": before, "after": after}
		)
		var rx := BattleRelicPilot.card_context(state)
		if not rx.is_empty() and BattleRelicPilot.eligible(state, "RX-P03-16", 1):
			state.counters["round|RX-P03-16|rx_next_card"] = 1
			rx["compound_armed"] = true
			_rx_relax(state, "RX-P03-16", "compound_reaction", 2, 1, events)
		return _v3_run_ability_trigger(
			state, "compound_reaction_success", {"compound_reaction_success": true}, rng, events
		)
	return GameResult.success(null)


func _v3_settle_erosion_events(
	state: BattleState, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	var turn := _v3_turn(state)
	var count := int(turn.get("erosion_events", 0))
	if count <= 0:
		return GameResult.success(null)
	return _v3_run_ability_trigger(
		state, "erosion_applied_event", {"erosion_events": count}, rng, events
	)


func _v3_status_complete_task(
	state: BattleState, task_id: String, amount: int, rng: RandomSource, events: Array[RuleEvent], source: String = ""
) -> GameResult:
	var task_index := _task_index(state, task_id)
	if task_index < 0:
		return GameResult.success(null)
	var task: Dictionary = state.tasks[task_index]
	var before_shield := int(task.get("shield", 0))
	var before_work := int(task.get("work_remaining", 0))
	var shield_loss := mini(before_shield, maxi(0, amount))
	var applied := maxi(0, amount) - shield_loss
	task.shield = before_shield - shield_loss
	task.work_remaining = maxi(0, before_work - applied)
	_add_event(
		events,
		"completion_applied",
		source,
		[task_id],
		{
			"amount": amount,
			"shield_before": before_shield,
			"shield_after": task.shield,
			"work_before": before_work,
			"work_after": task.work_remaining,
			"segment_index": 0,
		}
	)
	if int(task.work_remaining) == 0:
		var advanced := _advance_or_remove_task(state, task_index, events, rng)
		if not advanced.ok:
			return advanced
		_check_battle_outcome(state, events)
	return GameResult.success(null)


func _v3_induced_trigger_target(
	state: BattleState, task_id: String, stacks: int, rng: RandomSource, events: Array[RuleEvent], rx_bonus: int = 0, natural: bool = false
) -> GameResult:
	var turn := _v3_turn(state)
	var triggers: Dictionary = turn.induced_triggers
	var used := int(triggers.get(task_id, 0))
	if used >= 4:
		return GameResult.success(null)
	triggers[task_id] = used + 1
	var rx := BattleRelicPilot.card_context(state)
	var original_target: bool = not natural or (not rx.is_empty() and rx.get("phases", {}).get(task_id, "") == _rx_task_phase(state, task_id))
	if original_target and used == 3 and BattleRelicRoster.available(state,"RX-P03-07"):
		rx_bonus += 4
		_rx_roster.pulse(state,"RX-P03-07","fourth_induced",4,1,events,[task_id],true,"完成量")
	if not rx.is_empty() and original_target:
		if used == 2: rx["induced_third"] = true
		if natural:
			var actual: Array = rx.get("induced_natural",[])
			if not actual.has(task_id): actual.append(task_id)
			rx["induced_natural"] = actual
	var completed := _v3_status_complete_task(state, task_id, maxi(0, stacks) + rx_bonus, rng, events)
	if not completed.ok:
		return completed
	if state.phase == "finished":
		return GameResult.success(null)
	var first: Dictionary = turn.induced_first
	if not bool(first.get(task_id, false)):
		first[task_id] = true
		return _v3_run_ability_trigger(
			state,
			"induced_trigger",
			{"first_induced_trigger": true, "target_id": task_id},
			rng,
			events
		)
	return GameResult.success(null)


func _v3_induced_window(
	state: BattleState, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	if typeof(state.resolution) != TYPE_DICTIONARY:
		return GameResult.success(null)
	var snapshot: Array = state.resolution.get("v3_induced_snapshot", [])
	var rx := BattleRelicPilot.card_context(state)
	if not rx.is_empty() and state.relics.has("RX-P03-07"):
		snapshot = snapshot.duplicate()
		snapshot.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return _rx_task_order(state, a.task_id) < _rx_task_order(state, b.task_id))
	var earliest := ""
	var order := 2147483647
	if not rx.is_empty() and BattleRelicPilot.eligible(state, "RX-P03-05", 2, 1):
		for entry in snapshot:
			var id := str(entry.task_id)
			var index := _task_index(state, id)
			if index >= 0 and rx.phases.get(id, "") == _rx_task_phase(state, id) and int(_v3_turn(state).induced_triggers.get(id, 0)) < 4 and int(state.tasks[index].entered_order) < order:
				earliest = id
				order = int(state.tasks[index].entered_order)
	for entry: Variant in snapshot:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var task_id := str(entry.get("task_id", ""))
		if _task_index(state, task_id) >= 0:
			var bonus := 0
			if task_id == earliest and rx.phases.get(task_id, "") == _rx_task_phase(state, task_id) and int(_v3_turn(state).induced_triggers.get(task_id, 0)) < 4:
				bonus = 2
				_rx_trigger(state, "RX-P03-05", "natural_induced", bonus, 2, events, [task_id])
			var triggered := _v3_induced_trigger_target(
				state, task_id, int(entry.get("stacks", 0)), rng, events, bonus, true
			)
			if not triggered.ok:
				return triggered
		if state.phase == "finished":
			return GameResult.success(null)
	return GameResult.success(null)


func _v3_erosion_window(
	state: BattleState, rng: RandomSource, events: Array[RuleEvent],
	only_task_id: String = "", rx_bonus_used: bool = false
) -> GameResult:
	var times := 1
	if state.v3.has("abilities"):
		for ability: Variant in state.v3.abilities:
			if typeof(ability) != TYPE_DICTIONARY:
				continue
			if state.round_index < int(ability.get("activate_round", 0)):
				continue
			for effect: Variant in ability.get("effects", []):
				if (
					typeof(effect) == TYPE_DICTIONARY
					and str(effect.get("op", "")) == "modify_erosion_window"
				):
					times = maxi(times, int(effect.get("times", 1)))
	var snapshot: Array[String] = []
	for task: Dictionary in state.tasks:
		if not only_task_id.is_empty() and task.task_id != only_task_id:
			continue
		if _status_stacks(state, "erosion", str(task.get("task_id", ""))) > 0:
			snapshot.append(str(task.get("task_id", "")))
	for task_id in snapshot:
		for _index in times:
			var task_index := _task_index(state, task_id)
			if task_index < 0:
				break
			var stacks := _status_stacks(state, "erosion", task_id)
			if stacks <= 0:
				break
			var bonus := 0
			if stacks >= 4 and not rx_bonus_used and BattleRelicRoster.available(state,"RX-P03-02",3):
				rx_bonus_used = true
				bonus = 2
				_rx_roster.pulse(state,"RX-P03-02","natural_erosion",bonus,3,events,[task_id],true,"完成量")
			var completed := _v3_status_complete_task(state, task_id, stacks + bonus, rng, events)
			if not completed.ok:
				return completed
			if state.phase == "finished":
				return GameResult.success(rx_bonus_used)
			task_index = _task_index(state, task_id)
			if task_index < 0:
				break
			var status_index := _status_index(state, "erosion", task_id)
			if status_index < 0:
				break
			var status: Dictionary = state.statuses[status_index]
			var before := int(status.get("stacks", 0))
			var after := before - 1
			if after <= 0:
				if BattleRelicRoster.available(state,"RX-P03-03",2):
					BattleRelicRoster.mark(state,"RX-P03-03","next",state.round_index+1)
				state.statuses.remove_at(status_index)
				_add_event(
					events,
					"status_removed",
					"",
					[task_id],
					{
						"status_definition_id": "erosion",
						"before": before,
						"after": 0,
						"amount": before,
						"reason": "erosion_window",
					}
				)
			else:
				status.stacks = after
				_add_event(
					events,
					"status_changed",
					"",
					[task_id],
					{
						"status_definition_id": "erosion",
						"before": before,
						"after": after,
						"amount": -1,
						"reason": "erosion_window",
					}
				)
	return GameResult.success(rx_bonus_used)


func _register_v3_ability(
	state: BattleState, face: Dictionary, events: Array[RuleEvent]
) -> GameResult:
	var ability: Dictionary = face.get("ability", {})
	var triggers: Array = ability.get("triggers", [])
	if triggers.is_empty():
		return GameResult.success(null)
	var definition_id := str(face.get("id", ""))
	if not state.v3.has("abilities"):
		state.v3["abilities"] = []
	var abilities: Array = state.v3.abilities
	if str(ability.get("stack", "unique_name")) == "unique_name":
		for existing: Variant in abilities:
			if (
				typeof(existing) == TYPE_DICTIONARY
				and str(existing.get("definition_id", "")) == definition_id
			):
				return GameResult.success(null)
	var upgrade_level := int(face.get("upgrade_level", 0))
	for index in triggers.size():
		var trigger: Variant = triggers[index]
		if typeof(trigger) != TYPE_DICTIONARY:
			continue
		var effects: Array = trigger.get("effects", [])
		if upgrade_level > 0 and typeof(trigger.get("upgrade_effects")) == TYPE_ARRAY:
			effects = trigger.upgrade_effects
		var ability_id := _new_instance_id(state, "ab")
		(
			abilities
			. append(
				{
					"ability_id": ability_id,
					"definition_id": definition_id,
					"name_key": str(face.get("name_key", definition_id)),
					"trigger": str(trigger.get("on", "")),
					"effects": effects.duplicate(true),
					"activate_round":
					(
						state.round_index
						+ (1 if str(ability.get("activate", "next_round")) == "next_round" else 0)
					),
					"limit": str(trigger.get("limit", "")),
					"condition": ability.get("condition", {}).duplicate(true),
					"last_round": 0,
					"uses_round": 0,
					"uses_this_round": 0,
					"extra_effects": ability.get("extra_effects", []).duplicate(true),
					"stack": str(ability.get("stack", "unique_name")),
				}
			)
		)
	_add_event(
		events,
		"v3_ability_registered",
		str(state.resolution.get("card_instance_id", "")),
		[],
		{"definition_id": definition_id, "triggers": triggers.size()}
	)
	return GameResult.success(null)


func _run_character_passive(
	state: BattleState, face: Dictionary, rng: RandomSource, events: Array[RuleEvent]
) -> GameResult:
	var character_result := _catalog.get_definition("character", state.character_id)
	if not character_result.ok:
		return character_result
	var passive: Dictionary = character_result.data.get("passive", {})
	var trigger := str(passive.get("trigger", ""))
	var card_type := str(face.get("type", ""))
	if state.character_id in ["P01", "P02", "P03"]:
		# These passives are implemented by their v3 engine rules already.
		return GameResult.success(null)
	if state.character_id == "P04":
		if trigger != "cooperation_card_resolved" or card_type != "cooperation":
			return GameResult.success(null)
		var p04_turn := _v3_turn(state)
		if bool(p04_turn.get("p04_passive_used", false)):
			return GameResult.success(null)
		p04_turn["p04_passive_used"] = true
		_v3_gain_synergy(state, 1, events, state.character_id)
		var relax_before := int(state.player.get("relax", 0))
		state.player.relax = relax_before + 2
		_resource_event(state, events, "relax", relax_before, state.player.relax, "character_passive", state.character_id)
		_add_event(
			events,
			"passive_triggered",
			state.character_id,
			[str(state.player.get("entity_id", ""))],
			{"passive_id": str(passive.get("id", "")), "trigger": trigger, "synergy": 1, "relax": 2}
		)
		return GameResult.success(null)
	if (
		(trigger == "work_card_resolved" and card_type != "work")
		or (trigger == "cooperation_card_resolved" and card_type != "cooperation")
	):
		return GameResult.success(null)
	var trigger_key := (
		"work_resolved" if trigger == "work_card_resolved" else "cooperation_resolved"
	)
	var count_key := BattleState.counter_key(
		GameConstants.COUNTER_SCOPE_ROUND, str(passive.get("id", "")), StringName(trigger_key)
	)
	var trigger_count := int(state.counters.get(count_key, 0)) + 1
	state.counters[count_key] = trigger_count
	if trigger_count % int(passive.get("count", 1)) != 0:
		return GameResult.success(null)
	var limit: Dictionary = passive.get("limit", {})
	var use_key := BattleState.counter_key(
		StringName(str(limit.get("per", "round"))),
		"passive:%s" % str(passive.get("id", "")),
		&"passive"
	)
	if int(state.counters.get(use_key, 0)) >= int(limit.get("times", 1)):
		return GameResult.success(null)
	state.counters[use_key] = int(state.counters.get(use_key, 0)) + 1
	_add_event(
		events,
		"passive_triggered",
		state.character_id,
		[str(state.player.get("entity_id", ""))],
		{"passive_id": str(passive.get("id", "")), "trigger": trigger}
	)
	return _execute_effect_list(
		state, passive.get("effects", []), "passive:%s" % passive.get("id", ""), [], rng, events
	)


func _reset_round_counters(state: BattleState) -> void:
	for key in state.counters.keys():
		var scope := str(key).split("|", false, 1)[0]
		if (
			scope == String(GameConstants.COUNTER_SCOPE_ROUND)
			or scope == String(GameConstants.COUNTER_SCOPE_INSTANCE_ROUND)
		):
			state.counters.erase(key)


func _resolution_error(message: String, details: Dictionary) -> GameResult:
	return _failure(
		GameConstants.ERROR_RESOLUTION_ERROR,
		"battle.resolution.invalid",
		{"message": message}.merged(details)
	)


func begin(input: Dictionary, shared: BattleState = null) -> GameResult:
	if _catalog == null or _catalog.get_info() == null:
		return _failure(
			GameConstants.ERROR_ENGINE_NOT_READY, "battle.catalog.not_ready", {"operation": "begin"}
		)
	var validation := _validate_input(input)
	if not validation.ok:
		return validation
	var context: Dictionary = validation.data
	var rng := RandomSource.new("battle_begin")
	var restored: GameResult = rng.restore_state(input.rng_state)
	if not restored.ok:
		return restored

	var encounter: Dictionary = context.encounter
	var member_ids: Array = context.member_ids
	var work_percent := int(context.work_percent)
	var pressure_percent := int(context.pressure_percent)
	var ddl_bonus := int(context.ddl_bonus)
	var ruleset: Dictionary = context.ruleset
	var battle_rules: Dictionary = ruleset.battle
	var difficulty_rules: Dictionary = ruleset.difficulty_overrides[input.get(
		"difficulty", "normal"
	)]
	var state := (
		BattleState
		. new(
			{
				"battle_id": input.battle_id,
				"node_id": input.get("node_id", ""),
				"encounter_id": input.encounter_id,
				"character_id": input.character_id,
				"difficulty": input.get("difficulty", "normal"),
				"exam_flags": encounter.exam_flags,
				"phase": "player_prepare",
				"round_index": 1,
				"ddl":
				maxi(
					int(battle_rules.minimum_ddl),
					int(encounter.base_ddl) + ddl_bonus + int(difficulty_rules.ddl_offset)
				),
				"player":
				{
					"entity_id": "",
					"vitality":
					input.get("vitality", input.get("max_vitality", ruleset.run.starting_vitality)),
					"max_vitality": input.get("max_vitality", ruleset.run.starting_vitality),
					"max_vitality_base": input.get("max_vitality", ruleset.run.starting_vitality),
					"relax": 0,
					"focus": 0,
				},
				"relics": context.relics,
				"zones": {"draw": [], "hand": [], "discard": [], "exhaust": [], "resolving": []},
				"units": [],
				"tasks": [],
				"statuses": [],
				"scene": null,
				"counters": {},
				"resolution": null,
				"next_creation_order": 1,
				"next_instance_seq": 1,
				"source_registry": {},
			}
		)
	)
	if shared != null:
		state.tasks.assign(shared.tasks.duplicate(true))
		state.statuses.assign(shared.statuses.duplicate(true))
		state.source_registry = shared.source_registry.duplicate(true)
		state.next_instance_seq = shared.next_instance_seq
		state.next_creation_order = shared.next_creation_order
		state.ddl = shared.ddl
	for id in input.get("rx_run",{}):
		BattleRelicRoster.mark(state,id,"from_run",int(input.rx_run[id]))
	var player_id := _new_instance_id(state, "p")
	state.player.entity_id = player_id
	_register_source(state, player_id, "character", input.character_id)
	for relic_id in context.relics:
		var relic_instance_id := _new_instance_id(state, "r")
		_register_source(state, relic_instance_id, "relic", relic_id)

	var card_ids: Array[String] = []
	for index in context.cards.size():
		var permanent: Dictionary = context.cards[index]
		var card_id := _new_instance_id(state, "c")
		var card := {
			"card_id": card_id,
			"definition_id": permanent.definition_id,
			"origin_card_id": permanent.card_id,
			"upgrade_level": permanent.upgrade_level,
			"temporary_modifiers": {},
		}
		state.card_by_id[card_id] = card
		card_ids.append(card_id)

	for member_id in member_ids if shared == null else []:
		var task_definition: Dictionary = context.tasks[member_id]
		var initial_phase: Dictionary = task_definition.phases[0]
		var intent: Dictionary = initial_phase.intents[0].duplicate(true)
		var task_id := _new_instance_id(state, "t")
		var scaled_work := maxi(
			1, int(ceil(int(initial_phase.work_max) * work_percent / 100.0))
		)
		var scaled_shield := maxi(
			0, int(ceil(int(intent.get("shield", 0)) * work_percent / 100.0))
		)
		var task_state := {
			"task_id": task_id,
			"definition_id": member_id,
			"phase_key": initial_phase.phase_key,
			"work_remaining": scaled_work,
			"work_max": scaled_work,
			"shield": scaled_shield,
			"intent_cursor": 0,
			"intent_snapshot": intent,
			"entered_order": state.next_creation_order,
			"eligible_round": 1,
			"power_percent": pressure_percent,
		}
		_register_source(state, task_id, "task", member_id)
		state.tasks.append(task_state)

	var shuffled := rng.shuffle(GameConstants.RNG_STREAM_BATTLE, card_ids)
	if not shuffled.ok:
		return shuffled
	state.zones.draw = shuffled.data
	if input.character_id == "P02":
		for card_id in state.zones.draw:
			if str(state.card_by_id[card_id].get("definition_id", "")) == "R3-P02-01":
				state.zones.draw.erase(card_id)
				state.zones.draw.push_front(card_id)
				break
	var events: Array[RuleEvent] = []
	var prepare_result := _run_player_prepare(state, ruleset, 0, rng, events)
	if not prepare_result.ok:
		return prepare_result
	var absorb_result := _absorb_cooperation(state, encounter, ruleset, rng, events)
	if not absorb_result.ok:
		return absorb_result
	var result_snapshot: RandomSnapshot = rng.export_state()
	return GameResult.success(
		BattleStep.new(state, events, null, null, true, result_snapshot.to_dictionary())
	)


func _validate_input(input: Dictionary) -> GameResult:
	var allowed := [
		"battle_id",
		"node_id",
		"encounter_id",
		"character_id",
		"difficulty",
		"vitality",
		"max_vitality",
		"cards",
		"relics",
		"rng_state",
		"member_ids",
		"power_percent",
		"rx_run",
	]
	for key in input:
		if not allowed.has(key):
			return _invalid_input("input.%s is unknown" % key, {"path": "input.%s" % key})
	for key in ["battle_id", "encounter_id", "character_id", "cards", "relics", "rng_state"]:
		if not input.has(key):
			return _invalid_input("input.%s is required" % key, {"path": "input.%s" % key})
	if input.has("rx_run"):
		if _catalog.get_info().id != RelicPilot.ROSTER or not input.rx_run is Dictionary:
			return _invalid_input("rx_run requires roster content", {"path":"input.rx_run"})
		for id in input.rx_run:
			if id not in ["RX-C31","RX-C39"] or not input.rx_run[id] is int or input.rx_run[id] != 1:
				return _invalid_input("invalid RX run marker", {"path":"input.rx_run"})
	for key in ["battle_id", "encounter_id", "character_id"]:
		if typeof(input[key]) != TYPE_STRING or not _is_safe_id(input[key]):
			return _invalid_input(
				"input.%s must be a non-empty safe id" % key, {"path": "input.%s" % key}
			)
	if input.has("node_id") and typeof(input.node_id) != TYPE_STRING:
		return _invalid_input("input.node_id must be a string", {"path": "input.node_id"})
	var difficulty: Variant = input.get("difficulty", "normal")
	if typeof(difficulty) != TYPE_STRING or not ["relaxed", "normal", "hard"].has(difficulty):
		return _invalid_input("input.difficulty is invalid", {"path": "input.difficulty"})
	if typeof(input.rng_state) != TYPE_DICTIONARY:
		return _invalid_input(
			"input.rng_state must be a complete snapshot object", {"path": "input.rng_state"}
		)
	if typeof(input.cards) != TYPE_ARRAY or input.cards.is_empty():
		return _invalid_input("input.cards must be a non-empty array", {"path": "input.cards"})
	if typeof(input.relics) != TYPE_ARRAY:
		return _invalid_input("input.relics must be an array", {"path": "input.relics"})

	var info: ContentInfo = _catalog.get_info()
	var ruleset_result := _catalog.get_definition("ruleset", info.ruleset_id)
	if not ruleset_result.ok:
		return _content_reference_error("ruleset", info.ruleset_id, "manifest.ruleset_id")
	var ruleset: Dictionary = ruleset_result.data
	if not ruleset.difficulty_overrides.has(difficulty):
		return _invalid_input(
			"difficulty is not configured by the loaded Ruleset",
			{"path": "input.difficulty", "difficulty": difficulty}
		)
	var maximum: Variant = input.get("max_vitality", ruleset.run.starting_vitality)
	var vitality: Variant = input.get("vitality", maximum)
	if typeof(maximum) != TYPE_INT or maximum < 1:
		return _invalid_input(
			"input.max_vitality must be a positive integer", {"path": "input.max_vitality"}
		)
	if typeof(vitality) != TYPE_INT or vitality < 1 or vitality > maximum:
		return _invalid_input(
			"input.vitality must be an integer from 1 through max_vitality",
			{"path": "input.vitality", "max_vitality": maximum}
		)

	var character_result := _catalog.get_definition("character", input.character_id)
	if not character_result.ok:
		return _content_reference_error("character", input.character_id, "input.character_id")
	var encounter_result := _catalog.get_definition("encounter", input.encounter_id)
	if not encounter_result.ok:
		return _content_reference_error("encounter", input.encounter_id, "input.encounter_id")
	var encounter: Dictionary = encounter_result.data
	var member_ids: Array = encounter.get("initial_members", encounter.members)
	if input.has("member_ids"):
		if typeof(input.member_ids) != TYPE_ARRAY or input.member_ids.is_empty():
			return _invalid_input(
				"input.member_ids must be a non-empty array", {"path": "input.member_ids"}
			)
		member_ids = []
		for member: Variant in input.member_ids:
			if typeof(member) != TYPE_STRING or not encounter.members.has(member):
				return _content_reference_error(
					"task", str(member), "input.member_ids"
				)
			if member_ids.has(member):
				return _invalid_input(
					"input.member_ids must not contain duplicates", {"path": "input.member_ids"}
				)
			member_ids.append(member)
	var scaling: Dictionary = encounter.get("scaling", {})
	var work_percent := int(scaling.get("work_percent", 100))
	var pressure_percent := int(
		input.get("power_percent", int(scaling.get("pressure_percent", 100)))
	)
	var ddl_bonus := int(scaling.get("ddl_bonus", 0))
	if work_percent < 1 or work_percent > 100:
		return _invalid_input(
			"encounter scaling work_percent must be from 1 through 100",
			{"path": "encounter.%s.scaling.work_percent" % input.encounter_id}
		)
	if pressure_percent < 1 or pressure_percent > 100:
		return _invalid_input(
			"encounter scaling pressure_percent must be from 1 through 100",
			{"path": "encounter.%s.scaling.pressure_percent" % input.encounter_id}
		)
	if ddl_bonus < 0:
		return _invalid_input(
			"encounter scaling ddl_bonus must not be negative",
			{"path": "encounter.%s.scaling.ddl_bonus" % input.encounter_id}
		)
	if encounter.members.is_empty():
		return _content_reference_error("task", "", "encounter.%s.members" % input.encounter_id)
	var tasks := {}
	for index in encounter.members.size():
		var task_id: String = encounter.members[index]
		var task_result := _catalog.get_definition("task", task_id)
		if not task_result.ok:
			return _content_reference_error(
				"task", task_id, "encounter.%s.members[%d]" % [input.encounter_id, index]
			)
		var task_definition: Dictionary = task_result.data
		if task_definition.kind != encounter.kind:
			return _content_reference_error(
				"task", task_id, "encounter.%s.kind" % input.encounter_id
			)
		tasks[task_id] = task_definition

	var permanent_ids := {}
	var cards: Array[Dictionary] = []
	for index in input.cards.size():
		var permanent: Variant = input.cards[index]
		var location := "input.cards[%d]" % index
		if typeof(permanent) != TYPE_DICTIONARY:
			return _invalid_input("%s must be an object" % location, {"path": location})
		if (
			permanent.size() != 3
			or not permanent.has_all(["card_id", "definition_id", "upgrade_level"])
		):
			return _invalid_input(
				"%s must contain only card_id, definition_id and upgrade_level" % location,
				{"path": location}
			)
		if (
			typeof(permanent.card_id) != TYPE_STRING
			or not _is_safe_id(permanent.card_id)
			or permanent_ids.has(permanent.card_id)
		):
			return _invalid_input(
				"%s.card_id must be unique and safe" % location, {"path": location + ".card_id"}
			)
		if (
			typeof(permanent.definition_id) != TYPE_STRING
			or not _is_safe_id(permanent.definition_id)
		):
			return _invalid_input(
				"%s.definition_id must be a safe id" % location,
				{"path": location + ".definition_id"}
			)
		if (
			typeof(permanent.upgrade_level) != TYPE_INT
			or permanent.upgrade_level < 0
			or permanent.upgrade_level > 1
		):
			return _invalid_input(
				"%s.upgrade_level must be 0 or 1" % location, {"path": location + ".upgrade_level"}
			)
		permanent_ids[permanent.card_id] = true
		var card_result := _catalog.get_definition("card", permanent.definition_id)
		if not card_result.ok:
			return _content_reference_error(
				"card", permanent.definition_id, location + ".definition_id"
			)
		if permanent.upgrade_level == 1 and card_result.data.get("upgrade", {}).is_empty():
			return _content_reference_error(
				"card", permanent.definition_id, location + ".upgrade_level"
			)
		cards.append(permanent.duplicate(true))

	var relic_ids: Array[String] = []
	for index in input.relics.size():
		var relic_id: Variant = input.relics[index]
		if typeof(relic_id) != TYPE_STRING or not _is_safe_id(relic_id):
			return _invalid_input(
				"input.relics[%d] must be a safe definition id" % index,
				{"path": "input.relics[%d]" % index}
			)
		if relic_ids.has(relic_id):
			return _invalid_input(
				"input.relics contains a duplicate id", {"path": "input.relics[%d]" % index}
			)
		var relic_result := _catalog.get_definition("relic", relic_id)
		if not relic_result.ok or not RelicPilot.owns_definition(str(relic_id), str(input.character_id)):
			return _content_reference_error("relic", relic_id, "input.relics[%d]" % index)
		relic_ids.append(relic_id)
	for relic_id in relic_ids:
		var relic_result := _catalog.get_definition("relic", relic_id)
		if not relic_result.ok:
			return relic_result
		for hook: Dictionary in relic_result.data.get("hooks", []):
			# Shop hooks are handled by the run layer, not executed in combat.
			if str(hook.get("at", "")) == "shop_price":
				continue
			if (
				str(hook.get("at", ""))
				not in [
					"round_start", "draw", "card_resolved", "cost_quote",
					"before_status_gain", "work_segment", "unit_action_completed", "stage_entered"
				]
			):
				return _failure(
					GameConstants.ERROR_ENGINE_NOT_READY,
					"battle.relic.hook_not_supported",
					{"relic_id": relic_id, "at": str(hook.get("at", ""))},
				)

	return (
		GameResult
		. success(
			{
				"encounter": encounter,
				"ruleset": ruleset,
				"cards": cards,
				"tasks": tasks,
				"relics": relic_ids,
				"member_ids": member_ids,
				"work_percent": work_percent,
				"pressure_percent": pressure_percent,
				"ddl_bonus": ddl_bonus,
			}
		)
	)


func _draw_initial_hand(
	state: BattleState, amount: int, hand_limit: int, events: Array[RuleEvent]
) -> void:
	while amount > 0 and state.zones.hand.size() < hand_limit and not state.zones.draw.is_empty():
		var card_id: String = state.zones.draw.pop_front()
		state.zones.hand.append(card_id)
		var card: Dictionary = state.card_by_id[card_id]
		_add_event(
			events,
			"card_drawn",
			"",
			[card_id],
			{"definition_id": card.definition_id, "from_zone": "draw", "to_zone": "hand"}
		)
		amount -= 1

	if state.phase != "finished":
		state.phase = "player_action"


func _set_phase(state: BattleState, events: Array[RuleEvent], next_phase: String) -> GameResult:
	if next_phase not in BattlePhaseFlow.PHASE_ORDER:
		return _failure(
			GameConstants.ERROR_RESOLUTION_ERROR,
			"battle.phase.unknown",
			{"phase": next_phase},
		)
	var previous := state.phase
	state.phase = next_phase
	_add_event(events, "phase_changed", "", [], {"before": previous, "after": next_phase})
	return GameResult.success(null)


func _resource_event(state: BattleState, events: Array[RuleEvent], resource: String, before: int, after: int, reason: String, source: String = "", target: String = "") -> void:
	if before == after:
		return
	if source.is_empty() and state.resolution is Dictionary:
		source = str(state.resolution.get("card_instance_id", ""))
	if target.is_empty():
		target = str(state.player.get("entity_id", ""))
	var kind := resource + "_changed" if resource in ["relax", "focus", "synergy"] else "paper_changed"
	_add_event(events, kind, source, [target], {"resource": resource, "before": before, "after": after, "delta": after - before, "reason": reason})


func _paper_reset_events(state: BattleState, events: Array[RuleEvent], before: Dictionary, after: Dictionary, reason: String) -> void:
	for resource in ["open", "progress", "citations", "modifier", "amplify"]:
		_resource_event(state, events, resource, int(before.get(resource, 0)), int(after.get(resource, 0)), reason)


func _add_event(
	events: Array[RuleEvent], type: String, source_id: String, target_ids: Array, data: Dictionary
) -> void:
	var stable_targets: Array[String] = []
	for target_id in target_ids:
		stable_targets.append(str(target_id))
	events.append(RuleEvent.new(events.size(), StringName(type), source_id, stable_targets, data))


func _new_instance_id(state: BattleState, prefix: String) -> String:
	var instance_id := "%s|%s%d" % [state.battle_id, prefix, state.next_instance_seq]
	state.next_instance_seq += 1
	return instance_id


func _register_source(
	state: BattleState, instance_id: String, kind: String, definition_id: String
) -> void:
	state.source_registry[instance_id] = {
		"kind": kind,
		"definition_id": definition_id,
		"creation_order": state.next_creation_order,
	}
	state.next_creation_order += 1


func _content_reference_error(kind: String, id: String, path: String) -> GameResult:
	return _failure(
		GameConstants.ERROR_CONTENT_INVALID,
		"battle.content.reference_invalid",
		{"kind": kind, "id": id, "path": path}
	)


func _invalid_input(message: String, details: Dictionary) -> GameResult:
	return _failure(
		GameConstants.ERROR_INVALID_ARGUMENT,
		"battle.input.invalid",
		{"message": message}.merged(details)
	)


func _failure(code: StringName, message_key: String, details: Dictionary) -> GameResult:
	return GameResult.failure(ApiError.new(code, message_key, details))


func _is_safe_id(value: String) -> bool:
	if value.is_empty() or value.length() > 100:
		return false
	for index in value.length():
		var codepoint := value.unicode_at(index)
		var is_letter := (
			(codepoint >= 65 and codepoint <= 90) or (codepoint >= 97 and codepoint <= 122)
		)
		var is_digit := codepoint >= 48 and codepoint <= 57
		var is_separator := (
			codepoint == 95 or codepoint == 124 or codepoint == 45 or codepoint == 43
		)
		if not (is_letter or is_digit or is_separator):
			return false
	var first := value.unicode_at(0)
	return (first >= 65 and first <= 90) or (first >= 97 and first <= 122) or first == 95

func test_apply_rule_op(
	state: BattleState, rule: String, args: Dictionary, rng_state: Dictionary
) -> GameResult:
	# Test-room hook: executes one real rule operation through existing handlers.
	if _catalog == null or _catalog.get_info() == null:
		return _failure(
			GameConstants.ERROR_ENGINE_NOT_READY, "battle.catalog.not_ready", {"operation": "test_rule_op"}
		)
	if rule == "end_turn":
		return apply(state, ActionDraft.new(&"end_turn", {}), rng_state)
	var rng := RandomSource.new("test_rule_op")
	var restored := rng.restore_state(rng_state)
	if not restored.ok:
		return restored
	var events: Array[RuleEvent] = []
	match rule:
		"draw":
			var count := maxi(1, mini(50, int(args.get("count", 1))))
			_draw_cards(state, count, rng, events)
		"gain_status":
			var status_id := str(args.get("status_id", ""))
			var target_id := str(args.get("target_id", ""))
			var stacks := maxi(1, mini(999, int(args.get("stacks", 1))))
			var gained := _gain_status_on_target(
				state,
				{"status": status_id, "stacks": stacks, "target": str(args.get("target", "player"))},
				target_id,
				events
			)
			if not gained.ok:
				return gained
		"pressure":
			var amount := maxi(0, mini(999, int(args.get("amount", 0))))
			_apply_pressure_to_player(state, amount, events, 0)
		_:
			return _failure(
				GameConstants.ERROR_TEST_UNSUPPORTED,
				"test.rule_op.not_available",
				{"rule": rule}
			)
	return GameResult.success(
		BattleStep.new(
			state,
			events,
			null,
			state.outcome,
			state.outcome == null,
			rng.export_state().to_dictionary()
		)
	)
