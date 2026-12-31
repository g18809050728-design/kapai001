extends SceneTree

const Fixtures = preload("res://tests/suites/test_ui_shell_pages.gd")
const EVIDENCE := "res://artifacts/verification/solo-touch-drag-20261212/"
var checks := 0
var failures: Array[String] = []
var shell: GameShell
var fixtures := Fixtures.new()


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	UiStyle.web_touch = true
	node_added.connect(MobileScroll.prepare_node)
	for viewport in ([Vector2i(568, 320)] if "--quick" in OS.get_cmdline_user_args() else [Vector2i(568, 320), Vector2i(740, 278), Vector2i(844, 390)]):
		for percent in ([100] if "--quick" in OS.get_cmdline_user_args() else [100, 125, 150]):
			root.size = viewport
			await _start("P01", "campus_mvp", "0", percent)
			await _verify_gestures("%dx%d-%d" % [viewport.x, viewport.y, percent])
			shell.free()
			await _frames()
	for character in ["P01", "P02", "P03", "P04"]:
		root.size = Vector2i(844, 390)
		await _start(character, "campus_four_year", "42", 100)
		await _verify_production(character)
		shell.free()
		await _frames()
	UiStyle.web_touch = false
	for failure in failures:
		push_error(failure)
	print("SOLO_TOUCH_DRAG checks=%d failures=%d" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)


func _start(character: String, manifest: String, seed_text: String, percent: int) -> void:
	shell = fixtures.attach_shell(GameSession.new(SaveStore.new("user://solo-touch-%s" % Time.get_ticks_usec())))
	shell.session.update_settings({"autosave": false, "presentation": {"text_scale": percent, "reduced_motion": true, "animation_speed": 0}})
	shell._apply_presentation()
	_check(shell.session.start_run(StartRunRequest.new(character, &"normal", manifest, seed_text)).accepted, "real session starts " + character)
	shell.show_screen("")
	fixtures.enter_node(shell, str(shell.session.get_view().run.reachable_node_ids[0]))
	await _frames()
	_check(shell.page is BattleScreen, "real session enters battle")


func _verify_gestures(label: String) -> void:
	var b := _battle()
	var original := _fingerprint()
	var card := await _reveal("K14")
	_check(card != null, label + " targeted card exists")
	if card == null:
		return
	var source := b._visible_card_rect(card).get_center()
	var target: Button = b._buttons["task:" + str(b.view.tasks[0].task_id)]
	var destination := b._visible_card_rect(target).get_center()
	# Move while held, track only the initiating finger, and cancel at home.
	_touch(source, true)
	_drag(destination)
	await _frames()
	_check(b._dragging and is_instance_valid(b._drag_ghost), label + " raw screen drag creates a card")
	_check(b._aim.visible and b._aim.valid_target, label + " aim reaches a legal task")
	_check(b._pinned_card_detail.is_empty() and _fingerprint() == original, label + " aim is a read-only preview")
	_touch(destination, true, 1)
	_drag(Vector2(4, 4), 1)
	_touch(destination, false, 1)
	_check(b._dragging and b._touch_index == 0 and _fingerprint() == original, label + " second finger cannot submit or steal drag")
	_drag(source)
	_touch(source, false)
	await _frames()
	_check(not b._dragging and b._selected_card_id.is_empty() and _fingerprint() == original, label + " returning to hand cancels without payment")
	# No target, system cancellation, focus loss, and viewport reconstruction.
	for mode in ["empty", "cancel", "focus", "resize"]:
		card = await _reveal("K14")
		source = b._visible_card_rect(card).get_center()
		_touch(source, true)
		_drag(destination)
		if mode == "empty":
			_touch(Vector2(10, 95), false)
		elif mode == "cancel":
			_touch(destination, false, 0, true)
		elif mode == "focus":
			b.notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
			_touch(destination, false)
		else:
			b._render_battle()
			await _frames()
			_touch(destination, false)
		await _frames()
		_check(not b._dragging and b._touch_index < 0 and _fingerprint() == original, label + " " + mode + " preserves state and clears gesture")
	# A horizontal gesture scrolls without activating; reversing upward still aims.
	card = await _reveal("K14")
	source = b._visible_card_rect(card).get_center()
	_touch(source, true)
	_drag(source + Vector2(-110, 0))
	await _frames()
	_check(b._touch_hand_scrolling and not b._dragging, label + " horizontal swipe scrolls hand")
	_touch(source + Vector2(-110, 0), false)
	await _frames()
	_check(_fingerprint() == original and b._selected_card_id.is_empty(), label + " swipe does not play or select")
	card = await _reveal("K14")
	source = b._visible_card_rect(card).get_center()
	_touch(source, true)
	_drag(source + Vector2(-50, 0))
	_drag(destination)
	_check(b._dragging and not b._touch_hand_scrolling, label + " swipe can turn upward into drag")
	_touch(source, false)
	await _frames()
	# Disabled card can be read, but cannot start an attack.
	card = await _reveal("K14")
	card.disabled = true
	card.set_meta("disabled_reason", "专注不足：测试禁用")
	source = b._visible_card_rect(card).get_center()
	_touch(source, true)
	_drag(destination)
	_touch(destination, false)
	await _frames()
	_check(not b._dragging and _fingerprint() == original, label + " disabled card cannot be dragged into play")
	card.disabled = false
	# A held introduction retains ownership until release; the same hold can drag.
	_touch(source, true)
	await create_timer(.56).timeout
	_check(not b._pinned_card_detail.is_empty(), label + " stationary hold opens full introduction")
	_touch(source, false)
	await _frames()
	_check(not b._pinned_card_detail.is_empty() and _fingerprint() == original, label + " release after reading never plays")
	b.close_card_preview()
	_touch(source, true)
	await create_timer(.56).timeout
	_drag(destination)
	await _frames()
	_check(b._dragging and b._pinned_card_detail.is_empty() and not b._touch_detail_cover.visible, label + " same finger drags after long hold")
	if "--capture" in OS.get_cmdline_user_args():
		root.get_texture().get_image().save_png(EVIDENCE + "aim-" + label + ".png")
	var revision: int = shell.session.get_view().revision
	var remaining: int = shell.session.get_view().battle.tasks[0].work_remaining
	_touch(destination, false)
	await _frames()
	_check(shell.session.get_view().revision == revision + 1, label + " legal release submits exactly once")
	_check(shell.session.get_view().battle.tasks[0].work_remaining < remaining, label + " legal release applies real attack")
	_touch(destination, false)
	_mouse(destination, false, InputEvent.DEVICE_ID_EMULATION)
	await _frames()
	_check(shell.session.get_view().revision == revision + 1, label + " repeated and emulated releases cannot replay")
	# Untargeted cards use the battlefield; physical mouse works in touch layout.
	card = await _reveal("K02")
	if card != null:
		revision = shell.session.get_view().revision
		source = b._visible_card_rect(card).get_center()
		_mouse(source, true)
		var motion := InputEventMouseMotion.new()
		motion.position = Vector2(12, 95)
		motion.button_mask = MOUSE_BUTTON_MASK_LEFT
		root.push_input(motion, true)
		_mouse(Vector2(12, 95), false)
		await _frames()
		_check(shell.session.get_view().revision == revision + 1, label + " no-target mouse drop works in touch layout")
	# Pending choice still accepts candidate taps and rejects hand input.
	card = await _reveal("K03")
	if card != null and not card.disabled:
		shell.press("card:" + str(card.card_data.card_id))
		await _frames()
		_check(b.is_locked(), label + " real draw/discard opens choice")
		var pending := _fingerprint()
		_touch(b._touch_hand.get_global_rect().get_center(), true)
		_drag(destination)
		_touch(destination, false)
		_check(not b._dragging and _fingerprint() == pending, label + " pending choice rejects background drag")
		for uid in b.button_uids():
			if str(uid).begins_with("choice:") and uid != "choice:confirm":
				var choice_bounds := b._visible_card_rect(b._buttons[uid])
				if not choice_bounds.has_area():
					continue
				var point := choice_bounds.get_center()
				_touch(point, true)
				_drag(point - Vector2(90, 0))
				_touch(point - Vector2(90, 0), false)
				await _frames()
				_check(b._choice_selected_ids.is_empty() and _fingerprint() == pending, label + " candidate swipe never selects or submits")
				var bar := b._choice_scroll.get_h_scroll_bar()
				_check(bar.max_value <= bar.page + 1 or bar.value > 0, label + " overflowing candidates remain touch-scrollable")
				b._choice_scroll.scroll_horizontal = 0
				await _frames()
				point = b._visible_card_rect(b._buttons[uid]).get_center()
				_mouse(point, true, InputEvent.DEVICE_ID_EMULATION)
				_touch(point, true)
				_touch(point, false)
				await _frames()
				_check(b._choice_selected_ids.size() == 1 and _fingerprint() == pending, label + " choice candidate touch remains local")
				break


