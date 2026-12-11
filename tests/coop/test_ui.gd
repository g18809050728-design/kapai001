extends SceneTree

const CoopPage = preload("res://src/ui/coop_page.gd")
const ROOM := "3cfb380e-e05a-4359-8ffa-a8675167e4cd"
const MATCH := "dfa036a1-89ba-49f5-a0a6-87eb9d6b886f"
const CHARACTERS := ["P01", "P02", "P03", "P04"]
var _room: CoopLobby
var _page: CoopPage
var _generation := {}
var _failures: Array[String] = []
var _commands: Array[Dictionary] = []
var _checks := 0
var _now := 5000
var _hold_receipt := false
var _hold_previews := false
var _held_previews: Array[Dictionary] = []
var _room_request: Dictionary = {}
var _signals: Array[Dictionary] = []


func _initialize() -> void:
	_verify.call_deferred()


func _verify() -> void:
	var loaded := GameSession.load_production_content()
	if not loaded.ok:
		quit(1)
		return
	_room = CoopLobby.new(ROOM, loaded.data)
	var args := OS.get_cmdline_user_args()
	var seat_count := 2 if "--duo" in args else (3 if "--trio" in args else 4)
	root.size = Vector2i(800, 450) if "--phone" in OS.get_cmdline_user_args() else Vector2i(1280, 800)
	UiStyle.web_touch = "--phone" in OS.get_cmdline_user_args()
	UiStyle.text_scale = float(OS.get_environment("KAPAI_TEST_TEXT_SCALE")) if OS.has_environment("KAPAI_TEST_TEXT_SCALE") else 1.0
	_page = CoopPage.new()
	_page.theme = UiStyle.make_theme()
	if "--compact-phone" in args:
		root.size = Vector2i(568, 320)
	elif "--wide-phone" in args:
		root.size = Vector2i(844, 390)
	elif "--small-desktop" in args:
		root.size = Vector2i(960, 600)
	elif "--short-phone" in args:
		root.size = Vector2i(800, 365)
	root.add_child(_page)
	_page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_page.transport_requested.connect(_transport)
	await _test_directory()
	_page.render({"coop_create": true, "presentation": {"animation_speed": 1 if "--motion" in args else 0}})
	_page.receive({"type": "rooms", "data": [{"room_id": ROOM, "state": "running", "seat_no": 2,
		"updated_at": "2026-12-05T15:30:00"}]})
	_check(_page._buttons.has("coop:create"), "creation is available behind its feature flag")
	_check(_page._buttons.has("coop:join"), "invitation input")
	_check(_page._buttons["coop:room:" + ROOM].text == "继续游戏", "room list shows the action for an active run")
	_check(_page.press("coop:join") and _page._status.visible, "incomplete invite shows visible input feedback")
	_page.receive({"type": "rooms", "data": [{"room_id": ROOM, "state": "running", "seat_no": 2,
		"updated_at": "2026-12-05T15:30:00"}]})
	await _capture("rooms")
	_check_target("coop:create")
	_check_target("coop:join")
	_check_body_target_visible("coop:room:" + ROOM)
	for index in seat_count:
		var account := str(index + 1)
		_room.join(account, CHARACTERS[index])
		_generation[account] = _room.attach(account, _now).generation
	_page.receive({"type": "opening", "data": {"room_id": ROOM, "invite_code": "readonly_invite_code"}})
	_snapshot()
	var last_account := str(seat_count)
	var removal := "coop:remove:%d" % seat_count
	_room.detach(last_account, _generation[last_account], _now)
	_snapshot()
	_check(_page.press("coop:manage") and _page._buttons.has(removal), "host can manage an offline lobby seat")
	await _capture("manage")
	_check_target("coop:close_room")
	var commands_before := _commands.size()
	_check(_page.press(removal), "removal opens confirmation")
	_page._management_confirm.canceled.emit()
	await process_frame
	_check(_commands.size() == commands_before and _room.snapshot("1").seats.size() == seat_count, "cancel keeps the original seat")
	_generation[last_account] = _room.attach(last_account, _now).generation
	_snapshot()
	_check(not _page._buttons.has(removal), "reconnected seat is no longer removable")
	_check(_page.press("coop:manage:back"), "room management returns to the lobby")
	_hold_receipt = true
	_check(_page.press("coop:character:P01"), "first action enters the pending state")
	_snapshot()
	_check(not _page.press("coop:character:P02"), "another room snapshot keeps actions locked while receipt is pending")
	_hold_receipt = false
	_page.receive({"type": "receipt", "data": {"accepted": false, "error": "TEMPORARILY_UNAVAILABLE"}})
	_check(_page.press("coop:character:P01") and _room.snapshot("1").seats[0].character_id == "P01", "character selected from lobby UI")
	_check(_page.press("coop:ready") and _room.snapshot("1").seats[0].ready, "ready sent through UI")
	for index in range(1, seat_count):
		var account := str(index + 1)
		_submit(account, "lobby.set_character", {"character_id": CHARACTERS[index]})
		_submit(account, "lobby.set_ready", {"ready": true})
	_snapshot()
	await _capture("lobby")
	_check_target("coop:start")
	_check_target("coop:ready")
	_check_body_target_visible("coop:character:P01")
	if UiStyle.web_touch:
		_check(_page.press("coop:character:detail") and is_instance_valid(_page._management_confirm),
			"the selected character opens its actual passive on mobile")
		_page._management_confirm.canceled.emit()
		await process_frame
	_check(_page.press("coop:start") and _room.snapshot("1").phase == "route_vote", "host starts with all seats ready")
	var id: String = _room.snapshot("1").reachable_node_ids[0]
	await _capture("route")
	_page._scroll.scroll_vertical = 30
	_snapshot()
	for frame in 5:
		await process_frame
	_check(_page._scroll.scroll_vertical == 30 or _page._scroll.get_v_scroll_bar().max_value <= _page._scroll.size.y, "map vote refresh retains a manually browsed position")
	_check(_page.press("coop:locate"), "current location can be restored explicitly")
	_check(_page.press("coop:node:" + id), "route stamp can be selected")
	_check(_page.press("coop:vote") and _room.snapshot("1").vote == id, "route vote submitted")
	_check(not _page.press("coop:vote"), "current vote cannot be duplicated by UI")
	for index in range(2, seat_count + 1):
		_submit(str(index), "route.vote", {"node_id": id})
	_add_battle_statuses()
	if "--compact-phone" in OS.get_cmdline_user_args():
		root.size = Vector2i(568, 320)
	elif "--short-phone" in OS.get_cmdline_user_args():
		root.size = Vector2i(800, 365)
	_snapshot()
	await _capture("battle")
	var state := _room.snapshot("1")
	_check(state.phase == "battle" and is_instance_valid(_page._battle), "battle screen from real room snapshot")
	if is_instance_valid(_page._battle):
		var hand := _page._battle._hand_scroll as ScrollContainer
		_check(is_instance_valid(hand) and hand.get_global_rect().end.y <= root.size.y, "hand stays within the first screen")
		_check_target("coop:battle:end")
		_check_target("coop:battle:hand:2")
		_check_target("coop:deck")
		_check_stage(state.battle)
		_check(_page.press("coop:deck") and is_instance_valid(_page._reference), "the deck opens from the control group beside end turn")
		_check(_page._reference._cards.size() == state.personal.cards.size(), "deck shows the complete permanent card collection")
		_page._reference.close()
		await process_frame
		for task: Dictionary in state.battle.tasks:
			_check_target("coop:battle:target:" + str(task.task_id))
		var before := _commands.size()
		var enemy_id := str(state.battle.tasks[0].task_id)
		var buff_id := "coop:battle:status:" + enemy_id + ":feebleness"
		_check(_page.press(buff_id) and _page._management_confirm.find_children("*", "Label", true, false).any(func(label): return label.text.contains("当前层数 2")), "enemy status opens the live rules and stack count")
		_page._management_confirm.canceled.emit()
		await process_frame
		_check(_commands.size() == before, "status detail sends no battle command")
		_check(_page.press("coop:battle:hand:2") and is_instance_valid(_page._reference), "click teammate to inspect current hand")
		await _capture("teammate-hand")
		_check(_page._reference._cards == state.battle.team[1].hand, "read-only browser uses teammate's authoritative current hand")
		_check(not _page.press("coop:battle:end") and _commands.size() == before, "reading the hand blocks background actions")
		_page._reference.close()
		await process_frame
		var card_id := ""
		for card: Dictionary in state.battle.personal.hand:
			if card.face.get("target") == "task":
				card_id = card.card_id
				break
		if not card_id.is_empty():
			_check(_page.press("coop:battle:card:" + card_id), "hand card makes server-preview request")
			await process_frame
			await process_frame
			var target: String = state.battle.tasks[0].task_id
			_check(_page.press("coop:battle:target:" + target), "task target makes refreshed preview")
			await process_frame
			await process_frame
			_check(not _page._buttons["coop:battle:play"].disabled, "click selection offers confirmation after the authoritative preview")
			_page._battle.cancel_selection()
			await _test_drag(card_id, target)
		await _test_guard()
		await _test_weekly_completion()
		await _test_weekly_signals(state)
		var actor: BattleActorView = _page._battle._actors["seat:1"]
		var parent := actor.get_parent()
		var foot := actor.global_position + Vector2(0, actor.size.y)
		var stage_id: int = _page._battle._stage_scroll.get_instance_id()
		var cues := actor.rig.cue_count if is_instance_valid(actor.rig) else 0
		_check(_page.press("coop:battle:end"), "end action sends a real command")
		var immediate_foot := actor.global_position + Vector2(0, actor.size.y)
		_check(foot.distance_to(immediate_foot) <= 1, "ending keeps the layout foot stable before the next container pass")
		print("ACTION_LAYOUT=", JSON.stringify({"size": str(root.size), "scale": UiStyle.text_scale, "immediate_shift": foot.distance_to(immediate_foot), "parent_retained": actor.get_parent() == parent, "stage_retained": _page._battle._stage_scroll.get_instance_id() == stage_id}))
		for frame in 5:
			await process_frame
		_check(actor.get_parent() == parent and _page._battle._stage_scroll.get_instance_id() == stage_id, "ending an action preserves the actor parent and battlefield instance")
		_check(foot.distance_to(actor.global_position + Vector2(0, actor.size.y)) <= 1, "ending an action moves the layout foot at most one pixel")
		_check(not is_instance_valid(actor.rig) or actor.rig.cue_count == cues, "ending an action does not restart a pose")
		var marker := actor.get_parent().get_node("ActionState") as Label
		_check(marker.text.contains("结束"), "ended action has a separate persistent marker")
	_snapshot()
	if "--weekly" in args:
		_check(_page.button_text("coop:battle:end") == "取消结束" and _page.press("coop:battle:end"), "new ability exposes a real cancellation")
		_check(not _room.snapshot("1").battle.team[0].ended, "cancel reopens this seat on the authority")
		for number in range(2, seat_count + 1):
			var snapshot := _room.snapshot(str(number))
			_submit(str(number), "battle.action", {"type": "end_turn", "battle_id": snapshot.battle.battle_id, "round_index": snapshot.battle.round_index})
		_snapshot()
		var before_final := _commands.size()
		_check(_page.press("coop:battle:end") and is_instance_valid(_page._management_confirm), "last seat opens an explicit round settlement confirmation")
		_check(_commands.size() == before_final, "opening final confirmation does not send a command")
		await _capture("last-seat-confirmation")
		if not is_instance_valid(_page._management_confirm):
			quit(1)
			return
		_page._management_confirm.canceled.emit()
		await process_frame
		_check(_room.snapshot("1").battle.round_index == 1, "canceling final confirmation preserves the round")
		_check(_page.press("coop:battle:end"), "final confirmation can be reopened")
		_page._management_confirm.confirmed.emit()
		for frame in 5:
			await process_frame
		state = _room.snapshot("1")
		_check(state.battle.round_index == 2, "confirmed last seat advances the authority once")
		_check(_page.press("coop:battle:end"), "this seat can end again in the new round")
	else:
		_check(not _page.press("coop:battle:end"), "legacy ended seat cannot end another action")
	for index in range(1, seat_count + 1):
		_submit(str(index), "room.suspend_confirm", {})
	_snapshot()
	_check(_room.snapshot("1").status == "suspended" and _page._buttons.has("coop:resume"), "suspended state has a restore control")
	await _capture("suspended")
	_check(_page.press("coop:resume") and _room.snapshot("1").status == "running", "resumes original battle")
	_room.detach("2", _generation["2"], _now)
	_snapshot()
	_check(is_instance_valid(_page._battle) and not _page.press("coop:battle:end"), "disconnect keeps the battlefield visible and locks actions")
	await _capture("disconnected")
	_check(_page.press("coop:options") and _page._buttons["coop:suspend_offline"].visible, "host can reach both management actions on a paused battle")
	await _capture("paused-menu")
	if UiStyle.web_touch:
		var menu_scroll := _page._toolbar.find_child("MenuScroll", true, false) as ScrollContainer
		var bounds := menu_scroll.get_global_rect()
		for action in ["coop:suspend_offline", "coop:abandon"]:
			_check(bounds.encloses(_page._buttons[action].get_global_rect().grow(-1)),
				"both host stop actions are visible without scrolling on a short phone")
	_check(_page.press("coop:suspend_offline"), "saving a paused battle opens confirmation")
	_page._management_confirm.confirmed.emit()
	await _capture("host-suspended")
	_check(_room.snapshot("1").status == "suspended" and not _page.press("coop:resume"), "host can save while the offline seat blocks resume")
	_generation["2"] = _room.attach("2", _now).generation
	_snapshot()
	_check(_page.press("coop:resume") and _room.snapshot("1").phase_id == state.phase_id, "host resumes the same phase after teammate returns")
	await _test_health_phases(loaded.data)
	if seat_count == 4:
		await _test_rooms(loaded.data)
	for failure in _failures:
		push_error(failure)
	print("Coop UI: %d checks, %d failures, commands %s" % [_checks, _failures.size(), JSON.stringify(_commands)])
	quit(0 if _failures.is_empty() else 1)


