class_name UiOfferCard
extends Button

signal inspect_requested(card: UiOfferCard, immediate: bool)
signal hold_inspect_requested(card: UiOfferCard)

const HOLD_SECONDS := 0.5
const TOUCH_SLOP := 9.0

var definition_id := ""
var detail: Dictionary = {}
var selected := false
var inspection_hint := "悬停查看 · I 固定详情"
var short_relic_face := false
var _face: Control
var _base_height := 0.0
var _caption: Label
var _relic := false
var _highlighted := false
var _touch_index := -1
var _hold_tracking := false
var _hold_origin := Vector2.ZERO
var _hold_elapsed := 0.0
var _hold_moved := false
var _hold_inspected := false
var _hold_canceled := false
var _hold_mouse_device := 0
var _hold_mouse_down := false
var _suppress_mouse_release := false
var _guard_mouse_release := false
var _release_activation_blocked := false


func _gui_input(event: InputEvent) -> void:
	if not UiStyle.web_touch or disabled or get_meta("tap_only", false) or not hold_inspect_requested.has_connections():
		return
	if event is InputEventScreenTouch and event.pressed and (_touch_index < 0 or event.index == _touch_index):
		if not _hold_tracking or _hold_moved:
			_begin_hold(get_global_transform_with_canvas() * event.position)
		_touch_index = event.index
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed and (not _hold_tracking or _hold_moved):
		_begin_hold(get_global_transform_with_canvas() * event.position)
		_hold_mouse_device = event.device
		_hold_mouse_down = true
	# Keep presses and drags available to the native ScrollContainer.


func _begin_hold(point: Vector2) -> void:
	_hold_tracking = true
	_hold_origin = point
	_hold_elapsed = 0.0
	_hold_moved = false
	_hold_inspected = false
	_hold_canceled = false
	_hold_mouse_down = false
	_suppress_mouse_release = false
	_guard_mouse_release = false
	_release_activation_blocked = false


func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed and _guard_mouse_release and event.device == _hold_mouse_device:
		_guard_mouse_release = false
		_block_release_activation()
		var consume := _suppress_mouse_release
		_suppress_mouse_release = false
		_hold_mouse_down = false
		if consume:
			get_viewport().set_input_as_handled()
		return
	if not _hold_tracking:
		return
	if event is InputEventScreenDrag and event.index == _touch_index:
		_track_hold(event.position)
	elif event is InputEventMouseMotion and _touch_index < 0 and event.device == _hold_mouse_device:
		_track_hold(event.position)
	elif event is InputEventScreenTouch and event.index == _touch_index and not event.pressed:
		_finish_hold(event.position, event.canceled, true)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed and event.device == _hold_mouse_device:
		_hold_mouse_down = false
		_track_hold(event.position)
		if _hold_moved or _hold_inspected or _hold_canceled or event.canceled:
			_block_release_activation()
		# Godot may deliver the emulated release before the matching screen touch.
		if _touch_index < 0:
			_finish_hold(event.position, event.canceled, false)
		elif _hold_inspected or _hold_canceled:
			get_viewport().set_input_as_handled()


func _track_hold(point: Vector2) -> void:
	_hold_moved = _hold_moved or point.distance_squared_to(_hold_origin) >= TOUCH_SLOP * TOUCH_SLOP


func _finish_hold(point: Vector2, canceled: bool, native_touch: bool) -> void:
	_track_hold(point)
	# Native scrolling needs its release to finish the drag and apply inertia.
	# Guard card activation separately without swallowing that scroll release.
	var suppress := _hold_inspected or _hold_canceled
	_hold_moved = _hold_moved or canceled
	if _hold_moved or suppress:
		_block_release_activation()
		_guard_mouse_release = native_touch and _hold_mouse_down
	_hold_tracking = false
	_touch_index = -1
	if suppress:
		_suppress_mouse_release = native_touch and _hold_mouse_down
		get_viewport().set_input_as_handled()


func _block_release_activation() -> void:
	_release_activation_blocked = true
	set_deferred("_release_activation_blocked", false)


func allows_activation() -> bool:
	return not _release_activation_blocked


func _process(delta: float) -> void:
	if not _hold_tracking or _hold_moved or _hold_inspected:
		return
	if not UiStyle.web_touch or disabled or not is_visible_in_tree() or not get_global_rect().has_point(_hold_origin):
		_hold_moved = true
		return
	_hold_elapsed += delta
	if _hold_elapsed >= HOLD_SECONDS:
		_hold_inspected = true
		hold_inspect_requested.emit(self)


func _notification(what: int) -> void:
	if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT] and _hold_tracking:
		_hold_moved = true
		_hold_canceled = true


