extends UiPage

signal transport_requested(operation: String, value: Variant)

const RoomActions = preload("res://src/ui/coop_room_actions.gd")
const BattleView = preload("res://src/ui/coop_battle_view.gd")
const PHASE_TITLES := {
	"route_vote": "校园路线", "battle": "共战", "reward": "个人战后奖励",
	"event_vote": "事件表决", "event_personal": "事件确认", "rest": "宿舍休息",
	"shop": "校园商店", "campaign_vote": "学年表决", "campaign_personal": "学年选择",
	"settled": "合作结局",
}
const ERRORS := {
	"ROOM_FULL": "邀请房的四个席位已满。", "ROOM_NOT_FOUND": "没有找到这个邀请房。",
	"NOT_ROOM_MEMBER": "此账号已离开邀请房。", "ROOM_ALREADY_STARTED": "该局已开局，仅原席位可返回。",
	"INVALID_INVITE": "邀请码无效或房间已关闭。", "COOP_CREATE_DISABLED": "新建房间已暂停。",
	"NOT_ENOUGH_PLAYERS": "至少需要两人。", "HOST_REQUIRED": "仅房主可以执行此操作。",
	"PLAYERS_NOT_READY": "等待全员在线并准备。", "ROOM_SUSPENDED": "对局暂停，等待队友返回。",
	"PLAYERS_OFFLINE": "仍有可以行动的队友离线。", "DEADLINE_ELAPSED": "本次选择已截止。",
	"SEAT_TAKEN_OVER": "这个席位已在另一设备打开。", "VERSION_MISMATCH": "此房间需要新版游戏，请刷新页面后重试。",
	"STALE_PHASE": "行动窗口已变化，请重新选择。", "STALE_REVISION": "局面已更新，请重新确认。",
	"INVALID_TARGET": "所选目标已不可用。", "INSUFFICIENT_RESOURCE": "当前资源不足。",
	"ALREADY_CONFIRMED": "你已完成本次选择。", "TEMPORARILY_UNAVAILABLE": "连接暂时不可用，请重试。",
	"login_required": "登录已过期，请返回主菜单重新登录。",
	"ROOM_PASSWORD_REQUIRED": "此房间需要密码。", "ROOM_PASSWORD_INCORRECT": "房间密码不正确。",
	"ROOM_CLOSED": "房间已由房主关闭。", "ROOM_REMOVED": "房主已移除你的离线席位。",
	"PLAYER_ONLINE": "这位队友已重连。", "OFFLINE_REQUIRED": "当前没有需要处理的离线席位，或本局已挂起。",
	"rate_limited": "尝试次数过多，请稍后重试。",
	"invalid_input": "请检查填写的内容。",
	"ROUND_END_CONFIRMATION_REQUIRED": "全队即将结算，请确认结束。旧版客户端请刷新更新。",
	"SEAT_ACTION_CLOSED": "你的行动状态已变化，请查看当前回合。",
}
const ROOM_STATES := {"lobby": "邀请房", "running": "进行中", "suspended": "已挂起", "settled": "已结算"}

var room: Dictionary = {}
var selections: Dictionary = {}
var _rooms: Array = []
var _public_rooms: Array = []
var _lobby_tab := "lobby"
var _form := ""
var _join_target: Dictionary = {}
var _room_password := ""
var _room_name := ""
var _room_name_input: LineEdit
var _form_public := false
var _remove_password := false
var _request_pending := false
var _connection := ""
var _invite := ""
var _invite_entry := ""
var _room_id := ""
var _notice := ""
var _sending := false
var _awaiting_receipt := false
var _receipt_revision := -1
var _invite_input: LineEdit
var _deadline: Label
var _status: Label
var _size := Vector2.ZERO
var _initial_list := true
var _route: UiRouteCanvas
var _map_scope := ""
var _map_offsets := {}
var _map_interaction := 0
var _battle: Control
var _battle_transition := false
var _rail: SpireTopRail
var _toolbar: UiRunToolbar
var _events: Array = []
var _result_notice := ""
var _exit_notice := ""
var _management_confirm: AcceptDialog
var _card_source := ""
var _hand_seat := 0
const SIGNALS := {"wait": "等一下", "ready": "可以结束", "task": "我处理这个任务", "route": "建议走这里", "care": "需要照应", "ack": "收到"}
var _signal_panel: PopupPanel
var _signal_toast: Label
var _signal_seen := {}
var _map_overlay: UiRouteOverlay


func _ready() -> void:
	resized.connect(_resize)
	var clock := Timer.new()
	clock.wait_time = .25
	clock.timeout.connect(_update_clock)
	add_child(clock, false, Node.INTERNAL_MODE_BACK)
	clock.start()


func _resize() -> void:
	if _size != size:
		_size = size
		_draw_page.call_deferred()


func render(data: Dictionary) -> void:
	view = data.duplicate(true)
	_draw_page()


func receive(response: Dictionary) -> void:
	var kind := str(response.type)
	var data: Variant = response.data
	match kind:
		"rooms", "lobby":
			room.clear()
			selections.clear()
			_connection = ""
			_room_id = ""
			_lobby_tab = kind
			_initial_list = false
			_sending = false
			_request_pending = false
			_awaiting_receipt = false
			_notice = _exit_notice
			_exit_notice = ""
			_receipt_revision = -1
			_clear_form()
			if kind == "lobby":
				_public_rooms = data
			else:
				_rooms = data
		"opening", "reconnecting":
			_connection = kind
			_room_id = data.room_id
			_invite = data.invite_code
			_notice = "正在连接房间…" if kind == "opening" else "连接中断，正在恢复席位…"
			_sending = false
			_request_pending = false
			_awaiting_receipt = false
			_clear_form()
		"room_snapshot", "room_update":
			if data.room_id != _room_id or int(data.revision) < int(room.get("revision", -1)):
				return
			if kind == "room_update" and int(data.base_revision) != int(room.get("revision", -1)):
				transport_requested.emit("send", {"type": "snapshot"})
				return
			if data.phase_id != room.get("phase_id"):
				selections.clear()
				_result_notice = ""
			if _connection != "online":
				_notice = ""
			_connection = "online"
			var previous_cards: Array = personal().get("cards", []).duplicate(true)
			room = data
			_record_upgrades(previous_cards)
			if _form in ["settings", "manage"] and (room.get("status") != "lobby" or not _is_host()):
				_clear_form()
			_events = data.get("events", [])
			_apply_public_results()
			_sending = _request_pending or _awaiting_receipt or _receipt_revision > int(data.revision)
		"settings":
			_request_pending = false
			_sending = false
			if room.get("room_id") == data.room_id:
				room["settings"] = {"is_public": data.is_public, "has_password": data.has_password, "room_name": data.get("room_name", "")}
				_notice = "房间设置已保存。"
			_clear_form()
		"room_exit":
			_exit_notice = error_text(str(data)) if data != "ROOM_LEFT" else ""
			_back_to_rooms()
			return
		"lobby_error":
			_request_pending = false
			_sending = false
			_initial_list = false
			_room_password = ""
			_notice = error_text(str(data.reason))
			if data.reason == "ROOM_PASSWORD_REQUIRED" and not _join_target.is_empty():
				_form = "password"
		"receipt":
			_awaiting_receipt = false
			if data.get("accepted", false):
				_receipt_revision = int(data.revision)
				_sending = _receipt_revision > int(room.get("revision", -1))
				_notice = ""
			else:
				_sending = false
				_notice = error_text(str(data.get("error", "")))
		"coop.signal":
			_receive_signal(_dict(data))
			return
		"battle.preview":
			if is_instance_valid(_battle):
				_battle.receive_preview(data)
			return
		"notice":
			_notice = str(data)
			if is_instance_valid(_status):
				_refresh_header()
			return
		"error":
			_initial_list = false
			_sending = false
			_request_pending = false
			_awaiting_receipt = false
			_connection = "offline" if not _room_id.is_empty() else ""
			_notice = error_text(str(data))
	_draw_page()


