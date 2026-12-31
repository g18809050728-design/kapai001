extends RefCounted

const IDS := ["R3-P03-05", "R3-P03-06", "R3-P03-07", "R3-P03-09", "R3-P03-28"]
var _checks := 0
var _failures: Array[String] = []
var _catalog: ContentDB
var _engine: BattleEngine


func run() -> Array[String]:
	_catalog = ContentDB.new("res://data/four_year")
	var loaded := _catalog.load(RelicPilot.ROSTER)
	_check(loaded.ok, "production catalog loads")
	if not loaded.ok:
		return _failures
	_engine = BattleEngine.new(_catalog)
	for id: String in IDS:
		for level in [0, 1]:
			_test_card(id, level)
	_test_actual_setup()
	_test_multiple_requirements()
	_test_effect_conditions()
	_test_coop()
	print("P03_TARGET_REQUIREMENTS: %d checks, %d failures" % [_checks, _failures.size()])
	return _failures


func _input(id: String, level: int, battle_id: String = "p03_conditions") -> Dictionary:
	var cards: Array[Dictionary] = []
	for index in 12:
		cards.append({"card_id": "card_%d" % index, "definition_id": id if index == 0 else "R3-P03-02", "upgrade_level": level if index == 0 else 0})
	return {"battle_id": battle_id, "encounter_id": "E04", "character_id": "P03",
		"vitality": 72, "max_vitality": 72, "cards": cards, "relics": [],
		"rng_state": RandomSource.new("20261211").export_state().to_dictionary()}


func _begin(id: String, level: int) -> BattleStep:
	var begun := _engine.begin(_input(id, level))
	_check(begun.ok, "%s/%d battle begins" % [id, level])
	if not begun.ok:
		return null
	var step: BattleStep = begun.data
	step.state.player.focus = 10
	_hand(step.state, id)
	return step


func _hand(state: BattleState, id: String) -> String:
	for card: String in state.card_by_id:
		if state.card_by_id[card].definition_id != id:
			continue
		for zone: String in ["draw", "discard", "exhaust"]:
			state.zones[zone].erase(card)
		if not state.zones.hand.has(card):
			state.zones.hand.append(card)
		return card
	return ""


func _draft(state: BattleState, id: String, targets: Array = []) -> ActionDraft:
	return ActionDraft.new(&"play_card", {"card_instance_id": _hand(state, id), "target_ids": targets})


func _add(state: BattleState, target: String, status: String, stacks: int) -> void:
	state.statuses.append({"instance_id": "audit_%s_%s" % [target, status], "status_id": status,
		"source_id": "", "target_id": target, "stacks": stacks,
		"expiry": "battle" if status == "erosion" else "pressure_window"})


func _stacks(state: BattleState, target: String, status: String) -> int:
	for entry: Dictionary in state.statuses:
		if entry.target_id == target and entry.status_id == status:
			return int(entry.stacks)
	return 0


func _candidates(preview: GameResult) -> Array:
	var ids: Array = []
	if preview.ok:
		for selection: Dictionary in preview.data.required_selections:
			for candidate: Dictionary in selection.candidates:
				ids.append(candidate.id)
	return ids


func _rejected(step: BattleStep, id: String, targets: Array, label: String) -> void:
	var draft := _draft(step.state, id, targets)
	var before := step.state.to_dictionary().duplicate(true)
	var rng := step.rng_state.duplicate(true)
	var preview := _engine.preview(step.state, draft)
	_check(preview.ok and not preview.data.can_submit, label + " preview rejects")
	var result := _engine.apply(step.state, draft, step.rng_state)
	_check(not result.ok, label + " submit rejects")
	_check(step.state.to_dictionary() == before and step.rng_state == rng, label + " preserves state and RNG")