func _test_health_phases(catalog: ContentDB) -> void:
	var original: Dictionary = _page.room.duplicate(true)
	var inputs: Array[Dictionary] = []
	for i in original.seats.size():
		var cards: Array[Dictionary] = []
		for j in 12:
			cards.append({"card_id": "phases_%d_%d" % [i, j], "definition_id": "R3-C-01", "upgrade_level": 0})
		inputs.append({"battle_id": "health_phases", "encounter_id": "FY_B1", "character_id": CHARACTERS[i],
			"vitality": 72, "max_vitality": 72, "cards": cards, "relics": [],
			"rng_state": RandomSource.new("42").export_state().to_dictionary()})
	var begun := CoopBattle.begin(catalog, inputs)
	_check(begun.ok, "real multiphase boss starts")
	if not begun.ok:
		return
	var battle: CoopBattle = begun.data.battle
	for phase in range(1, 4):
		var display := original.duplicate(true)
		display.battle = battle.view(1)
		display.events = []
		_page.receive({"type": "room_snapshot", "data": display})
		for frame in 5:
			await process_frame
		var markers := _page._battle.find_children("*", "Label", true, false).filter(func(label): return label.has_meta("phase_index"))
		_check(markers.size() == 1, "cooperative boss has visible health stages")
		if markers.size() == 1:
			var marker: Control = markers[0]
			_check(marker.get_meta("phase_index") == phase and marker.get_meta("phase_count") == 3, "cooperative ordinal follows actual phase")
			_check(_page.get_global_rect().encloses(marker.get_global_rect()), "boss health count stays on screen")
			_check(marker.text.begins_with("%d/3  " % phase) and marker.get_child_count() == 0, "cooperative phase is text only")
			_check(marker.name == "Nameplate", "cooperative phase stays on name line")
		await _capture("boss-phase-%d" % phase)
		if phase < 3:
			# Isolated damage fixture: the public card command performs the actual transition.
			battle._shared.tasks[0].work_remaining = 1
			battle._seats[0].player.focus = 3
			var board := battle.view(1)
			var result := battle.submit(1, ActionDraft.new(&"play_card", {
				"card_instance_id": board.personal.hand[0].card_id, "target_ids": [board.tasks[0].task_id]}))
			_check(result.ok, "card command advances the boss phase")
			if not result.ok:
				break
			battle = result.data.battle
	_page.receive({"type": "room_snapshot", "data": original})
	for frame in 5:
		await process_frame


