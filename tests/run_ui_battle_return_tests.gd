extends SceneTree

const Helpers = preload("res://tests/suites/test_ui_shell_pages.gd")
const OUT = "res://artifacts/verification/health-phase-index-20261211/visual"
var failures: Array[String] = []
var checks := 0

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var helpers := Helpers.new()
	var shell: GameShell = helpers.start_fixture_shell("user://return-%d" % Time.get_ticks_usec())
	shell.session.update_settings({"presentation": {"animation_speed": 0, "reduced_motion": true}})
	shell._apply_presentation()
	helpers.drive_semester(shell)
	_check(helpers._failures.is_empty(), "real fixture route completes")
	_check(shell.session.get_view().screen == &"summary", "actual victory reaches summary")
	var original: String = helpers.fingerprint(shell.session)
	for dimensions in [Vector2i(1280, 800), Vector2i(960, 600), Vector2i(844, 390), Vector2i(568, 320)]:
		root.size = dimensions
		UiStyle.web_touch = dimensions.y < 420
		for scale in [100, 125, 150]:
			UiStyle.text_scale = scale / 100.0
			shell.show_screen("summary")
			await _frames()
			var page := shell.page as UiExperiencePage
			var back: Button = page._buttons["summary:menu"]
			var retry: Button = page._buttons["summary:retry"]
			_check(page.get_global_rect().encloses(back.get_global_rect()), "return visible %s/%d" % [dimensions, scale])
			_check(page.get_global_rect().encloses(retry.get_global_rect()), "retry visible %s/%d" % [dimensions, scale])
			_check(absf(back.position.y - retry.position.y) < 2, "actions share a row")
			_check(back.size.y >= 44 and retry.size.y >= 44, "44px action heights")
			await _capture("summary-%dx%d-%d" % [dimensions.x, dimensions.y, scale])
			await _click(back.get_global_rect().get_center())
			_check(shell._ui_screen == "menu", "physical input returns to main menu")
			_check(helpers.fingerprint(shell.session) == original, "return preserves settlement and RNG")
	shell.free()
	UiStyle.web_touch = false
	UiStyle.text_scale = 1.0
	var live := helpers.attach_shell(GameSession.new(SaveStore.new("user://phases-%d" % Time.get_ticks_usec())))
	live.session.update_settings({"autosave": false, "presentation": {"animation_speed": 0}})
	_check(live.session.start_run(StartRunRequest.new("P03", &"normal", "campus_four_year", "42")).accepted, "production start")
	live.show_screen("")
	_check(helpers.enter_node(live, str(live.session.get_view().run.reachable_node_ids[0])), "production battle entry")
	var base: Dictionary = live.page.view.duplicate(true)
	var fingerprint: String = helpers.fingerprint(live.session)
	for dimensions in [Vector2i(1280, 800), Vector2i(960, 600), Vector2i(844, 390), Vector2i(568, 320)]:
		root.size = dimensions
		UiStyle.web_touch = dimensions.y < 420
		for scale in [100, 125, 150]:
			UiStyle.text_scale = scale / 100.0
			for phase in [1, 2, 3]:
				var display := base.duplicate(true)
				display.tasks = [display.tasks[0]]
				display.tasks[0].phase_count = 3
				display.tasks[0].phase_index = phase
				display.tasks[0].work_remaining = 12
				display.tasks[0].work_max = 24
				live.page.render(display)
				await _frames()
				var markers := live.page.find_children("*", "Label", true, false).filter(func(label): return label.has_meta("phase_index"))
				_check(markers.size() == 1, "multiphase marker exists")
				if markers.size() == 1:
					var marker: Control = markers[0]
					_check(marker.get_meta("phase_index") == phase and marker.get_meta("phase_count") == 3, "correct current phase and total")
					_check(live.page.get_global_rect().encloses(marker.get_global_rect()), "phase marker visible")
					var text: Label = marker
					_check(text.size.x >= text.get_theme_font("font").get_string_size("%d/3" % phase, HORIZONTAL_ALIGNMENT_LEFT, -1, text.get_theme_font_size("font_size")).x, "phase count fits")
					_check(text.text.begins_with("%d/3  " % phase) and text.get_child_count() == 0, "only phase fraction, no extra bar")
					_check(text.name.begins_with("TaskTitle_"), "fraction remains on existing name row")
				if phase == 2:
					await _capture("phases-%dx%d-%d" % [dimensions.x, dimensions.y, scale])
	_check(helpers.fingerprint(live.session) == fingerprint, "phase displays preserve actual domain state")
	live.free()
	for failure in failures:
		push_error(failure)
	print("BATTLE_RETURN_CHECKS=", checks, " FAILURES=", JSON.stringify(failures))
	quit(0 if failures.is_empty() else 1)

func _check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failures.append(message)

func _frames() -> void:
	for frame in 5:
		await process_frame

func _click(point: Vector2) -> void:
	var event := InputEventMouseButton.new()
	event.position = point
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	Input.parse_input_event(event)
	await process_frame
	event = event.duplicate()
	event.pressed = false
	Input.parse_input_event(event)
	await _frames()

func _capture(label: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute(OUT)
	_check(root.get_texture().get_image().save_png(OUT.path_join(label + ".png")) == OK, "capture " + label)
