extends SceneTree

const OUT := "res://artifacts/verification/acquire-card-hold-20261213/"
const CoopPage = preload("res://src/ui/coop_page.gd")
const CoopActions = preload("res://src/ui/coop_room_actions.gd")
var helpers = preload("res://tests/suites/test_ui_shell_pages.gd").new()
var runner = preload("res://tests/suites/test_four_year.gd").new()
var fixtures = preload("res://tools/event_polish_fixtures.gd").new()
var checks := 0
var failures: Array[String] = []
var capture := false
var content: ContentDB
var grand_checkpoint: RunState
var pack_views: Dictionary = {}

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	capture = "--capture" in OS.get_cmdline_user_args()
	node_added.connect(MobileScroll.prepare_node)
	content = GameSession.load_production_content().data
	if "--reuse-checkpoint" in OS.get_cmdline_user_args():
		var saved: Dictionary = SnapshotCodec.normalize_numbers(JSON.parse_string(FileAccess.get_file_as_string(OUT + "checkpoint.json")))
		var decoded := RunCodec.decode(saved.run,content)
		_check(decoded.ok,"captured real annual checkpoint decodes")
		if not decoded.ok:
			quit(1)
			return
		grand_checkpoint = decoded.data
		runner._rng = saved.rng
	else:
		failures.append_array(runner.run())
		grand_checkpoint = runner.active_checkpoint("grand",content)
	print("CONTROLLED_CHECKPOINTS_READY")
	var checkpoint_file := FileAccess.open(OUT + "checkpoint.json", FileAccess.WRITE)
	checkpoint_file.store_string(JSON.stringify({"run":grand_checkpoint.to_dictionary(),"rng":runner._rng}))
	checkpoint_file.close()
	UiStyle.web_touch = true
	if "--gestures-only" in OS.get_cmdline_user_args():
		root.size = Vector2i(568,320)
		await _gestures()
		await _scrolling()
		for failure in failures: push_error(failure)
		print("ACQUIRE_GESTURES checks=%d failures=%d" % [checks,failures.size()])
		quit(0 if failures.is_empty() else 1)
		return
	for dims in ([] if "--extras-only" in OS.get_cmdline_user_args() else [Vector2i(568,320), Vector2i(740,278), Vector2i(844,390)]):
		root.size = dims
		for percent in [100,125,150]:
			for kind in ["grand", "reward"]:
				var shell := _checkpoint(kind, percent)
				await _settle()
				var page := shell.page as UiExperiencePage
				if kind == "grand":
					shell.press("campaign:category:cards")
					await _settle()
				var prefix := "campaign:claim:" if kind == "grand" else "reward:cards:pick:"
				var uid: String = page.button_uids().filter(func(key): return key.begins_with(prefix))[0]
				var before: String = helpers.fingerprint(shell.session)
				await _inspect(page, uid, "%s-%dx%d-%d" % [kind,dims.x,dims.y,percent])
				_check(helpers.fingerprint(shell.session) == before, kind + " hold preserves complete run/RNG")
				await _tap(page._buttons[uid])
				_check(page._choices.get("campaign:target" if kind == "grand" else "cards", "") != "", kind + " short tap still preselects")
				var other: String = page.button_uids().filter(func(key): return key.begins_with(prefix) and key != uid)[0]
				await _inspect(page, other, kind + "-selection-preserved")
				var revision: int = shell.session.get_view().revision
				await _tap(page._buttons["campaign:confirm" if kind == "grand" else "reward:cards:claim"])
				_check(shell.session.get_view().revision == revision + 1, kind + " real final confirmation submits once")
				shell.free()
	if "--matrix-only" in OS.get_cmdline_user_args():
		for failure in failures: push_error(failure)
		print("ACQUIRE_MATRIX checks=%d failures=%d" % [checks,failures.size()])
		quit(0 if failures.is_empty() else 1)
		return
	if "--extras-only" in OS.get_cmdline_user_args():
		pack_views = SnapshotCodec.normalize_numbers(JSON.parse_string(FileAccess.get_file_as_string(OUT+"pack-views.json")))
	root.size = Vector2i(568,320)
	UiStyle.text_scale = 1.0
	for event_id in ["V01","V03"]:
		var shell: GameShell = fixtures.room("E",event_id)
		var page := shell.page as UiExperiencePage
		await _settle()
		shell.press("event:travel" if event_id == "V01" else "event:consult")
		await _settle()
		var uid: String = page.button_uids().filter(func(key): return key.contains(":pick:"))[0]
		var before: String = helpers.fingerprint(shell.session)
		await _inspect(page, uid, event_id)
		_check(helpers.fingerprint(shell.session) == before, event_id + " reading is read only")
		await _tap(page._buttons[uid])
		var revision: int = shell.session.get_view().revision
		await _tap(page._buttons["event:confirm"])
		_check(shell.session.get_view().revision == revision + 1, event_id + " original gain-card confirmation works once")
		shell.free()
	var shop_shell: GameShell = fixtures.room("S")
	await _settle()
	var shop_page := shop_shell.page as UiExperiencePage
	var stock: Dictionary = shop_page.view.shop.stocks.filter(func(item): return item.kind == "card")[0]
	var shop_before: String = helpers.fingerprint(shop_shell.session)
	await _inspect(shop_page, "shop:pick:" + str(stock.stock_id), "shop-shelf")
	await _tap(shop_page._buttons["shop:pick:" + str(stock.stock_id)])
	await _inspect(shop_page, "shop:pick:" + str(stock.stock_id), "shop-product")
	_check(helpers.fingerprint(shop_shell.session) == shop_before, "shop holding never buys or charges")
	var shop_view: Dictionary = shop_page.view.duplicate(true)
	shop_shell.free()
	for room in ["R","L"]:
		var shell: GameShell = fixtures.room(room)
		await _settle()
		shell.press("rest:option:upgrade" if room == "R" else "campaign:mode:upgrade")
		await _settle()
		var page := shell.page as UiExperiencePage
		var uid: String = page.button_uids().filter(func(key): return key.begins_with("rest:upgrade:" if room == "R" else "campaign:upgrade:"))[0]
		await _inspect(page, uid, room + "-upgrade-picker")
		shell.free()
	await _coop(shop_view)
	await _gestures()
	await _scrolling()
	failures.append_array(fixtures.failures)
	var views_file := FileAccess.open(OUT + "pack-views.json", FileAccess.WRITE)
	views_file.store_string(JSON.stringify(pack_views))
	for failure in failures: push_error(failure)
	print("ACQUIRE_CARD_HOLD checks=%d failures=%d" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

func _checkpoint(kind: String, percent: int) -> GameShell:
	var session := GameSession.new(SaveStore.new("user://card-hold-%d-%d" % [OS.get_process_id(),Time.get_ticks_usec()]))
	session.update_settings({"autosave":false,"presentation":{"text_scale":percent,"reduced_motion":true,"animation_speed":0}})
	session.start_run(StartRunRequest.new("P02", &"normal", "campus_four_year", "42"))
	var run := grand_checkpoint.copy_for_write()
	if kind == "reward":
		run.campaign.pending = {}
		run.pending_reward = RewardOffer.new({"offer_id":"hold-reward", "source_node_id":run.current_node_id,"items":[{"item_id":"cards","kind":"card","status":"pending","candidates":["R3-P03-14","R3-P03-01","R3-P03-02"],"skippable":true}],"meta":{"money":15}})
	session._state.run = run
	session._state.random_snapshot = runner._rng.duplicate(true)
	var shell: GameShell = helpers.attach_shell(session)
	shell.show_screen("")
	return shell

func _inspect(page: UiPage, uid: String, label: String) -> void:
	print("HOLD_CASE=", label)
	if page is UiExperiencePage:
		pack_views[label] = {"screen":page.screen,"view":page.view.duplicate(true),"choices":page._choices.duplicate(true),"uid":uid}
	var card := page._buttons[uid] as UiOfferCard
	await _reveal(card)
	var choices: Dictionary = page._choices.duplicate(true) if page is UiExperiencePage else page.selections.duplicate(true)
	var point := card.get_global_rect().intersection(Rect2(Vector2.ZERO,Vector2(root.size))).get_center()
	_touch(point,true)
	await create_timer(.62).timeout
	_check(is_instance_valid(page._card_preview) and page._preview_pinned, label + " long hold opens pinned details")
	_touch(point,false)
	await _settle()
	_check(is_instance_valid(page._card_preview), label + " release keeps reading open")
	_check((page._choices if page is UiExperiencePage else page.selections) == choices, label + " hold/release never changes selection")
	if not is_instance_valid(page._card_preview): return
	var intro := page._card_preview.get_node("CardIntroduction")
	_check(intro.title.text == UiStyle.label(card.definition_id), label + " correct card title")
	_check(not intro.effects.get_parsed_text().is_empty(), label + " full actual effect content")
	_check(Rect2(Vector2.ZERO,Vector2(root.size)).encloses(page._card_preview.get_global_rect()), label + " modal fits phone")
	_check(page._buttons["card:pin"].size.y >= 44, label + " usable close target")
	if capture and label.begins_with("grand-"):
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(OUT + label + ".png")
	await _tap(page._buttons["card:pin"])
	_check(not is_instance_valid(page._card_preview), label + " next independent close touch works")
	_check((page._choices if page is UiExperiencePage else page.selections) == choices, label + " closing preserves previous selection")

func _coop(shop_view: Dictionary) -> void:
	var page := CoopPage.new()
	page.theme = UiStyle.make_theme()
	page.size = root.size
	root.add_child(page)
	page.reset_page("")
	var commands: Array = []
	page.transport_requested.connect(func(op,value): commands.append([op,value]))
	var detail: Dictionary = content.get_definition("card","R3-P03-14").data
	var personal := {"pending_reward":{"offer_id":"coop-hold","items":[{"item_id":"cards","kind":"card","status":"pending","candidates":["R3-P03-14"],"candidate_details":{"R3-P03-14":detail}}]}}
	CoopActions._reward(page,page.body,personal)
	await _settle()
	await _inspect(page,"coop:pick:reward:cards:R3-P03-14","coop-reward")
	page.reset_page("")
	page.selections["campaign"] = "card"
	CoopActions._campaign(page,page.body,{},pack_views["grand-568x320-100"].view,false)
	await _settle()
	var campaign_uid: String = page.button_uids().filter(func(key): return key.begins_with("coop:pick:campaign:card:"))[0]
	await _inspect(page,campaign_uid,"coop-grand")
	page.reset_page("")
	CoopActions._event(page,page.body,{"event_branch":"travel","event_instance_id":"hold-coop-event","seat_no":1},pack_views["V01"].view,false)
	await _settle()
	var event_uid: String = page.button_uids().filter(func(key): return key.begins_with("coop:pick:event:"))[0]
	await _inspect(page,event_uid,"coop-event")
	page.reset_page("")
	CoopActions._shop(page,page.body,{"current_node_id":"fixture"},shop_view)
	await _settle()
	var uid: String = page.button_uids().filter(func(key): return key.begins_with("coop:pick:shop:") and page._buttons[key] is UiOfferCard)[0]
	await _inspect(page,uid,"coop-shop")
	_check(commands.is_empty(), "cooperative holds send no network commands")
	page.free()

func _scrolling() -> void:
	# Headless/X11 have no touchscreen; enable the engine's native touch-scroll
	# branch, which a phone selects through its display server.
	var old_touch_emulation := Input.emulate_touch_from_mouse
	Input.emulate_touch_from_mouse = true
	var shell: GameShell = fixtures.room("R")
	await _settle()
	shell.press("rest:option:upgrade")
	await _settle()
	var page := shell.page as UiExperiencePage
	var uid: String = page.button_uids().filter(func(key): return key.begins_with("rest:upgrade:"))[0]
	await _reveal(page._buttons[uid])
	var point: Vector2 = page._buttons[uid].get_global_rect().intersection(page._scroll.get_global_rect()).get_center()
	var start := page._scroll.scroll_vertical
	_touch(point,true)
	for step in range(1,7):
		_drag(point - Vector2(0,step*12),Vector2(0,-12))
		await process_frame
	_touch(point - Vector2(0,72),false)
	await _settle()
	_check(page._scroll.scroll_vertical > start, "dragging shared cards still scrolls the real deck")
	_check(page._choices.get("rest:target", "") == "" and not is_instance_valid(page._card_preview), "scroll never selects or opens details")
	await _inspect(page,uid,"after-native-scroll")
	shell.free()
	Input.emulate_touch_from_mouse = old_touch_emulation

func _gestures() -> void:
	var shell := _checkpoint("reward",100)
	await _settle()
	var page := shell.page as UiExperiencePage
	var uid := "reward:cards:pick:R3-P03-14"
	await _reveal(page._buttons[uid])
	var point: Vector2 = page._buttons[uid].get_global_rect().get_center()
	# A small finger jitter still counts as holding. Other finger releases do not end it.
	_touch(point,true,3)
	_drag(point + Vector2(3,2),Vector2(3,2),3)
	_touch(point,false,8)
	await create_timer(.62).timeout
	_check(page._preview_pinned, "jitter and unrelated finger release preserve hold owner")
	_touch(point,false,3)
	await _settle()
	page.close_card_preview()
	await _settle()
	for canceled in [false,true]:
		point = page._buttons[uid].get_global_rect().get_center()
		_touch(point,true)
		if not canceled: _drag(point + Vector2(0,-45),Vector2(0,-45))
		else: _touch(point,false,0,true)
		await create_timer(.62).timeout
		_check(not is_instance_valid(page._card_preview), "drag/cancel does not open details")
		if not canceled: _touch(point + Vector2(0,-45),false)
		await _settle()
		_check(page._choices.get("cards","") == "", "drag/cancel does not select")
	# Exercise both engine orders for native and emulated releases explicitly.
	var old_emulation := Input.emulate_mouse_from_touch
	Input.emulate_mouse_from_touch = false
	await _reveal(page._buttons[uid])
	point = page._buttons[uid].get_global_rect().get_center()
	_touch(point,true)
	await create_timer(.62).timeout
	_check(page._preview_pinned,"native touch holds work without mouse emulation")
	_touch(point,false)
	await _settle()
	_check(page._preview_pinned and page._choices.get("cards","") == "", "native-only release remains read only")
	page.close_card_preview()
	await _settle()
	for mouse_first in [true,false]:
		await _reveal(page._buttons[uid])
		point = page._buttons[uid].get_global_rect().get_center()
		_mouse(point,true)
		_touch(point,true)
		await create_timer(.62).timeout
		_check(page._preview_pinned,"emulated mouse and touch share one hold")
		if mouse_first: _mouse(point,false)
		_touch(point,false)
		if not mouse_first: _mouse(point,false)
		await _settle()
		_check(page._preview_pinned and page._choices.get("cards","") == "", "either release order keeps modal and no selection")
		var close_point: Vector2 = page._buttons["card:pin"].get_global_rect().get_center()
		_mouse(close_point,true)
		_mouse(close_point,false)
		await _settle()
		_check(not is_instance_valid(page._card_preview), "following emulated close is never swallowed")
	Input.emulate_mouse_from_touch = old_emulation
	_touch(point,true)
	page._buttons[uid].notification(Control.NOTIFICATION_APPLICATION_FOCUS_OUT)
	await create_timer(.62).timeout
	_check(not is_instance_valid(page._card_preview), "focus loss cancels hold")
	_touch(point,false)
	await _settle()
	_check(page._choices.get("cards","") == "", "focus loss release does not select")
	_touch(point,true)
	page._buttons[uid].notification(Control.NOTIFICATION_APPLICATION_FOCUS_OUT)
	# Some mobile window switches never return the old release.
	_touch(point,true)
	await create_timer(.62).timeout
	_check(page._preview_pinned,"new gesture recovers after a missing focus-loss release")
	_touch(point,false)
	await _settle()
	page.close_card_preview()
	_touch(point,true)
	page.refresh_local()
	await create_timer(.62).timeout
	_touch(point,false)
	await _settle()
	_check(not is_instance_valid(page._card_preview) and page._choices.get("cards","") == "", "rebuild cancels pending hold")
	shell.free()

func _touch(point: Vector2, down: bool, finger: int = 0, canceled: bool = false) -> void:
	var event := InputEventScreenTouch.new()
	event.position = point
	event.pressed = down
	event.index = finger
	event.canceled = canceled
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func _drag(point: Vector2, relative: Vector2, finger: int = 0) -> void:
	var event := InputEventScreenDrag.new()
	event.position = point
	event.relative = relative
	event.screen_relative = relative
	event.index = finger
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func _mouse(point: Vector2, down: bool) -> void:
	var event := InputEventMouseButton.new()
	event.device = InputEvent.DEVICE_ID_EMULATION
	event.position = point
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = down
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func _reveal(card: Control) -> void:
	var ancestor := card.get_parent()
	while ancestor is Control:
		if ancestor is ScrollContainer: ancestor.ensure_control_visible(card)
		ancestor = ancestor.get_parent()
	await _settle()

func _tap(control: Control) -> void:
	await _reveal(control)
	var point := control.get_global_rect().get_center()
	_touch(point,true)
	_touch(point,false)
	await _settle()

func _settle() -> void:
	for i in 8: await process_frame

func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		print("FAILED ",label)