func _test_weekly_completion() -> void:
	var original := _room.snapshot("1")
	var board: Dictionary = original.battle
	var id := str(board.tasks[0].task_id)
	var battle: Control = _page._battle
	battle._preferences.animation_speed = 1
	var reward := original.duplicate(true)
	reward.erase("battle")
	reward.phase = "reward"
	reward.phase_id = "reward:weekly"
	reward.events = [
		{"type": "completion_applied", "source_id": "", "target_ids": [id], "data": {"work_before": 6, "work_after": 0, "shield_before": 0, "shield_after": 0}},
		{"type": "task_completed", "source_id": id, "target_ids": [id], "data": {}},
		{"type": "battle_finished", "source_id": "", "target_ids": [], "data": {"result": "won", "reason": "tasks_completed"}},
	]
	_page.receive({"type": "room_snapshot", "data": reward})
	_check(_page._battle_transition and _page._battle == battle, "last hit retains the actual battle while its queue is pending")
	_check(battle._departures.has(id), "completed task keeps its presentation actor until departure finishes")
	await _capture("task-completed")
	await create_timer(1.4).timeout
	_check(not _page._battle_transition and _page._battle == null, "reward opens after presentation jobs finish")
	_check(_room.snapshot("1") == original, "presentation queue never awards or changes the authority")
	_snapshot()
	for frame in 5:
		await process_frame


