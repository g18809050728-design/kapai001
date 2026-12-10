extends SceneTree

const Introduction = preload("res://src/ui/card_introduction.gd")
const OUT := "res://artifacts/verification/card-glossary-navigation-20261210"
var _checks := 0
var _failures: Array[String] = []
var _content: ContentDB


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var loaded := GameSession.load_production_content()
	if not loaded.ok:
		quit(1)
		return
	_content = loaded.data
	_verify_text()
	var smoke := "--smoke" in OS.get_cmdline_user_args()
	for dimensions in ([Vector2i(1280, 800), Vector2i(568, 320)] if smoke else [Vector2i(1280, 800), Vector2i(960, 600), Vector2i(844, 390), Vector2i(568, 320)]):
		root.size = dimensions
		UiStyle.web_touch = dimensions.y < 420
		for percent in ([100, 150] if smoke else [100, 125, 150]):
			UiStyle.text_scale = percent / 100.0
			await _fixture("R3-P03-14", percent, true)
			await _fixture("R3-P01-20", percent, false)
	UiStyle.text_scale = 1.0
	UiStyle.web_touch = false
	print("CARD_INTRODUCTION=", JSON.stringify({"checks": _checks, "failures": _failures}))
	quit(0 if _failures.is_empty() else 1)


func _verify_text() -> void:
	var detail: Dictionary = _content.get_definition("card", "R3-P03-14").data
	var source := UiContentText.describe_card(detail)
	var text := Introduction.body_text(detail, source)
	_check(not text.contains("/"), "screenshot card effects use paragraphs instead of slash separators")
	_check(not text.begins_with("作业"), "attribute header is removed from effect body")
	_check(UiContentText.describe_card(detail) == source, "display formatting never rewrites source or overrides")
	var ratios := "完成量 5 / 抽牌 1（需：引用 3/5，保留／消耗）\n费用按 1/2/3 增长"
	_check(Introduction.body_text({}, ratios) == "完成量 5\n抽牌 1（需：引用 3/5，保留／消耗）\n费用按 1/2/3 增长", "numeric ratios and parenthesized conditions survive effect splitting")
	var custom := "自定义条件：保留以下文字\n完成量5/抽牌1"
	_check(Introduction.body_text({}, custom) == "自定义条件：保留以下文字\n完成量5\n抽牌1", "user-edited text and unspaced separators remain readable")
	var intro := Introduction.new()
	intro.configure("R3-P03-14", {"type": "work", "cost": 0, "vitality_cost": 2, "upgrade_level": 1, "target": "all_tasks"}, "完成量 5", "", false, false)
	_check(intro.attributes.get_child(1).text == "专注  0", "zero focus is shown explicitly")
	_check(intro.attributes.get_child(2).text == "精力  2", "additional vitality cost remains explicit")
	_check(intro.attributes.get_child(3).text == "已升级", "upgrade state is separate from the card name")
	_check(intro.target.text.contains("全部任务"), "all-task targeting stays distinct from single targeting")
	_check(not intro.tabs.visible and not intro.toggle.visible, "empty glossary hides reading tabs")
	intro.free()
	var rich := RichTextLabel.new()
	Introduction.render_glossary(rich, "自由说明\n完成量：减少任务量\n保留追加条件\n抽牌:从牌堆抽取\n\n末尾说明")
	_check(rich.get_parsed_text() == "自由说明\n\n完成量\n减少任务量\n保留追加条件\n\n抽牌\n从牌堆抽取\n\n末尾说明", "glossary gives each term a heading while preserving free-form editor copy")
	rich.free()


