extends VBoxContainer

signal presentation_finished

const CHOICE_LABELS := {
	"discard": "弃牌", "exhaust": "消耗", "retain": "保留", "recall": "取回卡牌",
	"change_topic": "更换课题", "remove_status": "移除状态",
}
const TOUCH_STATUS_EDGE := 44
const TOUCH_INSET := 8
const TOUCH_FOOTER_HEIGHT := 36.0

static var _next_preview_id := 0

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
var _stage_scroll: ScrollContainer
var _actor_cache: Dictionary = {}
var _actors: Dictionary = {}
var _stage_key := ""
var _departures := {}
var _presentation_jobs := 0
var _presentation_tweens: Array[Tween] = []
var _aim: BattleAim
var _buttons: VBoxContainer
var _hand_cards: Array[UiOfferCard] = []
var _task_buttons: Dictionary = {}
var _drag_target := ""
var _pointer_card := ""
var _pointer_device := 0
var _touch_index := -1
var _emulated_hand_press := false
var _hold_generation := 0
var _pointer_origin := Vector2.ZERO
var _pointer_position := Vector2.ZERO
var _hand_scroll_origin := 0
var _scrolling_hand := false
var _drag_ghost: BattleCard
var _drop: Dictionary = {}


func update_board(room: Dictionary, preferences: Dictionary, events: Array, enabled: bool) -> void:
	var old_board := _board
	_room = room
	_board = room.battle
	_preferences = preferences
	_enabled = enabled
	if _window != room.phase_id or old_board.get("round_index") != _board.round_index:
		_window = room.phase_id
		_clear_selection()
	var choice := _dict(_board.personal.get("choice"))
	if _choice_id != str(choice.get("choice_id", "")):
		_choice_id = str(choice.get("choice_id", ""))
		_chosen_ids.clear()
	if not _can_play() or (not _selected_card.is_empty() and _hand_card(_selected_card).is_empty()) \
			or (not _pointer_card.is_empty() and _hand_card(_pointer_card).is_empty()):
		_clear_selection()
	var previous_points := _actor_points() if not events.is_empty() else {}
	var overlay_open := _overlay_open()
	if overlay_open and (not _pointer_card.is_empty() or not _drop.is_empty()):
		_clear_selection()
	if _enabled and old_board != _board and not _selected_card.is_empty() and not _payload.is_empty():
		_request_preview()
	if overlay_open:
		return
	_prepare_departures(events)
	_rebuild()
	if not events.is_empty():
		_presentation_jobs += 1
		_play_events.call_deferred(events, previous_points)


func receive_preview(receipt: Dictionary) -> void:
	if not _waiting_preview or int(receipt.get("request_id", -1)) != _preview_id or _selected_card.is_empty():
		return
	_waiting_preview = false
	if receipt.get("accepted", false):
		_quote = receipt.preview
	else:
		_quote = {"blocking_errors": [{"code": receipt.get("error", "TEMPORARILY_UNAVAILABLE")}]}
	if not _drop.is_empty():
		_resolve_drop()
	elif is_instance_valid(_drag_ghost):
		_move_drag(_pointer_position)
	elif not _overlay_open() and _pointer_card.is_empty():
		_rebuild()


func _rebuild() -> void:
	coop.close_card_preview()
	var focused := get_viewport().gui_get_focus_owner()
	var focus_id := str(focused.get_meta("uid", "")) if is_instance_valid(focused) and is_ancestor_of(focused) else ""
	var horizontal := _hand_scroll.scroll_horizontal if is_instance_valid(_hand_scroll) else 0
	var stage_offset := _stage_scroll.scroll_horizontal if is_instance_valid(_stage_scroll) else 0
	var next_stage_key := JSON.stringify([coop.size, _board.tasks, _board.team.map(func(ally):
		var visual: Dictionary = ally.duplicate(true)
		for field in ["ended", "hand"]:
			visual.erase(field)
		return visual), _board.get("statuses", []), _board.personal.get("character_state", {}), _preferences])
	var keep_stage := is_instance_valid(_stage_scroll) and next_stage_key == _stage_key
	_stage_key = next_stage_key
	for key: String in coop._buttons.keys():
		if (key.begins_with("coop:battle:") or key in ["coop:deck", "coop:resume"]) 				and not (keep_stage and (key.begins_with("coop:battle:target:") or key.begins_with("coop:battle:hand:") or key.begins_with("coop:battle:status:"))):
			coop._buttons.erase(key)
	if not keep_stage:
		for actor: BattleActorView in _actors.values():
			actor.get_parent().remove_child(actor)
	for child in get_children():
		if child == _aim or child.has_meta("coop_battle_feedback") or child.has_meta("coop_departure") or (keep_stage and child == _stage_scroll):
			continue
		remove_child(child)
		child.queue_free()
	if not keep_stage:
		_actors.clear()
		_task_buttons.clear()
	_hand_cards.clear()
	if not UiStyle.web_touch:
		var ddl: Label = coop.add_text(self, "第 %d 回合　·　DDL %d" % [int(_board.round_index), int(_board.ddl)], 20,
			Color("ffba9f") if int(_board.ddl) <= 3 else UiStyle.CREAM)
		ddl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		ddl.name = "TurnDdlValue"
	var required := _required_target() if not is_instance_valid(_drag_ghost) else {}
	if not keep_stage:
		var field := MobileScroll.TapScroll.new()
		field.name = "CoopBattlefield"
		field.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		field.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
		field.follow_focus = true
		field.size_flags_vertical = Control.SIZE_EXPAND_FILL
		field.custom_minimum_size.y = 72 if UiStyle.web_touch else 96
		add_child(field)
		MobileScroll.prepare_node(field)
		_stage_scroll = field
		var stage := HBoxContainer.new()
		stage.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		stage.size_flags_vertical = Control.SIZE_EXPAND_FILL
		stage.add_theme_constant_override("separation", 6 if UiStyle.web_touch else 14)
		field.add_child(stage)
		_draw_actors(stage, required)
		field.set_deferred("scroll_horizontal", stage_offset)
		for key: String in _actor_cache.keys():
			if not _actors.has(key):
				_actor_cache[key].queue_free()
				_actor_cache.erase(key)
	else:
		move_child(_stage_scroll, get_child_count() - 1)
		_refresh_action_states()

	_buttons = VBoxContainer.new()
	_buttons.add_theme_constant_override("separation", 3)
	add_child(_buttons)
	_draw_hand(required, horizontal)
	if not is_instance_valid(_aim):
		_aim = BattleAim.new()
		_aim.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_aim.z_index = 95
		_aim.set_as_top_level(true)
		add_child(_aim)
		_aim.hide()
	else:
		move_child(_aim, -1)
	if is_instance_valid(_drag_ghost):
		_move_drag.call_deferred(_pointer_position)
	else:
		_aim.hide()
	if not focus_id.is_empty():
		coop._focus.call_deferred(focus_id, coop._render_generation)


