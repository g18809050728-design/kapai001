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
	"NOT_ENOUGH_PLAYERS": "至少需要两人。", "HOST_REQUIRED": "由房主开始。",
	"PLAYERS_NOT_READY": "等待全员在线并准备。", "ROOM_SUSPENDED": "对局暂停，等待队友返回。",
	"PLAYERS_OFFLINE": "仍有可以行动的队友离线。", "DEADLINE_ELAPSED": "本次选择已截止。",
	"SEAT_TAKEN_OVER": "这个席位已在另一设备打开。", "VERSION_MISMATCH": "此房间需要匹配的游戏版本。",
	"STALE_PHASE": "行动窗口已变化，请重新选择。", "STALE_REVISION": "局面已更新，请重新确认。",
	"INVALID_TARGET": "所选目标已不可用。", "INSUFFICIENT_RESOURCE": "当前资源不足。",
	"ALREADY_CONFIRMED": "你已完成本次选择。", "TEMPORARILY_UNAVAILABLE": "连接暂时不可用，请重试。",
	"login_required": "登录已过期，请返回主菜单重新登录。",
	"ROOM_PASSWORD_REQUIRED": "此房间需要密码。", "ROOM_PASSWORD_INCORRECT": "房间密码不正确。",
	"ROOM_CLOSED": "房间已关闭。", "rate_limited": "尝试次数过多，请稍后重试。",
	"invalid_input": "请检查填写的内容。",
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
var _battle: Control
var _rail: SpireTopRail
var _events: Array = []
var _result_notice := ""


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
			_notice = ""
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
			room = data
			if _form == "settings" and room.get("status") != "lobby":
				_clear_form()
			_events = data.get("events", [])
			_apply_public_results()
			_sending = _request_pending or _awaiting_receipt or _receipt_revision > int(data.revision)
		"settings":
			_request_pending = false
			_sending = false
			if room.get("room_id") == data.room_id:
				room["settings"] = {"is_public": data.is_public, "has_password": data.has_password}
				_notice = "房间设置已保存。"
			_clear_form()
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
	var phase := str(room.get("phase", ""))
	var lobby_header := phase.is_empty()
	if phase != "battle" or room.get("pause_reason") != null:
		_battle = null
	var title := str(PHASE_TITLES.get(phase, "联机游戏"))
	if room.get("status") == "lobby":
		title = "公开房间" if _dict(room.get("settings")).get("is_public", false) else "邀请房"
	if phase == "route_vote":
		title += " · " + str(_dict(room.get("map")).get("title", "第 %d 学年" % int(room.get("year", 1))))
	view.run_id = room.get("room_id", "")
	view.current_node_id = room.get("current_node_id", _form if not _form.is_empty() else _lobby_tab)
	var battle_active := phase == "battle" and room.get("pause_reason") == null
	if battle_active and is_instance_valid(_battle) and not _battle.is_queued_for_deletion():
		_battle.update_board(room, view.get("presentation", {}), _events, actions_enabled())
		_events = []
		_refresh_header()
		return

	reset_page("" if battle_active or lobby_header else title, "", true)
	_invite_input = null
	_scroll.follow_focus = true
	_add_scene(phase)
	_rail = SpireTopRail.new()
	_rail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rail.z_index = -1
	add_child(_rail)
	if header.get_child_count() > 0:
		var heading := header.get_child(0) as Label
		if heading:
			heading.add_theme_color_override("font_color", UiStyle.CREAM)
			heading.add_theme_font_override("font", UiStyle.title_font())
	var controls := add_row(header)
	var home := _button(controls, "coop:menu", "主菜单", func(): transport_requested.emit("close", ""))
	if lobby_header:
		home.autowrap_mode = TextServer.AUTOWRAP_OFF
		home.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		var heading := add_text(controls, title, 25, UiStyle.CREAM)
		heading.add_theme_font_override("font", UiStyle.title_font())
		heading.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		var margin := body.get_parent() as MarginContainer
		var inset := maxi(12, roundi((size.x - 1060) / 2.0))
		for side in ["left", "right"]:
			margin.add_theme_constant_override("margin_" + side, inset)
	if not _room_id.is_empty():
		var rooms := _button(controls, "coop:rooms", "组队大厅" if view.get("coop_lobby", false) else "房间列表", _back_to_rooms)
		if lobby_header:
			rooms.autowrap_mode = TextServer.AUTOWRAP_OFF
			rooms.size_flags_horizontal = Control.SIZE_SHRINK_END
		if _connection == "offline":
			_button(controls, "coop:reconnect", "重连原席位", func(): _request("open", _room_id))
	if phase != "" and phase != "settled":
		_button(controls, "coop:deck", "我的牌组", _show_deck)
		if phase != "route_vote" and not _array(room.get("route_nodes")).is_empty():
			_button(controls, "coop:map", "地图", _show_map)
		if room.get("status") == "running" and room.get("pause_reason") == null:
			var confirmed := _array(room.get("suspend_confirmed_seats"))
			_action(controls, "coop:suspend", "挂起 %d/%d" % [confirmed.size(), _array(room.seats).size()],
				"room.suspend_confirm", {}, not confirmed.has(room.seat_no), "等待全员确认挂起")
	_status = add_text(header, "", 14, UiStyle.BRASS)
	_status.hide()
	_deadline = add_text(header, "", 14, UiStyle.CREAM)
	_deadline.hide()
	_refresh_header()
	if not _form.is_empty():
		_draw_lobby_form()
	elif room.is_empty():
		_draw_rooms()
	elif room.status == "lobby":
		_draw_lobby()
	elif room.get("pause_reason") != null:
		_draw_pause()
	elif phase == "route_vote":
		_draw_map()
	elif battle_active:
		_battle = BattleView.new()
		_battle.coop = self
		_scroll.hide()
		add_child(_battle)
		_battle.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_layout_regions()
		_battle.update_board(room, view.get("presentation", {}), _events, actions_enabled())
		_events = []
	elif phase == "settled":
		_draw_result()
	else:
		RoomActions.draw(self, phase)
	if invite_caret >= 0 and is_instance_valid(_invite_input):
		_invite_input.grab_focus()
		_invite_input.caret_column = invite_caret
	elif _buttons.has(uid):
		_focus.call_deferred(uid, _render_generation)
	elif uid.is_empty() and not UiStyle.web_touch and is_instance_valid(_buttons.get("coop:menu")):
		_focus.call_deferred("coop:menu", _render_generation)


