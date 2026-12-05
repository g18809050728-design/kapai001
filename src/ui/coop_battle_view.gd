extends VBoxContainer

const CHOICE_LABELS := {
	"discard": "弃牌", "exhaust": "消耗", "retain": "保留", "recall": "取回卡牌",
	"change_topic": "更换课题", "remove_status": "移除状态",
}

var coop: Variant
var _room: Dictionary = {}
var _board: Dictionary = {}
var _preferences: Dictionary = {}
var _enabled := false
var _window := ""
var _selected_card := ""
var _selected_unit := ""
var _payload: Dictionary = {}
var _quote: Dictionary = {}
var _preview_id := 0
var _waiting_preview := false
var _chosen_ids: Array[String] = []
var _choice_id := ""
var _hand_scroll: ScrollContainer
var _actor_cache: Dictionary = {}
var _actors: Dictionary = {}
var _tableau: HBoxContainer
var _buttons: VBoxContainer


func update_board(room: Dictionary, preferences: Dictionary, events: Array, enabled: bool) -> void:
	var old_board := _board
	_room = room
	_board = room.battle
	_preferences = preferences
	_enabled = enabled
	if _window != room.phase_id:
		_window = room.phase_id
		_selected_card = ""
		_selected_unit = ""
		_payload.clear()
		_quote.clear()
		_waiting_preview = false
	var choice := _dict(_board.personal.get("choice"))
	if _choice_id != str(choice.get("choice_id", "")):
		_choice_id = str(choice.get("choice_id", ""))
		_chosen_ids.clear()
	if not _selected_card.is_empty() and (_hand_card(_selected_card).is_empty() or int(_board.pending_seat_no) != 0):
		_selected_card = ""
		_payload.clear()
		_quote.clear()
		_waiting_preview = false
	if _enabled and old_board != _board and not _selected_card.is_empty() and not _payload.is_empty():
		_request_preview()
	_rebuild()
	if not _preferences.get("reduced_motion", false) and int(_preferences.get("animation_speed", 1)) > 0:
		for event: Dictionary in events:
			_play_event(event)


func receive_preview(receipt: Dictionary) -> void:
	if int(receipt.get("request_id", -1)) != _preview_id or _selected_card.is_empty():
		return
	_waiting_preview = false
	if receipt.get("accepted", false):
		_quote = receipt.preview
	else:
		_quote = {"blocking_errors": [{"code": receipt.get("error", "TEMPORARILY_UNAVAILABLE")}]}
	_rebuild()


func _rebuild() -> void:
	coop.close_card_preview()
	var focused := get_viewport().gui_get_focus_owner()
	var focus_id := str(focused.get_meta("uid", "")) if is_instance_valid(focused) and is_ancestor_of(focused) else ""
	var horizontal := _hand_scroll.scroll_horizontal if is_instance_valid(_hand_scroll) else 0
	for key: String in coop._buttons.keys():
		if key.begins_with("coop:battle:"):
			coop._buttons.erase(key)
	for actor: BattleActorView in _actors.values():
		actor.get_parent().remove_child(actor)
	for child in get_children():
		remove_child(child)
		child.queue_free()
	_actors.clear()
	var info: HBoxContainer = coop.add_row(self)
	var rail := PanelContainer.new()
	var skin := UiStyle.surface(Color("192a33", .92), Color("647b83", .6), 4)
	skin.set_content_margin_all(5)
	rail.add_theme_stylebox_override("panel", skin)
	add_child(rail)
	info.reparent(rail, false)
	var ddl: Label = coop.add_text(info, "第 %d 回合 · DDL %d" % [int(_board.round_index), int(_board.ddl)], 16 if UiStyle.web_touch else 21, UiStyle.BRASS)
	ddl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var personal: Dictionary = _board.personal
	coop.add_text(info, "专注 %d · 放松 %d" % [int(personal.player.focus), int(personal.player.relax)], 14 if UiStyle.web_touch else 17, UiStyle.CREAM)
	var horizontal_stage := ScrollContainer.new()
	horizontal_stage.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	horizontal_stage.custom_minimum_size.y = 120 if UiStyle.web_touch else 218
	horizontal_stage.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	horizontal_stage.follow_focus = true
	horizontal_stage.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(horizontal_stage)
	_tableau = coop.add_row(horizontal_stage)
	if UiStyle.web_touch:
		_tableau.add_theme_constant_override("separation", 4)
	_tableau.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var required := _dict(_quote.get("required_selections", []).front()) if not _quote.get("required_selections", []).is_empty() else {}
	_draw_actors(required)
	for key: String in _actor_cache.keys():
		if not _actors.has(key):
			_actor_cache[key].queue_free()
			_actor_cache.erase(key)

	var pending := int(_board.pending_seat_no)
	_buttons = VBoxContainer.new()
	add_child(_buttons)
	if pending == int(_room.seat_no) and not _choice_id.is_empty():
		_draw_choice(_dict(personal.choice))
	elif pending != 0:
		coop.add_text(_buttons, "等待 %s 完成本次选牌" % coop.seat_label(pending), 18, UiStyle.BRASS)
	else:
		_draw_hand(required, horizontal)
	if not focus_id.is_empty():
		coop._focus.call_deferred(focus_id, coop._render_generation)