func _verify_production(character: String) -> void:
	var b := _battle()
	var definition := ""
	for round_index in 3:
		for card in b._hand_cards:
			if not card.disabled and str(card.card_data.face.get("target", "")) == "task":
				definition = str(card.card_data.definition_id)
				break
		if not definition.is_empty():
			break
		shell.press("battle:end_turn")
		await create_timer(.6).timeout
		await _frames()
	_check(not definition.is_empty(), character + " production starter has a legal targeted card")
	if definition.is_empty():
		return
	var card := await _reveal(definition)
	var source := b._visible_card_rect(card).get_center()
	_touch(source, true)
	var target := b._touch_tasks.get_global_rect().get_center()
	_drag(target)
	await _frames()
	var legal := ""
	for uid in b._target_frames:
		if not b._buttons[uid].disabled:
			legal = str(uid)
			break
	_check(not legal.is_empty(), character + " production preview has legal target")
	if legal.is_empty():
		_touch(source, false)
		return
	target = b._visible_card_rect(b._buttons[legal]).get_center()
	_drag(target)
	var revision: int = shell.session.get_view().revision
	_touch(target, false)
	await _frames()
	_check(shell.session.get_view().revision == revision + 1, character + " production touch attack submits once")


func _reveal(definition: String) -> BattleCard:
	var b := _battle()
	for card in b._hand_cards:
		if str(card.card_data.definition_id) == definition:
			b._touch_hand.scroll_horizontal = roundi(card.position.x)
			await _frames()
			return card
	return null


func _touch(point: Vector2, down: bool, index: int = 0, canceled := false) -> void:
	var event := InputEventScreenTouch.new()
	event.position = point
	event.pressed = down
	event.index = index
	event.canceled = canceled
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func _drag(point: Vector2, index: int = 0) -> void:
	var event := InputEventScreenDrag.new()
	event.position = point
	event.index = index
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func _mouse(point: Vector2, down: bool, device: int = 0) -> void:
	var event := InputEventMouseButton.new()
	event.position = point
	event.global_position = point
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = down
	event.device = device
	root.push_input(event, true)


func _battle() -> BattleScreen:
	return shell.page as BattleScreen


func _fingerprint() -> String:
	return fixtures.fingerprint(shell.session)


func _frames() -> void:
	for frame in 4:
		await process_frame


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		print("FAILED ", label)