func _test_shop_reading() -> void:
	var original := _room.snapshot("1")
	var offer: UiOfferCard
	for button in _page._buttons.values():
		if button is UiOfferCard:
			offer = button
			break
	if not is_instance_valid(offer):
		_check(false, "shop has an inspectable offer")
		return
	_page._preview_card = offer
	_page._show_card_preview(false)
	for frame in 5:
		await process_frame
	if is_instance_valid(_page._card_preview):
		for candidate in _page._buttons.values():
			if candidate is UiOfferCard:
				_check(not _page._card_preview.get_global_rect().intersects(candidate.get_global_rect()), "automatic reading never covers a shop offer")
	else:
		_check(UiStyle.web_touch or _page._preview_side_space().size.x < 220 * minf(UiStyle.text_scale, 1.2), "a full shelf uses explicit details instead of covering merchandise")
	_check(not _page._buttons.has("card:inspect:" + str(offer.get_meta("uid"))), "merchandise card has no details badge")
	_page._preview_card = offer
	_page._show_card_preview(true)
	for frame in 5:
		await process_frame
	_check(is_instance_valid(_page._preview_shade) == UiStyle.web_touch, "only touch reading uses a background cover")
	_check(Rect2(_page.global_position, _page.size).encloses(_page._card_preview.get_global_rect()), "explicit reading panel stays inside this viewport")
	await _capture("shop-card-details")
	_check(_page.press("card:pin"), "mouse or touch can close explicit details without I")
	await process_frame
	_check(_room.snapshot("1") == original, "reading and closing leave stock, money, cards and RNG unchanged")


func _test_weekly_signals(state: Dictionary) -> void:
	var commands_before := _commands.size()
	_check(_page.press("coop:signals"), "quick signals have a compact permanent entry")
	_check(_page.press("coop:signal:wait") and _signals.back().kind == "wait", "mouse or touch can send a quick wait signal")
	await process_frame
	_check(_commands.size() == commands_before, "signals do not create a rule command")
	var message := {"accepted": true, "message_id": "weekly-test", "seat_no": 2, "kind": "task", "target_id": state.battle.tasks[0].task_id,
		"phase_id": state.phase_id, "expires_at_ms": Time.get_unix_time_from_system() * 1000 + 3000}
	_page.receive({"type": "coop.signal", "data": message})
	_check(is_instance_valid(_page._signal_toast) and _page._signal_toast.text.contains("我处理"), "received signal displays its sender and actual target")
	var toast := _page._signal_toast
	_page.receive({"type": "coop.signal", "data": message})
	_check(_page._signal_toast == toast, "duplicate signal ids are not replayed")
	await _capture("quick-signal")