func _draw_actors(required: Dictionary) -> void:
	var selected: Array = _payload.get("target_ids", [])
	var targets: Array = required.get("candidates", []).map(func(value: Dictionary): return str(value.id))
	var own := int(_room.seat_no)
	var count: int = _board.team.size() + _board.tasks.size()
	var width := clampf((coop.size.x - (28 + (count - 1) * (4 if UiStyle.web_touch else 14))) / maxf(1.0, float(count)), 80, 166)
	var portrait_height := 45.0 if UiStyle.web_touch else 146.0
	for ally: Dictionary in _board.team:
		var seat := int(ally.seat_no)
		var id := "seat:%d" % seat
		var tile := _actor_tile(width)
		var title: String = coop.seat_label(seat)
		if seat == own:
			title += "（你）"
		var online := false
		for member: Dictionary in _room.seats:
			if int(member.seat_no) == seat:
				online = member.online
				break
		var label := " · 退场" if ally.retired else (" · 结束" if ally.ended else ("" if online else " · 离线"))
		_actor(tile, id, str(ally.character_id), "player", 1, portrait_height, false)
		var caption: Label = coop.add_text(tile, "%s\n%d/%d%s" % [title, int(ally.vitality), int(ally.max_vitality), label], 11 if UiStyle.web_touch else 13, UiStyle.CREAM)
		caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	for task: Dictionary in _board.tasks:
		if int(task.get("work_remaining", 0)) <= 0:
			continue
		var id := str(task.task_id)
		var definition := str(task.definition_id)
		var tile := _actor_tile(width)
		var target := int(task.get("target_seat_no") if task.get("target_seat_no") != null else 0)
		var intent := TaskIntentText.summary(_dict(task.get("intent_snapshot")), task)
		if target > 0:
			intent = "%s\n→ %s" % [intent, coop.seat_label(target)]
		var info: Label = coop.add_text(tile, intent, 11 if UiStyle.web_touch else 13, UiStyle.CREAM)
		var intent_skin := UiStyle.surface(Color("14262d", .90), Color("65747a", .65), 4)
		intent_skin.set_content_margin_all(3)
		info.add_theme_stylebox_override("normal", intent_skin)
		info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		var caption := "%s\n%d · 盾 %d" % [UiStyle.label(definition), int(task.get("work_remaining", 0)), int(task.get("shield", 0))]
		_actor(tile, id, definition, "task", int(task.get("phase_index", 1)), portrait_height, id in selected or id in targets)
		var choose: Button = coop._button(tile, "coop:battle:target:" + id, caption, func():
			if _selected_unit.is_empty():
				_pick_target("target_ids", id)
			else:
				_target_for_ally(id))
		choose.disabled = not _enabled or (id not in targets and _selected_unit.is_empty())
		choose.tooltip_text = intent
		if UiStyle.web_touch:
			UiStyle.compact_button(choose, 13, 50, 44)


func _actor_tile(width: float) -> VBoxContainer:
	var tile := VBoxContainer.new()
	tile.custom_minimum_size.x = width
	tile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tableau.add_child(tile)
	return tile


