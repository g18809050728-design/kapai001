class_name TaskHealthPhases
extends RefCounted

## The ordinal leads the existing name, so narrow labels retain it when truncating.
static func annotate(label: Label, task: Dictionary) -> void:
	var total := maxi(1, int(task.get("phase_count", 1)))
	if total <= 1:
		return
	var current := clampi(int(task.get("phase_index", 1)), 1, total)
	label.text = "%d/%d  %s" % [current, total, label.text]
	label.set_meta("phase_index", current)
	label.set_meta("phase_count", total)
	label.accessibility_description = "第 %d 条血条，共 %d 条" % [current, total]