func _add_battle_statuses() -> void:
	var battle := _room._match._battle
	var first := battle._project(1)
	var events: Array[RuleEvent] = []
	_check(battle._engine._gain_status_on_target(first, {"status": "inspiration", "stacks": 2}, first.player.entity_id, events).ok, "production rules grant the host an inspiration buff")
	_check(battle._engine._gain_status_on_target(first, {"status": "feebleness", "stacks": 2, "target": "task"}, first.tasks[0].task_id, events).ok, "production rules weaken the shared enemy")
	battle._capture(1, first)
	var second := battle._project(2)
	_check(battle._engine._gain_status_on_target(second, {"status": "drowsiness", "stacks": 1}, second.player.entity_id, events).ok, "production rules grant the teammate drowsiness")
	battle._capture(2, second)
	_room._revision += 1


func _check_stage(board: Dictionary) -> void:
	var deck: Button = _page._buttons["coop:deck"]
	var turn: Button = _page._buttons["coop:battle:end"]
	var hand: ScrollContainer = _page._battle._hand_scroll
	_check(deck.get_global_rect().position.x >= hand.get_global_rect().end.x and deck.get_parent().get_parent() == turn.get_parent().get_parent(),
		"deck is to the right of the hand and in the same control group as end turn")
	_check(turn.get_global_rect().position.y - deck.get_global_rect().end.y <= 10, "deck sits immediately above end turn")
	_check(_page._buttons["coop:battle:status:seat:1:inspiration"].entry.count == 2, "host buff shows two stacks")
	var host_status: Button = _page._buttons["coop:battle:status:seat:1:inspiration"]
	_check(host_status.size == Vector2(44, 44), "status uses the full single-player touch size")
	if UiStyle.web_touch:
		_check(turn.get_global_rect().end.y <= root.size.y, "touch end turn fits the visible canvas")
		_check(host_status.get_global_rect().position.y > _page._battle._stage_scroll.get_global_rect().position.y,
			"the first status is visible inside the battlefield")
		for card: UiOfferCard in _page._battle._hand_cards:
			_check(card._face.battle_hand and card.size.x >= 68, "hand uses the readable single-player touch face")
	_check(_page._buttons["coop:battle:status:seat:2:drowsiness"].entry.count == 1, "teammate has only their own status")
	_check(not _page._buttons.has("coop:battle:status:seat:3:drowsiness"), "the other seats do not inherit personal statuses")
	var player_sizes: Array[float] = []
	var ground_lines: Array[float] = []
	for actor: BattleActorView in _page._battle._actors.values():
		var art := actor.rig.rest_art_bounds()
		var visible_height := art.size.y * actor.rig.scale.y
		ground_lines.append(actor.get_global_rect().end.y)
		if actor.actor_kind == "player":
			player_sizes.append(visible_height)
		else:
			var minimum := 76 if UiStyle.web_touch and root.size.x < 700 else (88 if UiStyle.web_touch else 105)
			_check(visible_height >= minimum, "%s art height %.1f in %s, tile %s" % [
				actor.definition_id, visible_height, root.size, actor.size])
	var depth := float(ground_lines.max()) - float(ground_lines.min())
	_check(depth >= 4 and depth <= 22, "front and rear allies are staggered near the enemy foot line")
	for target: Button in _page._battle._task_buttons.values():
		_check(target.size.y < (target.get_parent() as Control).size.y - 10, "enemy hit area excludes vacant column space")
		_check(_page._battle._task_at(target.get_global_rect().get_center()) == target.get_meta("uid").trim_prefix("coop:battle:target:"),
			"the enemy art accepts the matching drag target")
	if not UiStyle.web_touch:
		_check(float(player_sizes.max()) - float(player_sizes.min()) <= 6, "desktop character silhouettes share a common height")
	for seat: Dictionary in board.team:
		for status: Dictionary in seat.statuses:
			_check(not status.has("instance_id") and not status.has("source_id"), "public player status excludes private IDs")


func _test_guard() -> void:
	var board: Dictionary = _room.snapshot("1").battle
	for card: Dictionary in board.personal.hand:
		var face := CardDisplayModel.from_card(card)
		if face.category != "defense" or not card.face.effects.any(func(effect): return effect.op == "relax"):
			continue
		_check(_page.press("coop:battle:card:" + str(card.card_id)), "defense card previews from its shared shield face")
		await process_frame
		await process_frame
		_check(_page.press("coop:battle:play"), "defense card uses normal authoritative play")
		await _capture("guard-feedback")
		var after: Dictionary = _room.snapshot("1").battle
		_check(int(after.personal.player.relax) > int(board.personal.player.relax)
			and _page._buttons.has("coop:battle:status:seat:1:relax"), "actual defense value appears on the shield HUD")
		_check(_page._battle.get_children().any(func(child): return child.has_meta("coop_battle_feedback")),
			"a committed defense card produces battle feedback")
		return
	_check(false, "fixture contains a playable defense card")


