extends SceneTree

const Fixtures = preload("res://tests/suites/test_ui_shell_pages.gd")
var failures: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty() or args[0] not in ["before", "after"]:
		push_error("Usage: -- before|after [screenshot-directory]")
		quit(2)
		return
	var fixed := args[0] == "after"
	root.size = Vector2i(1280, 800)
	var session := GameSession.new(SaveStore.new("user://ops-repro-%s" % Time.get_ticks_usec()))
	var shell := Fixtures.new().attach_shell(session)
	var started := session.start_run(StartRunRequest.new("P01", &"normal", "campus_four_year", "0"))
	shell.show_screen("")
	if not started.accepted or not Fixtures.new().enter_node(shell, str(session.get_view().run.reachable_node_ids[0])):
		push_error("Could not enter the seed 0 encounter")
		quit(2)
		return
	await _frames()
	_check(str(session.get_view().battle.encounter_id) == "NR2", "Use the NR2 route encounter")
	if not shell.press("battle:end_turn"):
		push_error("Could not submit the first End Turn")
		quit(2)
		return
	await create_timer(5).timeout
	var battle := shell.page as BattleScreen
	var attendance := _card(battle, "X03")
	var target := _card(battle, "R3-C-01")
	if attendance == null or target == null:
		push_error("N26 did not hand out X03 or the expected target card is missing")
		quit(2)
		return
	var summary := str(CardDisplayModel.from_card(attendance.card_data).get("summary", ""))
	var detail := str(battle._card_hover_target(attendance).detail)
	_check(attendance.disabled and summary.contains("无法主动打出") == fixed and detail.contains("没有可执行效果") == fixed,
		"TC-06 X03 displays the expected before/after contents and stays unplayable")
	print("TC-06 ", JSON.stringify({"card": "X03", "summary": summary, "detail": detail, "disabled": attendance.disabled}))
	var notice_before := battle._feedback_label.text
	var source := target.get_global_transform_with_canvas() * Vector2(78, 80)
	_pointer(source, false)
	_click(source, true)
	_pointer(Vector2(610, 290), true)
	await _frames()
	var dragged := battle._dragging
	_pointer(Vector2(630, 705), true)
	_click(Vector2(630, 705), false)
	_pointer(Vector2(8, 8), false)
	await _frames()
	var notice_after := battle._feedback_label.text
	_check(dragged and not notice_before.is_empty() and battle._feedback_label.visible == fixed
		and (notice_after == notice_before if fixed else notice_after.is_empty()), "TC-03 drag back cancels with the expected notice")
	print("TC-03 ", JSON.stringify({"dragged": dragged, "before_drag": notice_before, "after_drag": notice_after,
		"visible_after": battle._feedback_label.visible}))
	_capture(args, "settlement")

	var animator := BattleEventAnimator.new()
	var finish := {"type": "battle_finished", "data": {"result": "won"}}
	var event_example := {"type": "status_changed", "data": {}}
	var toast := animator._describe(finish)
	var event_title := UiReferenceOverlay.event_text(event_example)
	_key(KEY_L)
	await _frames()
	var visible_rows := 0
	if is_instance_valid(battle._reference):
		for child in battle._reference._log_list.get_children():
			visible_rows += int(child.has_meta("event_key"))
	_check((toast == "战斗胜利") == fixed and (event_title == "状态变化") == fixed and visible_rows > 1,
		"TC-04 verify localized text and existing history on both builds")
	print("TC-04 ", JSON.stringify({"toast": toast, "status_row": event_title, "rendered_history_rows": visible_rows}))
	_capture(args, "history")
	_key(KEY_ESCAPE)
	await _frames()

	var samples: Array[int] = []
	var stage := battle._stage.get_instance_id()
	var toolbar := battle._toolbar.get_instance_id()
	var card_id := str(_card(battle, "R3-C-01").card_data.card_id)
	for index in 20:
		var begin := Time.get_ticks_usec()
		battle._on_card_pressed(card_id)
		battle._cancel_selection()
		samples.append(Time.get_ticks_usec() - begin)
		await process_frame
	samples.sort()
	var preserved := stage == battle._stage.get_instance_id() and toolbar == battle._toolbar.get_instance_id()
	_check(preserved == fixed, "TC-05 stage and toolbar are reused only after the selection fix")
	print("TC-05 ", JSON.stringify({"pairs": samples.size(), "min_us": samples.front(), "median_us": samples[10],
		"max_us": samples.back(), "stage_and_toolbar_preserved": preserved}))
	attendance = _card(battle, "X03")
	_pointer(attendance.get_global_transform_with_canvas() * Vector2(67, 76), false)
	await create_timer(1).timeout
	_capture(args, "attendance")
	print("RESULT ", JSON.stringify({"phase": args[0], "failures": failures}))
	quit(0 if failures.is_empty() else 1)


func _card(battle: BattleScreen, definition_id: String) -> BattleCard:
	for card in battle._hand_cards:
		if card.card_data.definition_id == definition_id:
			return card
	return null


func _frames() -> void:
	for index in 8:
		await process_frame


func _pointer(point: Vector2, held: bool) -> void:
	var event := InputEventMouseMotion.new()
	event.position = point
	event.global_position = point
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
	root.push_input(event)


func _click(point: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = point
	event.global_position = point
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	root.push_input(event)


func _key(code: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	root.push_input(event)


func _capture(args: PackedStringArray, name: String) -> void:
	if args.size() > 1:
		root.get_texture().get_image().save_png(args[1].path_join(args[0] + "-" + name + ".png"))


func _check(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)