func _actor(parent: Node, key: String, id: String, kind: String, phase: int, height: float, targeted: bool) -> void:
	var actor: BattleActorView = _actor_cache.get(key)
	if actor == null or actor.definition_id != id or actor.phase_index != phase:
		if is_instance_valid(actor):
			actor.queue_free()
		actor = BattleActorView.new()
		actor.fit_mobile_stage = true
		actor.configure(id, kind, phase)
		_actor_cache[key] = actor
	parent.add_child(actor)
	actor.custom_minimum_size.y = height
	actor.set_targeted(targeted)
	actor.set_motion(not _preferences.get("reduced_motion", false) and int(_preferences.get("animation_speed", 1)) > 0)
	_actors[key] = actor


func _draw_hand(required: Dictionary, horizontal: int) -> void:
	var own: Dictionary = {}
	for teammate: Dictionary in _board.team:
		if teammate.seat_no == _room.seat_no:
			own = teammate
			break
	if own.get("ended", false) or own.get("retired", false):
		coop.add_text(_buttons, "等待队友结束行动" if own.ended else "你已退场，此战由队友继续。", 18, UiStyle.BRASS)
		return
	var status := "选择手牌查看费用和目标。"
	if not _selected_unit.is_empty():
		status = "选择伙伴协作的任务。"
	elif _waiting_preview:
		status = "正在核对卡牌…"
	elif not _quote.is_empty():
		if _quote.get("can_submit", false):
			var costs := _dict(_quote.get("costs"))
			status = "费用 %d 专注 · %d 精力" % [int(costs.get("focus", costs.get("cost", 0))), int(costs.get("vitality", costs.get("vitality_cost", 0)))]
		elif not required.is_empty():
			status = "选择要替换的伙伴。" if required.field == "replace_unit_id" else "选择目标。"
		elif not _quote.get("blocking_errors", []).is_empty():
			var error: Dictionary = _quote.blocking_errors[0]
			status = UiStyle.label(str(error.get("message_key", ""))) if error.has("message_key") else coop.error_text(str(error.get("code", "")))
	var bar: HBoxContainer = coop.add_row(_buttons)
	var label: Label = coop.add_text(bar, status, 12 if UiStyle.web_touch else 15, UiStyle.CREAM)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var play: Button = coop._button(bar, "coop:battle:play", "打出", _play_card)
	play.disabled = not _enabled or not _quote.get("can_submit", false) or _waiting_preview
	var turn: Button = coop._button(bar, "coop:battle:end", "结束回合", func(): coop.command("battle.action", _battle_payload("end_turn")))
	turn.disabled = not _enabled
	if UiStyle.web_touch:
		for button in [play, turn]:
			UiStyle.compact_button(button, 15, 60, UiStyle.MOBILE_TARGET)
	if not _board.personal.units.is_empty():
		var units: HBoxContainer = coop.add_row(_buttons)
		for unit: Dictionary in _board.personal.units:
			var id := str(unit.unit_id)
			var title := UiStyle.label(str(unit.definition_id))
			var button: Button = coop._button(units, "coop:battle:ally:" + id,
				("✓ " if _selected_unit == id else "") + title, func(): _pick_ally(id))
			button.disabled = not _enabled
	if not required.is_empty() and required.kind != "task":
		var row: HBoxContainer = coop.add_row(_buttons)
		for target: Dictionary in required.candidates:
			var id := str(target.id)
			var caption := UiStyle.label(str(target.get("definition_id", target.get("label_key", id))))
			var button: Button = coop._button(row, "coop:battle:target:" + id, caption, func(): _pick_target(str(required.field), id))
			button.disabled = not _enabled
	_hand_scroll = ScrollContainer.new()
	_hand_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_hand_scroll.follow_focus = true
	_buttons.add_child(_hand_scroll)
	var hand: HBoxContainer = coop.add_row(_hand_scroll)
	hand.alignment = BoxContainer.ALIGNMENT_CENTER
	hand.add_theme_constant_override("separation", 8)
	for card: Dictionary in _board.personal.hand:
		var id := str(card.card_id)
		var face := _dict(card.get("face")).duplicate(true)
		face.cost = card.get("effective_cost", face.get("cost", 0))
		face.vitality_cost = card.get("effective_vitality_cost", face.get("vitality_cost", 0))
		var title := UiStyle.label(str(card.definition_id))
		var visual: UiOfferCard = coop.add_card(hand, "coop:battle:card:" + id, str(card.definition_id), face, title, id == _selected_card, func(): _pick_card(id))
		var width := minf(82.0, 72.0 * UiStyle.text_scale) if UiStyle.web_touch else 122.0 * minf(UiStyle.text_scale, 1.35)
		var height := width * 1.50
		visual._caption.hide()
		visual.custom_minimum_size = Vector2(width, height)
		visual._base_height = height
		visual._fit_contents()
	_restore_hand.call_deferred(weakref(_hand_scroll), horizontal)