func _draw_actors(stage: HBoxContainer, required: Dictionary) -> void:
	var selected: Array = _payload.get("target_ids", [])
	var targets: Array = required.get("candidates", []).map(func(value: Dictionary): return str(value.id)) if required.get("kind") == "task" else []
	var own := int(_room.seat_no)
	var tasks: Array = _board.tasks.filter(func(task): return int(task.get("work_remaining", 0)) > 0)
	var team: Array = _board.team.duplicate()
	team.sort_custom(func(a, b):
		if int(a.seat_no) == own or int(b.seat_no) == own:
			return int(a.seat_no) == own
		return int(a.seat_no) < int(b.seat_no))
	var pixel_scale := minf(UiStyle.text_scale, 1.25)
	var intent_height := ceilf((19 if UiStyle.web_touch else 39) * pixel_scale)
	var slots := {}
	for ally: Dictionary in team:
		var key := "seat:%d" % int(ally.seat_no)
		var player_view := {"statuses": ally.get("statuses", []), "status_rules": _board.get("status_rules", {}), "round_index": _board.round_index}
		if int(ally.seat_no) == own:
			player_view["v3"] = _board.personal.get("character_state", {})
		slots[key] = BattleStatusSlot.entries(player_view, "", true)
		var relax := int(ally.get("relax", 0))
		if relax > 0:
			slots[key].push_front({"key": "relax", "glyph": "relax", "count": str(relax),
				"title": "放松", "body": "抵消接下来的等量压力。当前放松 %d。" % relax})
	for task: Dictionary in tasks:
		slots[task.task_id] = BattleStatusSlot.entries(_board, str(task.task_id), false)

	var gap := 12.0 if UiStyle.web_touch else 52.0
	var inset := TOUCH_INSET if UiStyle.web_touch else 14
	var group_width: float = coop.size.x - 2 * inset - gap - 2 * stage.get_theme_constant("separation")
	var members := team.size()
	var ally_share: float = [.35, .40, .44][members - 2] if members >= 2 else .35
	if UiStyle.web_touch and coop.size.x < 700:
		ally_share -= .05
	var ally_budget := group_width * ally_share
	var ally_gap := 3.0 if UiStyle.web_touch else 8.0
	var task_gap := 5.0 if UiStyle.web_touch else 12.0
	var ally_width := clampf((ally_budget - (members - 1) * ally_gap) / members, 44 if UiStyle.web_touch else 64, 142)
	var task_budget := group_width - ally_width * members - (members - 1) * ally_gap
	var task_width := clampf((task_budget - maxi(0, tasks.size() - 1) * task_gap) / maxi(1, tasks.size()), 76 if UiStyle.web_touch else 74, 240 if UiStyle.web_touch else 330)
	var allies := HBoxContainer.new()
	allies.alignment = BoxContainer.ALIGNMENT_CENTER
	allies.custom_minimum_size.x = ally_width * members + (members - 1) * ally_gap
	allies.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	allies.add_theme_constant_override("separation", int(ally_gap))
	stage.add_child(allies)
	var spacer := Control.new()
	spacer.custom_minimum_size.x = gap
	stage.add_child(spacer)
	var opponents := HBoxContainer.new()
	opponents.alignment = BoxContainer.ALIGNMENT_CENTER
	opponents.custom_minimum_size.x = maxf(0, task_budget)
	opponents.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	opponents.add_theme_constant_override("separation", int(task_gap))
	stage.add_child(opponents)

	var figures: Array[BattleActorView] = []
	for index in members:
		var ally: Dictionary = team[index]
		var seat := int(ally.seat_no)
		var id := "seat:%d" % seat
		var raised := (6 if coop.size.x < 700 else 10) if UiStyle.web_touch else 20
		var tile := _actor_tile(allies, ally_width, raised if index % 2 == 1 else 0)
		var title: String = coop.seat_label(seat)

		var actor := _actor(tile, id, str(ally.character_id), "player", 1, false)
		actor.modulate = Color(1, 1, 1, .38) if ally.retired else Color.WHITE
		figures.append(actor)
		var cards: Array = _board.personal.hand if seat == own else ally.get("hand", [])
		var label := ("你 · " if seat == own else "") + title
		var caption := label + " · %d张" % cards.size() if not UiStyle.web_touch and ally_width >= 106 else label
		if UiStyle.web_touch and ally_width < 68:
			caption = title
		var button := _actor_target(tile, "coop:battle:hand:%d" % seat, caption, func():
			coop.show_cards("own_hand" if seat == own else "hand", seat))
		if seat == own and not UiStyle.web_touch:
			(button.get_node("Nameplate") as Label).add_theme_color_override("font_color", UiStyle.BRASS)
		button.tooltip_text = "%s · 精力 %d/%d · 查看 %d 张手牌" % [label, int(ally.vitality), int(ally.max_vitality), cards.size()]
		button.accessibility_name = button.tooltip_text
		_actor_footer(tile, id, int(ally.vitality), int(ally.max_vitality), slots[id], Color("659fc5"), caption)
		var state_label := _field_label(tile, 12 if UiStyle.web_touch else 15)
		state_label.name = "ActionState"
		state_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
		state_label.offset_bottom = -float(tile.get_meta("footer_height")) - 3
		state_label.offset_top = state_label.offset_bottom - _name_height()
		_update_action_state(ally, state_label)

	var ally_art_width := ally_width + 16 if UiStyle.web_touch else ally_width * 1.36
	var widest_ratio := 0.0
	for actor in figures:
		if is_instance_valid(actor.rig):
			var art := actor.rig.rest_art_bounds()
			var height := maxf(1, maxf(0, art.end.y) - art.position.y)
			widest_ratio = maxf(widest_ratio, art.size.x / height)
	var common_height := minf((ally_art_width - 6) * .93 / maxf(widest_ratio, .01) / .94 + 6, 128 if UiStyle.web_touch else 306)
	var shared_depth := ((6 if coop.size.x < 700 else 10) if UiStyle.web_touch else 20) if members > 1 else 0
	for index in figures.size():
		_anchor_actor(figures[index], ally_art_width, 0, common_height, shared_depth if index % 2 == 0 else 0)

	for task: Dictionary in tasks:
		var id := str(task.task_id)
		var definition := str(task.definition_id)
		var tile := _actor_tile(opponents, task_width)
		var target := int(task.target_seat_no) if task.get("target_seat_no") != null else 0
		var intent := _dict(task.get("intent_snapshot"))
		var area := bool(intent.get("pressure_all", false))
		var target_text := "→ 全队" if area and target > 0 else ""
		if target > 0 and not area:
			target_text = "→ 你" if target == own else "→ " + str(coop.seat_label(target))
		var eligible := _enabled and (id in targets or not _selected_unit.is_empty())
		var actor := _actor(tile, id, definition, "task", int(task.get("phase_index", 1)), false)
		_anchor_actor(actor, task_width * (1.15 if UiStyle.web_touch else 1.04), intent_height - (8 if UiStyle.web_touch else 7), INF)
		var label := UiStyle.label(definition)
		var detail := TaskIntentText.describe(intent, task, _dict(_board.get("status_rules")))
		if int(task.get("phase_count", 1)) > 1:
			var total := int(task.phase_count)
			var current := int(task.get("phase_index", 1))
			detail = "剩余 %d 条血条 / 共 %d 条 · 当前第 %d 条\n" % [total - current + 1, total, current] + detail
		if target > 0:
			detail = ("范围：所有存活队员" if area else "目标：" + str(coop.seat_label(target))) + "\n" + detail
		var choose := _actor_target(tile, "coop:battle:target:" + id, label, func():
			if bool(_task_buttons[id].get_meta("target_eligible", false)):
				if _selected_unit.is_empty():
					_pick_target("target_ids", id)
				else:
					_target_for_ally(id)
			else:
				coop.show_battle_detail(label, detail))
		_fit_enemy_target(tile, actor, choose)
		_task_buttons[id] = choose
		choose.set_meta("target_eligible", eligible)
		choose.set_meta("target_active", id in selected)
		choose.tooltip_text = "" if UiStyle.web_touch else label + " · 点击查看意图"
		choose.mouse_entered.connect(func():
			if bool(choose.get_meta("target_eligible", false)):
				_show_aim(choose))
		choose.mouse_exited.connect(func():
			if is_instance_valid(_aim):
				_aim.hide())
		var intent_text := _field_label(tile, (12 if task_width < 120 else 14) if UiStyle.web_touch else 15)
		intent_text.name = "TaskIntent"
		intent_text.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
		intent_text.offset_bottom = intent_height
		var summary := TaskIntentText.hud_caption(task, intent_text.get_theme_font("font"), intent_text.get_theme_font_size("font_size"), task_width - 8)
		if UiStyle.web_touch:
			var compact := summary.get_slice("\n", 0).get_slice(" · ", 0)
			var caption := compact + (" " + target_text if not target_text.is_empty() else "")
			var font := intent_text.get_theme_font("font")
			var font_size := intent_text.get_theme_font_size("font_size")
			if target > 0 and not area and target != own and font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > task_width - 4:
				caption = compact + " → 席%d" % target
			intent_text.text = caption
		else:
			intent_text.text = summary if target_text.is_empty() else summary.get_slice("\n", 0) + "\n" + target_text
		if target == own and not area:
			intent_text.add_theme_color_override("font_color", Color("ffd0a9"))

		_actor_footer(tile, id, int(task.work_remaining), int(task.get("work_max", task.work_remaining)), slots[id],
			Color("c26753"), label, " · 盾 %d" % int(task.shield) if int(task.shield) > 0 else "")
		TaskHealthPhases.annotate(tile.get_node("Nameplate"), task)