func _draw_page() -> void:
	if not is_inside_tree():
		return
	var focused := get_viewport().gui_get_focus_owner()
	var uid := str(focused.get_meta("uid", "")) if is_instance_valid(focused) and is_ancestor_of(focused) else ""
	var invite_caret := _invite_input.caret_column if is_instance_valid(_invite_input) and focused == _invite_input else -1
	var name_caret := _room_name_input.caret_column if is_instance_valid(_room_name_input) and focused == _room_name_input else -1
	var phase := str(room.get("phase", ""))
	var lobby_header := phase.is_empty()
	if _battle_transition:
		return
	if phase != "battle" and is_instance_valid(_battle):
		var speed := float(_battle._preferences.get("animation_speed", 1))
		if not _battle._preferences.get("reduced_motion", false) and speed > 0 \
				and _events.any(func(event): return event.type == "battle_finished"):
			_battle_transition = true
			_battle.show_final_events(_events)
			_events = []
			var source := _battle
			var complete := func():
				if _battle_transition and is_instance_valid(source) and source == _battle:
					_battle_transition = false
					_battle = null
					_draw_page()
			source.presentation_finished.connect(complete, CONNECT_ONE_SHOT)
			var source_ref: WeakRef = weakref(source)
			get_tree().create_timer(4.0 / maxf(1, speed)).timeout.connect(func():
				var pending: Variant = source_ref.get_ref()
				if _battle_transition and is_instance_valid(pending):
					pending.finish_presentations())
			return
		_battle = null
	var title := str(PHASE_TITLES.get(phase, "联机游戏"))
	if room.get("status") == "lobby":
		var settings := _dict(room.get("settings"))
		title = str(settings.get("room_name", ""))
		if title.is_empty():
			title = "公开房间" if settings.get("is_public", false) else "邀请房"
	view.run_id = room.get("room_id", "")
	view.current_node_id = room.get("current_node_id", _form if not _form.is_empty() else _lobby_tab)
	var battle_active := phase == "battle"
	if battle_active and is_instance_valid(_battle) and not _battle.is_queued_for_deletion():
		_refresh_run_toolbar(phase)
		_battle.update_board(room, view.get("presentation", {}), _events, actions_enabled() and room.get("pause_reason") == null)
		_events = []
		_refresh_header()
		_refresh_card_browser()
		return

	if is_instance_valid(_route) and _route.is_inside_tree() and not _map_scope.is_empty():
		_map_offsets[_map_scope] = Vector2i(_scroll.scroll_horizontal, _scroll.scroll_vertical)
	reset_page("", "", true)
	_invite_input = null
	_room_name_input = null
	_scroll.follow_focus = true
	_add_scene(phase)
	_toolbar = null
	_rail = SpireTopRail.new()
	_rail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rail.z_index = -1
	add_child(_rail)
	if lobby_header:
		var controls := add_row(header)
		var home := _button(controls, "coop:menu", "主菜单", func(): transport_requested.emit("close", ""))
		home.autowrap_mode = TextServer.AUTOWRAP_OFF
		home.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		var heading := add_text(controls, title, 25, UiStyle.CREAM)
		if UiStyle.web_touch:
			heading.add_theme_font_size_override("font_size", roundi(20 * minf(UiStyle.text_scale, 1.25)))
		heading.add_theme_font_override("font", UiStyle.title_font())
		heading.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		heading.autowrap_mode = TextServer.AUTOWRAP_OFF
		heading.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		heading.tooltip_text = title
		var margin := body.get_parent() as MarginContainer
		var inset := maxi(12, roundi((size.x - 1060) / 2.0))
		for side in ["left", "right"]:
			margin.add_theme_constant_override("margin_" + side, inset)
		if UiStyle.web_touch:
			margin.add_theme_constant_override("margin_top", 6)
			margin.add_theme_constant_override("margin_bottom", 6)
			body.add_theme_constant_override("separation", 6)
		if not _room_id.is_empty():
			var rooms := _button(controls, "coop:rooms", "组队大厅" if view.get("coop_lobby", false) else "房间列表", _back_to_rooms)
			rooms.autowrap_mode = TextServer.AUTOWRAP_OFF
			rooms.size_flags_horizontal = Control.SIZE_SHRINK_END
			if _connection == "offline":
				_button(controls, "coop:reconnect", "重连原席位", func(): _request("open", _room_id))
	else:
		_draw_run_toolbar(phase)
	_status = add_text(header, "", 14, UiStyle.BRASS)
	_status.hide()
	_deadline = add_text(header, "", 14, UiStyle.CREAM)
	_deadline.hide()
	_refresh_header()
	if _form == "manage":
		_draw_lobby_management()
	elif not _form.is_empty():
		_draw_lobby_form()
	elif room.is_empty():
		_draw_rooms()
	elif room.status == "lobby":
		_draw_lobby()
	elif battle_active:
		_battle = BattleView.new()
		_battle.coop = self
		_scroll.hide()
		add_child(_battle)
		_battle.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_layout_regions()
		_battle.update_board(room, view.get("presentation", {}), _events, actions_enabled() and room.get("pause_reason") == null)
		_events = []
	elif room.get("pause_reason") != null:
		_draw_pause()
	elif phase == "route_vote":
		_draw_map()
	elif phase == "settled":
		_draw_result()
	else:
		RoomActions.draw(self, phase)
	if invite_caret >= 0 and is_instance_valid(_invite_input):
		_invite_input.grab_focus()
		_invite_input.caret_column = invite_caret
	elif name_caret >= 0 and is_instance_valid(_room_name_input):
		_room_name_input.grab_focus()
		_room_name_input.caret_column = name_caret
	elif _buttons.has(uid):
		_focus.call_deferred(uid, _render_generation)
	elif not UiStyle.web_touch:
		_focus.call_deferred("coop:menu" if lobby_header else "coop:options", _render_generation)


func _draw_run_toolbar(phase: String) -> void:
	var entries := [
		{"uid": "coop:reconnect", "icon": "info", "title": "重连原席位", "hint": "重新连接同一个房间", "callback": func(): _request("open", _room_id)},
		{"uid": "coop:suspend", "icon": "save", "title": "提议挂起", "hint": "全员同意后保存本局，可从我的房间继续", "callback": func(): command("room.suspend_confirm", {})},
		{"uid": "coop:suspend_offline", "icon": "save", "title": "保存并挂起", "hint": "保留当前进度，等待离线队友", "callback": func(): _confirm_management("room.suspend_offline")},
		{"uid": "coop:abandon", "icon": "menu", "title": "结束本局", "hint": "为全队结算为已放弃", "callback": func(): _confirm_management("room.abandon")},
		{"uid": "coop:rooms", "icon": "info", "title": "返回组队大厅", "hint": "保留席位，可从我的房间继续", "callback": _back_to_rooms},
		{"uid": "coop:menu", "icon": "menu", "title": "返回主菜单", "hint": "保留联机席位", "callback": func(): transport_requested.emit("close", "")},
	]
	view.relics = _array(personal().get("relics"))
	view.character_id = personal().get("character_id", "")
	view.relic_slots = personal().get("relic_slots", 3)
	_toolbar = UiRunToolbar.new()
	add_child(_toolbar)
	_toolbar.configure(self, {
		"menu_section": "联机房间", "entries": entries, "signal_callback": _show_signals, "deck_as_pile": false,
		"battle_hud": phase == "battle",
		"show_map": phase != "route_vote" and not _array(room.get("route_nodes")).is_empty(),
		"show_deck": phase != "battle",
		"relics_uid": "coop:relics", "relics_count": view.relics.size(), "relics_callback": _open_reference.bind("relics"),
		"map_uid": "coop:map", "map_callback": _show_map,
		"deck_uid": "coop:deck", "deck_count": _array(personal().get("cards")).size(), "deck_callback": _show_deck,
		"toggle_uid": "coop:options", "close_uid": "coop:close_options", "help_uid": "coop:options",
	})
	if phase == "battle":
		_toolbar.menu_closed.connect(func(): _draw_page.call_deferred())
	_refresh_run_toolbar(phase)


func _refresh_run_toolbar(phase: String) -> void:
	var data := personal()
	var board := _dict(room.get("battle"))
	var player := _dict(_dict(board.get("personal")).get("player")) if phase == "battle" else data
	_toolbar.update_resources(int(player.get("vitality", 0)), int(player.get("max_vitality", 0)), int(data.get("money", 0)))
	var journey := _toolbar.find_child("TurnDdlValue" if UiStyle.web_touch and phase == "battle" else "TopJourney", true, false) as Label
	journey.text = "第 %d 学年 · %s" % [int(room.get("year", 1)), PHASE_TITLES.get(phase, "联机游戏")]
	if phase == "route_vote":
		journey.text = str(_dict(room.get("map")).get("title", journey.text))
	if UiStyle.web_touch and phase == "battle":
		journey.text = ("回合 %d\nDDL %d" if size.x < 700 else "第 %d 回合    DDL %d") % [int(board.round_index), int(board.ddl)]
		journey.add_theme_color_override("font_color", Color("ffb59f") if int(board.ddl) <= 3 else Color("fff1cf"))
	journey.tooltip_text = journey.text
	var offline := not offline_names().is_empty()
	var running: bool = room.status in ["running", "suspended"]
	var paused := room.get("pause_reason") != null
	var votes := _array(room.get("suspend_confirmed_seats"))
	var suspend: Button = _buttons["coop:suspend"]
	(suspend.get_node("MenuCaption") as Label).text = "提议挂起  %d/%d" % [votes.size(), room.seats.size()]
	for item in [
		["coop:suspend", running and not paused and not offline, not votes.has(room.seat_no)],
		["coop:suspend_offline", running and _is_host() and offline and room.get("pause_reason") != "manual", true],
		["coop:abandon", running and _is_host(), true],
		["coop:reconnect", _connection == "offline", true],
	]:
		var button: Button = _buttons[item[0]]
		button.visible = item[1]
		button.disabled = not item[2] or (_connection != "offline" and not actions_enabled())


