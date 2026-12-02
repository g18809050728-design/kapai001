extends SceneTree


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() == 2 and args[0] == "--verify":
		quit(0 if _verify(args[1]) else 1)
		return
	if args.size() != 2:
		push_error("Expected plan and output paths")
		quit(1)
		return
	var plan: Variant = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if not plan is Array:
		push_error("Invalid seed plan")
		quit(1)
		return
	var generated: Array = []
	for account in plan:
		var result := _play_account(account)
		if not result.has("runs"):
			push_error(str(result))
			quit(1)
			return
		generated.append(result)
	var output := FileAccess.open(args[1], FileAccess.WRITE)
	if output == null:
		push_error("Cannot write generated playthroughs")
		quit(1)
		return
	output.store_string(SnapshotCodec.canonical_json(generated))
	output.close()
	quit(0)


func _verify(path: String) -> bool:
	var accounts: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not accounts is Array:
		push_error("Invalid generated playthroughs")
		return false
	var catalog := ContentDB.new("res://data/four_year")
	if not catalog.load(RelicPilot.ROSTER).ok:
		push_error("Cannot load current game catalog")
		return false
	var count := 0
	for account in accounts:
		for run in account.runs:
			var decoded := SnapshotCodec.decode_session(run.snapshot, catalog)
			if not decoded.ok:
				push_error("Unrestorable run %s: %s" % [str(account.key), str(decoded.error.to_dictionary())])
				return false
			count += 1
		if account.profile != null:
			var profile := SnapshotCodec.decode_document(account.profile, "profile")
			if not profile.ok or not ProfileMerge.validate(profile.data.payload).is_empty():
				push_error("Unrestorable profile: " + str(account.key))
				return false
	print("Verified %d game snapshots for %d accounts" % [count, accounts.size()])
	return true


func _play_account(account: Dictionary) -> Dictionary:
	var root := "user://seed-playthrough-%s-%s" % [OS.get_process_id(), str(account.key)]
	var store := SaveStore.new(root)
	var session := GameSession.new(store)
	var records: Array = []
	session.run_recorded.connect(func(kind: String, run: Dictionary, detail: Dictionary):
		records.append({"kind": kind, "run": run.duplicate(true), "detail": detail.duplicate(true)})
	)
	var runs: Array = []
	for index in account.runs:
		if not runs.is_empty():
			var closed := session.save_and_exit()
			if not closed.ok:
				return {"error": "could not close previous run", "key": account.key}
		var character: String = account.characters[index - 1]
		var request := StartRunRequest.new(character, &"normal", RelicPilot.ROSTER, str(int(account.seed) + int(index)))
		var started := session.start_run(request)
		if not started.accepted:
			return {"error": "could not start run", "key": account.key, "index": index,
				"details": started.error.to_dictionary() if started.error != null else {}}
		var run_id: String = session._state.run.run_id
		if index == 1 and account.runs.size() == 2:
			var abandoned := _action(session, &"abandon_run", {"confirmed": true})
			if not abandoned.accepted:
				return {"error": "could not abandon run", "key": account.key}
		else:
			var view := session.get_view()
			if view.run.reachable_node_ids.is_empty():
				return {"error": "no reachable node", "key": account.key}
			var entered := _action(session, &"enter_node", {"node_id": view.run.reachable_node_ids[0]})
			if not entered.accepted:
				return {"error": "could not enter node", "key": account.key}
			var turn_limit := 40 if bool(account.complete_first_battle) else int(account.turns)
			for turn in range(turn_limit):
				if not _resolve_choices(session):
					return {"error": "could not resolve battle choice", "key": account.key}
				if session._state.battle == null:
					break
				_play_hand(session)
				if not _resolve_choices(session):
					return {"error": "could not resolve card choice", "key": account.key}
				if session._state.battle == null:
					break
				var ended := _action(session, &"end_turn", {"retained_card_ids": []})
				if not ended.accepted:
					return {"error": "could not end turn", "key": account.key, "turn": turn}
			if not _resolve_choices(session):
				return {"error": "could not resolve final choice", "key": account.key}
			if bool(account.complete_first_battle) and session._state.battle != null:
				return {"error": "first battle did not complete", "key": account.key,
					"round": session._state.battle.round_index,
					"choice": str(session._state.pending_choice.kind) if session._state.pending_choice != null else "",
					"phase": str(session._state.battle.phase)}
		var saved := session.save_current()
		if not saved.ok:
			return {"error": "could not save run", "key": account.key}
		var snapshot := session.cloud_snapshot("current_run")
		if not snapshot.ok:
			return {"error": "missing run snapshot", "key": account.key}
		var detail: Dictionary = session._record_snapshot(session._state.run, "", session._state.battle)
		for record in records:
			if record.kind == "finish" and record.run.run_id == run_id:
				detail = record.detail.detail
				break
		runs.append({"run_id": run_id, "character_id": character,
			"result": session._state.terminal_summary.to_dictionary() if session._state.terminal_summary != null else null,
			"snapshot": snapshot.data, "detail": detail})
	var profile := session.cloud_snapshot("profile")
	var output := {"key": account.key, "runs": runs, "records": records,
		"profile": profile.data if profile.ok else null}
	session.free()
	return output


func _action(session: GameSession, kind: StringName, payload: Dictionary) -> ActionResult:
	var view := session.get_view()
	return session.submit(CommandContext.new(str(view.run_id), view.revision), GameAction.new(kind, payload))


func _play_hand(session: GameSession) -> void:
	for attempt in range(2):
		if session._state.battle == null or session._state.pending_choice != null:
			return
		var view := session.get_view()
		var played := false
		for card in view.battle.hand:
			if card.definition_id not in ["R3-C-01", "R3-C-02"]:
				continue
			var target_ids := []
			if not view.battle.tasks.is_empty():
				target_ids = [view.battle.tasks[0].task_id]
			for targets in [target_ids, []]:
				var action := _action(session, &"play_card", {"card_instance_id": card.card_id,
					"target_ids": targets})
				if action.accepted:
					played = true
					break
			if played:
				break
		if not played:
			return


func _resolve_choices(session: GameSession) -> bool:
	for guard in range(8):
		var choice: ChoiceRequest = session._state.pending_choice
		if choice == null:
			return true
		var selected: Array = []
		for index in range(choice.min_count):
			if index >= choice.candidates.size():
				return false
			selected.append(choice.candidates[index].id)
		var confirmed := _action(session, &"confirm_choice",
			{"choice_id": choice.choice_id, "selected_ids": selected})
		if not confirmed.accepted:
			return false
	return session._state.pending_choice == null