func _test_drag(card_id: String, target: String) -> void:
	await process_frame
	await process_frame
	var view := _page._battle
	var card: Button = _page._buttons["coop:battle:card:" + card_id]
	var start := card.get_global_transform_with_canvas() * Vector2(card.size.x * .16, card.size.y * .5)
	var enemy: Button = _page._buttons["coop:battle:target:" + target]
	var destination := enemy.get_global_rect().get_center()
	var before := _commands.size()
	var emulate_mouse := Input.is_emulating_mouse_from_touch()
	if UiStyle.web_touch:
		Input.set_emulate_mouse_from_touch(false)
	await _test_hand_gestures(card_id, target, start, destination, before)
	Input.set_emulate_mouse_from_touch(emulate_mouse)


func _test_hand_gestures(card_id: String, target: String, start: Vector2, destination: Vector2, before: int) -> void:
	var view := _page._battle
	if UiStyle.web_touch:
		# Force an overflowing tray even if this encounter only draws five cards.
		var hand_holder := view._hand_scroll.get_child(0) as Control
		hand_holder.custom_minimum_size.x = view._hand_scroll.size.x + 96
		await process_frame
		await process_frame
		var offset := view._hand_scroll.scroll_horizontal as int
		_pointer("down", start)
		_pointer("move", start - Vector2(64, 0))
		_check(view._scrolling_hand and view._hand_scroll.scroll_horizontal > offset, "a touch swipe scrolls the hand")
		_pointer("up", start - Vector2(64, 0))
		_check(_commands.size() == before and not view.has_selection(), "a horizontal touch swipe never selects or plays")
		view._hand_scroll.scroll_horizontal = offset
		await process_frame
		_pointer("down", start)
		await create_timer(.6).timeout
		_check(_page._preview_pinned and _page._preview_card.get_meta("uid") == "coop:battle:card:" + card_id,
			"long-press opens the full card without mouse emulation")
		_pointer("up", start)
		_check(_commands.size() == before and not view.has_selection(), "long-press does not select or play a card")
		_page.close_card_preview()

	_pointer("down", start)
	if UiStyle.web_touch:
		_pointer("move", destination, 1)
		_pointer("up", destination, 1)
		_check(view._touch_index == 0 and not is_instance_valid(view._drag_ghost),
			"a second finger cannot aim or release the first card")
	_pointer("move", start - Vector2(0, 28))
	_check(is_instance_valid(view._drag_ghost), "drag shows the shared battle card")
	_pointer("move", destination)
	await _capture("drag-target")
	_check(view._aim.visible and view._aim.valid_target and _commands.size() == before, "holding on an enemy shows a valid aim without playing")
	_pointer("up", start)
	_check(not view.has_selection() and not is_instance_valid(view._drag_ghost) and _commands.size() == before,
		"returning a dragged card to the hand cancels")
	await process_frame
	await process_frame

	_hold_previews = true
	_pointer("down", start)
	_pointer("move", destination)
	var empty_field := Vector2(view._stage_scroll.get_global_rect().get_center().x, destination.y)
	empty_field.x = view._actors["seat:1"].get_global_rect().get_center().x
	_pointer("up", empty_field)
	_check(_held_previews.size() == 1 and _commands.size() == before, "an empty drop waits for the card preview")
	if _held_previews.size() != 1:
		return
	_page.receive(_held_previews.pop_front())
	_check(not view.has_selection() and _commands.size() == before, "an attack dropped away from an enemy is canceled")
	await process_frame
	await process_frame

	_pointer("down", start)
	_pointer("move", destination)
	_pointer("up", destination)
	_check(_held_previews.size() == 1 and _commands.size() == before, "a fast drop records the enemy before the first preview returns")
	if _held_previews.size() != 1:
		return
	var first_quote: Dictionary = _held_previews.pop_front()
	_page.receive(first_quote)
	_page.receive(first_quote)
	_check(_held_previews.size() == 1 and _commands.size() == before, "a duplicate preliminary preview cannot submit the card")
	if _held_previews.size() != 1:
		return
	var final_quote: Dictionary = _held_previews.pop_front()
	_hold_previews = false
	_page.receive(final_quote)
	_page.receive(final_quote)
	_check(_commands.size() == before + 1 and _commands.back().payload.card_instance_id == card_id
		and _commands.back().payload.target_ids == [target], "a delayed drop submits exactly one selected attack")
	_check(not _room.snapshot("1").battle.personal.hand.any(func(card_data: Dictionary): return card_data.card_id == card_id),
		"the authoritative engine removes the played card from the hand")


func _pointer(kind: String, point: Vector2, touch_index: int = 0) -> void:
	if UiStyle.web_touch:
		if kind == "move":
			var drag := InputEventScreenDrag.new()
			drag.position = point
			drag.index = touch_index
			Input.parse_input_event(drag)
		else:
			var touch := InputEventScreenTouch.new()
			touch.position = point
			touch.index = touch_index
			touch.pressed = kind == "down"
			Input.parse_input_event(touch)
	elif kind == "move":
		var motion := InputEventMouseMotion.new()
		motion.position = point
		motion.button_mask = MOUSE_BUTTON_MASK_LEFT
		root.push_input(motion, true)
	else:
		var button := InputEventMouseButton.new()
		button.position = point
		button.button_index = MOUSE_BUTTON_LEFT
		button.pressed = kind == "down"
		root.push_input(button, true)
	Input.flush_buffered_events()