func _layout_regions() -> void:
	super._layout_regions()
	if is_instance_valid(_toolbar):
		header.offset_top = UiRunToolbar.HEIGHT
		header.offset_bottom = UiRunToolbar.HEIGHT + header.get_combined_minimum_size().y
		_scroll.offset_top = header.offset_bottom + 4
		if is_instance_valid(_rail):
			_rail.hide()
	if is_instance_valid(_rail):
		_rail.size = Vector2(size.x, _scroll.offset_top + 5)
	if is_instance_valid(_battle):
		var inset := BattleView.TOUCH_INSET if UiStyle.web_touch else 14
		_battle.offset_left = inset
		_battle.offset_right = -inset
		_battle.offset_top = _scroll.offset_top
		_battle.offset_bottom = -4 if UiStyle.web_touch else -8


func _focus(uid: String, generation: int) -> void:
	if generation == _render_generation and is_inside_tree() and is_instance_valid(_buttons.get(uid)):
		_buttons[uid].grab_focus()


func _refresh_header() -> void:
	var status_visible := _status.visible
	var deadline_visible := _deadline.visible
	_status.text = _notice if not _notice.is_empty() else _result_notice
	_status.visible = not _status.text.is_empty()
	_update_clock()
	if _status.visible != status_visible or _deadline.visible != deadline_visible:
		_layout_regions()


func _update_clock() -> void:
	if not is_instance_valid(_deadline):
		return
	var deadline := int(room.get("deadline_at", 0))
	_deadline.visible = deadline > 0
	if deadline > 0:
		var remaining := ceili((deadline - Time.get_unix_time_from_system() * 1000 - float(room.get("clock_offset_ms", 0))) / 1000)
		_deadline.text = "还剩 %d 秒" % remaining if remaining > 0 else "正在结算…"


func _record_upgrades(before: Array) -> void:
	var levels := {}
	for card: Dictionary in before:
		levels[str(card.card_id)] = int(card.get("upgrade_level", 0))
	var changed: Array[String] = []
	for card: Dictionary in personal().get("cards", []):
		var id := str(card.card_id)
		if levels.has(id) and int(card.get("upgrade_level", 0)) > int(levels[id]):
			changed.append("%s · 等级 %d → %d" % [UiStyle.label(str(card.definition_id)), int(levels[id]), int(card.upgrade_level)])
	if not changed.is_empty():
		_result_notice = "升级完成：" + "、".join(changed)


func _apply_public_results() -> void:
	var care := _array(room.get("care_results"))
	if not care.is_empty():
		var lines: Array[String] = []
		for item: Dictionary in care:
			lines.append("%s照应%s，恢复 %d 精力" % [
				seat_label(int(item.source_seat_no)), seat_label(int(item.target_seat_no)), int(item.get("amount", 0)),
			])
		_result_notice = " · ".join(lines)
	for event: Dictionary in _events:
		if event.type == "vote_resolved" and not _array(event.data.get("tied")).is_empty():
			_result_notice = "平票已裁决，进入%s。" % node_title(_node(str(event.data.selected_id))) if not _node(str(event.data.selected_id)).is_empty() else "队伍表决平票，已按规则裁决。"


func _add_scene(phase: String) -> void:
	var scene := RoomSceneView.new()
	scene.room = str({"": "setup", "route_vote": "map", "battle": "battle", "settled": "summary",
		"event_vote": "event", "event_personal": "event", "rest": "rest", "reward": "reward", "shop": "shop"}.get(phase, "campaign"))
	if scene.room == "battle":
		scene.story_background = null
	elif scene.room == "event":
		scene.story_background = CampusRoomIllustration.background_texture("E", str(_dict(personal().get("event")).get("definition_id", "")))
	elif scene.room == "summary" and personal().get("outcome") != "won":
		scene.story_background = UiStyle.texture("BG_failure")
	scene.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scene.z_index = -2
	add_child(scene)