func _update_action_state(ally: Dictionary, label: Label) -> void:
	var seat := int(ally.seat_no)
	var offline: bool = _room.seats.any(func(value): return int(value.seat_no) == seat and not value.online)
	var choosing := int(_board.pending_seat_no) == seat
	label.text = "离线" if offline else ("退场" if ally.retired else ("选牌中" if choosing else ("✓结束" if ally.ended else "·行动")))
	label.add_theme_color_override("font_color", Color("ffb49e") if offline or ally.retired else (Color("a5e1c2") if ally.ended else UiStyle.BRASS))
	label.tooltip_text = coop.seat_label(seat) + " · " + label.text


func _refresh_action_states() -> void:
	var required := _required_target()
	var targets: Array = required.get("candidates", []).map(func(value): return str(value.id)) if required.get("kind") == "task" else []
	for id: String in _task_buttons:
		var button: Button = _task_buttons[id]
		button.set_meta("target_eligible", _enabled and (id in targets or not _selected_unit.is_empty()))
		button.set_meta("target_active", id in _payload.get("target_ids", []))
		button.queue_redraw()
	for ally: Dictionary in _board.team:
		var actor: BattleActorView = _actors.get("seat:%d" % int(ally.seat_no))
		if is_instance_valid(actor):
			_update_action_state(ally, actor.get_parent().get_node("ActionState"))


func _team_progress() -> String:
	var active: Array = _board.team.filter(func(ally): return not ally.retired)
	var ended: Array = active.filter(func(ally): return ally.ended)
	var waiting: Array[String] = []
	for ally: Dictionary in active:
		if not ally.ended:
			waiting.append(coop.seat_label(int(ally.seat_no)))
	return "%d/%d 人已结束%s" % [ended.size(), active.size(), " · 等待 " + "、".join(waiting) if not waiting.is_empty() else ""]


func _actor_tile(parent: Node, width: float, raised: int = 0) -> Control:
	var footing := MarginContainer.new()
	footing.add_theme_constant_override("margin_bottom", raised)
	parent.add_child(footing)
	var tile := Control.new()
	tile.custom_minimum_size.x = width
	footing.add_child(tile)
	MobileScroll.prepare_node(tile)
	tile.set_meta("footer_height", TOUCH_FOOTER_HEIGHT if UiStyle.web_touch else _name_height() + _meter_height() + 44)
	return tile


func _anchor_actor(actor: BattleActorView, width: float, top: float, height: float, shared_depth: float = 0) -> void:
	var tile := actor.get_parent() as Control
	var fit := func():
		var bottom := tile.size.y - float(tile.get_meta("footer_height"))
		var drawn_height := maxf(1, minf(height, bottom - top - shared_depth))
		actor.position = Vector2((tile.size.x - width) * .5, bottom - drawn_height)
		actor.size = Vector2(width, drawn_height)
	tile.resized.connect(fit)
	fit.call()


func _field_label(parent: Node, pixels: int) -> Label:
	var text: Label = coop.add_text(parent, "", pixels, UiStyle.CREAM)
	text.add_theme_font_size_override("font_size", roundi(pixels * minf(UiStyle.text_scale, 1.25)))
	text.autowrap_mode = TextServer.AUTOWRAP_OFF
	text.clip_text = true
	text.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	text.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	text.add_theme_color_override("font_outline_color", Color("13222a"))
	text.add_theme_constant_override("outline_size", 5)
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	text.z_index = 12
	return text


func _actor_target(tile: Control, uid: String, caption: String, callback: Callable) -> Button:
	var button: Button = coop.add_button(tile, uid, "", {}, func():
		if _stage_scroll.allows_activation():
			callback.call())
	button.custom_minimum_size = Vector2(44, 44)
	button.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if not UiStyle.web_touch:
		button.offset_bottom = -44
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	var cue := UiStyle.surface(Color(0, 0, 0, 0), Color(UiStyle.BRASS, .80), 5)
	cue.shadow_size = 0
	for state in ["hover", "pressed", "focus"]:
		button.add_theme_stylebox_override(state, cue)
	MobileScroll.prepare_node(button)
	if not UiStyle.web_touch and not uid.begins_with("coop:battle:target:"):
		var nameplate := _field_label(button, 15)
		nameplate.name = "Nameplate"
		nameplate.text = caption
		nameplate.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
		nameplate.offset_top = -_name_height()
	button.accessibility_name = caption
	return button


func _fit_enemy_target(tile: Control, actor: BattleActorView, button: Button) -> void:
	var fit := func():
		var art := Rect2(actor.position, actor.size)
		if is_instance_valid(actor.rig):
			var bounds := actor.rig.rest_art_bounds()
			if bounds.has_area():
				art = Rect2(actor.position + actor.rig.position + bounds.position * actor.rig.scale, bounds.size * actor.rig.scale)
		var hit := art.grow(9 if UiStyle.web_touch else 13)
		var padded := Vector2(maxf(44, hit.size.x), maxf(44, hit.size.y))
		hit = Rect2(hit.get_center() - padded * .5, padded).intersection(Rect2(Vector2.ZERO, tile.size))
		button.position = hit.position
		button.size = hit.size
		button.queue_redraw()
	tile.resized.connect(fit)
	button.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	for state in ["normal", "hover", "pressed", "focus"]:
		button.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	for signal_name in ["mouse_entered", "mouse_exited", "focus_entered", "focus_exited"]:
		button.connect(signal_name, button.queue_redraw)
	button.draw.connect(func():
		var valid := bool(button.get_meta("target_eligible", false))
		var active := bool(button.get_meta("target_active", false)) or button.has_focus() or button.is_hovered()
		if not valid and not active:
			return
		var color := Color("fff0bd") if active else Color("d6ad69")
		var reach := clampf(minf(button.size.x, button.size.y) * .16, 8, 16)
		for x_dir: int in [-1, 1]:
			for y_dir: int in [-1, 1]:
				var corner := Vector2(2 if x_dir == 1 else button.size.x - 2, 2 if y_dir == 1 else button.size.y - 2)
				var sides := PackedVector2Array([corner + Vector2(x_dir * reach, 0), corner, corner + Vector2(0, y_dir * reach)])
				button.draw_polyline(sides, Color("202530"), 5, true)
				button.draw_polyline(sides, color, 2.5 if active else 1.5, true))
	fit.call_deferred()


