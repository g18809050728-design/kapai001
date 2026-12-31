extends SceneTree

const OUT := "res://artifacts/verification/waiting-targets-20261212/"
var catalog: ContentDB
var engine: BattleEngine
var failures: Array[String] = []
var checks := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var loaded := GameSession.load_production_content()
	_check(loaded.ok, "production catalog loads")
	if not loaded.ok:
		quit(1)
		return
	catalog = loaded.data
	engine = BattleEngine.new(catalog)
	for character in ["P01", "P02", "P03", "P04"]:
		for level in [0, 1]:
			var spawned := _spawn(character, level)
			if spawned == null:
				continue
			_verify_rules(spawned, character + "/" + str(level))
			if character == "P04" and level == 0 and not "--rules-only" in OS.get_cmdline_user_args():
				await _verify_ui(spawned)
	for frame in 6: await process_frame
	await create_timer(.1).timeout
	for failure in failures:
		push_error(failure)
	print("WAITING_TARGETS checks=%d failures=%d" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)


func _spawn(character: String, level: int) -> BattleStep:
	var cards: Array[Dictionary] = []
	for index in 15:
		var definition: String = "R3-C-01" if index < 12 else ["R3-C-12", "R3-P04-01", "R3-P01-02"][index - 12]
		cards.append({"card_id": "origin_%d" % index, "definition_id": definition, "upgrade_level": level if index < 12 else 0})
	var begun := engine.begin({"battle_id": "waiting_" + character, "node_id": "waiting_node", "encounter_id": "N23",
		"character_id": character, "difficulty": "normal", "vitality": 72, "max_vitality": 72,
		"cards": cards, "relics": [], "power_percent": 75,
		"rng_state": RandomSource.new("waiting-20261212").export_state().to_dictionary()})
	_check(begun.ok, character + " N23 begins")
	if not begun.ok:
		print("BEGIN_ERROR ", begun.error.to_dictionary())
		return null
	var step: BattleStep = begun.data
	for command in 40:
		if step.state.tasks.size() == 2 and step.state.tasks.all(func(task): return task.definition_id == "N22"):
			_check(step.state.phase == "player_action" and step.state.player.focus > 0, character + " real kill summons two N22 with focus left")
			return step
		var card := _card(step.state, "R3-C-01", true)
		var quote := engine.preview(step.state, _play(card, [str(step.state.tasks[0].task_id)])) if not card.is_empty() else null
		var draft := _play(card, [str(step.state.tasks[0].task_id)]) if quote != null and quote.ok and quote.data.can_submit and step.state.player.focus > 1 else ActionDraft.new(&"end_turn")
		var applied := engine.apply(step.state, draft, step.rng_state)
		_check(applied.ok, character + " natural attack/end-turn applies")
		if not applied.ok:
			return null
		step = applied.data
	_check(false, character + " N23 reaches real deathrattle")
	return null