func confirm_round_end(payload: Dictionary) -> void:
	if is_instance_valid(_management_confirm):
		return
	var window := str(room.get("phase_id", ""))
	var dialog := ConfirmationDialog.new()
	_management_confirm = dialog
	dialog.title = "结束全队行动"
	dialog.dialog_text = "你是最后一位行动者。\n确认后全队将开始结算，无法撤销。"
	dialog.dialog_autowrap = true
	dialog.ok_button_text = "确认全队结算"
	dialog.cancel_button_text = "继续行动"
	dialog.add_theme_stylebox_override("panel", UiStyle.surface(Color("203541"), UiStyle.BRASS, 5))
	dialog.get_label().add_theme_color_override("font_color", UiStyle.CREAM)
	dialog.get_label().add_theme_font_size_override("font_size", roundi(16 * minf(UiStyle.text_scale, 1.25)))
	for button: Button in [dialog.get_cancel_button(), dialog.get_ok_button()]:
		UiStyle.compact_button(button, 15, 130, 44)
		UiStyle.button_skin(button, "primary" if button == dialog.get_ok_button() else "secondary", true)
	add_child(dialog)
	dialog.confirmed.connect(func():
		if room.get("phase_id") == window and actions_enabled():
			var confirmed := payload.duplicate(true)
			confirmed.confirm_round_end = true
			command("battle.action", confirmed)
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered(Vector2i(mini(420, int(size.x) - 24), 170))


func _draw_rooms() -> void:
	if _connection in ["opening", "reconnecting"]:
		return
	if view.get("coop_lobby", false):
		_draw_lobby_tabs()
		if _lobby_tab == "lobby":
			_draw_public_rooms()
		else:
			_draw_my_rooms()
		return
	var panels: Container = add_row(body) if size.x >= 540 else body
	if view.get("coop_create", false):
		var host := room_panel(panels)
		add_text(host, "邀请好友", 20, UiStyle.BRASS)
		if not UiStyle.web_touch:
			add_text(host, "分享邀请码，支持 2–4 人。", 15, UiStyle.CREAM)
		_button(host, "coop:create", "创建房间", func(): _show_lobby_form("create"), "primary").disabled = _sending
	var join_panel := room_panel(panels)
	add_text(join_panel, "使用邀请码", 20, UiStyle.BRASS)
	_draw_invite(join_panel)
	_draw_my_rooms()


func _draw_lobby_tabs() -> void:
	var row := add_row(body)
	row.add_theme_constant_override("separation", 8)
	for tab: String in ["lobby", "rooms"]:
		var selected := _lobby_tab == tab
		var caption := "组队大厅" if tab == "lobby" else "我的房间"
		var request := "lobby" if tab == "lobby" else "list"
		var button := _button(row, "coop:tab:" + tab, caption, func(): _switch_lobby_tab(tab, request),
			"selected" if selected else "secondary")
		button.disabled = _sending
	var invite := _button(row, "coop:invite", "邀请码", func(): _show_lobby_form("invite"))
	invite.disabled = _sending
	if view.get("coop_create", false):
		_button(row, "coop:create", "创建房间", func(): _show_lobby_form("create"), "primary").disabled = _sending


func _switch_lobby_tab(tab: String, operation: String) -> void:
	if not _sending and _lobby_tab != tab:
		_lobby_tab = tab
		_initial_list = true
		_request(operation, "")


func _draw_public_rooms() -> void:
	var pane := room_panel(body)
	var heading := add_row(pane)
	add_text(heading, "公开房间", 20, UiStyle.BRASS).vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var refresh := _button(heading, "coop:refresh", "刷新", func(): _request("lobby", ""))
	refresh.autowrap_mode = TextServer.AUTOWRAP_OFF
	refresh.size_flags_horizontal = Control.SIZE_SHRINK_END
	refresh.disabled = _sending
	for entry: Dictionary in _public_rooms:
		var row := add_row(pane)
		var id := str(entry.room_id)
		var joined := bool(entry.joined)
		var locked := bool(entry.has_password)
		var full := int(entry.seats) >= int(entry.capacity)
		var room_name := str(entry.get("room_name", ""))
		var name_label := add_text(row, room_name if not room_name.is_empty() else "%s的房间" % entry.host_name, 17, UiStyle.CREAM)
		name_label.autowrap_mode = TextServer.AUTOWRAP_OFF
		name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		name_label.tooltip_text = name_label.text
		name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		var status := add_text(row, "%d/%d 人 · %s" % [entry.seats, entry.capacity, "有密码" if locked else "无密码"], 14, UiStyle.BRASS)
		status.autowrap_mode = TextServer.AUTOWRAP_OFF
		status.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		var caption := "返回" if joined else ("已满" if full else "加入")
		var join := _button(row, "coop:public:" + id, caption, func(): _open_public_room(id, joined, locked), "primary")
		join.autowrap_mode = TextServer.AUTOWRAP_OFF
		join.size_flags_horizontal = Control.SIZE_SHRINK_END
		join.disabled = _sending or (full and not joined)
	if _public_rooms.is_empty():
		add_text(pane, "正在读取公开房间…" if _initial_list or _sending else "暂无公开房间。", 16, UiStyle.CREAM)


func _open_public_room(id: String, joined: bool, locked: bool) -> void:
	if _sending:
		return
	if joined:
		_request("open", id)
		return
	_join_target = {"room_id": id}
	if locked:
		_show_lobby_form("password")
	else:
		_request("join_public", _join_target)


func _draw_invite(parent: Node) -> void:
	var invite_row := add_row(parent)
	var input := _lobby_input(invite_row, "输入邀请码", _invite_entry, 24)
	input.name = "CoopInvite"
	input.text_changed.connect(func(value): _invite_entry = value)
	_invite_input = input
	input.text_submitted.connect(func(_value): _join_with_code())
	if _form == "invite":
		return
	var join := _button(invite_row, "coop:join", "加入房间", _join_with_code, "primary")
	join.autowrap_mode = TextServer.AUTOWRAP_OFF
	join.size_flags_horizontal = Control.SIZE_SHRINK_END
	join.disabled = _sending


func _lobby_input(parent: Node, placeholder: String, value: String, length: int) -> LineEdit:
	var input := LineEdit.new()
	input.placeholder_text = placeholder
	input.text = value
	input.max_length = length
	input.editable = not _sending
	input.custom_minimum_size.y = 44
	input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	input.add_theme_font_size_override("font_size", roundi(16 * (minf(UiStyle.text_scale, 1.25) if UiStyle.web_touch else UiStyle.text_scale)))
	input.add_theme_stylebox_override("normal", UiStyle.surface(Color("172831"), Color("58717d"), 4))
	input.add_theme_stylebox_override("focus", UiStyle.surface(Color.TRANSPARENT, UiStyle.BRASS, 4))
	parent.add_child(input)
	return input


func _join_with_code() -> void:
	var code := _invite_entry.strip_edges()
	if code.length() < 12:
		_notice = "请输入完整邀请码。"
		_refresh_header()
		return
	_join_target = {"invite_code": code}
	_submit_join()


func _submit_join() -> void:
	var payload := _join_target.duplicate()
	if not _room_password.is_empty():
		payload["password"] = _room_password
	_room_password = ""
	_request("join_public" if payload.has("room_id") else "join", payload)


func _draw_my_rooms() -> void:
	var pane := room_panel(body)
	var list_header := add_row(pane)
	add_text(list_header, "我的房间", 20, UiStyle.BRASS).vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var refresh := _button(list_header, "coop:refresh", "刷新", func(): _request("list", ""))
	refresh.autowrap_mode = TextServer.AUTOWRAP_OFF
	refresh.size_flags_horizontal = Control.SIZE_SHRINK_END
	refresh.disabled = _sending
	var entries := _rooms.duplicate()
	var order := {"running": 0, "suspended": 0, "lobby": 1, "settled": 2}
	entries.sort_custom(func(a, b): return int(order.get(a.state, 3)) < int(order.get(b.state, 3)))
	var group := -1
	for entry: Dictionary in entries:
		var next_group := int(order.get(entry.state, 3))
		if next_group != group:
			group = next_group
			if view.get("coop_lobby", false):
				add_text(pane, str({0: "可继续的对局", 1: "待开始的房间", 2: "已结束的对局"}.get(group, "其他房间")), 16, UiStyle.BRASS)
		var id := str(entry.room_id)
		var state := str(entry.state)
		var date := str(entry.get("updated_at", "")).replace("T", " ").left(16)
		var row := add_row(pane)
		var identity := VBoxContainer.new()
		identity.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(identity)
		var title := str(entry.get("room_name", ""))
		if not title.is_empty():
			var label := add_text(identity, title, 17, UiStyle.CREAM)
			label.autowrap_mode = TextServer.AUTOWRAP_OFF
			label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			label.tooltip_text = title
		var role := "你是房主" if entry.get("host_seat_no") == entry.seat_no else "本人席位 %d" % int(entry.seat_no)
		var capacity := " · %d/4 人" % int(entry.seats) if entry.has("seats") else ""
		var detail := add_text(identity, "%s · %s%s" % [ROOM_STATES.get(state, state), role, capacity], 14, UiStyle.CREAM)
		detail.tooltip_text = "房主：%s · %s" % [str(entry.get("host_name", "")), date]
		detail.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		var action := str({"running": "继续游戏", "suspended": "恢复对局", "settled": "查看结局"}.get(state, "进入房间"))
		var open := _button(row, "coop:room:" + id, action, func(): _request("open", id))
		open.autowrap_mode = TextServer.AUTOWRAP_OFF
		open.size_flags_horizontal = Control.SIZE_SHRINK_END
		open.disabled = _sending
	if _rooms.is_empty():
		add_text(pane, "正在读取房间…" if _initial_list or _sending else "暂无房间。", 16, UiStyle.CREAM)


func _show_lobby_form(form: String) -> void:
	if _sending:
		return
	_form = form
	_room_password = ""
	_remove_password = false
	var settings := _dict(room.get("settings")) if form == "settings" else {}
	_form_public = bool(settings.get("is_public", false))
	_room_name = str(settings.get("room_name", ""))
	_notice = ""
	_draw_page()


func _clear_form() -> void:
	_form = ""
	_room_name = ""
	_room_password = ""
	_join_target.clear()
	_remove_password = false


func _draw_lobby_form() -> void:
	var pane := room_panel(body)
	var heading := {"create": "创建房间", "settings": "房间设置", "invite": "使用邀请码", "password": "输入房间密码"}
	add_text(pane, str(heading[_form]), 17 if UiStyle.web_touch else 22, UiStyle.BRASS)
	var configuring := _form in ["create", "settings"]
	var has_password := _form == "settings" and bool(_dict(room.get("settings")).get("has_password", false))
	var fields: HBoxContainer
	if configuring and UiStyle.web_touch and size.y < 400 and not has_password:
		fields = add_row(pane)
	if configuring:
		_room_name_input = _lobby_input(fields if fields != null else pane, "房间名称（可选）", _room_name, 24)
		_room_name_input.name = "CoopRoomName"
		_room_name_input.accessibility_name = "房间名称"
		_room_name_input.tooltip_text = "房间名称最多 24 字"
		_room_name_input.text_changed.connect(func(value): _room_name = value)
		var visibility := add_row(pane)
		for public: bool in [false, true]:
			var title := "公开房 · 大厅可见" if public else "私密房 · 邀请加入"
			var choice := _button(visibility, "coop:privacy:" + str(public), title, func():
				_form_public = public
				_draw_page(), "selected" if _form_public == public else "secondary")
			choice.disabled = _sending
	elif _form == "invite":
		_draw_invite(pane)
	var placeholder := "房间密码（可选）"
	if has_password:
		placeholder = "新密码（留空保留原密码）"
	elif _form == "password":
		placeholder = "房间密码"
	var password_row := fields if fields != null else add_row(pane)
	var password := _lobby_input(password_row, placeholder, _room_password, 64)
	password.name = "CoopRoomPassword"
	password.secret = true
	password.editable = not _sending and not _remove_password
	password.text_changed.connect(func(value): _room_password = value)
	password.text_submitted.connect(func(_value): _submit_lobby_form())
	if has_password:
		var remove := _button(password_row, "coop:remove_password", "撤销移除" if _remove_password else "移除密码", func():
			_remove_password = not _remove_password
			_room_password = ""
			_draw_page(), "selected" if _remove_password else "secondary")
		remove.autowrap_mode = TextServer.AUTOWRAP_OFF
		remove.size_flags_horizontal = Control.SIZE_SHRINK_END
		remove.disabled = _sending
	var actions := add_row(footer)
	_button(actions, "coop:form:cancel", "取消", func():
		_clear_form()
		_notice = ""
		_draw_page()).disabled = _sending
	var primary := str({"create": "创建房间", "settings": "保存设置"}.get(_form, "加入房间"))
	_button(actions, "coop:form:submit", primary, _submit_lobby_form, "primary").disabled = _sending


func _submit_lobby_form() -> void:
	if _sending:
		return
	if _form == "invite":
		_join_with_code()
	elif _form == "password":
		if _room_password.is_empty():
			_notice = "请输入房间密码。"
			_refresh_header()
		else:
			_submit_join()
	elif _form in ["create", "settings"]:
		var payload := {"is_public": _form_public}
		var room_name := _room_name.strip_edges()
		if _form == "settings":
			payload["room_id"] = _room_id
			payload["room_name"] = room_name
		elif not room_name.is_empty():
			payload["room_name"] = room_name
		if _remove_password:
			payload["password"] = null
		elif not _room_password.is_empty():
			payload["password"] = _room_password
		_room_password = ""
		_request(_form, payload)


func _draw_lobby() -> void:
	var pane := room_panel(body)
	if UiStyle.web_touch:
		pane.add_theme_constant_override("separation", 6)
	var options := add_row(pane)
	if not _invite.is_empty():
		var label := add_text(options, "邀请码", 16, UiStyle.BRASS)
		label.autowrap_mode = TextServer.AUTOWRAP_OFF
		label.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		var code := LineEdit.new()
		code.text = _invite
		code.editable = false
		code.add_theme_color_override("font_uneditable_color", UiStyle.CREAM)
		code.add_theme_stylebox_override("read_only", UiStyle.surface(Color("172831"), Color("58717d"), 4))
		code.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		options.add_child(code)
		var copy := _button(options, "coop:copy", "复制", func(): transport_requested.emit("copy", _invite))
		copy.autowrap_mode = TextServer.AUTOWRAP_OFF
		copy.size_flags_horizontal = Control.SIZE_SHRINK_END
	if _is_host():
		var edit := _button(options, "coop:manage", "管理房间", func(): _show_lobby_form("manage"))
		edit.autowrap_mode = TextServer.AUTOWRAP_OFF
		edit.size_flags_horizontal = Control.SIZE_SHRINK_END
		edit.disabled = not actions_enabled()
	var my_character := str(own_seat().character_id)
	var passive_id := str(_dict(room.get("character_passives")).get(my_character, ""))
	if UiStyle.web_touch and not passive_id.is_empty():
		var detail := UiContentText.describe_character_passive(passive_id)
		var inspect := _button(options, "coop:character:detail", "角色说明",
			func(): show_battle_detail(UiStyle.label(my_character), detail, true))
		inspect.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	if not UiStyle.web_touch:
		_draw_lobby_seats(pane)
	var characters := add_row(pane)
	characters.add_theme_constant_override("separation", 6)
	for id: String in room.character_ids:
		var column := VBoxContainer.new()
		column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		column.add_theme_constant_override("separation", 3)
		characters.add_child(column)
		if not UiStyle.web_touch:
			var portrait := TextureRect.new()
			portrait.texture = UiStyle.character_portrait(id)
			portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			portrait.custom_minimum_size.y = 110
			column.add_child(portrait)
		var selected := my_character == id
		var choice := _action(column, "coop:character:" + id, UiStyle.label(id).split("·")[0].strip_edges(),
			"lobby.set_character", {"character_id": id}, not selected, "", "selected" if selected else "secondary")
		if UiStyle.web_touch:
			choice.icon = UiStyle.character_portrait(id)
			choice.expand_icon = true
			choice.add_theme_constant_override("icon_max_width", 28)
		choice.autowrap_mode = TextServer.AUTOWRAP_OFF
		choice.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		var selecting: Array[String] = []
		for seat: Dictionary in room.seats:
			if str(seat.character_id) == id:
				var name := "你" if int(seat.seat_no) == int(room.seat_no) else str(seat.nickname)
				selecting.append(("✓ " if UiStyle.web_touch and seat.ready else "") + name)
		if not selecting.is_empty():
			var names := add_text(column, "、".join(selecting), 13, UiStyle.BRASS)
			names.autowrap_mode = TextServer.AUTOWRAP_OFF
			names.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			names.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			names.tooltip_text = names.text
		if selected:
			choice.add_theme_stylebox_override("disabled", choice.get_theme_stylebox("normal"))
			choice.add_theme_color_override("font_disabled_color", UiStyle.CREAM)
	if my_character.is_empty():
		add_text(pane, "选择自己的角色，然后准备。", 15, UiStyle.CREAM)
	elif not UiStyle.web_touch and not passive_id.is_empty():
		add_text(pane, UiContentText.describe_character_passive(passive_id), 15, UiStyle.CREAM)
	if UiStyle.web_touch:
		_draw_lobby_seats(pane)
	var row := add_row(footer)
	_action(row, "coop:leave", "退出房间", "lobby.leave")
	_action(row, "coop:ready", "取消准备" if own_seat().ready else "准备", "lobby.set_ready",
		{"ready": not own_seat().ready}, not str(own_seat().character_id).is_empty(), "请先选择角色",
		"secondary" if own_seat().ready else "primary")
	if room.seat_no == room.host_seat_no:
		_action(row, "coop:start", "开始游戏", "lobby.start", {}, room.start_blocked == "", error_text(room.start_blocked), "primary")
		if room.start_blocked != "":
			footer.move_child(add_text(footer, error_text(room.start_blocked), 14, UiStyle.BRASS), 0)


func _draw_lobby_management() -> void:
	var pane := room_panel(body)
	add_text(pane, "管理房间", 22, UiStyle.BRASS)
	if view.get("coop_lobby", false):
		_button(pane, "coop:settings", "公开范围与密码", func(): _show_lobby_form("settings")).disabled = not actions_enabled()
	var has_offline := false
	for seat: Dictionary in _array(room.get("seats")):
		if seat.online or int(seat.seat_no) == int(room.seat_no):
			continue
		has_offline = true
		var row := add_row(pane)
		add_text(row, "%s · 席位 %d · 离线" % [seat.nickname, int(seat.seat_no)], 16, UiStyle.CREAM)
		var remove := _button(row, "coop:remove:%d" % int(seat.seat_no), "移除席位",
			_confirm_management.bind("lobby.remove_offline", int(seat.seat_no)))
		UiStyle.compact_button(remove, 16, 100, UiStyle.MOBILE_TARGET if UiStyle.web_touch else 44)
		remove.size_flags_horizontal = Control.SIZE_SHRINK_END
		remove.disabled = not actions_enabled()
	if not has_offline:
		add_text(pane, "当前没有离线席位。", 16, UiStyle.CREAM)
	var row := add_row(footer)
	_button(row, "coop:manage:back", "返回房间", func():
		_clear_form()
		_draw_page())
	_button(row, "coop:close_room", "关闭房间", _confirm_management.bind("lobby.close"), "danger").disabled = not actions_enabled()


func _is_host() -> bool:
	return not room.is_empty() and room.seat_no == room.host_seat_no


func offline_names() -> Array[String]:
	var names: Array[String] = []
	for seat: Dictionary in _array(room.get("seats")):
		if not seat.online:
			names.append(str(seat.nickname))
	return names


func _confirm_management(action: String, seat_no: int = 0) -> void:
	if not actions_enabled() or not _is_host() or is_instance_valid(_management_confirm):
		return
	close_card_preview()
	var titles := {"lobby.close": "关闭房间", "lobby.remove_offline": "移除离线席位",
		"room.suspend_offline": "保存并挂起", "room.abandon": "结束本局"}
	var content := {
		"lobby.close": "所有成员将返回组队大厅，邀请码随即失效。关闭这个房间？",
		"lobby.remove_offline": "移除 %s，空出的席位可由其他玩家加入。" % seat_label(seat_no),
		"room.suspend_offline": "保存全队当前进度。队友回来后，可在「我的房间」恢复。",
		"room.abandon": "全队都会收到「已放弃」的结算，本局之后无法继续。确定结束？",
	}
	var dialog := ConfirmationDialog.new()
	_management_confirm = dialog
	dialog.title = str(titles[action])
	dialog.dialog_text = str(content[action])
	dialog.ok_button_text = dialog.title
	dialog.cancel_button_text = "取消"
	dialog.dialog_autowrap = true
	dialog.add_theme_stylebox_override("panel", UiStyle.surface(Color("203541"), UiStyle.BRASS, 5))
	var label := dialog.get_label()
	label.add_theme_color_override("font_color", UiStyle.CREAM)
	label.add_theme_font_size_override("font_size", roundi(16 * UiStyle.text_scale))
	for button in [dialog.get_ok_button(), dialog.get_cancel_button()]:
		button.custom_minimum_size = Vector2(116, 44)
		UiStyle.button_skin(button, "danger" if button == dialog.get_ok_button() and action in ["lobby.close", "room.abandon"] else "secondary", true)
	var phase_id := str(room.phase_id)
	var room_id := _room_id
	var confirmed_revision := int(room.revision) if seat_no > 0 else -1
	add_child(dialog)
	dialog.confirmed.connect(func():
		dialog.queue_free()
		if _room_id == room_id and room.get("phase_id") == phase_id:
			command(action, {"seat_no": seat_no} if seat_no > 0 else {}, confirmed_revision))
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered(Vector2i(mini(480, int(size.x) - 36), 150))
	dialog.get_cancel_button().grab_focus()


func _draw_lobby_seats(parent: Node) -> void:
	var row := add_row(parent)
	row.add_theme_constant_override("separation", 8)
	var occupied := {}
	for seat: Dictionary in room.seats:
		occupied[int(seat.seat_no)] = seat
	for number in range(1, CoopProtocol.MAX_SEATS + 1):
		var seat: Dictionary = occupied.get(number, {})
		var slot := PanelContainer.new()
		slot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var border := UiStyle.BRASS if number == int(room.seat_no) else Color("415861")
		var skin := UiStyle.surface(Color("1d303a"), border, 4)
		skin.shadow_size = 0
		skin.set_content_margin_all(6 if UiStyle.web_touch else 8)
		slot.add_theme_stylebox_override("panel", skin)
		row.add_child(slot)
		var column := VBoxContainer.new()
		if UiStyle.web_touch:
			column.add_theme_constant_override("separation", 2)
		slot.add_child(column)
		var is_host := number == int(room.host_seat_no)
		var role := "房主" if is_host else "席位 %d" % number
		if number == int(room.seat_no):
			role = ("房主" if UiStyle.web_touch else "你 · 房主") if is_host else "你"
		var identity: Container = column
		if UiStyle.web_touch:
			identity = add_row(column)
			identity.add_theme_constant_override("separation", 5)
		else:
			add_text(column, role, 13, UiStyle.BRASS)
		var name_label := add_text(identity, str(seat.get("nickname", "空席位")), 16, UiStyle.CREAM)
		name_label.autowrap_mode = TextServer.AUTOWRAP_OFF
		name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		name_label.tooltip_text = name_label.text
		if UiStyle.web_touch and (is_host or number == int(room.seat_no)):
			var badge := add_text(identity, role, 12, UiStyle.BRASS)
			badge.autowrap_mode = TextServer.AUTOWRAP_OFF
			badge.size_flags_horizontal = Control.SIZE_SHRINK_END
		if not seat.is_empty():
			var character := str(seat.character_id)
			var status := "离线" if not seat.online else ("已准备" if seat.ready else "未准备")
			if UiStyle.web_touch:
				var state := add_text(column, status if not character.is_empty() or not seat.online else "待选角", 13, UiStyle.CREAM)
				state.add_theme_font_size_override("font_size", roundi(13 * minf(UiStyle.text_scale, 1.25)))
			else:
				add_text(column, "%s · %s" % [UiStyle.label(character) if not character.is_empty() else "待选角", status], 14, UiStyle.CREAM)


func _draw_team(parent: Node) -> void:
	var row := add_row(parent)
	row.add_theme_constant_override("separation", 6)
	var phase := str(room.get("phase", ""))
	var voting := phase in ["event_vote", "campaign_vote"]
	for seat: Dictionary in room.seats:
		var number := int(seat.seat_no)
		var own := number == int(room.seat_no)
		var column := VBoxContainer.new()
		column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		column.add_theme_constant_override("separation", 0)
		row.add_child(column)
		var nameplate := add_text(column, "%s%s" % ["你 · " if own else "", seat.nickname], 14, UiStyle.BRASS if own else UiStyle.CREAM)
		nameplate.autowrap_mode = TextServer.AUTOWRAP_OFF
		nameplate.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		nameplate.tooltip_text = str(seat.nickname)
		if UiStyle.web_touch:
			nameplate.add_theme_font_size_override("font_size", roundi(14 * minf(UiStyle.text_scale, 1.25)))
		var completed: bool = room.get("voted_seats" if voting else "confirmed_seats", []).has(number)
		var status := ("已投票" if completed else "待投票") if voting else ("已确认" if completed else "待确认")
		if not seat.online:
			status = "离线 · " + status
		var progress := add_text(column, status, 13, UiStyle.GREEN if completed else UiStyle.MUTED)
		if UiStyle.web_touch:
			progress.add_theme_font_size_override("font_size", roundi(13 * minf(UiStyle.text_scale, 1.25)))
		if phase not in ["event_vote", "event_personal"]:
			for member: Dictionary in room.get("team", []):
				if int(member.seat_no) == number:
					add_text(column, "精力 %d/%d" % [member.vitality, member.max_vitality], 13, UiStyle.CREAM)
					break


func _draw_pause() -> void:
	var pane := room_panel(body)
	var reason := str(room.get("pause_reason", ""))
	var why := {"manual": "已保存进度并挂起。", "battle_disconnect": "战斗暂停，等待仍可行动的队友返回。",
		"team_offline": "全队曾离线，已保留对局。"}
	add_text(pane, str(why.get(reason, "对局已暂停。")), 22, UiStyle.BRASS)
	add_text(pane, "第 %d 学年 · %s" % [int(room.get("year", 1)), PHASE_TITLES.get(room.get("phase"), "")], 16, UiStyle.CREAM)
	_draw_team(pane)
	if room.status == "suspended":
		_draw_resume(footer)


func _draw_resume(parent: Node) -> void:
	_action(parent, "coop:resume", "恢复游戏", "room.resume", {},
		not room.get("resume_blocked", false), "等待离线队友重连" if room.get("resume_blocked", false) else "", "primary")


func _draw_map() -> void:
	var selected := str(selections.get("route", ""))
	var nodes := _array(room.get("route_nodes"))
	var available := _array(room.get("reachable_node_ids"))
	var votes := _dict(room.get("vote_counts"))
	_route = UiRouteCanvas.new()
	_route.compact_rows = UiStyle.web_touch
	_route.configure(nodes, available, str(room.get("current_node_id", "")), selected)
	body.add_child(_route)
	for node: Dictionary in nodes:
		var id := str(node.node_id)
		var stamp := UiRouteCanvas.NodeStamp.new()
		stamp.set_meta("node_id", id)
		stamp.set_meta("uid", "coop:node:" + id)
		stamp.toggle_mode = true
		var subtype := str(node.get("subtype", {"normal":"N", "elite":"EL", "boss":"B", "event":"E", "rest":"R", "shop":"S"}.get(node.kind, "E")))
		var status := "当前" if id == room.current_node_id else ("已过" if node.status == "completed" else ("可入" if id in available else "后续"))
		var count := int(votes.get(id, 0))
		var voted: bool = room.get("vote") == id
		var caption := ("%d票" % count) if count > 0 else ""
		if voted:
			caption = "✓ " + caption
		stamp.tooltip_text = "%s · 第 %d 层 · %s" % [node_title(node), int(node.layer), status]
		_route.add_child(stamp)
		stamp.configure(subtype, caption, status, false, _route.node_textures.get(id))
		stamp.set_pressed_no_signal(id == selected)
		stamp.pressed.connect(func(): choose("route", id))
		_buttons["coop:node:" + id] = stamp
	_route.arrange.call_deferred()
	_map_scope = "%s|%s|%s|%s" % [room.get("room_id", ""), room.get("year", 1), room.get("map_version", 1), room.get("current_node_id", "")]
	if _map_offsets.has(_map_scope):
		_scroll_position = _map_offsets[_map_scope]
	else:
		_focus_route.call_deferred(_render_generation, str(room.get("current_node_id", "")), _map_interaction)
	var footer_row := add_row(footer)
	var node := _node(selected)
	var summary := "第 %d 学年 · 第 %d 站　点击印记查看节点。" % [int(room.get("year", 1)), _array(room.get("node_path")).size()]
	if not node.is_empty():
		summary = "%s · 第 %d 层 · %d 票" % [node_title(node), int(node.layer), int(votes.get(selected, 0))]
	var previous := _dict(room.get("last_vote"))
	if not previous.is_empty():
		var previous_node := _node(str(previous.get("selected_id", "")))
		if not previous_node.is_empty():
			summary += "\n上一轮：%s%s" % [node_title(previous_node), " · 平票裁决" if not _array(previous.get("tied")).is_empty() else ""]
	add_text(footer_row, summary, 14, UiStyle.CREAM).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var locate := _button(footer_row, "coop:locate", "定位当前位置", func(): _focus_route(_render_generation, str(room.get("current_node_id", "")), _map_interaction))
	UiStyle.compact_button(locate, 13, 88, 44)
	_action(footer_row, "coop:vote", "改投此处" if room.get("vote") != null else "投票",
		"route.vote", {"node_id": selected}, selected in available and selected != room.get("vote"))


func _input(event: InputEvent) -> void:
	if room.get("phase") == "route_vote" and (event is InputEventScreenDrag or (event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]) or (event is InputEventMouseMotion and event.button_mask != 0)):
		_map_interaction += 1