func _test_card(id: String, level: int) -> void:
	var step := _begin(id, level)
	if step == null:
		return
	var state := step.state
	var target: String = state.tasks[0].task_id
	var other: String = state.tasks[1].task_id
	var status := "weakness" if id == "R3-P03-28" else "erosion"
	var prefix := "%s/%d " % [id, level]
	_rejected(step, id, [target], prefix + "no status")
	var empty := _engine.preview(state, _draft(state, id))
	_check(_candidates(empty).is_empty(), prefix + "no legal candidates without status")
	# The qualified target is deliberately second, not the fallback first task.
	_add(state, other, status, 1)
	var before := state.to_dictionary().duplicate(true)
	for repeat in 3:
		var select := _engine.preview(state, _draft(state, id))
		_check(select.ok and not select.data.can_submit and _candidates(select) == [other], prefix + "only qualified target is offered")
		_check(select.ok and select.data.blocking_errors.size() == 1 and select.data.blocking_errors[0].message_key == "error.play.target_required", prefix + "selection prompt has no false requirement error")
	_check(state.to_dictionary() == before and state.resolution == null, prefix + "preview is read-only without resolution")
	_rejected(step, id, [target], prefix + "cannot borrow another target's status")
	_rejected(step, id, [other, target], prefix + "multiple targets")
	_rejected(step, id, ["expired_task"], prefix + "stale target")
	state.player.focus = 0
	_rejected(step, id, [other], prefix + "focus gate")
	state.player.focus = 10
	state.tasks[1].eligible_round = state.round_index + 1
	var waiting_quote := _engine.preview(state, _draft(state, id, [other]))
	_check(waiting_quote.ok and waiting_quote.data.can_submit, prefix + "waiting qualified target can be attacked")
	_check(_candidates(_engine.preview(state, _draft(state, id))) == [other], prefix + "waiting qualified target is offered")
	state.tasks[1].eligible_round = state.round_index
	state.tasks[1].work_remaining = 0
	_rejected(step, id, [other], prefix + "completed target")
	state.tasks[1].work_remaining = 20
	# A clean taunting task blocks a different qualified target.
	state.tasks[0].taunt = true
	_rejected(step, id, [other], prefix + "taunt gate")
	_check(_candidates(_engine.preview(state, _draft(state, id))).is_empty(), prefix + "no illegal target through taunt")
	state.tasks[0].erase("taunt")
	state.statuses = state.statuses.filter(func(entry): return entry.target_id != other or entry.status_id != status)
	_rejected(step, id, [other], prefix + "status removed before submit")
	_add(state, other, status, 0)
	_rejected(step, id, [other], prefix + "zero stacks do not satisfy condition")
	state.statuses = state.statuses.filter(func(entry): return entry.target_id != other or entry.status_id != status)
	# Invalid status kinds never satisfy the timed-debuff card.
	if id == "R3-P03-28":
		for invalid in ["erosion", "induced", "feebleness"]:
			_add(state, other, invalid, 1)
		_rejected(step, id, [other], prefix + "requires a timed debuff")
	for stacks in ([1, 3] if id == "R3-P03-28" else [1, 3, 20]):
		var current := _begin(id, level)
		var selected: String = current.state.tasks[0].task_id
		var second: String = current.state.tasks[1].task_id
		_add(current.state, selected, status, stacks)
		var draft := _draft(current.state, id, [selected])
		var ready := _engine.preview(current.state, draft)
		_check(ready.ok and ready.data.can_submit, prefix + "valid status %d" % stacks)
		var played := _engine.apply(current.state, draft, current.rng_state)
		_check(played.ok, prefix + "resolves at %d" % stacks)
		if not played.ok:
			continue
		var after: BattleState = played.data.state
		_check(after.player.focus == 10 - (2 if id == "R3-P03-09" else 1), prefix + "pays exactly once")
		_check(after.zones.get("discard" if id == "R3-P03-06" else "exhaust", []).has(draft.payload.card_instance_id), prefix + "correct final card zone")
		match id:
			"R3-P03-05":
				_check(_stacks(after, selected, status) == stacks and _stacks(after, second, status) == mini(stacks, 5 if level else 3), prefix + "spread uses source and other target")
			"R3-P03-06":
				_check(_stacks(after, selected, status) == mini(20, stacks + (8 if level else 6)), prefix + "adds exact erosion with cap")
			"R3-P03-07":
				var absorbed := mini(stacks, int(current.state.tasks[0].shield))
				var remaining := maxi(0, int(current.state.tasks[0].work_remaining) - (stacks - absorbed))
				var selected_after := after.tasks.filter(func(task): return task.task_id == selected)
				_check(selected_after.is_empty() if remaining == 0 else (selected_after.size() == 1 and selected_after[0].work_remaining == remaining), prefix + "triggers exact erosion work")
				_check(_stacks(after, selected, status) == (0 if remaining == 0 else stacks), prefix + "no decay while alive; completed task statuses clear")
				_check(after.player.relax == current.state.player.relax + (3 if level else 0), prefix + "upgrade relax")
			"R3-P03-09":
				_check(_stacks(after, selected, status) == mini(20, 2 * stacks + (3 if level else 0)), prefix + "doubles erosion with upgrade and cap")
			"R3-P03-28":
				_check(_stacks(after, selected, status) == mini(3, stacks + 1), prefix + "extends timed status with cap")
				_check(after.player.relax == current.state.player.relax + (5 if level else 0), prefix + "upgrade relax")
		_check(current.state.resolution == null and _stacks(current.state, selected, status) == stacks, prefix + "successful apply also copies source")
	if id == "R3-P03-28":
		for timed in ["vulnerability", "brittle"]:
			var current := _begin(id, level)
			_add(current.state, current.state.tasks[0].task_id, timed, 1)
			_check(_engine.preview(current.state, _draft(current.state, id, [current.state.tasks[0].task_id])).data.can_submit, prefix + timed + " accepted")


