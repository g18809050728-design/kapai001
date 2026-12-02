class_name BattleEventAnimator
extends RefCounted

signal event_presented(event: Dictionary, text: String)
signal queue_finished

var base_delay: float = 0.12
var speed_scale: float = 1.0
var animation_enabled: bool = true:
	set(value):
		animation_enabled = value
		if not value:
			_finish_immediately()
var last_event: Dictionary = {}
var _seen: Dictionary = {}
var _queue: Array[Dictionary] = []
var _remaining: float = 0.0


func play(events: Array, run_id: String, revision: int) -> void:
	var ordinal := 0
	for raw in events:
		var event := _event_dictionary(raw, ordinal)
		var key := "%s/%s/%s" % [run_id, revision, event.get("index", ordinal)]
		ordinal += 1
		if _seen.has(key):
			continue
		_seen[key] = true
		_queue.append({"event": event, "key": key})
	if _queue.is_empty():
		return
	if not animation_enabled:
		_finish_immediately()
	elif _remaining <= 0.0:
		_present_next()


func clear_pending() -> void:
	_queue.clear()
	_remaining = 0.0


func seen_snapshot() -> Array:
	return _seen.keys()


func unseen_events(events: Array, run_id: String, revision: int) -> Array:
	var result: Array = []
	for ordinal in events.size():
		var event := _event_dictionary(events[ordinal], ordinal)
		if not _seen.has("%s/%s/%s" % [run_id, revision, event.index]):
			result.append(event)
	return result


func advance(delta: float) -> void:
	if _remaining <= 0.0 and _queue.is_empty():
		return
	_remaining -= delta * maxf(speed_scale, 0.05)
	if _remaining <= 0.0:
		if _queue.is_empty():
			_remaining = 0.0
			queue_finished.emit()
		else:
			_present_next()


func pending_count() -> int:
	return _queue.size()


func is_playing() -> bool:
	return _remaining > 0.0 or not _queue.is_empty()


func pending_type_count(type: String) -> int:
	var count := 0
	for item in _queue:
		if str(item.event.get("type", "")) == type:
			count += 1
	return count


func _present_next() -> void:
	if _queue.is_empty():
		return
	var item: Dictionary = _queue.pop_front()
	_present(item.event)
	var kind := str(item.event.get("type", ""))
	_remaining = maxf(base_delay, 0.56 if kind == "card_drawn" else (0.52 if kind in ["card_discarded", "card_resolved", "card_exhausted"] else (1.12 if kind == "completion_applied" else (0.42 if kind == "pressure_applied" else 0.0))))
	# Supporting resource/status feedback runs in parallel with the main beat.
	while not _queue.is_empty() and str(_queue[0].event.get("type", "")) in ["relax_changed", "focus_changed", "synergy_changed", "paper_changed", "status_gained", "status_changed", "status_removed"]:
		var supporting: Dictionary = _queue.pop_front()
		_present(supporting.event)


func _finish_immediately() -> void:
	var had_pending := not _queue.is_empty()
	while not _queue.is_empty():
		var item: Dictionary = _queue.pop_front()
		_present(item.event)
	_remaining = 0.0
	if had_pending:
		queue_finished.emit()


func _present(event: Dictionary) -> void:
	last_event = event.duplicate(true)
	event_presented.emit(last_event.duplicate(true), _describe(event))


func _event_dictionary(raw: Variant, ordinal: int) -> Dictionary:
	if raw is Dictionary:
		var copied: Dictionary = raw.duplicate(true)
		if not copied.has("index"):
			copied.index = ordinal
		return copied
	if raw is RuleEvent:
		return {
			"index": raw.index,
			"type": String(raw.type),
			"source_id": raw.source_id,
			"target_ids": raw.target_ids.duplicate(),
			"data": raw.data.duplicate(true),
		}
	return {"index": ordinal, "type": "unknown", "source_id": "", "target_ids": [], "data": {}}


func _describe(event: Dictionary) -> String:
	var kind := str(event.get("type", "unknown"))
	var data: Dictionary = event.get("data", {}) if event.get("data", {}) is Dictionary else {}
	if kind == "battle_finished":
		return battle_result_text(data)
	var source := str(event.get("source_label", event.get("source_id", "")))
	var targets: Array = event.get("target_labels", event.get("target_ids", []))
	var target_text := "、".join(
		PackedStringArray(targets.map(func(value): return UiStyle.label(str(value))))
	)
	var text := UiStyle.label(kind)
	if not source.is_empty():
		text += " · " + UiStyle.label(source)
	if not target_text.is_empty():
		text += " → " + target_text
	if not data.is_empty():
		# Settled resource/status events carry their own Chinese line in the
		# event data; only append generic numeric deltas here.
		var amount: Variant = data.get("amount", data.get("delta", null))
		if amount != null and not str(amount).is_empty():
			text += "（%s）" % str(amount)
	return text


static func battle_result_text(data: Dictionary) -> String:
	if str(data.get("result", "")) == "won":
		return "战斗胜利"
	var reason := str(data.get("reason", ""))
	var reason_text := str(
		{
			"deadline_expired": "DDL 已到期",
			"vitality_depleted": "精力耗尽",
			"battle_lost": "战斗失败",
		}.get(reason, "")
	)
	return "战斗失败" if reason_text.is_empty() else "战斗失败 · " + reason_text