func _actor_footer(tile: Control, id: String, value: int, maximum: int, entries: Array,
		fill: Color, title: String, suffix: String = "") -> void:
	var status_width := 0.0
	if UiStyle.web_touch and not entries.is_empty():
		status_width = 2 * TOUCH_STATUS_EDGE + 1 if tile.custom_minimum_size.x >= 94 and entries.size() > 1 else TOUCH_STATUS_EDGE
	var status_in_footer := UiStyle.web_touch and tile.custom_minimum_size.x - status_width >= 59
	var meter_inset := status_width if status_in_footer else 0.0
	if UiStyle.web_touch:
		var plate := Panel.new()
		plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
		plate.z_index = 11
		plate.add_theme_stylebox_override("panel", UiStyle.surface(Color("12232d"), Color("66808c"), 4))
		tile.add_child(plate)
		plate.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
		plate.offset_top = -TOUCH_FOOTER_HEIGHT
		plate.offset_right = -meter_inset
	var bar := _meter(tile, value, maximum, fill)
	var value_label := _field_label(tile if UiStyle.web_touch else bar, 12 if UiStyle.web_touch else 15)
	value_label.name = "ResourceValue"
	value_label.text = "%d/%d%s" % [value, maximum, suffix]
	value_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bar.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	bar.offset_top = -float(tile.get_meta("footer_height"))
	bar.offset_bottom = bar.offset_top + _meter_height()
	if not UiStyle.web_touch and not id.begins_with("seat:"):
		var nameplate := _field_label(tile, 15)
		nameplate.name = "Nameplate"
		nameplate.text = title
		nameplate.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
		nameplate.offset_top = -44 - _name_height()
		nameplate.offset_bottom = -44
	if UiStyle.web_touch:
		bar.offset_top = -5
		bar.offset_bottom = -2
		bar.offset_left = 2
		bar.offset_right = -meter_inset - 2
		value_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
		value_label.offset_bottom = -5
		value_label.offset_right = -meter_inset
		var nameplate := _field_label(tile, 12)
		nameplate.name = "Nameplate"
		nameplate.text = title
		nameplate.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
		var inline := tile.custom_minimum_size.x - meter_inset >= 122
		value_label.offset_top = -TOUCH_FOOTER_HEIGHT if inline else -20
		nameplate.offset_top = -TOUCH_FOOTER_HEIGHT
		nameplate.offset_bottom = -5 if inline else -20
		nameplate.offset_right = -meter_inset - (55 if inline else 0)
		value_label.offset_left = tile.custom_minimum_size.x - meter_inset - 55 if inline else 0
		if id == "seat:%d" % int(_room.seat_no):
			nameplate.add_theme_color_override("font_color", UiStyle.BRASS)
	if entries.is_empty():
		return
	var scroll := MobileScroll.TapScroll.new()
	scroll.name = "CoopStatus_" + id.validate_node_name()
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	scroll.follow_focus = true
	tile.add_child(scroll)
	if UiStyle.web_touch:
		scroll.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
		scroll.offset_left = -status_width
		if not status_in_footer:
			scroll.offset_bottom = -TOUCH_FOOTER_HEIGHT + 1
	else:
		scroll.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	scroll.offset_top = scroll.offset_bottom - TOUCH_STATUS_EDGE
	scroll.z_index = 12
	MobileScroll.prepare_node(scroll)
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.alignment = BoxContainer.ALIGNMENT_BEGIN if UiStyle.web_touch else BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 1)
	scroll.add_child(row)
	for entry: Dictionary in entries:
		var uid := "coop:battle:status:" + id + ":" + str(entry.key)
		var slot := BattleStatusSlot.new()
		slot.configure(entry, TOUCH_STATUS_EDGE)
		slot.set_meta("uid", uid)
		slot.tooltip_text = "" if UiStyle.web_touch else str(entry.title) + " · 点击查看效果"
		row.add_child(slot)
		coop._buttons[uid] = slot
		MobileScroll.prepare_node(slot)
		slot.pressed.connect(func():
			if scroll.allows_activation() and _stage_scroll.allows_activation():
				coop.show_battle_detail(str(entry.title), str(entry.body)))
		slot.gui_input.connect(func(event: InputEvent):
			if event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_UP]:
				scroll.scroll_horizontal += 45 if event.button_index == MOUSE_BUTTON_WHEEL_DOWN else -45
				slot.accept_event())


func _name_height() -> float:
	return ceilf((16 if UiStyle.web_touch else 19) * minf(UiStyle.text_scale, 1.25))


func _meter_height() -> float:
	return ceilf((16 if UiStyle.web_touch else 20) * minf(UiStyle.text_scale, 1.25))


func _meter(parent: Node, value: int, maximum: int, fill: Color) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.name = "ResourceMeter"
	bar.show_percentage = false
	bar.max_value = maxi(1, maximum)
	bar.value = value
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.z_index = 12
	bar.add_theme_stylebox_override("background", UiStyle.surface(Color("192f35"), Color("657c85"), 3))
	bar.add_theme_stylebox_override("fill", UiStyle.surface(fill, fill, 3))
	parent.add_child(bar)
	return bar


func _seat_control(parent: Node, uid: String, caption: String, callback: Callable, role: String = "secondary") -> Button:
	var button: Button = coop._button(parent, uid, caption, callback, role)
	button.clip_text = true
	UiStyle.compact_button(button, 13 if UiStyle.web_touch else 16, 44, 44)
	return button


func _show_aim(target: Control) -> void:
	var card: Control = coop._buttons.get("coop:battle:card:" + _selected_card)
	if UiStyle.web_touch or not is_instance_valid(card):
		return
	var inverse := _aim.get_global_transform_with_canvas().affine_inverse()
	_aim.origin = inverse * (card.get_global_transform_with_canvas() * (card.size * .5))
	_aim.destination = inverse * (target.get_global_transform_with_canvas() * (target.size * .5))
	_aim.valid_target = true
	_aim.show()
	_aim.queue_redraw()


func _actor(parent: Node, key: String, id: String, kind: String, phase: int, targeted: bool) -> BattleActorView:
	var actor: BattleActorView = _actor_cache.get(key)
	if actor == null or actor.definition_id != id or actor.phase_index != phase:
		if is_instance_valid(actor):
			actor.queue_free()
		actor = BattleActorView.new()
		actor.fit_mobile_stage = true
		actor.configure(id, kind, phase)
		_actor_cache[key] = actor
	parent.add_child(actor)
	actor.set_targeted(targeted)
	actor.set_motion(not _preferences.get("reduced_motion", false) and int(_preferences.get("animation_speed", 1)) > 0)
	_actors[key] = actor
	return actor


func _draw_hand(required: Dictionary, horizontal: int) -> void:
	var own: Dictionary = {}
	for teammate: Dictionary in _board.team:
		if teammate.seat_no == _room.seat_no:
			own = teammate
			break
	var pending := int(_board.pending_seat_no)
	var playable := _can_play()
	var choosing := pending == int(_room.seat_no) and not _choice_id.is_empty() and _enabled
	var status := _hand_status(own, required) if not is_instance_valid(_drag_ghost) and _drop.is_empty() else ""
	var hand_band := PanelContainer.new()
	var skin := UiStyle.surface(Color("111f29", .92), Color("aa956f", .68), 4)
	if UiStyle.web_touch:
		skin.set_content_margin_all(3)
	hand_band.add_theme_stylebox_override("panel", skin)
	_buttons.add_child(hand_band)
	var tray: HBoxContainer = coop.add_row(hand_band)
	tray.add_theme_constant_override("separation", 6 if UiStyle.web_touch else 16)
	var left := VBoxContainer.new()
	tray.add_child(left)
	var player: Dictionary = _board.personal.player
	var orb := BattleActionButton.new()
	orb.name = "FocusDevice"
	orb.configure("focus", int(player.focus))
	orb.custom_minimum_size = Vector2(54, 54) if UiStyle.web_touch else Vector2(90, 83)
	orb.clip_text = true
	orb.focus_mode = Control.FOCUS_NONE
	orb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	left.add_child(orb)
	var relax: Label = coop.add_text(left, "◇ %d" % int(player.relax), 12 if UiStyle.web_touch else 15, Color("c3e5ff"))
	relax.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	if not UiStyle.web_touch:
		_add_pile(left, "draw")
	if playable and has_selection() and not is_instance_valid(_drag_ghost) and not UiStyle.web_touch:
		var cancel: Button = coop._button(left, "coop:battle:cancel", "取消", cancel_selection, "quiet")
		UiStyle.compact_button(cancel, 13, 44, 44)

	if choosing:
		_draw_choice(tray, _dict(_board.personal.choice))
	else:
		_draw_hand_cards(tray, horizontal, playable)
	var controls := VBoxContainer.new()
	controls.custom_minimum_size.x = 185 if UiStyle.web_touch else 216
	tray.add_child(controls)
	var space := Control.new()
	space.size_flags_vertical = Control.SIZE_EXPAND_FILL
	controls.add_child(space)
	var piles: HBoxContainer = coop.add_row(controls)
	piles.add_theme_constant_override("separation", 3 if UiStyle.web_touch else 4)
	if UiStyle.web_touch:
		_add_pile(piles, "draw")
	_add_pile(piles, "discard")
	_add_pile(piles, "exhaust")
	_add_pile(piles, "deck")
	var actions: HBoxContainer = coop.add_row(controls)
	actions.add_theme_constant_override("separation", 3 if UiStyle.web_touch else 4)
	if UiStyle.web_touch and playable and has_selection() and not is_instance_valid(_drag_ghost):
		var cancel: Button = coop._button(actions, "coop:battle:cancel", "取消", cancel_selection, "quiet")
		UiStyle.compact_button(cancel, 13, 44, 44)
	if playable and not _selected_card.is_empty() and not is_instance_valid(_drag_ghost):
		if not UiStyle.web_touch:
			var inspect: Button = coop._button(actions, "coop:battle:inspect", "读卡", func():
				var visual: UiOfferCard = coop._buttons.get("coop:battle:card:" + _selected_card)
				if is_instance_valid(visual):
					coop._preview_card = visual
					coop._show_card_preview(true))
			UiStyle.compact_button(inspect, 14, 44, 44)
		var play: Button = coop._button(actions, "coop:battle:play", "打出", _play_card, "primary")
		UiStyle.compact_button(play, 15, 44 if UiStyle.web_touch else 60, 44)
		play.disabled = not _quote.get("can_submit", false) or _waiting_preview
		play.tooltip_text = status
	if _room.get("status") == "suspended":
		coop._draw_resume(actions)
		return
	var turn := BattleActionButton.new()
	turn.configure("turn")
	if own.get("ended", false):
		turn.text = "取消结束" if _board.get("can_cancel_end", false) else "已结束回合"
	elif _room.get("pause_reason") != null:
		turn.text = "战斗暂停"
	var living: Array = _board.team.filter(func(ally): return not ally.retired)
	turn.status_caption = "%d/%d 已结束" % [living.filter(func(ally): return ally.ended).size(), living.size()]
	turn.tooltip_text = status if not status.is_empty() else _team_progress()
	turn.accessibility_name = turn.text + " · " + _team_progress()
	turn.set_meta("uid", "coop:battle:end")
	turn.custom_minimum_size = Vector2(90 if UiStyle.web_touch else 108, 44 if UiStyle.web_touch else 54)
	turn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	turn.add_theme_font_size_override("font_size", roundi(18 * minf(UiStyle.text_scale, 1.25)))
	turn.disabled = not playable and not (_enabled and _board.get("can_cancel_end", false) and coop.actions_enabled())
	actions.add_child(turn)
	coop._buttons["coop:battle:end"] = turn
	turn.pressed.connect(_end_action)
	if playable:
		_draw_support(required)