func _layout_regions() -> void:
	super._layout_regions()
	if is_instance_valid(_rail):
		_rail.size = Vector2(size.x, _scroll.offset_top + 5)
	if is_instance_valid(_battle):
		_battle.offset_left = 14
		_battle.offset_right = -14
		_battle.offset_top = _scroll.offset_top
		_battle.offset_bottom = -8


func _focus(uid: String, generation: int) -> void:
	if generation == _render_generation and is_inside_tree() and is_instance_valid(_buttons.get(uid)):
		_buttons[uid].grab_focus()


func _refresh_header() -> void:
	_status.text = _notice if not _notice.is_empty() else _result_notice
	_status.visible = not _status.text.is_empty()
	_update_clock()


func _update_clock() -> void:
	if not is_instance_valid(_deadline):
		return
	var deadline := int(room.get("deadline_at", 0))
	_deadline.visible = deadline > 0
	if deadline > 0:
		var remaining := ceili((deadline - Time.get_unix_time_from_system() * 1000 - float(room.get("clock_offset_ms", 0))) / 1000)
		_deadline.text = "还剩 %d 秒" % remaining if remaining > 0 else "正在结算…"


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
	var panels: Container = add_row(body) if size.x >= 720 else body
	if view.get("coop_create", false):
		var host := room_panel(panels)
		add_text(host, "邀请好友", 20, UiStyle.BRASS)
		add_text(host, "分享邀请码，支持 2–4 人。", 15, UiStyle.CREAM)
		_button(host, "coop:create", "创建房间", func(): _request("create", ""), "primary").disabled = _sending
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
		var name_label := add_text(row, "%s的房间" % entry.host_name, 17, UiStyle.CREAM)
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
	input.custom_minimum_size.y = UiStyle.MOBILE_TARGET if UiStyle.web_touch else 44
	input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	input.add_theme_font_size_override("font_size", roundi(16 * UiStyle.text_scale))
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
	for entry: Dictionary in _rooms:
		var id := str(entry.room_id)
		var state := str(entry.state)
		var date := str(entry.get("updated_at", "")).replace("T", " ").left(16)
		var row := add_row(pane)
		var detail := add_text(row, "%s · 席位 %d\n%s" % [ROOM_STATES.get(state, state), int(entry.seat_no), date], 15, UiStyle.CREAM)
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
	_form_public = bool(_dict(room.get("settings")).get("is_public", false)) if form == "settings" else false
	_notice = ""
	_draw_page()


