extends SceneTree

var fixtures = preload("res://tools/event_polish_fixtures.gd").new()
var checks := 0
var failures: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	UiStyle.web_touch = true
	node_added.connect(MobileScroll.prepare_node)
	for dims in [Vector2i(844, 390), Vector2i(568, 320), Vector2i(740, 278)]:
		root.size = dims
		for room in ["L", "R", "S", "V01", "V03", "V04", "V10"]:
			var shell: GameShell = fixtures.room("E", room) if room.begins_with("V") else fixtures.room(room)
			if room.begins_with("V"):
				for percent in [100, 125, 150]:
					shell.session.update_settings({"presentation": {"text_scale": percent, "reduced_motion": true, "animation_speed": 0}})
					shell._apply_presentation()
					shell.refresh()
					await _settle()
					print(dims, " ", percent, " ", room)
					await _event(shell, room)
				shell.free()
				continue
			var scale := 150 if dims.x == 568 else 100
			shell.session.update_settings({"presentation": {"text_scale": scale, "reduced_motion": true, "animation_speed": 0}})
			shell._apply_presentation()
			shell.refresh()
			await _settle()
			print(dims, " ", scale, " ", room)
			if room == "S":
				await _shop(shell)
			else:
				await _upgrade(shell, room)
			shell.free()
	failures.append_array(fixtures.failures)
	for failure in failures:
		push_error(failure)
	print("MOBILE_ROOM_CHECKS=", checks, " failures=", failures.size())
	quit(0 if failures.is_empty() else 1)


func _upgrade(shell: GameShell, room: String) -> void:
	var page := shell.page as UiExperiencePage
	var before: String = fixtures.helpers.fingerprint(shell.session)
	var confirm := "campaign:confirm" if room == "L" else "rest:confirm"
	var prefix := "campaign:upgrade:" if room == "L" else "rest:upgrade:"
	await _tap(page._buttons["campaign:mode:upgrade" if room == "L" else "rest:option:upgrade"])
	_check(_visible(page, confirm) and page._buttons[confirm].disabled, "empty choice blocked")
	var keys := page.button_uids().filter(func(uid): return uid.begins_with(prefix))
	if keys.is_empty():
		_check(false, "deck opens by touch")
		return
	page._scroll.scroll_vertical = 9999
	await _settle()
	var bottom := page._scroll.scroll_vertical
	await _tap(page._buttons[keys.back()])
	if not page._buttons.has("target:change"):
		_check(false, "last card opens comparison")
		return
	_check(page._scroll.scroll_vertical == 0, "comparison opens at top")
	await _tap(page._buttons["target:change"])
	_check(bottom > 0 and page._scroll.scroll_vertical == bottom, "change card restores list position")
	_check(page._buttons[confirm].disabled, "change clears the old draft")
	page._scroll.scroll_vertical = 0
	await _settle()
	await _tap(page._buttons[keys.front()])
	var current := page.find_child("CurrentEffect", true, false) as Label
	var after := page.find_child("UpgradeEffect", true, false) as Label
	_check(current != null and after != null and current.text != after.text, "two actual effects")
	for effect in [current, after]:
		_check(effect != null and page._scroll.get_global_rect().grow(1).encloses(effect.get_global_rect()), "both effects readable immediately")
	_check(_visible(page, confirm) and _visible(page, "target:change"), "fixed comparison controls")
	_check(fixtures.helpers.fingerprint(shell.session) == before, "reading and changing cards preserves the run")
	var card_id := str(keys.front()).trim_prefix(prefix)
	var revision := shell.session.get_view().revision
	await _tap(page._buttons[confirm])
	var result := shell.session.get_view()
	_check(result.revision == revision + 1, "one upgrade submitted")
	_check(result.run.cards.any(func(card): return card.card_id == card_id and int(card.upgrade_level) == 1), "selected instance upgraded")


func _shop(shell: GameShell) -> void:
	var page := shell.page as UiExperiencePage
	var before: String = fixtures.helpers.fingerprint(shell.session)
	var stocks: Array = page.view.shop.stocks
	for stock in stocks:
		var price := page.find_child("StockPrice_" + str(stock.stock_id).validate_node_name(), true, false) as Label
		_check(price and price.text.contains(str(stock.price)) and page._scroll.get_global_rect().grow(1).encloses(price.get_global_rect()), "shelf price visible")
	await _tap(page._buttons["shop:removal"])
	_check(page._buttons["shop:confirm"].disabled, "cannot remove without selecting")
	await _tap(page._buttons["shop:removal"])
	var pick := "shop:pick:" + str(stocks[0].stock_id)
	await _tap(page._buttons[pick])
	_check(_visible(page, "shop:back") and _visible(page, "shop:confirm"), "shop preview controls")
	if not page._buttons.has("shop:back"):
		return
	await _tap(page._buttons["shop:back"])
	_check(before == fixtures.helpers.fingerprint(shell.session), "browsing has no side effects")
	await _tap(page._buttons[pick])
	var money: int = page.view.money
	await _tap(page._buttons["shop:confirm"])
	_check(shell.session.get_view().run.money == money - int(stocks[0].price), "exact purchase price")
	_check(shell.page._buttons.has("shop:leave"), "returns to shelf after purchase")
	if shell.page._buttons.has(pick):
		shell.press(pick)
		_check(shell.page._buttons["shop:confirm"].disabled, "sold stock cannot be bought twice")