func _verify_rules(step: BattleStep, label: String) -> void:
	var state := step.state
	var card := _card(state, "R3-C-01", true)
	if card.is_empty():
		card = _bring(state, "R3-C-01")
	if state.character_id == "P02":
		var same_name := engine.preview(state, _play(card, [str(state.tasks[0].task_id)]))
		_check(same_name.ok and same_name.data.blocking_errors.any(func(error): return error.message_key == "error.play.paper_name_used_turn"), label + " used paper name remains blocked")
		card = _bring(state, "R3-P01-02")
	var targets: Array = state.tasks.map(func(task): return str(task.task_id))
	_check(state.tasks.all(func(task): return task.eligible_round == state.round_index + 1), label + " new monsters wait until next round")
	var original := SnapshotCodec.canonical_json(state.to_dictionary())
	var rng := step.rng_state.duplicate(true)
	var unselected := engine.preview(state, _play(card))
	var candidate_ids: Array = []
	if unselected.ok:
		for selection in unselected.data.required_selections:
			for candidate in selection.candidates:
				candidate_ids.append(str(candidate.id))
	_check(candidate_ids == targets, label + " both waiting N22 are legal attack candidates")
	for target in targets:
		var quote := engine.preview(state, _play(card, [target]))
		_check(quote.ok and quote.data.can_submit, label + " selected waiting target can submit")
	_check(SnapshotCodec.canonical_json(state.to_dictionary()) == original and step.rng_state == rng, label + " all previews preserve state and RNG")
	var encoded := BattleCodec.encode(state)
	_check(encoded.ok, label + " legal next-round monsters encode")
	if encoded.ok:
		var decoded := BattleCodec.decode(encoded.data, catalog)
		if not decoded.ok: print("DECODE_ERROR ", decoded.error.to_dictionary())
		_check(decoded.ok and decoded.data.to_dictionary() == state.to_dictionary(), label + " waiting monsters survive save/continue without changes")
		if decoded.ok:
			var resumed := engine.apply(decoded.data, _play(card, [targets[0]]), rng)
			_check(resumed.ok, label + " resumed waiting monster can be attacked")
	var invalid := state.copy()
	invalid.tasks[0].eligible_round = state.round_index + 2
	_check(not BattleCodec.encode(invalid).ok, label + " impossible future round still rejected")
	var bad := engine.apply(state, _play(card, ["departed_N23"]), rng)
	_check(not bad.ok and SnapshotCodec.canonical_json(state.to_dictionary()) == original and step.rng_state == rng, label + " stale target rejects atomically")
	var attack := engine.apply(state, _play(card, [targets[0]]), rng)
	_check(attack.ok, label + " real waiting-target attack succeeds")
	if attack.ok:
		_check(attack.data.state.tasks[0].work_remaining < state.tasks[0].work_remaining and attack.data.state.player.focus == state.player.focus - 1, label + " real attack applies completion and pays once")
		_check(attack.data.state.tasks[0].eligible_round == state.tasks[0].eligible_round and attack.data.state.round_index == state.round_index, label + " attack does not wake enemy early")
	var area_state := state.copy()
	var area_card := _bring(area_state, "R3-C-12")
	var area := engine.apply(area_state, _play(area_card), rng)
	_check(area.ok, label + " area card plays")
	if area.ok:
		for index in 2:
			_check(area.data.state.tasks[index].work_remaining < area_state.tasks[index].work_remaining, label + " area hits each waiting enemy")
	# A live waiting taunt remains in the target restriction, even with an awake neighbour.
	var taunt_state := state.copy()
	taunt_state.tasks[1].definition_id = "N13"
	taunt_state.tasks[1].eligible_round = state.round_index
	var blocked := engine.preview(taunt_state, _play(card, [targets[1]]))
	_check(blocked.ok and not blocked.data.can_submit, label + " waiting taunt protects an awake neighbour")
	var ended := engine.apply(state, ActionDraft.new(&"end_turn"), rng)
	_check(ended.ok, label + " end turn works while both enemies wait")
	if ended.ok:
		_check(ended.data.state.player.vitality == state.player.vitality and ended.data.state.round_index == state.round_index + 1, label + " waiting enemies deal no pressure in birth round")
		var next := engine.apply(ended.data.state, ActionDraft.new(&"end_turn"), ended.data.rng_state)
		_check(next.ok and next.data.state.player.vitality < ended.data.state.player.vitality, label + " enemy pressure resumes from the next round")
	if label == "P04/0":
		var forged := state.copy()
		var extra_events: Array[RuleEvent] = []
		var injected := engine._summon_tasks(forged, targets[0], {"task": "N13", "count": 1}, extra_events, false)
		var forged_record := BattleCodec.encode(forged)
		_check(injected.ok and forged_record.ok and not BattleCodec.decode(forged_record.data, catalog).ok, label + " unrelated task still fails encounter validation")
		var partner_state := state.copy()
		var partner_card := _bring(partner_state, "R3-P04-01")
		var partner := engine.apply(partner_state, _play(partner_card), rng)
		_check(partner.ok, label + " learning partner summons")
		if partner.ok:
			var partnered := engine.apply(partner.data.state, ActionDraft.new(&"end_turn"), partner.data.rng_state)
			_check(partnered.ok and partnered.data.state.tasks[0].work_remaining < partner.data.state.tasks[0].work_remaining, label + " partner can cooperate against a waiting target")