func _clear_form() -> void:
	_form = ""
	_room_password = ""
	_join_target.clear()
	_remove_password = false


func _draw_lobby_form() -> void:
	var pane := room_panel(body)
	var heading := {"create": "创建房间", "settings": "房间设置", "invite": "使用邀请码", "password": "输入房间密码"}
	add_text(pane, str(heading[_form]), 22, UiStyle.BRASS)
	var configuring := _form in ["create", "settings"]
	if configuring:
		var visibility := add_row(pane)
		for public: bool in [false, true]:
			var title := "公开房 · 在组队大厅显示" if public else "私密房 · 通过邀请码加入"
			var choice := _button(visibility, "coop:privacy:" + str(public), title, func():
				_form_public = public
				_draw_page(), "selected" if _form_public == public else "secondary")
			choice.disabled = _sending
	elif _form == "invite":
		_draw_invite(pane)
	var has_password := _form == "settings" and bool(_dict(room.get("settings")).get("has_password", false))
	var placeholder := "房间密码（可选）"
	if has_password:
		placeholder = "新密码（留空保留原密码）"
	elif _form == "password":
		placeholder = "房间密码"
	var password_row := add_row(pane)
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
		if _form == "settings":
			payload["room_id"] = _room_id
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
	if view.get("coop_lobby", false) and room.seat_no == room.host_seat_no:
		var edit := _button(options, "coop:settings", "房间设置", func(): _show_lobby_form("settings"))
		edit.autowrap_mode = TextServer.AUTOWRAP_OFF
		edit.size_flags_horizontal = Control.SIZE_SHRINK_END
		edit.disabled = not actions_enabled()
	_draw_lobby_seats(pane)
	add_text(pane, "选择角色", 18, UiStyle.BRASS)
	var characters := add_row(pane)
	for id: String in room.character_ids:
		var artwork: Texture2D = load(CharacterArt.texture_path(id, true))
		var target: Container = characters
		if not UiStyle.web_touch:
			var tile := VBoxContainer.new()
			tile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			characters.add_child(tile)
			var portrait := TextureRect.new()
			portrait.texture = artwork
			portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			portrait.custom_minimum_size.y = 118
			tile.add_child(portrait)
			target = tile
		var selected: bool = own_seat().character_id == id
		var choice := _action(target, "coop:character:" + id, ("✓ " if selected else "") + UiStyle.label(id),
			"lobby.set_character", {"character_id": id}, not selected, "", "selected" if selected else "secondary")
		if UiStyle.web_touch:
			choice.icon = artwork
			choice.expand_icon = true
			choice.add_theme_constant_override("icon_max_width", 40)
		if selected:
			choice.add_theme_stylebox_override("disabled", choice.get_theme_stylebox("normal"))
			choice.add_theme_color_override("font_disabled_color", UiStyle.CREAM)
	var row := add_row(footer)
	_action(row, "coop:leave", "退出邀请房", "lobby.leave")
	_action(row, "coop:ready", "取消准备" if own_seat().ready else "准备", "lobby.set_ready",
		{"ready": not own_seat().ready}, not str(own_seat().character_id).is_empty(), "请先选择角色",
		"secondary" if own_seat().ready else "primary")
	if room.seat_no == room.host_seat_no:
		_action(row, "coop:start", "开始游戏", "lobby.start", {}, room.start_blocked == "", error_text(room.start_blocked), "primary")
		if room.start_blocked != "":
			footer.move_child(add_text(footer, error_text(room.start_blocked), 14, UiStyle.BRASS), 0)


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
			role = "你 · 房主" if is_host else "你"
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
			add_text(column, "%s · %s" % [UiStyle.label(character) if not character.is_empty() else "待选角", status], 14, UiStyle.CREAM)