func _fixture(id: String, percent: int, screenshot: bool) -> void:
	var page := UiExperiencePage.new()
	page.theme = UiStyle.make_theme()
	page.size = root.size
	root.add_child(page)
	page.screen = "reward"
	var detail: Dictionary = _content.get_definition("card", id).data
	page.render({"run_id": "introduction", "revision": 0, "cards": [], "relics": [], "pending_reward": {"offer_id": "fixture", "items": [{"item_id": "fixture", "kind": "card", "status": "pending", "candidates": [id], "candidate_details": {id: detail}, "skippable": true}]}})
	await _frames()
	var card := page._buttons["reward:fixture:pick:" + id] as UiOfferCard
	card.text = UiStyle.label(id) + " · 第13张"
	page._preview_card = card
	page._show_card_preview(true)
	await _frames()
	var panel := page._card_preview
	var intro := panel.get_node("CardIntroduction")
	var label := "%s-%dx%d-%d" % [id, root.size.x, root.size.y, percent]
	_check(panel.modulate.a > .99, label + " settled introduction is fully visible")
	_check(intro.title.text == UiStyle.label(id) and not intro.title.text.contains("第13张"), label + " name appears once without list ordinal")
	_check(intro.title.get_theme_font("font") is FontVariation, label + " title uses bold font")
	_check(intro.attributes.get_child(0).text == UiStyle.label(str(detail.type)), label + " type is separate")
	_check(intro.attributes.get_child(1).text.contains(str(detail.cost)), label + " actual focus cost is visible")
	_check(intro.target.text.begins_with("作用目标"), label + " target has its own row")
	_check(panel.get_global_rect().encloses(intro.title.get_global_rect()), label + " title fits panel")
	if not Rect2(Vector2.ZERO, Vector2(root.size)).encloses(panel.get_global_rect()):
		print("INTRO_GEOMETRY ", label, " panel=", panel.get_global_rect(), " min=", panel.get_combined_minimum_size(), " view=", intro.get_combined_minimum_size(), " scroll=", intro.scroll.size)
	_check(Rect2(Vector2.ZERO, Vector2(root.size)).encloses(panel.get_global_rect()), label + " complete panel fits viewport")
	_check(panel.get_global_rect().encloses(page._buttons["card:pin"].get_global_rect()), label + " cancel or close remains visible")
	_check(intro.scroll.size.y >= 30, label + " effect text retains a scrolling area")
	_check(intro.scroll.global_position.y >= intro.target.get_global_rect().end.y + 10, label + " effects are spaced below attributes")
	_check(not intro.effects.get_parsed_text().contains(" / "), label + " effects have no slash join")
	_check(intro.toggle.text == "名词解释" and intro.toggle.size.y >= 44, label + " glossary has a clear label and usable target")
	if screenshot:
		await _capture(label + "-collapsed")
	intro.scroll.scroll_vertical = 10000
	await _frames()
	var effects_position: int = intro.scroll.scroll_vertical
	var panel_bounds: Rect2 = panel.get_global_rect()
	var tab_bounds: Rect2 = intro.toggle.get_global_rect()
	_click(intro.toggle)
	await _frames()
	_check(intro.glossary_box.visible and intro.toggle.expanded and not intro.effect_tab.expanded, label + " glossary opens with an explicit active tab")
	_check(not intro.effects.visible and not intro.attributes.visible and not intro.target.visible, label + " glossary uses the complete reading area")
	_check(panel.get_global_rect() == panel_bounds and intro.toggle.get_global_rect() == tab_bounds, label + " switching keeps the panel and clicked tab stationary")
	_check(not intro.glossary.get_parsed_text().is_empty(), label + " glossary retains real terms")
	_check(panel.get_global_rect().encloses(intro.toggle.get_global_rect()), label + " glossary button remains visible after opening")
	_check(intro.scroll.get_v_scroll_bar().visible or intro.scroll.get_global_rect().encloses(intro.glossary_box.get_global_rect()), label + " expanded glossary is visible or scrollable")
	_check(intro.scroll.get_global_rect().intersects(intro.glossary_box.get_global_rect()), label + " opening the glossary actually reveals its text")
	_check(intro.glossary_box.global_position.y >= intro.scroll.global_position.y - 1, label + " glossary opens from its first entry")
	_check(intro.scroll.size.y >= (100 if root.size.y >= 600 else 54), label + " glossary has usable reading height")
	intro.scroll.scroll_vertical = 10000
	await _frames()
	var glossary_position: int = intro.scroll.scroll_vertical
	_click(intro.toggle)
	await _frames()
	_check(intro.scroll.scroll_vertical == glossary_position, label + " clicking the active glossary tab preserves reading position")
	_click(intro.effect_tab)
	await _frames()
	_check(intro.scroll.scroll_vertical == effects_position and intro.effects.visible, label + " effect tab restores the previous effect reading position")
	_click(intro.toggle)
	await _frames()
	_check(intro.scroll.scroll_vertical == glossary_position, label + " returning to glossary restores its independent reading position")
	intro.set_glossary_open(true, intro._terms.back())
	await _frames()
	_check(intro.glossary.get_parsed_text().contains(intro._terms.front()) and intro.glossary.get_parsed_text().contains(intro._terms.back()), label + " direct term lookup retains all entries")
	_check(intro.scroll.scroll_vertical > 0 or intro.scroll.get_v_scroll_bar().max_value <= intro.scroll.size.y, label + " direct term lookup reveals the requested entry")
	intro.set_glossary_open(true, intro._terms.front())
	await _frames()
	if screenshot:
		await _capture(label + "-expanded")
	intro.effect_tab.grab_focus()
	_key(KEY_ENTER)
	await _frames()
	_check(not intro.glossary_box.visible and not intro.toggle.expanded, label + " glossary closes again")
	page.press("card:pin")
	_check(not is_instance_valid(page._card_preview), label + " fixed panel can close")
	page.free()
	await _frames(2)


func _click(button: Button) -> void:
	var point := button.get_global_rect().get_center()
	var motion := InputEventMouseMotion.new()
	motion.position = point
	root.push_input(motion, true)
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = point
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		root.push_input(event, true)


func _key(key: Key) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = key
		event.pressed = pressed
		root.push_input(event, true)


func _capture(label: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	var directory := ProjectSettings.globalize_path(OUT.path_join("visual"))
	DirAccess.make_dir_recursive_absolute(directory)
	root.get_texture().get_image().save_png(directory.path_join(label + ".png"))


func _frames(count: int = 7) -> void:
	for frame in count:
		await process_frame


func _check(ok: bool, message: String) -> void:
	_checks += 1
	if not ok:
		_failures.append(message)
