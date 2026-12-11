extends SceneTree

var failures: Array[String] = []
var checks := 0

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var loaded := GameSession.load_production_content()
	if not loaded.ok:
		push_error("production content failed")
		quit(1)
		return
	var helper = load("res://tests/suites/test_p03_target_requirements.gd").new()
	helper._catalog = loaded.data
	helper._engine = BattleEngine.new(loaded.data)
	var session := GameSession.new(SaveStore.new("user://p03-ui-audit"))
	for size: Vector2i in [Vector2i(1280, 800), Vector2i(844, 390)]:
		root.size = size
		UiStyle.web_touch = size.y < 500
		var ids: Array = ["R3-P03-06"] if OS.get_cmdline_user_args().has("--capture-only") else helper.IDS
		for id: String in ids:
			var step: BattleStep = helper._begin(id, 0)
			var state := step.state
			var target: String = state.tasks[1].task_id
			var other: String = state.tasks[0].task_id
			var card: String = helper._hand(state, id)
			var screen := BattleScreen.new()
			screen.theme = UiStyle.make_theme()
			root.add_child(screen)
			screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			screen.animation_enabled = false
			screen.preview_callback = func(draft: Dictionary):
				if draft.type != "play_card":
					return null
				var preview: GameResult = helper._engine.preview(state, ActionDraft.new(&"play_card", draft.payload))
				return preview.data if preview.ok else null
			var submitted: Array = []
			screen.action_requested.connect(func(draft: Dictionary): submitted.append(draft))
			var view := session._battle_view(state, loaded.data, helper._engine)
			view.character_id = "P03"
			view.revision = 0
			screen.render(view)
			await process_frame
			await process_frame
			_check(screen._buttons["card:" + card].disabled, id + " no legal target disables card")
			helper._add(state, target, "weakness" if id == "R3-P03-28" else "erosion", 3)
			view = session._battle_view(state, loaded.data, helper._engine)
			view.character_id = "P03"
			view.revision = 1
			screen.render(view)
			await process_frame
			_check(not screen._buttons["card:" + card].disabled, id + " legal target enables card")
			_check(screen.press("card:" + card), id + " selectable from hand")
			_check(not screen._buttons["task:" + target].disabled, id + " qualified task enabled")
			_check(screen._buttons["task:" + other].disabled, id + " wrong task disabled")
			_check(submitted.is_empty(), id + " card selection does not auto-play")
			if id == "R3-P03-06" and DisplayServer.get_name() != "headless":
				await RenderingServer.frame_post_draw
				var out := OS.get_environment("P03_SCREENSHOTS")
				if not out.is_empty():
					DirAccess.make_dir_recursive_absolute(out)
					_check(root.get_texture().get_image().save_png(out.path_join("selection-%dx%d.png" % [size.x, size.y])) == OK, "selection screenshot")
			_check(screen.press("task:" + target), id + " qualified target accepts input")
			_check(submitted.size() == 1 and submitted[0].payload.target_ids == [target], id + " selected target emitted once")
			if submitted.size() == 1:
				var result: GameResult = helper._engine.apply(state, ActionDraft.new(&"play_card", submitted[0].payload), step.rng_state)
				_check(result.ok, id + " emitted command actually resolves")
			screen.queue_free()
			await process_frame
	UiStyle.web_touch = false
	session.free()
	for failure: String in failures:
		push_error(failure)
	print("P03_TARGET_UI: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