func _event(shell: GameShell, room: String) -> void:
	var page := shell.page as UiExperiencePage
	var before: String = fixtures.helpers.fingerprint(shell.session)
	var reading := page.find_child("StoryReading", true, false) as ScrollContainer
	_check(is_instance_valid(reading) and not reading.get_global_rect().intersects(page._scroll.get_global_rect()), "independent reading region")
	_check(not reading.get_v_scroll_bar().visible, room + " full narrative on first screen")
	_check(not page._scroll.get_v_scroll_bar().visible, room + " no action scrolling")
	for option in page.view.event.options:
		var key := "event:option:leave" if option.option_id == "leave" else "event:" + str(option.option_id)
		var action := page._buttons[key] as Button
		_check(_visible(page, key) and page._scroll.get_global_rect().encloses(action.get_global_rect()), key + " fully visible")
		for line in action.find_children("*", "Label", true, false):
			_check(action.get_global_rect().grow(1).encloses(line.get_global_rect()), key + " caption inside action")
	_check(page.button_text("event:option:leave").find("\n") == -1, "leave has no redundant hint")
	if room == "V03":
		var drop := page.button_text("event:drop")
		_check(page._buttons["event:drop"].disabled and drop.contains("5") and drop.contains("精力") and drop.contains("没有符合条件"), "disabled choice explains cost and condition")
	var original := page._scroll.get_global_rect()
	await _tap(page._buttons["story:read"])
	_check(not page._scroll.is_visible_in_tree() and reading.size.x >= page.size.x - 50, "full text uses the window")
	await _tap(page._buttons["story:read"])
	_check(page._scroll.is_visible_in_tree() and page._scroll.get_global_rect() == original, "back restores event choices")
	if room == "V10":
		return
	var uid := str({"V01": "event:travel", "V03": "event:consult", "V04": "event:upgrade_work"}[room])
	_check(_visible(page, uid), "event choice visible")
	await _tap(page._buttons[uid])
	_check(_visible(page, "event:confirm") and _visible(page, "selection:cancel"), "fixed event actions")
	if room == "V04":
		var titles := page.find_children("ComparisonTitle", "Label", true, false)
		_check(titles.size() == 2 and titles[0].text.contains("×4") and titles[1].text != titles[0].text, "four starters grouped, distinct work card retained")
		_check(not page._scroll.get_v_scroll_bar().visible, "both upgrade groups on first screen")
		for side in ["CurrentEffect", "UpgradeEffect"]:
			var shown := page.find_children(side, "Label", true, false)
			_check(shown.size() == 2, "both variants shown for " + side)
			for label in shown:
				_check(page._scroll.get_global_rect().grow(1).encloses(label.get_global_rect()), "complete effect in view: " + side)
		var price := page.find_child("RoomSummary", true, false) as Label
		_check(price.text.contains("精力 6") and price.text.contains("5 张"), "all copies counted and charged once")
		_check(page.action_draft("event:confirm").payload.selection_ids.is_empty(), "batch has no individual target")
	await _tap(page._buttons["selection:cancel"])
	_check(fixtures.helpers.fingerprint(shell.session) == before and _visible(page, uid), "event cancelled safely")
	if room == "V04" and UiStyle.text_scale == 1.5:
		var revision := shell.session.get_view().revision
		var vitality := int(page.view.vitality)
		await _tap(page._buttons[uid])
		await _tap(page._buttons["event:confirm"])
		var result := shell.session.get_view()
		_check(result.revision == revision + 1 and result.run.vitality == vitality - 6, "single paid batch command")
		_check(result.run.cards.filter(func(card): return int(card.upgrade_level) == 1).size() == 5, "all five real instances upgraded")


func _visible(page: UiPage, uid: String) -> bool:
	var button := page._buttons.get(uid) as Button
	return is_instance_valid(button) and button.is_visible_in_tree() and button.size.y >= 44 and page.get_global_rect().encloses(button.get_global_rect())


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append("%s %s %s" % [root.size, UiStyle.text_scale, label])


func _tap(control: Control) -> void:
	var point := control.get_global_rect().get_center()
	for pressed in [true, false]:
		var event := InputEventScreenTouch.new()
		event.pressed = pressed
		event.position = point
		Input.parse_input_event(event)
		await process_frame
	await _settle()


func _settle() -> void:
	for frame in 8:
		await process_frame