func configure(id: String, data: Dictionary, caption: String, picked: bool, relic: bool = false, compact: bool = false) -> void:
	definition_id = id
	detail = data.duplicate(true)
	selected = picked
	_relic = relic
	text = caption
	var width := (160.0 if compact else 194.0) * (minf(UiStyle.text_scale, 1.15) if relic else UiStyle.text_scale)
	custom_minimum_size = Vector2(width, width * _face_ratio() + 36 * UiStyle.text_scale)
	_base_height = custom_minimum_size.y
	clip_text = true
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for state in ["normal", "hover", "pressed", "disabled"]:
		add_theme_stylebox_override(state, StyleBoxEmpty.new())
	add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		add_theme_color_override(state, Color.TRANSPARENT)
	if relic:
		_face = PanelContainer.new()
		var style := UiStyle.surface(Color("27353a"), UiStyle.GOLD if picked else Color("a19373"), 4)
		style.set_content_margin_all(10)
		style.set_border_width_all(2 if picked else 1)
		_face.add_theme_stylebox_override("panel", style)
		var column := VBoxContainer.new()
		column.add_theme_constant_override("separation", 8)
		_face.add_child(column)
		var art := TextureRect.new()
		art.texture = UiStyle.texture(id)
		art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		art.custom_minimum_size.y = (50.0 if short_relic_face else 88.0) * minf(UiStyle.text_scale, 1.25)
		art.mouse_filter = Control.MOUSE_FILTER_IGNORE
		column.add_child(art)
		var category := Label.new()
		category.text = "饰品" + (" · " + str({"white": "白色", "blue": "蓝色", "purple": "紫色", "gold": "金色"}.get(data.get("rarity", ""), "")) if data.has("rarity") else "")
		category.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		category.add_theme_font_size_override("font_size", roundi(12 * UiStyle.text_scale))
		category.add_theme_color_override("font_color", Color("d6bf8b"))
		column.add_child(category)
		if not short_relic_face:
			var description := Label.new()
			description.text = UiContentText.describe_relic(data)
			description.add_theme_color_override("font_color",UiStyle.CREAM)
			description.max_lines_visible = 2
			description.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			description.add_theme_font_size_override("font_size", roundi(14 * UiStyle.text_scale))
			column.add_child(description)
	else:
		var face := CardFaceView.new()
		face.configure(CardDisplayModel.from_card(data, id), picked)
		_face = face
	_face.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_face)
	_caption = Label.new()
	_caption.text = ("✓ " if picked else "") + caption
	_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_caption.add_theme_font_size_override("font_size", roundi(14 * UiStyle.text_scale))
	_caption.add_theme_color_override("font_color", UiStyle.CREAM)
	var caption_skin := UiStyle.surface(Color("293d49"), UiStyle.BRASS if picked else Color("546a74"), 3)
	caption_skin.content_margin_left = 6
	caption_skin.content_margin_right = 6
	caption_skin.content_margin_top = 4
	caption_skin.content_margin_bottom = 4
	caption_skin.shadow_size = 0
	_caption.add_theme_stylebox_override("normal", caption_skin)
	_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_caption)
	resized.connect(_fit_contents)
	_fit_contents()
	mouse_entered.connect(func(): _lift(true); inspect_requested.emit(self, false))
	mouse_exited.connect(func(): _lift(has_focus()))
	focus_entered.connect(func(): _lift(true); inspect_requested.emit(self, true))
	focus_exited.connect(func(): _lift(false))


func _face_ratio() -> float:
	if not _relic:
		return 244.0 / 168
	return .58 if short_relic_face else 1.05


func _fit_contents() -> void:
	if not is_instance_valid(_face):
		return
	var width := minf(size.x, custom_minimum_size.x)
	var height := _base_height if _face is CardFaceView and _face.battle_hand else width * _face_ratio()
	if _relic:
		height = maxf(height, _face.get_combined_minimum_size().y)
	_face.position = Vector2((size.x - width) * .5, 0)
	_face.size = Vector2(width, height)
	_caption.position = Vector2(0,height + 5)
	_caption.size = Vector2(size.x, 30 * UiStyle.text_scale)
	var caption_height := _caption.get_minimum_size().y + 8 if _caption.visible else 0.0
	custom_minimum_size.y = maxf(_base_height, height + caption_height)
	queue_redraw()


func _draw() -> void:
	if not is_instance_valid(_face) or not (selected or _highlighted):
		return
	var outline := UiStyle.surface(Color.TRANSPARENT, Color("ffe29a") if selected else Color("c8e8ed"), 10)
	outline.set_border_width_all(3 if selected else 2)
	outline.shadow_color = Color(UiStyle.BRASS if selected else Color("9bd4df"), .28)
	outline.shadow_size = 8 if selected else 4
	outline.shadow_offset = Vector2.ZERO
	draw_style_box(outline, _face.get_rect().grow(3))


func _lift(active: bool) -> void:
	if not is_instance_valid(_face):
		return
	var lift := -4.0 if active and not UiStyle.reduced_motion else 0.0
	_highlighted = active
	_face.position.y = lift
	_face.queue_redraw()
	z_index = 5 if active else 0
	queue_redraw()