func _focus_route(generation: int, id: String, interaction: int) -> void:
	if not is_inside_tree():
		return
	var tree := get_tree()
	for frame in 4:
		await tree.process_frame
	if generation != _render_generation or interaction != _map_interaction or not is_instance_valid(_route):
		return
	var points: Array[Vector2] = []
	if _route.positions.has(id):
		points.append(_route.positions[id])
	for next_id in _array(room.get("reachable_node_ids")):
		if _route.positions.has(next_id):
			points.append(_route.positions[next_id])
	if points.is_empty():
		return
	var low := points[0].y
	var high := low
	for point in points:
		low = minf(low, point.y)
		high = maxf(high, point.y)
	var center := (low + high) * .5
	_scroll.scroll_vertical = maxi(0, roundi(_route.position.y + center - _scroll.size.y * .5))
	_map_offsets[_map_scope] = Vector2i(_scroll.scroll_horizontal, _scroll.scroll_vertical)


func _show_map() -> void:
	if is_instance_valid(_map_overlay) or is_instance_valid(_reference):
		return
	close_card_preview()
	_map_overlay = UiRouteOverlay.new()
	add_child(_map_overlay)
	_map_overlay.configure(_array(room.get("route_nodes")), str(room.get("current_node_id", "")), [], str(_dict(room.get("map")).get("title", "")))
	_map_overlay.closed.connect(func():
		_map_overlay = null
		if is_instance_valid(_battle):
			_draw_page.call_deferred())