func _verify_ui(step: BattleStep) -> void:
	var session := GameSession.new(SaveStore.new("user://waiting-ui-%d" % Time.get_ticks_usec()))
	for dims in [Vector2i(1280, 800), Vector2i(844, 390), Vector2i(568, 320)]:
		root.size = dims
		UiStyle.web_touch = dims.x < 900
		var state := step.state.copy()
		var card_id := _bring(state, "R3-C-01")
		var screen := BattleScreen.new()
		screen.theme = UiStyle.make_theme()
		screen.animation_enabled = false
		root.add_child(screen)
		screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		var submitted: Array = []
		screen.preview_callback = func(draft: Dictionary):
			var quote := engine.preview(state, ActionDraft.new(StringName(draft.type), draft.payload))
			return quote.data if quote.ok else null
		screen.action_requested.connect(func(draft: Dictionary): submitted.append(draft))
		var view := session._battle_view(state, catalog, engine)
		view.character_id = "P04"
		view.revision = 20
		screen.render(view)
		for frame in 6: await process_frame
		_check(screen.view.tasks.all(func(task): return task.intent_waiting), str(dims) + " UI keeps both enemies waiting")
		var card: BattleCard = screen._buttons["card:" + card_id]
		_check(not card.disabled, str(dims) + " attack card is enabled after summon")
		if UiStyle.web_touch:
			screen._touch_hand.scroll_horizontal = roundi(card.position.x)
			for frame in 3: await process_frame
			var source := screen._visible_card_rect(card).get_center()
			var target := screen._visible_card_rect(screen._buttons["task:" + str(state.tasks[0].task_id)]).get_center()
			_touch(source, true)
			var motion := InputEventScreenDrag.new()
			motion.position = target
			Input.parse_input_event(motion)
			Input.flush_buffered_events()
			for frame in 3: await process_frame
			_check(screen._dragging and screen._aim.valid_target, str(dims) + " touch drag aims at waiting N22")
			if "--capture" in OS.get_cmdline_user_args(): root.get_texture().get_image().save_png(OUT + "waiting-aim-%dx%d.png" % [dims.x, dims.y])
			_touch(target, false)
		else:
			screen.press("card:" + card_id)
			_check(not screen._buttons["task:" + str(state.tasks[0].task_id)].disabled, "desktop can select waiting N22")
			screen.press("task:" + str(state.tasks[0].task_id))
		for frame in 3: await process_frame
		_check(submitted.size() == 1, str(dims) + " UI submits attack exactly once")
		if submitted.size() == 1:
			var applied := engine.apply(state, ActionDraft.new(&"play_card", submitted[0].payload), step.rng_state)
			_check(applied.ok, str(dims) + " UI attack is accepted by the real engine")
		screen.free()
		await process_frame
	UiStyle.web_touch = false


func _touch(point: Vector2, down: bool) -> void:
	var event := InputEventScreenTouch.new()
	event.position = point
	event.pressed = down
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func _card(state: BattleState, definition: String, only_hand := false) -> String:
	for id in state.zones.hand if only_hand else state.card_by_id.keys():
		if state.card_by_id[id].definition_id == definition:
			return str(id)
	return ""


func _bring(state: BattleState, definition: String) -> String:
	var id := _card(state, definition)
	for zone in ["draw", "discard", "exhaust"]: state.zones[zone].erase(id)
	if not state.zones.hand.has(id): state.zones.hand.append(id)
	return id


func _play(card: String, targets: Array = []) -> ActionDraft:
	return ActionDraft.new(&"play_card", {"card_instance_id": card, "target_ids": targets})


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)
