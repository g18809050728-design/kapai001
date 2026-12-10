extends SceneTree

var _catalog: ContentDB
var _failures: Array[String] = []
var _checks := 0
var _command_trace: Array[Dictionary] = []


func _initialize() -> void:
	_test.call_deferred()


func _test() -> void:
	var loaded := GameSession.load_production_content()
	if not loaded.ok:
		push_error(JSON.stringify(loaded.error.to_dictionary()))
		quit(1)
		return
	_catalog = loaded.data
	_test_end_action_v2()
	_test_two_seats()
	_test_choices()
	_test_retirement()
	_test_random_targets()
	_test_area_pressure()
	_test_roles_and_bosses()
	_test_replay()
	for failure in _failures:
		push_error(failure)
	print("COOP_TEST_COMMANDS=", JSON.stringify(_command_trace))
	print("Coop G3 battle: %d checks, %d failures" % [_checks, _failures.size()])
	quit(0 if _failures.is_empty() and _checks > 0 else 1)


func _test_end_action_v2() -> void:
	for count in [2, 3, 4]:
		var battle := _open("FY_B1", ["P01", "P02", "P03", "P04"].slice(0, count), ["R3-C-01", "R3-C-01", "R3-C-01", "R3-C-01"].slice(0, count))
		battle._end_action_version = 2
		var original := battle._rng_state.duplicate(true)
		var hand: String = battle.view(1).personal.hand[0].card_id
		battle._seats[0].retained_card_ids = [hand]
		battle = _submit(battle, 1, ActionDraft.new(&"end_turn"))
		_check(battle.view(1).can_cancel_end and battle._ended[1].has(hand), "ended seat exposes cancel and frozen retention")
		var other := battle._seats[1].duplicate(true)
		battle = _submit(battle, 1, ActionDraft.new(&"cancel_end_turn"))
		_check(not battle._ended.has(1) and battle._rng_state == original and battle._seats[1] == other, "cancel clears only its lock and retention without RNG or teammate mutation")
		_check(not battle.submit(1, ActionDraft.new(&"cancel_end_turn")).ok, "second cancellation is rejected")
		_check(not battle.submit(2, ActionDraft.new(&"cancel_end_turn")).ok, "cannot cancel another seat")
		_check(not battle.submit(1, ActionDraft.new(&"end_turn", {"retained_card_ids": ["expired"]})).ok, "retention is revalidated after cancel")
		for seat in range(1, count):
			battle = _submit(battle, seat, ActionDraft.new(&"end_turn"))
		var unchanged := battle._shared.duplicate(true)
		var ended := battle._ended.duplicate(true)
		var missing := battle.submit(count, ActionDraft.new(&"end_turn"))
		_check(not missing.ok and missing.error.code == &"ROUND_END_CONFIRMATION_REQUIRED", "last seat always requires explicit confirmation")
		_check(battle._shared == unchanged and battle._ended == ended and battle._rng_state == original, "missing confirmation is entirely atomic")
		_check(battle.view(count).last_to_end, "last live seat is identified from authoritative state")
		# The cancellation wins this ordering; the following confirmed end is now an ordinary lock.
		battle = _submit(battle, 1, ActionDraft.new(&"cancel_end_turn"))
		battle = _submit(battle, count, ActionDraft.new(&"end_turn", {"confirm_round_end": true}))
		_check(battle.view(1).round_index == 1, "a confirmation cannot bypass a preceding cancellation")
		var finished := battle.submit(1, ActionDraft.new(&"end_turn", {"confirm_round_end": true}))
		_check(finished.ok, "last seat confirms after competing cancel")
		if finished.ok:
			battle = finished.data.battle
			_check(battle.view(1).round_index == 2 and _event_count(finished.data.events, &"ddl_ticked") == 1, "round and DDL advance exactly once")
			_check(not battle.submit(count, ActionDraft.new(&"cancel_end_turn")).ok, "a committed round cannot be cancelled")
	var legacy := _open("FY_B1", ["P01", "P04"], ["R3-C-01", "R3-C-01"])
	legacy = _end_round(legacy, 2)
	_check(legacy.view(1).round_index == 2 and not legacy.view(1).can_cancel_end, "legacy battles retain their original automatic round settlement")