func _test_directory() -> void:
	_page.render({"coop_create": true, "coop_lobby": true})
	var public_room := {"room_id": ROOM, "host_name": "队友", "room_name": "四年同队", "seats": 1, "capacity": 4, "joined": false,
		"has_password": true}
	_page.receive({"type": "lobby", "data": [public_room]})
	await _capture("team-lobby")
	_check_body_target_visible("coop:public:" + ROOM)
	_check_target("coop:tab:lobby")
	_check(_page.press("coop:public:" + ROOM), "password room can open its join form")
	var password: LineEdit = _page.find_child("CoopRoomPassword", true, false)
	_check(password.secret and _page._form == "password", "joining a locked room masks its password")
	password.text = "ui-fixture-only"
	password.text_changed.emit(password.text)
	_check(_page.press("coop:form:submit") and _room_request == {"operation": "join_public",
		"value": {"room_id": ROOM, "password": "ui-fixture-only"}}, "password submitted with the selected public room")
	_page.receive({"type": "lobby_error", "data": {"operation": "join_public", "reason": "ROOM_PASSWORD_INCORRECT"}})
	_check(_page._form == "password" and _page._room_password.is_empty() and _page._status.visible,
		"wrong password preserves the form and clears the old secret")
	_check(_page.press("coop:form:cancel"), "cancel returns to the directory")
	_check(_page.press("coop:create") and not _page._form_public, "new rooms default to private")
	_check(_page.press("coop:privacy:true") and _page._form_public, "room can be made public")
	var title: LineEdit = _page.find_child("CoopRoomName", true, false)
	title.text = " 四年同队 "
	title.text_changed.emit(title.text)
	await _capture("team-room-create")
	_check_target("coop:form:submit")
	if UiStyle.web_touch:
		var password_field: LineEdit = _page.find_child("CoopRoomPassword", true, false)
		_check(password_field.get_global_rect().end.y <= _page._scroll.get_global_rect().end.y,
			"the name and optional password are both usable on the first creation screen")
	_check(_page.press("coop:form:submit")
		and _room_request == {"operation": "create", "value": {"is_public": true, "room_name": "四年同队"}},
		"creation sends the typed room name and supports an empty password")
	_page.receive({"type": "lobby", "data": []})


func _test_rooms(catalog: ContentDB) -> void:
	if not _open_fixture(catalog, "event", "V04"):
		return
	await _capture("event-vote")
	if UiStyle.web_touch:
		_check_body_target_visible("coop:event.vote:upgrade_work")
		_check(_page.press("coop:event:story") and is_instance_valid(_page._management_confirm),
			"event story is available separately from the vote")
		_page._management_confirm.canceled.emit()
		await process_frame
	_check(_page.press("coop:event.vote:upgrade_work"), "event vote uses the production event and branch")
	var event_id: String = _room.snapshot("1").event_instance_id
	for number in range(2, 5):
		_submit(str(number), "event.vote", {"event_instance_id": event_id, "branch_id": "upgrade_work"})
	_snapshot()
	await _capture("event-confirm")
	var batch: String = _room.snapshot("1").personal.event.options.filter(func(option): return option.option_id == "upgrade_work")[0].eligible_card_ids[0]
	_check(_page.press("coop:pick:event:batch:" + batch), "batch upgrade permits inspecting a real eligible instance")
	_check(is_instance_valid(_page.find_child("UpgradeComparison", true, false)), "batch upgrade exposes before and after card faces")
	for frame in 7:
		await process_frame
	await _capture("upgrade-comparison")
	_check(_page.press("coop:event:confirm"), "V04 can be confirmed with the actual payment and candidates")
	_check(_page.room.confirmed_seats == [1] and not _page._buttons.has("coop:event:confirm"),
		"an already-confirmed player can review the event while others still choose")
	for number in range(2, 5):
		_submit(str(number), "event.confirm", {"event_instance_id": event_id, "option_id": "skip"})
	_snapshot()
	_check(int(_room.snapshot("1").personal.vitality) == 34, "only confirming seat paid V04 cost")

	if not _open_fixture(catalog, "rest"):
		return
	_check(_page.press("coop:pick:rest:care"), "rest offers assistance")
	_check(_page.press("coop:pick:care:2"), "assistance target is selected by seat")
	await _capture("rest")
	_check(_page.press("coop:rest:confirm"), "rest assistance command submitted")
	var node: String = _room.snapshot("1").current_node_id
	for number in range(2, 5):
		_submit(str(number), "rest.confirm", {"node_id": node, "option_id": "skip"})
	_snapshot()
	_check(_room.snapshot("1").care_results[0].amount == 10, "result displays the actual restored vitality")
	_check(_page._result_notice.contains("恢复 10"), "real recovery count appears in public feedback")

	if not _open_fixture(catalog, "shop"):
		return
	await _capture("shop")
	await _test_shop_reading()
	_check(_page.press("coop:shop:leave"), "shop can be left individually")
	_check(_room.snapshot("1").confirmed_seats.has(1), "leaving shop displays waiting for other seats")

	_room._match = _room._match.abandon()
	_room._revision += 1
	_snapshot()
	await _capture("settled")
	_check(_page._buttons.has("coop:result:deck"), "settlement offers access to the personal deck")
	_check(_page._buttons.has("coop:result:rooms"), "settlement has a direct return to the multiplayer lobby")
	_check_target("coop:result:rooms")
	var settled := JSON.stringify(_room.snapshot("1"))
	_check(_page.press("coop:result:rooms"), "settlement returns through the visible lobby button")
	_check(_page.room.is_empty() and _room_request.operation in ["lobby", "list"], "return disconnects and requests the room list")
	_check(JSON.stringify(_room.snapshot("1")) == settled, "return preserves the authoritative settled room")