func _show_deck() -> void:
	show_cards("deck")


func _open_reference(kind: String, relic_id: String = "") -> void:
	if is_instance_valid(_reference) or is_instance_valid(_map_overlay):
		return
	var overlay := open_reference(kind, relic_id)
	overlay.closed.connect(func():
		if is_instance_valid(_battle):
			_draw_page.call_deferred())


func show_cards(source: String, seat: int = 0) -> void:
	if is_instance_valid(_reference) or is_instance_valid(_map_overlay):
		return
	_card_source = source
	_hand_seat = seat
	var overlay := open_reference("cards")
	overlay.closed.connect(func():
		_card_source = ""
		_hand_seat = 0
		if is_instance_valid(_battle):
			_draw_page.call_deferred())
	_refresh_card_browser()


func _refresh_card_browser() -> void:
	if _card_source.is_empty() or not is_instance_valid(_reference):
		return
	if _card_source == "deck":
		_reference.show_cards("我的牌组", _array(personal().get("cards")))
		return
	var board := _dict(room.get("battle"))
	if _card_source == "own_hand":
		_reference.show_cards("我的手牌", _array(_dict(board.get("personal")).get("hand")))
	elif _card_source == "hand":
		for teammate: Dictionary in _array(board.get("team")):
			if int(teammate.seat_no) == _hand_seat:
				_reference.show_cards("%s 的手牌" % seat_label(_hand_seat), _array(teammate.get("hand")))
				return
	else:
		var piles := _dict(_dict(board.get("personal")).get("piles"))
		var title := str({"draw": "抽牌堆 · 按牌名整理", "discard": "弃牌堆", "exhaust": "消耗堆"}.get(_card_source, "牌堆"))
		_reference.show_cards(title, _array(piles.get(_card_source)))