func _end_action() -> void:
	if not _enabled or not coop.actions_enabled():
		return
	if _board.get("can_cancel_end", false):
		coop.command("battle.action", _battle_payload("cancel_end_turn"))
	elif _board.get("last_to_end", false):
		coop.confirm_round_end(_battle_payload("end_turn"))
	else:
		coop.command("battle.action", _battle_payload("end_turn"))


func _hand_status(own: Dictionary, required: Dictionary) -> String:
	var reason := str(_room.get("pause_reason", ""))
	var offline: Array[String] = coop.offline_names()
	if not reason.is_empty():
		var paused := "已保存进度并挂起" if _room.status == "suspended" else "战斗暂停"
		return paused + (" · 等待 %s 重连" % "、".join(offline) if not offline.is_empty() else " · 可恢复游戏")
	var pending := int(_board.pending_seat_no)
	if pending != 0:
		return "等待 %s 完成本次选牌" % coop.seat_label(pending)
	if own.get("retired", false):
		return "你已退场，此战由队友继续。"
	if own.get("ended", false):
		return "你已结束 · " + _team_progress()
	if not _selected_unit.is_empty():
		return "选择伙伴协作的任务"
	if _waiting_preview:
		return "正在核对卡牌…"
	if _quote.get("can_submit", false):
		var costs := _dict(_quote.get("costs"))
		return "费用 %d 专注 · %d 精力" % [int(costs.get("focus", costs.get("cost", 0))), int(costs.get("vitality", costs.get("vitality_cost", 0)))]
	if not required.is_empty():
		return "选择要替换的伙伴" if required.field == "replace_unit_id" else "选择目标"
	if not _quote.get("blocking_errors", []).is_empty():
		var error: Dictionary = _quote.blocking_errors[0]
		return UiStyle.label(str(error.get("message_key", ""))) if error.has("message_key") else coop.error_text(str(error.get("code", "")))
	return _team_progress() if offline.is_empty() else "离线 · " + "、".join(offline)


func _add_pile(parent: Node, kind: String) -> void:
	var piles := _dict(_board.personal.get("piles"))
	var pile := BattlePileButton.new()
	var count: int = coop.personal().get("cards", []).size() if kind == "deck" else piles.get(kind, []).size()
	pile.configure(kind, count, true)
	pile.custom_minimum_size = Vector2(44, 44) if UiStyle.web_touch else Vector2(68, 64)
	pile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pile.tooltip_text = pile.text + " · %d 张" % pile.count
	parent.add_child(pile)
	if kind == "deck":
		pile.set_meta("uid", "coop:deck")
		pile.accessibility_name = "查看本局牌组 · %d 张" % count
		coop._buttons["coop:deck"] = pile
	pile.pressed.connect(func(): coop.show_cards(kind))


func _draw_hand_cards(parent: Node, horizontal: int, playable: bool) -> void:
	var scroll := MobileScroll.TapScroll.new()
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	scroll.follow_focus = true
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hand_scroll = scroll
	parent.add_child(scroll)
	MobileScroll.prepare_node(scroll)
	var cards: Array = _board.personal.hand
	var width := clampf(coop.size.y * .206, 68, 91) if UiStyle.web_touch else clampf(coop.size.y * .17, 106, 155)
	var height := clampf(floorf(coop.size.y * .27), 88, 114) if UiStyle.web_touch else width * BattleCard.FACE_SIZE.y / BattleCard.FACE_SIZE.x
	var holder: Control
	if UiStyle.web_touch:
		holder = coop.add_row(scroll)
		holder.add_theme_constant_override("separation", 8)
	else:
		holder = Control.new()
		holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		holder.custom_minimum_size = Vector2(width + maxi(0, cards.size() - 1) * 40, height + 26)
		scroll.add_child(holder)
	scroll.custom_minimum_size.y = height + (4 if UiStyle.web_touch else 26)
	for card: Dictionary in cards:
		var id := str(card.card_id)
		var face := _dict(card.get("face")).duplicate(true)
		face.cost = card.get("effective_cost", face.get("cost", 0))
		face.vitality_cost = card.get("effective_vitality_cost", face.get("vitality_cost", 0))
		var visual: UiOfferCard = coop.add_card(holder, "coop:battle:card:" + id, str(card.definition_id), face,
			UiStyle.label(str(card.definition_id)), id == _selected_card, func():
				if playable and scroll.allows_activation():
					_pick_card(id))
		visual._caption.hide()
		if UiStyle.web_touch:
			(visual._face as CardFaceView).battle_hand = true
			visual.inspection_hint = "向上拖出牌 · 长按读卡"
			visual.set_meta("tap_only", true)
		visual.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		visual.custom_minimum_size = Vector2(width, height)
		visual._base_height = height
		visual._fit_contents()
		MobileScroll.prepare_node(visual)
		_hand_cards.append(visual)
	var faces := _hand_cards.duplicate()
	if not UiStyle.web_touch:
		holder.resized.connect(_layout_fan.bind(holder, faces, width, height))
		_layout_fan.call_deferred(holder, faces, width, height)
	if faces.is_empty():
		var empty: Label = coop.add_text(holder, "手牌已空", 16, UiStyle.CREAM)
		empty.position = Vector2(16, 16)
	_restore_hand.call_deferred(weakref(scroll), horizontal)


func _layout_fan(holder: Control, faces: Array[UiOfferCard], width: float, height: float) -> void:
	if not is_instance_valid(holder) or not holder.is_inside_tree() or faces.is_empty():
		return
	var step := clampf((holder.size.x - width - 20) / maxi(1, faces.size() - 1), 40, width * .83)
	var start := (holder.size.x - width - step * (faces.size() - 1)) * .5
	for index in faces.size():
		var face := faces[index]
		var offset := index - (faces.size() - 1) * .5
		face.size = Vector2(width, height)
		face.pivot_offset = face.size * .5
		face.rotation_degrees = clampf(offset * 3.4, -10, 10)
		face.position = Vector2(start + step * index, 7 + minf(13, absf(offset) * 3))


