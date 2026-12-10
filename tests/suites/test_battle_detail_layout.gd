extends RefCounted

var _failures: Array[String] = []
var _checks := 0


func run() -> Array[String]:
	var tree := Engine.get_main_loop() as SceneTree
	var old_size := tree.root.size
	var old_touch := UiStyle.web_touch
	UiStyle.web_touch = false
	for viewport in [Vector2i(1280, 800), Vector2i(960, 600)]:
		for hand_count in [5, 10]:
			await _fixture(viewport, hand_count)
	var short := await _fixture(Vector2i(568, 320), 8)
	_check(not short, "short viewport leaves details to explicit modal reading")
	tree.root.size = old_size
	UiStyle.web_touch = old_touch
	print("BATTLE_DETAIL_LAYOUT=", JSON.stringify({"checks": _checks, "failures": _failures}))
	return _failures


func _fixture(viewport: Vector2i, hand_count: int) -> bool:
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.size = viewport
	var screen := BattleScreen.new()
	screen.size = viewport
	screen.theme = UiStyle.make_theme()
	screen.set_process(false)
	screen.set_physics_process(false)
	tree.root.add_child(screen)
	var stage := Control.new()
	stage.size = viewport
	screen.add_child(stage)
	screen._stage = stage
	screen._hand_top = minf(550, viewport.y - 220)
	var bottom := Button.new()
	bottom.position = Vector2(24, viewport.y - 58)
	bottom.size = Vector2(180, 44)
	stage.add_child(bottom)
	screen._buttons["battle:end_turn"] = bottom
	var hovered := BattleCard.new()
	stage.add_child(hovered)
	hovered.position = Vector2((viewport.x - 140) * .5, screen._hand_top)
	hovered.size = Vector2(140, 210)
	hovered.home_position = hovered.position
	screen._hand_cards.append(hovered)
	for index in range(1, hand_count):
		var card := BattleCard.new()
		stage.add_child(card)
		card.position = Vector2((viewport.x - 140) * float(index) / float(hand_count - 1), screen._hand_top)
		card.size = Vector2(140, 210)
		card.home_position = card.position
		screen._hand_cards.append(card)
	var panel := Panel.new()
	panel.size = Vector2(380, 500)
	panel.visible = false
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	stage.add_child(panel)
	screen._hover_panel = panel
	await tree.process_frame
	panel.visible = true
	screen._place_card_detail({"rect": hovered.get_global_rect()})
	var visible := panel.visible
	if visible:
		var bounds := panel.get_global_rect()
		_check(Rect2(Vector2.ZERO, Vector2(viewport)).encloses(bounds), "%s/%d detail stays within viewport" % [viewport, hand_count])
		_check(not bounds.intersects(bottom.get_global_rect()), "%s/%d detail leaves end-turn clickable" % [viewport, hand_count])
		for card in screen._hand_cards:
			_check(not bounds.intersects(card.get_global_rect()), "%s/%d detail leaves every hand card visible" % [viewport, hand_count])
	else:
		_check(viewport.y < 500, "%s/%d only hides details when its reading lane is too short" % [viewport, hand_count])
	screen.free()
	await tree.process_frame
	return visible


func _check(ok: bool, message: String) -> void:
	_checks += 1
	if not ok:
		_failures.append(message)