func show_battle_detail(title: String, detail: String, scrollable: bool = false) -> void:
	if is_instance_valid(_management_confirm):
		return
	close_card_preview()
	var dialog := AcceptDialog.new()
	_management_confirm = dialog
	dialog.title = title
	dialog.dialog_autowrap = true
	dialog.ok_button_text = "返回"
	dialog.add_theme_stylebox_override("panel", UiStyle.surface(Color("203541"), UiStyle.BRASS, 5))
	var width := mini(430, int(size.x) - 36)
	# Every description can grow through TextOverrides or new task mechanics.
	# Keep the title and return action fixed while only the reading area scrolls.
	var previous_focus := get_viewport().gui_get_focus_owner()
	dialog.name = "BattleReadingDialog"
	dialog.exclusive = true
	dialog.transient = true
	var scroll := MobileScroll.TapScroll.new()
	scroll.name = "BattleReadingScroll"
	scroll.custom_minimum_size = Vector2(width - 28, minf(300, maxf(64, size.y - 148)))
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	dialog.add_child(scroll)
	var words := add_text(scroll, detail, 16, UiStyle.CREAM)
	words.name = "BattleReadingText"
	words.custom_minimum_size.x = 0
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.mouse_filter = Control.MOUSE_FILTER_PASS
	MobileScroll.prepare_node(scroll)
	dialog.tree_exited.connect(func():
		if is_instance_valid(previous_focus) and previous_focus.is_inside_tree() and previous_focus.is_visible_in_tree():
			previous_focus.grab_focus())
	dialog.get_ok_button().custom_minimum_size = Vector2(100, 44)
	UiStyle.button_skin(dialog.get_ok_button(), "secondary", true)
	add_child(dialog)
	dialog.confirmed.connect(dialog.queue_free)
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered(Vector2i(width, mini(420, int(size.y) - 40)))


func _unhandled_key_input(event: InputEvent) -> void:
	if _route_card_preview_input(event):
		return
	if not event is InputEventKey or not event.pressed or event.echo or UiStyle.web_touch:
		return
	if is_instance_valid(_reference) or is_instance_valid(_map_overlay) or is_instance_valid(_management_confirm):
		return
	if is_instance_valid(_toolbar) and _toolbar.route_input(event):
		return
	if event.ctrl_pressed or event.alt_pressed or event.meta_pressed:
		return
	match event.keycode:
		KEY_M: press("coop:map")
		KEY_D: press("coop:deck")
		KEY_F10: press("coop:options")
		KEY_ESCAPE:
			if is_instance_valid(_card_preview):
				close_card_preview()
			elif is_instance_valid(_battle) and _battle.has_selection():
				_battle.cancel_selection()
			else:
				press("coop:options")
		KEY_I:
			if _preview_pinned:
				close_card_preview()
			elif is_instance_valid(_preview_card):
				_show_card_preview(true)
		_:
			return
	get_viewport().set_input_as_handled()


func _card_preview_text(detail: Dictionary) -> String:
	return UiContentText.describe_battle_card(detail)


func _card_preview_keyword_help(detail: Dictionary) -> String:
	return UiContentText.describe_battle_card_glossary(detail)


func focus_upgrade_comparison() -> void:
	var generation := _render_generation
	for frame in 5:
		await get_tree().process_frame
	if generation != _render_generation:
		return
	var comparison := find_child("UpgradeComparison", true, false) as Control
	if is_instance_valid(comparison):
		_scroll.scroll_vertical += roundi(comparison.global_position.y - _scroll.global_position.y)


func _show_signals() -> void:
	if _connection != "online" or room.get("phase", "") in ["", "settled"] or is_instance_valid(_signal_panel):
		return
	close_card_preview()
	if is_instance_valid(_toolbar):
		_toolbar.close_menu()
	_signal_panel = PopupPanel.new()
	_signal_panel.name = "QuickSignals"
	add_child(_signal_panel)
	var column := VBoxContainer.new()
	_signal_panel.add_child(column)
	add_text(column, "快捷交流", 18, UiStyle.BRASS)
	var target := OptionButton.new()
	target.custom_minimum_size.y = 44
	target.add_item("选择任务或路线")
	var ids: Array[String] = [""]
	if room.get("phase") == "battle":
		for task: Dictionary in _dict(room.get("battle")).get("tasks", []):
			if int(task.work_remaining) > 0:
				target.add_item(UiStyle.label(str(task.definition_id)))
				ids.append(str(task.task_id))
	elif room.get("phase") == "route_vote":
		for id in _array(room.get("reachable_node_ids")):
			target.add_item(node_title(_node(str(id))))
			ids.append(str(id))
	column.add_child(target)
	var grid := GridContainer.new()
	grid.columns = 2
	column.add_child(grid)
	for kind: String in SIGNALS:
		var button := _button(grid, "coop:signal:" + kind, str(SIGNALS[kind]), func():
			var id := ids[target.selected] if kind in ["task", "route"] else ""
			if kind in ["task", "route"] and id.is_empty():
				target.grab_focus()
				return
			transport_requested.emit("send", {"type": "coop.signal", "kind": kind, "target_id": id, "phase_id": room.phase_id})
			_signal_panel.hide()
			_signal_panel.queue_free())
		button.disabled = (kind == "task" and room.get("phase") != "battle") or (kind == "route" and room.get("phase") != "route_vote")
	var close := _button(column, "coop:signals:close", "关闭", func(): _signal_panel.hide(); _signal_panel.queue_free())
	close.grab_focus.call_deferred()
	_signal_panel.popup_centered(Vector2i(mini(420, int(size.x) - 24), mini(280, int(size.y) - 20)))
	_signal_panel.popup_hide.connect(func():
		if is_instance_valid(_signal_panel):
			_signal_panel.queue_free())