func _draw_support(required: Dictionary) -> void:
	if _board.personal.units.is_empty() and (required.is_empty() or required.kind == "task"):
		return
	var scroll := MobileScroll.TapScroll.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	_buttons.add_child(scroll)
	_buttons.move_child(scroll, 0)
	MobileScroll.prepare_node(scroll)
	var row: HBoxContainer = coop.add_row(scroll)
	for unit: Dictionary in _board.personal.units:
		var id := str(unit.unit_id)
		var title := UiStyle.label(str(unit.definition_id))
		var button: Button = _seat_control(row, "coop:battle:ally:" + id, title, func():
			if scroll.allows_activation():
				_pick_ally(id), "selected" if _selected_unit == id else "secondary")
		MobileScroll.prepare_node(button)
	if not required.is_empty() and required.kind != "task":
		for target: Dictionary in required.candidates:
			var id := str(target.id)
			var caption := UiStyle.label(str(target.get("definition_id", target.get("label_key", id))))
			var button: Button = _seat_control(row, "coop:battle:target:" + id, caption, func():
				if scroll.allows_activation():
					_pick_target(str(required.field), id))
			MobileScroll.prepare_node(button)


func _restore_hand(scroll: WeakRef, horizontal: int) -> void:
	if not is_inside_tree():
		return
	await get_tree().process_frame
	var hand := scroll.get_ref() as ScrollContainer
	if is_instance_valid(hand) and hand == _hand_scroll:
		hand.scroll_horizontal = horizontal


func _draw_choice(parent: Node, choice: Dictionary) -> void:
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(column)
	var name := str(CHOICE_LABELS.get(choice.get("kind"), "选择"))
	coop.add_text(column, "%s · 选 %d–%d 项" % [name, int(choice.min_count), int(choice.max_count)], 14, UiStyle.BRASS)
	var scroll := MobileScroll.TapScroll.new()
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	scroll.follow_focus = true
	column.add_child(scroll)
	MobileScroll.prepare_node(scroll)
	var row: HBoxContainer = coop.add_row(scroll)
	for candidate: Dictionary in choice.candidates:
		var id := str(candidate.id)
		var caption := UiStyle.label(str(candidate.get("definition_id", candidate.get("label_key", id))))
		var option := _seat_control(row, "coop:battle:choice:" + id, ("✓ " if id in _chosen_ids else "") + caption, func():
			if scroll.allows_activation():
				_choose(id, int(choice.max_count)))
		option.clip_text = false
		MobileScroll.prepare_node(option)
	var button: Button = coop._button(column, "coop:battle:choice:confirm", "确认选择", func():
		var payload := _battle_payload()
		payload.choice_id = _choice_id
		payload.selected_ids = _chosen_ids.duplicate()
		coop.command("battle.confirm_choice", payload))
	button.disabled = not _enabled or _chosen_ids.size() < int(choice.min_count)
	UiStyle.compact_button(button, 15, 100, 44)


func _choose(id: String, limit: int) -> void:
	if _chosen_ids.has(id):
		_chosen_ids.erase(id)
	elif _chosen_ids.size() < limit:
		_chosen_ids.append(id)
	elif limit == 1:
		_chosen_ids.assign([id])
	_rebuild()


func has_selection() -> bool:
	return not _selected_card.is_empty() or not _selected_unit.is_empty()


func cancel_selection() -> void:
	_clear_selection()
	_rebuild()


func _clear_selection() -> void:
	_end_pointer()
	_drop.clear()
	_selected_card = ""
	_selected_unit = ""
	_payload.clear()
	_quote.clear()
	_waiting_preview = false


func _pick_card(id: String) -> void:
	if not _can_play():
		return
	_drop.clear()
	_select_card(id)
	_rebuild()


func _select_card(id: String) -> void:
	_selected_card = id
	_selected_unit = ""
	_payload = _battle_payload("play_card")
	_payload.card_instance_id = id
	_payload.target_ids = []
	_request_preview()


func _pick_target(field: String, id: String) -> void:
	if not _can_play() or _payload.is_empty():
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
	_next_preview_id += 1
	_preview_id = _next_preview_id
	coop.request_preview(_payload.duplicate(true), _preview_id)


func _play_card() -> void:
	if not _can_play() or _input_blocked() or _waiting_preview or not _quote.get("can_submit", false):
		return
	var payload := _payload.duplicate(true)
	payload.preview_id = _quote.preview_id
	_clear_selection()
	coop.command("battle.action", payload)


func _can_play() -> bool:
	if not _enabled or not coop.actions_enabled() or int(_board.get("pending_seat_no", 0)) != 0:
		return false
	for ally: Dictionary in _board.team:
		if ally.seat_no == _room.seat_no:
			return not ally.ended and not ally.retired
	return false


func _overlay_open() -> bool:
	return is_instance_valid(coop._reference) or is_instance_valid(coop._map_overlay) \
		or coop._toolbar.is_menu_open() or (is_instance_valid(coop._signal_panel) and coop._signal_panel.visible)


func _input_blocked() -> bool:
	return _overlay_open() or is_instance_valid(coop._management_confirm)


func _input(event: InputEvent) -> void:
	if _board.is_empty() or not is_visible_in_tree():
		return
	if coop._route_card_preview_input(event):
		return
	var tracking := not _pointer_card.is_empty()
	# A touch on a hand card is owned by its screen-touch index. Suppress only
	# that touch's emulated mouse stream, leaving taps on the rest of the UI native.
	if event is InputEventMouse and event.device == InputEvent.DEVICE_ID_EMULATION:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
			_emulated_hand_press = _touch_index >= 0 or (_can_play() and not _input_blocked() \
				and not coop._preview_pinned and _drop.is_empty() and not _card_at(event.position).is_empty())
		if _emulated_hand_press:
			if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
				_emulated_hand_press = false
			get_viewport().set_input_as_handled()
			return
	if not _can_play() or _input_blocked():
		if tracking or not _drop.is_empty():
			_clear_selection()
		return
	if coop._preview_pinned and (UiStyle.web_touch or ((event is InputEventMouse or event is InputEventScreenTouch or event is InputEventScreenDrag) and coop._card_preview.get_global_rect().has_point(event.position))):
		if event is InputEventMouseButton and event.pressed and not coop._card_preview.get_global_rect().has_point(event.position):
			get_viewport().set_input_as_handled()
		return
	var cancel: bool = event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE and (tracking or not _drop.is_empty())
	cancel = cancel or (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT and (tracking or has_selection()))
	if cancel:
		cancel_selection()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventScreenTouch:
		if event.pressed and not tracking and _start_pointer(event.position):
			_touch_index = event.index
			_hold_generation += 1
			get_tree().create_timer(.5).timeout.connect(_inspect_held_card.bind(_hold_generation))
		elif not event.pressed and tracking and event.index == _touch_index:
			if event.canceled:
				cancel_selection()
			else:
				_release_pointer(event.position)
		else:
			return
		get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag and tracking and event.index == _touch_index:
		_track_pointer(event.position)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.device != InputEvent.DEVICE_ID_EMULATION and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed and not tracking and _start_pointer(event.position):
			_pointer_device = event.device
		elif tracking and _touch_index < 0 and not event.pressed and event.device == _pointer_device:
			if event.canceled:
				cancel_selection()
			else:
				_release_pointer(event.position)
		else:
			return
		get_viewport().set_input_as_handled()
	elif tracking and _touch_index < 0 and event is InputEventMouseMotion and event.device == _pointer_device:
		_track_pointer(event.position)
		get_viewport().set_input_as_handled()


func _notification(what: int) -> void:
	if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT] and (not _pointer_card.is_empty() or not _drop.is_empty()):
		cancel_selection()


func _card_at(point: Vector2) -> String:
	if not is_instance_valid(_hand_scroll) or not _hand_scroll.get_global_rect().has_point(point):
		return ""
	for index in range(_hand_cards.size() - 1, -1, -1):
		var card := _hand_cards[index]
		var local := card.get_global_transform_with_canvas().affine_inverse() * point
		if Rect2(Vector2.ZERO, card.size).has_point(local):
			return str(card.get_meta("uid")).trim_prefix("coop:battle:card:")
	return ""