func _restore_hand(scroll: WeakRef, horizontal: int) -> void:
	if not is_inside_tree():
		return
	await get_tree().process_frame
	var hand := scroll.get_ref() as ScrollContainer
	if is_instance_valid(hand) and hand == _hand_scroll:
		hand.scroll_horizontal = horizontal


func _draw_choice(choice: Dictionary) -> void:
	var name := str(CHOICE_LABELS.get(choice.get("kind"), "选择"))
	coop.add_text(_buttons, "%s · 选 %d–%d 项" % [name, int(choice.min_count), int(choice.max_count)], 17, UiStyle.BRASS)
	var row: HBoxContainer = coop.add_row(_buttons)
	for candidate: Dictionary in choice.candidates:
		var id := str(candidate.id)
		var caption := UiStyle.label(str(candidate.get("definition_id", candidate.get("label_key", id))))
		coop._button(row, "coop:battle:choice:" + id, ("✓ " if id in _chosen_ids else "") + caption, func(): _choose(id, int(choice.max_count)))
	var button: Button = coop._button(_buttons, "coop:battle:choice:confirm", "确认选择", func():
		var payload := _battle_payload()
		payload.choice_id = _choice_id
		payload.selected_ids = _chosen_ids.duplicate()
		coop.command("battle.confirm_choice", payload))
	button.disabled = not _enabled or _chosen_ids.size() < int(choice.min_count)


func _choose(id: String, limit: int) -> void:
	if _chosen_ids.has(id):
		_chosen_ids.erase(id)
	elif _chosen_ids.size() < limit:
		_chosen_ids.append(id)
	elif limit == 1:
		_chosen_ids.assign([id])
	_rebuild()


func _pick_card(id: String) -> void:
	if not _enabled:
		return
	_selected_card = id
	_selected_unit = ""
	_payload = _battle_payload("play_card")
	_payload.card_instance_id = id
	_payload.target_ids = []
	_request_preview()
	_rebuild()


func _pick_target(field: String, id: String) -> void:
	if _payload.is_empty():
		return
	_payload[field] = [id] if field == "target_ids" else id
	_request_preview()
	_rebuild()


func _pick_ally(id: String) -> void:
	_selected_unit = "" if id == _selected_unit else id
	_selected_card = ""
	_payload.clear()
	_quote.clear()
	_waiting_preview = false
	_rebuild()


func _target_for_ally(id: String) -> void:
	var payload := _battle_payload("set_ally_target")
	payload.unit_instance_id = _selected_unit
	payload.task_instance_id = id
	_selected_unit = ""
	coop.command("battle.action", payload)


func _request_preview() -> void:
	_waiting_preview = true
	_quote.clear()
	_preview_id += 1
	coop.request_preview(_payload.duplicate(true), _preview_id)


func _play_card() -> void:
	if _waiting_preview or not _quote.get("can_submit", false):
		return
	var payload := _payload.duplicate(true)
	payload.preview_id = _quote.preview_id
	coop.command("battle.action", payload)


func _battle_payload(action: String = "") -> Dictionary:
	var payload := {"battle_id": _board.battle_id, "round_index": int(_board.round_index)}
	if not action.is_empty():
		payload.type = action
	return payload


func _hand_card(id: String) -> Dictionary:
	for card: Dictionary in _board.personal.hand:
		if card.card_id == id:
			return card
	return {}


func _play_event(event: Dictionary) -> void:
	var speed := maxf(1, float(_preferences.get("animation_speed", 1)))
	if event.type == "completion_applied":
		for id: String in event.target_ids:
			if _actors.has(id):
				_actors[id].cue("hit", speed)
	elif event.type == "pressure_applied":
		var key := "seat:%d" % int(event.data.target_seat_no)
		if _actors.has(key):
			_actors[key].cue("hit", speed)
		if _actors.has(event.source_id):
			_actors[event.source_id].cue("attack", speed)


func _dict(value: Variant) -> Dictionary:
	return value if value is Dictionary else {}