func _receive_signal(data: Dictionary) -> void:
	if not data.get("accepted", false):
		_show_signal_toast("请稍后再发送。", 1.5)
		return
	var now := Time.get_unix_time_from_system() * 1000 + float(room.get("clock_offset_ms", 0))
	if data.get("phase_id") != room.get("phase_id") or float(data.get("expires_at_ms", 0)) <= now:
		return
	var id := str(data.get("message_id", ""))
	if id.is_empty() or _signal_seen.has(id):
		return
	if _signal_seen.size() >= 64:
		_signal_seen.clear()
	_signal_seen[id] = true
	var object := str(data.get("target_id", ""))
	var title := ""
	if data.get("kind") == "route":
		title = node_title(_node(object))
	elif data.get("kind") == "task":
		for task: Dictionary in _dict(room.get("battle")).get("tasks", []):
			if task.task_id == object:
				title = UiStyle.label(str(task.definition_id))
	var text := "%s：%s%s" % [seat_label(int(data.get("seat_no", 0))), str(SIGNALS.get(data.get("kind"), "")), " · " + title if not title.is_empty() else ""]
	_show_signal_toast(text, minf(3, (float(data.expires_at_ms) - now) / 1000))


func _show_signal_toast(text: String, seconds: float) -> void:
	if is_instance_valid(_signal_toast):
		_signal_toast.queue_free()
	var label := Label.new()
	_signal_toast = label
	label.text = text
	label.name = "CoopSignalToast"
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_color_override("font_color", UiStyle.CREAM)
	label.add_theme_stylebox_override("normal", UiStyle.surface(Color("192f35"), UiStyle.BRASS, 4))
	label.add_theme_font_size_override("font_size", 14 if UiStyle.web_touch else 18)
	add_child(label)
	label.z_index = 410
	label.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	label.offset_top = UiRunToolbar.HEIGHT + 4
	label.offset_left = 16
	label.offset_right = -16
	label.offset_bottom = label.offset_top + 38
	var label_ref: WeakRef = weakref(label)
	get_tree().create_timer(maxf(.1, seconds)).timeout.connect(func():
		var remaining: Label = label_ref.get_ref()
		if is_instance_valid(remaining):
			remaining.queue_free())


func _draw_result() -> void:
	var pane := room_panel(body)
	var result := str(personal().get("outcome", ""))
	add_text(pane, {"won": "全队毕业", "lost": "合作挑战结束", "abandoned": "合作已结束"}.get(result, "本局已结算"), 28, UiStyle.BRASS)
	add_text(pane, "第 %d 学年 · 已走 %d 站" % [int(room.get("year", 1)), _array(room.get("node_path")).size()], 18, UiStyle.CREAM)
	var graduation := str(personal().get("graduation", ""))
	if not graduation.is_empty():
		add_text(pane, "毕业去向 · " + str(RoomActions.CHOICES.get(graduation, graduation)), 18, UiStyle.BRASS)
	add_text(pane, "本人精力 %d/%d · 生活费 %d" % [int(personal().get("vitality", 0)),
		int(personal().get("max_vitality", 0)), int(personal().get("money", 0))], 16, UiStyle.CREAM)
	var routes := {}
	for stop: Dictionary in _array(room.get("result_route")):
		var year := int(stop.year)
		if not routes.has(year):
			routes[year] = []
		routes[year].append(node_title(stop))
	for year: int in routes:
		add_text(pane, "第 %d 学年 · %s" % [year, " → ".join(routes[year])], 15, UiStyle.CREAM)
	var actions := add_row(footer)
	_button(actions, "coop:result:deck", "查看本人牌组", _show_deck)
	_button(actions, "coop:result:rooms", "返回联机大厅", _back_to_rooms, "primary")


func _node(id: String) -> Dictionary:
	for node: Dictionary in _array(room.get("route_nodes")):
		if node.node_id == id:
			return node
	return {}


func node_title(node: Dictionary) -> String:
	return str(node.title) if not str(node.get("title", "")).is_empty() else str({
		"normal":"普通战斗", "elite":"精英", "boss":"学年挑战", "event":"校园事件",
		"rest":"休息", "shop":"商店"}.get(node.get("kind"), "校园节点"))


func _back_to_rooms() -> void:
	transport_requested.emit("disconnect", "")
	_room_id = ""
	_connection = ""
	_awaiting_receipt = false
	_sending = false
	_request_pending = false
	_receipt_revision = -1
	room.clear()
	selections.clear()
	_clear_form()
	_lobby_tab = "lobby" if view.get("coop_lobby", false) else "rooms"
	_request("lobby" if _lobby_tab == "lobby" else "list", "")


func _request(operation: String, value: Variant) -> void:
	if _sending:
		return
	_sending = true
	_request_pending = true
	_notice = str({"create": "正在创建房间…", "join": "正在加入房间…", "join_public": "正在加入房间…",
		"open": "正在读取房间…", "settings": "正在保存设置…"}.get(operation, ""))
	_draw_page()
	transport_requested.emit(operation, value)


func command(action: String, payload: Dictionary, confirmed_revision: int = -1) -> void:
	if not actions_enabled():
		return
	_sending = true
	_awaiting_receipt = true
	_notice = ""
	transport_requested.emit("send", {
		"type": "command", "protocol_version": 1, "room_id": room.room_id,
		"match_id": room.match_id, "phase_id": room.phase_id, "expected_revision": int(room.revision) if confirmed_revision < 0 else confirmed_revision,
		"expected_seat_revision": int(room.seat_revision), "action": action, "payload": payload,
	})
	_draw_page()


func request_preview(payload: Dictionary, request_id: int) -> void:
	if actions_enabled():
		transport_requested.emit("send", {"type": "battle.preview", "request_id": request_id, "payload": payload})


func actions_enabled() -> bool:
	return _connection == "online" and not _sending


func choose(key: String, value: Variant) -> void:
	selections[key] = value
	_draw_page()


func _action(parent: Node, uid: String, title: String, action: String, payload: Dictionary = {},
		enabled: bool = true, reason: String = "", role: String = "secondary") -> Button:
	var button := _button(parent, uid, title, func(): command(action, payload), role)
	button.disabled = not actions_enabled() or not enabled
	button.tooltip_text = reason if not reason.is_empty() else title
	return button


func _button(parent: Node, uid: String, title: String, callback: Callable, role: String = "secondary") -> Button:
	var button := add_button(parent, uid, title, {}, callback)
	UiStyle.button_skin(button, role, true)
	button.custom_minimum_size.x = 50
	if UiStyle.web_touch:
		UiStyle.compact_button(button, 15, 50, 44 if size.y < 400 else UiStyle.MOBILE_TARGET)
	return button


func room_panel(parent: Node) -> VBoxContainer:
	var pane := add_panel(parent)
	var skin := UiStyle.surface(Color("182a34", .96), Color("647b83"), 5)
	skin.set_content_margin_all(8 if UiStyle.web_touch else 14)
	if UiStyle.web_touch:
		pane.add_theme_constant_override("separation", 5)
	pane.get_parent().add_theme_stylebox_override("panel", skin)
	return pane


func personal() -> Dictionary:
	return _dict(room.get("personal"))


func own_seat() -> Dictionary:
	for seat: Dictionary in room.get("seats", []):
		if seat.seat_no == room.seat_no:
			return seat
	return {}


func seat_label(number: int) -> String:
	for seat: Dictionary in room.get("seats", []):
		if int(seat.seat_no) == number:
			return str(seat.nickname)
	return "席位 %d" % number


static func error_text(code: String) -> String:
	return str(ERRORS.get(code, "当前操作不可用（%s）" % code if not code.is_empty() else ""))


func _dict(value: Variant) -> Dictionary:
	return value if value is Dictionary else {}


func _array(value: Variant) -> Array:
	return value if value is Array else []
