extends SceneTree

const OUT := "res://artifacts/verification/selection-space-20261212"
var helper = preload("res://tests/suites/test_ui_shell_pages.gd").new()
var runner = preload("res://tests/suites/test_four_year.gd").new()
var failures: Array[String] = []
var checks := 0
var capture := false
var geometry: Array = []

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	capture = "--capture" in OS.get_cmdline_user_args()
	failures.append_array(runner.run())
	print("Controlled four-year checkpoints ready")
	node_added.connect(MobileScroll.prepare_node)
	for dims in [Vector2i(1280, 800), Vector2i(960, 600), Vector2i(844, 390), Vector2i(740, 278), Vector2i(568, 320)]:
		root.size = dims
		UiStyle.web_touch = dims.x < 900
		for percent in [100, 125, 150]:
			for kind in ["reward", "direction", "grand"]:
				await _case(kind, percent)
	for failure in failures:
		push_error(failure)
	var file := FileAccess.open(OUT + "/geometry.json", FileAccess.WRITE)
	file.store_string(JSON.stringify(geometry, "\t"))
	print("SELECTION_SPACE_CHECKS=", checks, " failures=", failures.size())
	quit(0 if failures.is_empty() else 1)

func _case(kind: String, percent: int) -> void:
	print("CASE=", root.size, " ", percent, " ", kind)
	var session := GameSession.new(SaveStore.new("user://selection-space-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()]))
	session.update_settings({"autosave": false, "presentation": {"text_scale": percent, "reduced_motion": true, "animation_speed": 0}})
	session.start_run(StartRunRequest.new("P02", &"normal", "campus_four_year", "42"))
	var run: RunState = runner.active_checkpoint("grand" if kind == "reward" else kind, session._catalog)
	if kind == "reward":
		run.campaign.pending = {}
		run.pending_reward = RewardOffer.new({"offer_id": "selection-space-reward", "source_node_id": run.current_node_id, "items": [{"item_id": "cards", "kind": "card", "status": "pending", "candidates": ["R3-P04-01", "R3-P04-02", "R3-P04-03"], "skippable": true}], "meta": {"money": 15}})
	session._state.run = run
	session._state.random_snapshot = runner._rng.duplicate(true)
	var shell: GameShell = helper.attach_shell(session)
	shell.show_screen("")
	await _settle()
	var before: String = helper.fingerprint(session)
	if kind == "grand":
		_check(shell.press("campaign:category:cards"), "open cards category")
		await _settle()
	var page := shell.page as UiExperiencePage
	var title := page.find_child("TopPageTitle", true, false) as Label
	_check(title != null and page._toolbar.get_global_rect().encloses(title.get_global_rect()), "title inside toolbar")
	_check(not page.header.is_visible_in_tree() and page._scroll.position.y <= 65, "no heading row below toolbar")
	_check(page.footer.size.y <= 50, "idle actions use one row")
	_check(not page._toolbar.find_child("TopJourney", true, false).visible if kind == "direction" else true, "direction journey removed")
	var heading := page.find_child("TopPageHeading", true, false) as Control
	var belt := page.find_child("RelicBeltScroll", true, false) as Control
	_check(not heading.get_global_rect().intersects(belt.get_global_rect()), "heading avoids relic belt")
	_check(page._toolbar.get_global_rect().encloses(heading.get_global_rect()), "whole heading inside toolbar")
	_check(page._toolbar.get_global_rect().size.y <= 61 and page.get_global_rect().encloses(page._toolbar.get_global_rect()), "toolbar stays on screen")
	if kind == "reward":
		var summary := page.find_child("TopPageSummary", true, false) as Label
		_check(summary != null and summary.text.contains("15") and page._toolbar.get_global_rect().encloses(summary.get_global_rect()), "reward summary in toolbar")
	if kind == "grand":
		_check(not page._buttons.has("campaign:category:resources"), "no category strip over cards")
	for card in page.body.find_children("*", "UiOfferCard", true, false):
		_check(page._scroll.get_global_rect().grow(1).encloses(card.get_global_rect()), "whole candidate visible")
	for row in page.footer.get_children():
		for button in row.get_children():
			if button is Button:
				_check(button.size.y >= 44 and page.get_global_rect().encloses(button.get_global_rect()), "fixed action visible")
	geometry.append({"kind": kind, "size": str(root.size), "scale": percent, "content": str(page._scroll.get_global_rect()), "footer": str(page.footer.get_global_rect()), "heading": str(heading.get_global_rect())})
	if capture:
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(OUT + "/%s-%dx%d-%d.png" % [kind, root.size.x, root.size.y, percent])
	var pick := "campaign:theory" if kind == "direction" else ("reward:cards:pick:R3-P04-01" if kind == "reward" else "campaign:claim:" + str(page.view.campaign_offer.candidates[0]))
	if UiStyle.web_touch and percent == 150:
		page._scroll.ensure_control_visible(page._buttons[pick])
		await _settle()
		var point: Vector2 = page._buttons[pick].get_global_rect().get_center()
		for pressed in [true, false]:
			var event := InputEventScreenTouch.new()
			event.pressed = pressed
			event.position = point
			Input.parse_input_event(event)
			await process_frame
	else:
		_check(shell.press(pick), "preselect candidate")
	await _settle()
	_check(not shell.page._buttons["reward:cards:claim" if kind == "reward" else "campaign:confirm"].disabled, "selection enables final confirmation")
	_check(helper.fingerprint(session) == before, "browsing preserves state and RNG")
	if kind == "grand":
		_check(shell.press("campaign:back"), "return categories")
		_check(shell.page._buttons.has("campaign:category:resources") and shell.page._buttons.has("campaign:category:deck"), "other categories accessible")
		_check(shell.press("campaign:category:cards") and shell.press(pick), "return to cards")
	else:
		_check(shell.press("selection:cancel"), "cancel preselection")
		_check(helper.fingerprint(session) == before, "cancel preserves state")
		_check(shell.press(pick), "reselect")
	if kind == "reward":
		_check(shell.press("reward:cards:skip"), "skip confirmation opens")
		_check(helper.fingerprint(session) == before, "skip prompt is read only")
		_check(shell.press("selection:cancel"), "skip cancelled")
	var revision := session.get_view().revision
	var confirm := "reward:cards:claim" if kind == "reward" else "campaign:confirm"
	_check(shell.press(confirm), "final confirmation accepted")
	_check(session.get_view().revision == revision + 1, "exactly one command committed")
	shell.free()
	await _settle()

func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append("%s %s: %s" % [root.size, UiStyle.text_scale, label])

func _settle() -> void:
	for frame in 12:
		await process_frame