func _start_pointer(point: Vector2) -> bool:
	if not _drop.is_empty():
		return false
	_pointer_card = _card_at(point)
	if _pointer_card.is_empty():
		return false
	_pointer_origin = point
	_pointer_position = point
	_hand_scroll_origin = _hand_scroll.scroll_horizontal
	return true


func _inspect_held_card(generation: int) -> void:
	if generation != _hold_generation or _touch_index < 0 or _scrolling_hand or is_instance_valid(_drag_ghost) \
			or _pointer_origin.distance_to(_pointer_position) >= 10 or not _can_play() or _input_blocked():
		return
	var card: UiOfferCard = coop._buttons.get("coop:battle:card:" + _pointer_card)
	if is_instance_valid(card):
		_end_pointer()
		coop._preview_card = card
		coop._show_card_preview(true)


func _track_pointer(point: Vector2) -> void:
	_pointer_position = point
	var from_touch := _touch_index >= 0
	var delta := point - _pointer_origin
	var threshold := BattleCard.TOUCH_DRAG_DISTANCE if from_touch else BattleCard.MOUSE_DRAG_DISTANCE
	var above_hand := point.y < _hand_scroll.get_global_rect().position.y - 8 and delta.y < -threshold
	if not is_instance_valid(_drag_ghost) and delta.length() > threshold:
		if from_touch and not above_hand and (_scrolling_hand or absf(delta.x) >= absf(delta.y)):
			_scrolling_hand = true
		else:
			if _scrolling_hand:
				_hand_scroll.scroll_horizontal = _hand_scroll_origin
				_scrolling_hand = false
			coop.close_card_preview()
			_drag_ghost = BattleCard.new()
			_drag_ghost.configure_drag(_hand_card(_pointer_card), Vector2(116, 146) if from_touch else BattleCard.FACE_SIZE)
			if from_touch:
				_drag_ghost.scale = Vector2.ONE
			_aim.add_child(_drag_ghost)
			_select_card(_pointer_card)
	if _scrolling_hand:
		_hand_scroll.scroll_horizontal = _hand_scroll_origin - roundi(delta.x)
	elif is_instance_valid(_drag_ghost):
		_move_drag(point)


func _move_drag(point: Vector2) -> void:
	if not is_instance_valid(_drag_ghost):
		return
	var card: Control = coop._buttons.get("coop:battle:card:" + _pointer_card)
	if is_instance_valid(card):
		card.modulate.a = .3
	var candidates := _drag_candidates()
	var target := _task_at(point)
	var can_play := bool(_quote.get("can_submit", false))
	var area: bool = can_play and _hand_card(_pointer_card).get("face", {}).get("target") == "all_tasks"
	_drag_target = target if target in candidates else ""
	for id: String in _task_buttons:
		var button: Button = _task_buttons[id]
		button.set_meta("target_eligible", id in candidates or area)
		button.set_meta("target_active", id == _drag_target or area)
		button.queue_redraw()
	var valid := not _drag_target.is_empty() or (can_play and _stage_scroll.get_global_rect().has_point(point))
	var inverse := _aim.get_global_transform_with_canvas().affine_inverse()
	_aim.origin = inverse * _pointer_origin
	_aim.destination = inverse * point
	_aim.valid_target = valid
	# Keep the chosen monster and the tip of the aiming line visible.
	var card_offset := Vector2(-_drag_ghost.size.x * .7, 33) if not target.is_empty() else Vector2.ZERO
	_drag_ghost.move_drag(_aim.destination + card_offset)
	_aim.show()
	_aim.queue_redraw()


func _end_pointer() -> void:
	if is_instance_valid(_drag_ghost):
		var card: Control = coop._buttons.get("coop:battle:card:" + _pointer_card)
		if is_instance_valid(card):
			card.modulate.a = 1.0
		_drag_ghost.get_parent().remove_child(_drag_ghost)
		_drag_ghost.queue_free()
	_drag_ghost = null
	_drag_target = ""
	_pointer_card = ""
	_touch_index = -1
	_hold_generation += 1
	_scrolling_hand = false
	if is_instance_valid(_aim):
		_aim.hide()
	for button: Button in _task_buttons.values():
		button.set_meta("target_eligible", false)
		button.set_meta("target_active", false)
		button.queue_redraw()


func _release_pointer(point: Vector2) -> void:
	_track_pointer(point)
	var id := _pointer_card
	var dragged := is_instance_valid(_drag_ghost)
	var scrolled := _scrolling_hand
	var over_card := _card_at(point) == id
	_end_pointer()
	if dragged:
		if not _stage_scroll.get_global_rect().has_point(point):
			cancel_selection()
			return
		_drop = {"task_id": _task_at(point)}
		if not _waiting_preview:
			_resolve_drop()
	elif not scrolled and over_card:
		_pick_card(id)
	elif not _waiting_preview and has_selection():
		_rebuild()


func _task_at(point: Vector2) -> String:
	if not _stage_scroll.get_global_rect().has_point(point):
		return ""
	for id: String in _task_buttons:
		if _task_buttons[id].get_global_rect().has_point(point):
			return id
	return ""


func _required_target() -> Dictionary:
	var selections: Array = _quote.get("required_selections", [])
	return {} if selections.is_empty() else _dict(selections.front())


func _drag_candidates() -> Array:
	var required := _required_target()
	if required.get("kind") != "task":
		return []
	# The same preview that offers a target reports the missing target as a validation error.
	for error: Dictionary in _quote.get("blocking_errors", []):
		if error.get("message_key") not in ["error.play.target_required", "error.play.relic_primary_required"]:
			return []
	return required.candidates.map(func(candidate: Dictionary): return str(candidate.id))


func _resolve_drop() -> void:
	if not _can_play() or _input_blocked():
		_clear_selection()
		return
	if _quote.get("can_submit", false):
		_play_card()
		return
	var target := str(_drop.task_id)
	if _payload.target_ids.is_empty() and _task_buttons.has(target) and target in _drag_candidates():
		_payload.target_ids = [target]
		_request_preview()
		return
	_drop.clear()
	if _required_target().get("kind") == "task":
		_clear_selection()
	_rebuild()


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


func _actor_points() -> Dictionary:
	var points := {}
	for id: String in _actors:
		var actor: BattleActorView = _actors[id]
		points[id] = actor.get_global_rect().get_center()
	return points


func show_final_events(events: Array) -> void:
	var points := _actor_points()
	_enabled = false
	_clear_selection()
	_paint_final_values(events)
	_prepare_departures(events)
	for button: Variant in coop._buttons.values():
		if button is BaseButton:
			button.disabled = true
	_presentation_jobs += 1
	_play_events.call_deferred(events, points)


func _paint_final_values(events: Array) -> void:
	var values := {}
	for event: Dictionary in events:
		if event.type == "completion_applied":
			for id in event.get("target_ids", []):
				values[str(id)] = int(event.data.work_after)
		elif event.type == "pressure_applied" and event.data.has("target_seat_no"):
			values["seat:%d" % int(event.data.target_seat_no)] = int(event.data.vitality_after)
	for id: String in values:
		var actor: BattleActorView = _actors.get(id)
		if not is_instance_valid(actor):
			continue
		var tile := actor.get_parent()
		var meter := tile.get_node_or_null("ResourceMeter") as ProgressBar
		var caption := tile.find_child("ResourceValue", true, false) as Label
		if is_instance_valid(meter):
			meter.value = values[id]
			if is_instance_valid(caption):
				caption.text = "%d/%d" % [int(values[id]), int(meter.max_value)]


