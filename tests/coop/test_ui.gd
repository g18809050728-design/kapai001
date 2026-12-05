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
var _room_request: Dictionary = {}


func _initialize() -> void:
	_verify.call_deferred()


func _verify() -> void:
	var loaded := GameSession.load_production_content()
	if not loaded.ok:
		quit(1)
		return
	_room = CoopLobby.new(ROOM, loaded.data)
	root.size = Vector2i(800, 450) if "--phone" in OS.get_cmdline_user_args() else Vector2i(1280, 800)
	UiStyle.web_touch = "--phone" in OS.get_cmdline_user_args()
	UiStyle.text_scale = float(OS.get_environment("KAPAI_TEST_TEXT_SCALE")) if OS.has_environment("KAPAI_TEST_TEXT_SCALE") else 1.0
	_page = CoopPage.new()
	_page.theme = UiStyle.make_theme()
	root.add_child(_page)
	_page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_page.transport_requested.connect(_transport)
	await _test_directory()
	_page.render({"coop_create": true, "presentation": {"animation_speed": 0}})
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
	for index in 4:
		var account := str(index + 1)
		_room.join(account, CHARACTERS[index])
		_generation[account] = _room.attach(account, _now).generation
	_page.receive({"type": "opening", "data": {"room_id": ROOM, "invite_code": "readonly_invite_code"}})
	_snapshot()
	_hold_receipt = true
	_check(_page.press("coop:character:P01"), "first action enters the pending state")
	_snapshot()
	_check(not _page.press("coop:character:P02"), "another room snapshot keeps actions locked while receipt is pending")
	_hold_receipt = false
	_page.receive({"type": "receipt", "data": {"accepted": false, "error": "TEMPORARILY_UNAVAILABLE"}})
	_check(_page.press("coop:character:P01") and _room.snapshot("1").seats[0].character_id == "P01", "character selected from lobby UI")
	_check(_page.press("coop:ready") and _room.snapshot("1").seats[0].ready, "ready sent through UI")
	for index in range(1, 4):
		var account := str(index + 1)
		_submit(account, "lobby.set_character", {"character_id": CHARACTERS[index]})
		_submit(account, "lobby.set_ready", {"ready": true})
	_snapshot()
	await _capture("lobby")
	_check_target("coop:start")
	_check_target("coop:ready")
	_check_body_target_visible("coop:character:P01")
	_check(_page.press("coop:start") and _room.snapshot("1").phase == "route_vote", "host starts with four ready seats")
	var id: String = _room.snapshot("1").reachable_node_ids[0]
	await _capture("route")
	_check(_page.press("coop:node:" + id), "route stamp can be selected")
	_check(_page.press("coop:vote") and _room.snapshot("1").vote == id, "route vote submitted")
	_check(not _page.press("coop:vote"), "current vote cannot be duplicated by UI")
	for index in range(2, 5):
		_submit(str(index), "route.vote", {"node_id": id})
	_snapshot()
	await _capture("battle")
	var state := _room.snapshot("1")
	_check(state.phase == "battle" and is_instance_valid(_page._battle), "battle screen from real room snapshot")
	if is_instance_valid(_page._battle):
		var hand := _page._battle._hand_scroll as ScrollContainer
		_check(is_instance_valid(hand) and hand.get_global_rect().end.y <= root.size.y, "hand stays within the first screen")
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
			_check(_page.press("coop:battle:play"), "server-approved card is submitted")
			_check(_room.snapshot("1").revision > state.revision, "actual rule engine advanced")
		_check(_page.press("coop:battle:end"), "end action sends a real command")
	_snapshot()
	_check(not _page.press("coop:battle:end"), "ended seat cannot end another action")
	for index in range(1, 5):
		_submit(str(index), "room.suspend_confirm", {})
	_snapshot()
	_check(_room.snapshot("1").status == "suspended" and _page._buttons.has("coop:resume"), "suspended state has a restore control")
	await _capture("suspended")
	_check(_page.press("coop:resume") and _room.snapshot("1").status == "running", "resumes original battle")
	await _test_rooms(loaded.data)
	for failure in _failures:
		push_error(failure)
	print("Coop UI: %d checks, %d failures, commands %s" % [_checks, _failures.size(), JSON.stringify(_commands)])
	quit(0 if _failures.is_empty() else 1)


func _test_directory() -> void:
	_page.render({"coop_create": true, "coop_lobby": true})
	var public_room := {"room_id": ROOM, "host_name": "队友", "seats": 1, "capacity": 4, "joined": false,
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
	await _capture("team-room-create")
	_check_target("coop:form:submit")
	_check(_page.press("coop:form:submit") and _room_request == {"operation": "create", "value": {"is_public": true}},
		"public room creation supports an empty password")
	_page.receive({"type": "lobby", "data": []})


func _test_rooms(catalog: ContentDB) -> void:
	if not _open_fixture(catalog, "event", "V04"):
		return
	await _capture("event-vote")
	_check(_page.press("coop:event.vote:upgrade_work"), "event vote uses the production event and branch")
	var event_id: String = _room.snapshot("1").event_instance_id
	for number in range(2, 5):
		_submit(str(number), "event.vote", {"event_instance_id": event_id, "branch_id": "upgrade_work"})
	_snapshot()
	await _capture("event-confirm")
	_check(_page.press("coop:event:confirm"), "V04 can be confirmed with the actual payment and candidates")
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
	_check(_page.press("coop:shop:leave"), "shop can be left individually")
	_check(_room.snapshot("1").confirmed_seats.has(1), "leaving shop displays waiting for other seats")

	_room._match = _room._match.abandon()
	_room._revision += 1
	_snapshot()
	await _capture("settled")
	_check(_page._buttons.has("coop:result:deck"), "settlement offers access to the personal deck")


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
	if message.type == "battle.preview":
		var quote := _room.preview("1", _generation["1"], message.payload)
		quote.request_id = message.request_id
		_page.receive.call_deferred({"type": "battle.preview", "data": quote})
		return
	message.command_id = CoopProtocol.new_uuid()
	_commands.append(message.duplicate(true))
	var receipt := _room.submit("1", _generation["1"], message, _now, {"match_id": MATCH, "seed": "42"})
	_check(receipt.accepted, "UI command accepted: " + str(message.action))
	_page.receive({"type": "receipt", "data": receipt})
	_snapshot()


func _snapshot() -> void:
	var snapshot: Dictionary = SnapshotCodec.normalize_numbers(JSON.parse_string(JSON.stringify(_room.snapshot("1"))))
	_page.receive({"type": "room_snapshot", "data": snapshot})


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


func _check_target(uid: String) -> void:
	var button: Button = _page._buttons[uid]
	var rect := button.get_global_rect()
	_check(rect.size.y >= 44 and rect.position.x >= 0.0 and rect.end.x <= root.size.x,
		uid + " is at least 44 pixels high and fits the screen width")


func _check_body_target_visible(uid: String) -> void:
	var button: Button = _page._buttons[uid]
	_check(button.get_global_rect().end.y <= _page._scroll.get_global_rect().end.y,
		uid + " fits in the initial scroll area")