func _test_two_seats() -> void:
	var battle := _open("FY_B1", ["P01", "P04"], ["R3-C-01", "R3-C-01"])
	if battle == null:
		return
	var target: String = battle.view(1).tasks[0].task_id
	var card1: String = battle.view(1).personal.hand[0].card_id
	var card2: String = battle.view(2).personal.hand[0].card_id
	_check(card1 != card2, "card instances are unique across seats")
	_check(battle.view(1).tasks == battle.view(2).tasks, "players see same tasks and intent targets")
	var unchanged := battle.view(2)
	var rng_before := battle._rng_state.duplicate(true)
	var forged := battle.submit(2, _play(card1, [target]))
	_check(not forged.ok and battle.view(2) == unchanged and battle._rng_state == rng_before, "cross-seat card rejected atomically")
	var original_work: int = battle.view(1).tasks[0].work_remaining
	battle = _submit(battle, 1, _play(card1, [target]))
	_check(battle.view(2).tasks[0].work_remaining < original_work, "first seat affects shared work")
	_check(battle.view(2).personal.player.focus == 3, "payments remain on the actor")
	for seat in [1, 2, 1, 2, 1]:
		if battle.view(seat).tasks[0].task_id != target:
			break
		battle = _submit(battle, seat, _play(battle.view(seat).personal.hand[0].card_id, [target]))
	_check(battle.view(2).tasks[0].task_id != target, "first stage replaced by fresh task instance")
	unchanged = battle.view(2)
	rng_before = battle._rng_state.duplicate(true)
	var stale := battle.submit(2, _play(unchanged.personal.hand[0].card_id, [target]))
	_check(not stale.ok and battle.view(2) == unchanged and battle._rng_state == rng_before, "past phase target rejected without payment")
	var ddl: int = battle.view(1).ddl
	battle = _submit(battle, 1, ActionDraft.new(&"end_turn"))
	_check(battle.view(1).ddl == ddl and battle.view(2).round_index == 1, "first lock leaves enemy and DDL waiting")
	_check(not battle.submit(1, ActionDraft.new(&"end_turn")).ok, "cannot lock same seat twice")
	var last := battle.submit(2, ActionDraft.new(&"end_turn"))
	_check(last.ok, "last seat submits next round")
	if not last.ok:
		return
	battle = last.data.battle
	_check(battle.view(1).ddl == ddl - 1 and battle.view(2).round_index == 2, "one shared DDL tick")
	_check(_event_count(last.data.events, &"ddl_ticked") == 1, "single DDL event")
	_check(_event_count(last.data.events, &"enemy_skill") == 1, "single enemy intent executed")
	_check(not battle.view(1).team[0].ended and not battle.view(2).team[1].ended, "new round unlocks seats")


func _test_choices() -> void:
	var battle := _open("N01", ["P01", "P04"], ["R3-P01-01", "R3-C-01"])
	if battle == null:
		return
	battle = _submit(battle, 1, _play(battle.view(1).personal.hand[0].card_id))
	var view := battle.view(1)
	var choice = view.personal.choice
	_check(choice is Dictionary, "choice is pending for its actor")
	_check(battle.view(2).personal.choice == null and battle.view(2).pending_seat_no == 1, "teammate sees waiting only")
	if not choice is Dictionary:
		return
	var confirm := ActionDraft.new(&"confirm_choice", {"choice_id": choice.choice_id, "selected_ids": [choice.candidates[0].id]})
	_check(not battle.submit(2, confirm).ok, "non-owner cannot confirm the choice")
	_check(not battle.submit(2, ActionDraft.new(&"end_turn")).ok, "choice blocks other actions")
	battle = _submit(battle, 1, confirm)
	_check(battle.view(1).personal.choice == null and battle.view(2).pending_seat_no == 0, "owner confirmation continues shared action")