func _prepare_departures(events: Array) -> void:
	var motion: bool = not _preferences.get("reduced_motion", false) and int(_preferences.get("animation_speed", 1)) > 0
	var speed := maxf(1, float(_preferences.get("animation_speed", 1)))
	for event: Dictionary in events:
		if event.type not in ["task_completed", "task_advanced"]:
			continue
		var id := str(event.source_id)
		var actor: BattleActorView = _actors.get(id)
		if not is_instance_valid(actor):
			continue
		var rect := actor.get_global_rect()
		actor.get_parent().remove_child(actor)
		actor.set_meta("coop_departure", true)
		actor.set_as_top_level(true)
		add_child(actor)
		actor.global_position = rect.position
		actor.size = rect.size
		actor.z_index = 40
		_actors.erase(id)
		_actor_cache.erase(id)
		_departures[id] = actor
		if not motion:
			actor.queue_free()
			_departures.erase(id)
			continue
		actor.cue("depart" if event.type == "task_completed" else "phase", speed)
		var tween := create_tween()
		tween.tween_interval(.32 / speed)
		tween.tween_property(actor, "modulate:a", 0.0, .36 / speed)
		_track_presentation(tween)
		tween.finished.connect(func():
			_departures.erase(id)
			if is_instance_valid(actor):
				actor.queue_free())


func _track_presentation(tween: Tween, owner: Node = null) -> void:
	_presentation_jobs += 1
	_presentation_tweens.append(tween)
	var settled := [false]
	var finish := func():
		if settled[0]:
			return
		settled[0] = true
		_presentation_tweens.erase(tween)
		_presentation_done()
	tween.finished.connect(finish, CONNECT_ONE_SHOT)
	if is_instance_valid(owner):
		owner.tree_exiting.connect(finish, CONNECT_ONE_SHOT)


func _presentation_done() -> void:
	_presentation_jobs = maxi(0, _presentation_jobs - 1)
	if _presentation_jobs == 0:
		presentation_finished.emit()


func finish_presentations() -> void:
	for tween in _presentation_tweens:
		if tween.is_valid():
			tween.kill()
	_presentation_tweens.clear()
	for actor: Variant in _departures.values():
		if is_instance_valid(actor):
			actor.queue_free()
	_departures.clear()
	_presentation_jobs = 0
	presentation_finished.emit()


func _play_events(events: Array, previous: Dictionary) -> void:
	# The battlefield containers settle on the next frame after the receipt.
	await get_tree().process_frame
	if not is_inside_tree() or not is_instance_valid(_stage_scroll):
		return
	var points := previous.duplicate()
	points.merge(_actor_points(), true)
	var motion: bool = not _preferences.get("reduced_motion", false) and int(_preferences.get("animation_speed", 1)) > 0
	var speed := maxf(1, float(_preferences.get("animation_speed", 1)))
	var lanes := {}
	var sounds := {}
	for event: Dictionary in events:
		var kind := str(event.type)
		var data: Dictionary = event.data
		var targets: Array = event.get("target_ids", []).duplicate()
		if data.has("target_seat_no"):
			targets.append("seat:%d" % int(data.target_seat_no))
		var text := ""
		var effect := ""
		var color := Color("ffe2a1")
		var delta := int(data.get("after", 0)) - int(data.get("before", 0))
		match kind:
			"card_played":
				var caster := "seat:%d" % int(data.seat_no)
				targets = [caster]
				text = UiStyle.label(str(data.definition_id)).split("：")[0]
				if motion and _actors.has(caster):
					_actors[caster].cue("action", speed)
			"completion_applied":
				var work := maxi(0, int(data.work_before) - int(data.work_after))
				var shield := maxi(0, int(data.shield_before) - int(data.shield_after))
				if work > 0:
					text = "完成量 −%d" % work
					effect = "work_light"
					for id: String in targets:
						if motion and _actors.has(id):
							_actors[id].cue("hit", speed)
				if shield > 0:
					text += (" · " if not text.is_empty() else "") + "屏障 −%d" % shield
					if effect.is_empty():
						effect = "guard_break" if int(data.shield_after) == 0 else "guard_absorb"
			"pressure_applied":
				var loss := int(data.vitality_before) - int(data.vitality_after)
				var absorbed := int(data.get("relax_before", 0)) - int(data.get("relax_after", 0))
				if loss > 0:
					text = "精力 −%d" % loss
					effect = "pressure_hit"
					for id: String in targets:
						if motion and _actors.has(id):
							_actors[id].cue("hit", speed)
				if absorbed > 0:
					text += (" · " if not text.is_empty() else "") + "格挡 %d" % absorbed
					if effect.is_empty():
						effect = "guard_absorb"
				color = Color("ffbfac")
				if motion and _actors.has(event.source_id) and not sounds.has(kind):
					_actors[event.source_id].cue("attack", speed)
			"relax_changed":
				if delta > 0:
					text = "放松 +%d" % delta
					effect = "guard_gain"
					color = Color("a8dcec")
			"vitality_changed", "focus_changed", "shield_changed":
				if delta > 0:
					text = "%s +%d" % [{"vitality_changed": "精力", "focus_changed": "专注", "shield_changed": "屏障"}[kind], delta]
					effect = {"vitality_changed": "heal", "focus_changed": "resource_gain", "shield_changed": "guard_gain"}[kind]
					color = Color("b8e9d7")
			"task_completed":
				targets = [str(event.source_id)]
				text = "✓ 任务完成"
				color = Color("a5e1c2")
			"task_advanced":
				targets = [str(event.source_id)]
				text = "进入下一阶段"
				color = UiStyle.BRASS
				for next_id in event.get("target_ids", []):
					if motion and next_id != str(event.source_id) and _actors.has(next_id):
						_actors[next_id].cue("phase", speed)
			"battle_finished":
				targets = ["seat:%d" % int(_room.seat_no)]
				text = "战斗胜利" if data.get("result") == "won" else "战斗结束"
				color = UiStyle.BRASS
			"status_gained":
				if int(data.amount) > 0:
					text = "%s +%d" % [UiStyle.label(str(data.status_definition_id)), int(data.amount)]
					effect = "status_attach"
					color = Color("d5cff1")
		if text.is_empty() or targets.is_empty():
			continue
		if coop.audio != null and not sounds.has(kind):
			coop.audio.play_event(kind)
		sounds[kind] = true
		for id: String in targets:
			if not points.has(id):
				continue
			var lane := int(lanes.get(id, 0))
			lanes[id] = lane + 1
			_show_feedback(id, points[id], text, effect, color, lane, speed, motion)
	_presentation_done()


func _show_feedback(id: String, point: Vector2, text: String, effect: String, color: Color,
		lane: int, speed: float, motion: bool) -> void:
	var field := _stage_scroll.get_global_rect()
	if not field.has_point(point):
		return
	if lane == 0:
		for previous: Node in get_children():
			if previous.get_meta("coop_battle_feedback", "") == id:
				previous.hide()
				previous.queue_free()
	var layer := Control.new()
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.set_as_top_level(true)
	layer.z_index = 52
	layer.set_meta("coop_battle_feedback", id)
	add_child(layer)
	layer.global_position = point
	if motion and not effect.is_empty():
		var burst := BattleSemanticEffectView.new()
		burst.kind = effect
		burst.ink = color
		burst.size = Vector2.ONE * (68 if UiStyle.web_touch else 112)
		burst.position = -burst.size * .5
		layer.add_child(burst)
		burst.create_tween().tween_property(burst, "progress", 1.0, .57 / speed)
	var caption := _field_label(layer, 14 if UiStyle.web_touch else 19)
	caption.add_theme_color_override("font_color", color)
	caption.text = text
	var width := minf(field.size.x, 150 if UiStyle.web_touch else 240)
	caption.size = Vector2(width, 23 if UiStyle.web_touch else 30)
	var top := clampf(point.y - caption.size.y, field.position.y + 5, field.end.y - 3 * caption.size.y)
	caption.global_position = Vector2(clampf(point.x - width * .5, field.position.x, field.end.x - width),
		top + (lane % 3) * caption.size.y)
	var tween := layer.create_tween()
	_track_presentation(tween, layer)
	tween.tween_interval((.75 + floorf(lane / 3.0) * .12) / speed)
	if motion:
		tween.tween_property(layer, "modulate:a", 0.0, .26 / speed)
		tween.parallel().tween_property(layer, "position:y", layer.position.y - 16, .26 / speed)
	tween.tween_callback(layer.queue_free)


func _dict(value: Variant) -> Dictionary:
	return value if value is Dictionary else {}
