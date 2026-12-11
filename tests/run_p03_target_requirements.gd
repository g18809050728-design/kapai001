extends SceneTree

func _initialize() -> void:
	var failures: Array[String] = load("res://tests/suites/test_p03_target_requirements.gd").new().run()
	for failure: String in failures:
		push_error(failure)
	quit(0 if failures.is_empty() else 1)