func _test_retirement() -> void:
	var battle := _open("N01", ["P01", "P04"], ["R3-C-01", "R3-C-01"], [3, 60])
	if battle == null:
		return
	var work: Dictionary = battle.view(1).tasks[0]
	battle = _submit(battle, 1, _play(battle.view(1).personal.hand[0].card_id, [work.task_id]))
	battle = _end_round(battle, 2)
	_check(battle.view(2).team[0].retired and battle.view(2).outcome.is_empty(), "one retirement does not lose the battle")
	_check(battle.view(2).tasks[0].target_seat_no == 2, "intent retargets the surviving seat")
	_check(not battle.submit(1, ActionDraft.new(&"end_turn")).ok, "retired seat cannot take actions")
	for i in 3:
		battle = _submit(battle, 2, _play(battle.view(2).personal.hand[0].card_id, [work.task_id]))
	_check(battle.view(2).outcome.get("result") == "won", "survivor clears shared tasks")
	_check(battle.result_for_seat(1).remaining_vitality == 1, "retired player returns at one vitality on victory")


func _test_random_targets() -> void:
	var roles := ["P01", "P02", "P03", "P04"]
	var cards := ["R3-C-01", "R3-C-01", "R3-C-01", "R3-C-01"]
	for count in range(2, 5):
		var recipients := {}
		for seed in range(8):
			var battle := _open("N01", roles.slice(0, count), cards.slice(0, count), [], str(seed))
			if battle == null:
				return
			var task: Dictionary = battle.view(1).tasks[0]
			var seat := int(task.target_seat_no)
			recipients[seat] = true
			var before := battle._rng_state.duplicate(true)
			var events: Array[RuleEvent] = []
			battle._refresh_targets(events)
			_check(events.is_empty() and before == battle._rng_state, "a live target stays locked without a reroll")
			battle._seats[seat - 1].player.vitality = 0
			battle._refresh_targets(events)
			var next := int(battle.view(1).tasks[0].target_seat_no)
			_check(next != seat and next >= 1 and next <= count, "a retired target is replaced by a living seat")
		_check(recipients.size() > 1, "seeded random targeting reaches different players with %d seats" % count)


func _test_area_pressure() -> void:
	var battle := _open("N19", ["P01", "P04"], ["R3-C-01", "R3-C-01"], [2, 2])
	if battle == null:
		return
	battle = _end_round(battle, 2)
	battle = _end_round(battle, 2)
	var view := battle.view(1)
	_check(view.team[0].retired and view.team[1].retired, "one area pressure segment affects both seats")
	_check(view.outcome.get("result") == "lost" and view.outcome.get("reason") == "vitality_depleted", "team defeat takes priority")
	var self_destruct := _open("N37", ["P01", "P04"], ["R3-C-01", "R3-C-01"], [8, 8])
	if self_destruct != null:
		self_destruct = _end_round(self_destruct, 2)
		self_destruct = _end_round(self_destruct, 2)
		_check(self_destruct.view(2).outcome.get("reason") == "vitality_depleted", "lethal area hit takes priority over same intent self-destruct")


func _test_roles_and_bosses() -> void:
	for size in [3, 4]:
		var battle := _open("N01", ["P01", "P02", "P03", "P04"].slice(0, size), ["R3-C-01", "R3-P02-01", "R3-P03-01", "R3-P04-01"].slice(0, size))
		if battle == null:
			continue
		var target: String = battle.view(2).tasks[0].task_id
		for seat in range(1, size + 1):
			var targets := [target] if seat in [1, 3] else []
			battle = _submit(battle, seat, _play(battle.view(seat).personal.hand[0].card_id, targets))
		_check(bool(battle.view(2).personal.character_state.get("paper", {}).get("open", false)), "P02 starts a personal paper")
		_check(not bool(battle.view(1).personal.character_state.get("paper", {}).get("open", false)), "P02 paper does not leak to P01")
		if size == 4:
			_check(battle.view(4).personal.units.size() == 1 and battle.view(1).personal.units.is_empty(), "P04 owns their partner")
			_check(battle.view(4).personal.character_state.synergy == 1, "P04 cooperation triggers the personal passive")
		var before: int = battle.view(1).tasks[0].work_remaining
		battle = _end_round(battle, size)
		var after: int = battle.view(2).tasks[0].work_remaining
		_check(before - after == (5 if size == 4 else 3), "one erosion tick plus P04 partner when present")
		_check(battle.view(1).round_index == 2, "%d seats advance one full round" % size)
	for encounter in [
		"FY_B1", "FY_B2", "FY_B3", "FY_B4",
		"FY_ROUTE_job", "FY_ROUTE_exam", "FY_ROUTE_research", "FY_ROUTE_abroad",
		"FY_FINAL_job", "FY_FINAL_exam", "FY_FINAL_research", "FY_FINAL_abroad", "FY_FINAL_deferred",
	]:
		var battle := _open(encounter, ["P01", "P02", "P03", "P04"], ["R3-C-01", "R3-C-01", "R3-C-01", "R3-C-01"])
		if battle != null:
			battle = _play_boss(battle)
			_check(battle.view(1).outcome.get("result") == "won", encounter + " defeated through shared actions")
			_command_trace.append({"encounter": encounter, "terminal": battle.view(1).outcome, "round": battle.view(1).round_index, "rng": battle._rng_state})


