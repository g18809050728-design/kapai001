extends SceneTree

const CoopPage = preload("res://src/ui/coop_page.gd")
const OUT := "res://artifacts/verification/card-inline-pin-20261210"
var _checks := 0
var _failures: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var loaded := GameSession.load_production_content()
	if not loaded.ok:
		quit(1)
		return
	var detail: Dictionary = loaded.data.get_definition("card", "R3-P03-01").data
	for dimensions in [Vector2i(1280, 800), Vector2i(960, 600)]:
		root.size = dimensions
		for percent in [100, 125, 150]:
			UiStyle.text_scale = percent / 100.0
			for coop in [false, true]:
				await _fixture(detail, coop, percent)
	UiStyle.text_scale = 1.0
	print("CARD_INLINE_PIN=", JSON.stringify({"checks": _checks, "failures": _failures}))
	quit(0 if _failures.is_empty() else 1)


func _fixture(detail: Dictionary, coop: bool, percent: int) -> void:
	var page: UiPage = CoopPage.new() if coop else UiExperiencePage.new()
	page.theme = UiStyle.make_theme()
	page.size = root.size
	root.add_child(page)
	page.set_process(false)
	var shelf := Control.new()
	shelf.position = Vector2(page.size.x - 220 * UiStyle.text_scale, 90)
	page.add_child(shelf)
	var card := page.add_card(shelf, "fixture:card", "R3-P03-01", detail, "读卡", false, func(): pass)
	card.size = card.custom_minimum_size
	var second := page.add_card(shelf, "fixture:second", "R3-P03-02", detail, "另一张牌", false, func(): pass)
	second.position.y = card.size.y + 8
	second.size = second.custom_minimum_size
	var label := "%s-%dx%d-%d" % ["coop" if coop else "single", root.size.x, root.size.y, percent]
	_check(not page._buttons.has("card:inspect:fixture:card"), label + " no top-right details button")
	card.inspect_requested.emit(card, true)
	await _frames()
	var panel := page._card_preview
	_check(is_instance_valid(panel), label + " original introduction opens")
	if not is_instance_valid(panel):
		page.free()
		return
	var toggle: Button
	for button in panel.find_children("*", "Button", true, false):
		if button.text.begins_with("名词解释"):
			toggle = button
	_check(is_instance_valid(toggle), label + " glossary available")
	if is_instance_valid(toggle):
		toggle.pressed.emit()
		toggle.grab_focus()
	var scroller := panel.find_children("*", "ScrollContainer", true, false)[0] as ScrollContainer
	var effects := panel.get_node("CardIntroduction").glossary as RichTextLabel
	effects.append_text("\n" + "长说明滚动阅读验证。\n".repeat(60))
	await _frames()
	scroller.scroll_vertical = 75
	await _frames(2)
	var offset := scroller.scroll_vertical
	_check(offset > 0, label + " long introduction has scrolled")
	var bounds := panel.get_global_rect()
	var focus := root.gui_get_focus_owner()
	await _capture(label + "-hover")
	_key(KEY_I)
	await _frames()
	_check(page._preview_pinned and page._card_preview == panel, label + " I pins the very same panel")
	_check(page._card_preview.get_global_rect() == bounds, label + " pin preserves exact position and dimensions")
	_check(scroller.scroll_vertical == offset, label + " pin preserves scroll offset")
	_check(not is_instance_valid(toggle) or bool(toggle.get_meta("expanded", false)), label + " pin preserves expanded glossary")
	_check(root.gui_get_focus_owner() == focus, label + " pin preserves focus")
	_check(not is_instance_valid(page._preview_shade), label + " pin adds no backdrop")
	_check(page.find_children("CardDetails", "PanelContainer", true, false).size() == 1, label + " one introduction exists")
	var move := InputEventMouseMotion.new()
	move.position = Vector2(2, 2)
	root.push_input(move, true)
	page._process(1.0)
	second.inspect_requested.emit(second, true)
	await _frames()
	_check(page._card_preview == panel and page._preview_card == card, label + " departure and other cards preserve pinned content")
	await _capture(label + "-pinned")
	_key(KEY_I)
	_check(not page._preview_pinned and not is_instance_valid(page._card_preview), label + " second I releases introduction")
	card.inspect_requested.emit(card, true)
	await _frames()
	_check(page.press("card:pin") and page._preview_pinned, label + " existing in-panel pin button works")
	_key(KEY_ESCAPE)
	_check(not is_instance_valid(page._card_preview), label + " Esc closes pinned introduction")
	page.free()
	await _frames(2)


func _key(key: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = key
	event.pressed = true
	root.push_input(event, true)


func _capture(label: String) -> void:
	if DisplayServer.get_name() == "headless" or label.begins_with("coop"):
		return
	await RenderingServer.frame_post_draw
	var directory := ProjectSettings.globalize_path(OUT.path_join("visual"))
	DirAccess.make_dir_recursive_absolute(directory)
	root.get_texture().get_image().save_png(directory.path_join(label + ".png"))


func _frames(count: int = 6) -> void:
	for frame in count:
		await process_frame


func _check(ok: bool, message: String) -> void:
	_checks += 1
	if not ok:
		_failures.append(message)