func _open_fixture(catalog: ContentDB, kind: String, event_id: String = "") -> bool:
	var roles: Array[String] = []
	roles.assign(CHARACTERS)
	var started := CoopRun.start(catalog, MATCH, "42", roles, [1, 2, 3, 4])
	_check(started.ok, "production fixture campaign starts")
	if not started.ok:
		return false
	var run: CoopRun = started.data
	var key := ""
	for node: RunNodeState in run._seats[0].nodes:
		if node.kind == kind and (kind != "rest" or CampaignProgression.metadata(run._seats[0], node.node_id).subtype == "R"):
			key = node.node_id.get_slice("|", 1)
			break
	_check(not key.is_empty(), "seed contains " + kind)
	if key.is_empty():
		return false
	for index in run._seats.size():
		var player := run._seats[index]
		player.vitality = 40
		if not event_id.is_empty():
			player.seen_event_ids.assign(catalog.get_info().enabled.event.filter(func(id): return id != event_id))
		var source := RandomSource.new()
		if not source.restore_state(run._rng[index]).ok:
			return false
		var entered := run._service._enter_node(player, {"node_id": player.run_id + "|" + key}, source, [], true)
		_check(entered.ok, "production context opens " + kind)
		if not entered.ok:
			return false
		run._rng[index] = source.export_state().to_dictionary()
	var advanced := run._advance()
	_check(advanced.ok, "co-op fixture enters " + kind)
	if not advanced.ok:
		return false
	_room._match = run
	_room._revision += 1
	_snapshot()
	return true


func _transport(operation: String, message: Variant) -> void:
	if operation != "send":
		_room_request = {"operation": operation, "value": message}
		return
	if _hold_receipt:
		return
	if message.type == "coop.signal":
		_signals.append(message.duplicate(true))
		return
	if message.type == "battle.preview":
		var quote := _room.preview("1", _generation["1"], message.payload)
		quote.request_id = message.request_id
		var response := {"type": "battle.preview", "data": quote}
		if _hold_previews:
			_held_previews.append(response)
		else:
			_page.receive.call_deferred(response)
		return
	message.command_id = CoopProtocol.new_uuid()
	_commands.append(message.duplicate(true))
	var receipt := _room.submit("1", _generation["1"], message, _now, {"match_id": MATCH, "seed": "42", "random_targets": true, "end_action_version": 2 if "--weekly" in OS.get_cmdline_user_args() else 1})
	_check(receipt.accepted, "UI command accepted: " + str(message.action))
	_page.receive({"type": "receipt", "data": receipt})
	_snapshot()


func _snapshot() -> void:
	var snapshot: Dictionary = SnapshotCodec.normalize_numbers(JSON.parse_string(JSON.stringify(_room.snapshot("1", int(_page.room.get("revision", -1))))))
	_page.receive({"type": snapshot.type, "data": snapshot})


func _submit(account: String, action: String, payload: Dictionary) -> void:
	var view := _room.snapshot(account)
	_now += 1
	var response := _room.submit(account, _generation[account], {
		"type": "command", "protocol_version": 1, "room_id": ROOM, "match_id": view.match_id,
		"phase_id": view.phase_id, "expected_revision": view.revision, "expected_seat_revision": view.seat_revision,
		"command_id": CoopProtocol.new_uuid(), "action": action, "payload": payload,
	}, _now, {})
	_check(response.accepted, "peer command accepted: " + action)


func _capture(scene: String) -> void:
	for _frame in 5:
		await process_frame
	if DisplayServer.get_name() == "headless" or not OS.has_environment("KAPAI_TEST_CAPTURES"):
		return
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	var path := OS.get_environment("KAPAI_TEST_CAPTURES").path_join("%s-%s-%d.png" % [scene, str(root.size), roundi(UiStyle.text_scale * 100)])
	_check(image.save_png(path) == OK, "capture " + scene)


func _check(ok: bool, explanation: String) -> void:
	_checks += 1
	if not ok:
		_failures.append(explanation)
		print("CHECK_FAILED: ", explanation)


func _check_target(uid: String) -> void:
	var button: Button = _page._buttons[uid]
	var rect := button.get_global_rect()
	_check(rect.size.y >= 44 and rect.position.x >= 0.0 and rect.end.x <= root.size.x,
		uid + " is at least 44 pixels high and fits the screen width")


func _check_body_target_visible(uid: String) -> void:
	var button: Button = _page._buttons[uid]
	_check(button.get_global_rect().end.y <= _page._scroll.get_global_rect().end.y,
		uid + " fits in the initial scroll area")