func _draw_team(parent: Node) -> void:
	var row := add_row(parent)
	for seat: Dictionary in room.seats:
		var number := int(seat.seat_no)
		var caption := "%s%s · %s" % [seat.nickname, "（你）" if number == int(room.seat_no) else "",
			"在线" if seat.online else "离线"]
		for member: Dictionary in room.get("team", []):
			if member.seat_no == seat.seat_no:
				caption += "\n精力 %d/%d%s" % [member.vitality, member.max_vitality,
					" · 已确认" if room.get("confirmed_seats", []).has(seat.seat_no) else ""]
		add_text(row, caption, 14, UiStyle.CREAM).size_flags_horizontal = Control.SIZE_EXPAND_FILL


func _draw_pause() -> void:
	var pane := room_panel(body)
	var reason := str(room.get("pause_reason", ""))
	var why := {"manual": "全队已确认挂起。", "battle_disconnect": "战斗暂停，等待仍可行动的队友返回。",
		"all_offline": "全队曾离线，已保留对局。"}
	add_text(pane, str(why.get(reason, "对局已暂停。")), 22, UiStyle.BRASS)
	add_text(pane, "第 %d 学年 · %s" % [int(room.get("year", 1)), PHASE_TITLES.get(room.get("phase"), "")], 16, UiStyle.CREAM)
	_draw_team(pane)
	if room.status == "suspended":
		_action(pane, "coop:resume", "恢复合作", "room.resume")
	if _connection == "offline":
		_button(pane, "coop:reconnect", "重连原席位", func(): _request("open", _room_id))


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
	if not available.is_empty() and _scroll_position == Vector2i.ZERO:
		_focus_route.call_deferred(_render_generation, str(available[0]))
	var footer_row := add_row(footer)
	var node := _node(selected)
	var summary := "点击印记查看节点。"
	if not node.is_empty():
		summary = "%s · 第 %d 层 · %d 票" % [node_title(node), int(node.layer), int(votes.get(selected, 0))]
	var previous := _dict(room.get("last_vote"))
	if not previous.is_empty():
		var previous_node := _node(str(previous.get("selected_id", "")))
		if not previous_node.is_empty():
			summary += "\n上一轮：%s%s" % [node_title(previous_node), " · 平票裁决" if not _array(previous.get("tied")).is_empty() else ""]
	add_text(footer_row, summary, 14, UiStyle.CREAM).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_action(footer_row, "coop:vote", "改投此处" if room.get("vote") != null else "投票",
		"route.vote", {"node_id": selected}, selected in available and selected != room.get("vote"))


func _focus_route(generation: int, id: String) -> void:
	if not is_inside_tree():
		return
	var tree := get_tree()
	for frame in 3:
		await tree.process_frame
	if generation == _render_generation and is_instance_valid(_route) and _route.positions.has(id):
		_scroll.scroll_vertical = maxi(0, roundi(_route.positions[id].y - _scroll.size.y * .55))


func _show_map() -> void:
	var overlay := UiRouteOverlay.new()
	add_child(overlay)
	overlay.configure(_array(room.get("route_nodes")), str(room.get("current_node_id", "")), [], str(_dict(room.get("map")).get("title", "")))


func _show_deck() -> void:
	var lines: Array[String] = []
	for card: Dictionary in _array(personal().get("cards")):
		lines.append(UiStyle.label(str(card.definition_id)) + (" +" if int(card.upgrade_level) > 0 else ""))
	var dialog := AcceptDialog.new()
	dialog.title = "我的牌组 · %d 张" % lines.size()
	dialog.dialog_text = "　".join(lines)
	dialog.get_label().autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(dialog)
	dialog.confirmed.connect(dialog.queue_free)
	dialog.canceled.connect(dialog.queue_free)
	dialog.popup_centered(Vector2i(mini(490, int(size.x) - 44), 170))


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
	_button(footer, "coop:result:deck", "查看本人牌组", _show_deck)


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


func command(action: String, payload: Dictionary) -> void:
	if not actions_enabled():
		return
	_sending = true
	_awaiting_receipt = true
	_notice = ""
	transport_requested.emit("send", {
		"type": "command", "protocol_version": 1, "room_id": room.room_id,
		"match_id": room.match_id, "phase_id": room.phase_id, "expected_revision": int(room.revision),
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
	if UiStyle.web_touch and parent.get_parent() == header:
		UiStyle.compact_button(button, 15, 50, UiStyle.MOBILE_TARGET)
	return button


func room_panel(parent: Node) -> VBoxContainer:
	var pane := add_panel(parent)
	var skin := UiStyle.surface(Color("182a34", .96), Color("647b83"), 5)
	skin.set_content_margin_all(14)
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