func _play_boss(battle: CoopBattle) -> CoopBattle:
	for round_index in 11:
		for seat in range(1, 5):
			while battle.view(seat).outcome.is_empty() and not battle.view(seat).team[seat - 1].retired:
				var view := battle.view(seat)
				if view.personal.hand.is_empty():
					break
				var accepted := false
				for task: Dictionary in view.tasks:
					var draft := _play(view.personal.hand[0].card_id, [task.task_id])
					var quote := battle.preview(seat, draft)
					if quote.ok and quote.data.can_submit:
						var next := _submit(battle, seat, draft)
						accepted = next != battle
						battle = next
						break
				if not accepted:
					break
			if not battle.view(seat).outcome.is_empty():
				return battle
			if not battle.view(seat).team[seat - 1].retired:
				battle = _submit(battle, seat, ActionDraft.new(&"end_turn"))
		if not battle.view(1).outcome.is_empty():
			return battle
	return battle


func _test_replay() -> void:
	var left := _open("N01", ["P01", "P04"], ["R3-C-01", "R3-C-01"])
	var right := _open("N01", ["P01", "P04"], ["R3-C-01", "R3-C-01"])
	if left == null or right == null:
		return
	for round_index in 2:
		left = _end_round(left, 2)
		right = _end_round(right, 2)
	_check(left._shared == right._shared and left._seats == right._seats and left._rng_state == right._rng_state, "same inputs reproduce shared board, both seats and all four RNG streams")


func _open(encounter: String, roles: Array, card_ids: Array, vitality: Array = [], seed: String = "42") -> CoopBattle:
	var inputs: Array[Dictionary] = []
	for i in roles.size():
		var cards: Array[Dictionary] = []
		for card_index in 12:
			cards.append({"card_id": "s%d_c%d" % [i, card_index], "definition_id": card_ids[i], "upgrade_level": 0})
		inputs.append({
			"battle_id": "coop_fixture", "encounter_id": encounter, "character_id": roles[i],
			"vitality": 72 if vitality.is_empty() else vitality[i], "max_vitality": 72,
			"cards": cards, "relics": [], "rng_state": RandomSource.new(seed).export_state().to_dictionary(),
		})
	_command_trace.append({"encounter": encounter, "roles": roles, "seed": seed, "vitality": vitality, "card_ids": card_ids})
	var result := CoopBattle.begin(_catalog, inputs)
	_check(result.ok, "begin %s with %d seats%s" % [encounter, roles.size(), "" if result.ok else JSON.stringify(result.error.to_dictionary())])
	return result.data.battle if result.ok else null


func _play(card_id: String, targets: Array = []) -> ActionDraft:
	return ActionDraft.new(&"play_card", {"card_instance_id": card_id, "target_ids": targets})


func _end_round(battle: CoopBattle, seats: int) -> CoopBattle:
	for seat in range(1, seats + 1):
		battle = _submit(battle, seat, ActionDraft.new(&"end_turn"))
	return battle


func _submit(battle: CoopBattle, seat: int, draft: ActionDraft) -> CoopBattle:
	var result := battle.submit(seat, draft)
	_command_trace.append({"seat": seat, "action": draft.type, "payload": draft.payload, "accepted": result.ok})
	_check(result.ok, "seat %d %s%s" % [seat, draft.type, "" if result.ok else JSON.stringify(result.error.to_dictionary())])
	return result.data.battle if result.ok else battle


func _event_count(events: Array[RuleEvent], type: StringName) -> int:
	return events.filter(func(event): return event.type == type).size()


func _check(condition: bool, description: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(description)