func _test_multiple_requirements() -> void:
	var step := _begin("R3-P03-05", 0)
	var id: String = step.state.tasks[0].task_id
	_add(step.state, id, "erosion", 3)
	step.state.tasks = [step.state.tasks[0]]
	_rejected(step, "R3-P03-05", [id], "spread requires another task")
	_check(_candidates(_engine.preview(step.state, _draft(step.state, "R3-P03-05"))).is_empty(), "all requirements apply to every candidate")


func _test_actual_setup() -> void:
	for level in [0, 1]:
		var step := _begin("R3-P03-06", level)
		var target: String = step.state.tasks[1].task_id
		var seeded := _engine.apply(step.state, _draft(step.state, "R3-P03-02", [target]), step.rng_state)
		_check(seeded.ok, "actual circle card supplies erosion")
		if not seeded.ok:
			continue
		var played := _engine.apply(seeded.data.state, _draft(seeded.data.state, "R3-P03-06", [target]), seeded.data.rng_state)
		_check(played.ok and _stacks(played.data.state, target, "erosion") == (11 if level else 9), "circle then doubt succeeds with exact layers")
		var encoded := BattleCodec.encode(seeded.data.state)
		_check(encoded.ok, "seeded state encodes")
		if encoded.ok:
			var restored := BattleCodec.decode(encoded.data, _catalog)
			_check(restored.ok, "seeded state restores")
			if restored.ok:
				var replay := _engine.apply(restored.data, _draft(restored.data, "R3-P03-06", [target]), seeded.data.rng_state)
				_check(replay.ok and played.ok and replay.data.state.to_dictionary() == played.data.state.to_dictionary() and replay.data.rng_state == played.data.rng_state, "restored state resolves exactly the same command")


func _test_effect_conditions() -> void:
	var step := _begin("R3-P03-01", 0)
	var target: String = step.state.tasks[0].task_id
	var survived := _engine.apply(step.state, _draft(step.state, "R3-P03-01", [target]), step.rng_state)
	_check(survived.ok and _stacks(survived.data.state, target, "erosion") == 3, "effect condition still reads resolution target")
	step.state.tasks[0].work_remaining = 1
	var killed := _engine.apply(step.state, _draft(step.state, "R3-P03-01", [target]), step.rng_state)
	_check(killed.ok and _stacks(killed.data.state, target, "erosion") == 0, "effect condition does not poison completed target")


func _test_coop() -> void:
	for level in [0, 1]:
		for id: String in IDS:
			_test_coop_card(id, level)


func _test_coop_card(id: String, level: int) -> void:
	var seed_id := "R3-C-10" if id == "R3-P03-28" else "R3-P03-02"
	var inputs: Array[Dictionary] = [_input(seed_id, 0, "coop_conditions"), _input(id, level, "coop_conditions")]
	var begun := CoopBattle.begin(_catalog, inputs)
	_check(begun.ok, "cooperative setup")
	if not begun.ok:
		return
	var battle: CoopBattle = begun.data.battle
	var target: String = battle._shared.tasks[1].task_id
	var other: String = battle._shared.tasks[0].task_id
	var actor := battle._project(2)
	var card := _hand(actor, id)
	battle._capture(2, actor)
	var seed := battle._project(1)
	var seed_card := _hand(seed, seed_id)
	battle._capture(1, seed)
	var seeded := battle.submit(1, ActionDraft.new(&"play_card", {"card_instance_id": seed_card, "target_ids": [target]}))
	_check(seeded.ok, "teammate establishes shared erosion")
	if not seeded.ok:
		return
	battle = seeded.data.battle
	var draft := ActionDraft.new(&"play_card", {"card_instance_id": card, "target_ids": [target]})
	var before := battle._shared.duplicate(true)
	var rng := battle._rng_state.duplicate(true)
	_check(_candidates(battle.preview(2, ActionDraft.new(&"play_card", {"card_instance_id": card}))) == [target], "cooperative candidates use teammate status")
	_check(battle.preview(2, draft).data.can_submit, "cooperative preview accepts")
	var wrong := battle.submit(2, ActionDraft.new(&"play_card", {"card_instance_id": card, "target_ids": [other]}))
	_check(not wrong.ok and battle._shared == before and battle._rng_state == rng, "cooperative wrong-target rejection is atomic")
	var played := battle.submit(2, draft)
	var replay := battle._copy().submit(2, draft)
	_check(played.ok and replay.ok, "cooperative valid card and replay accept")
	if played.ok and replay.ok:
		if id == "R3-P03-06":
			_check(_stacks(played.data.battle._project(2), target, "erosion") == (11 if level else 9), "cooperative erosion result")
		_check(played.data.battle._shared == replay.data.battle._shared and played.data.battle._rng_state == replay.data.battle._rng_state, "cooperative replay is deterministic")


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
