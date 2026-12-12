extends VBoxContainer

const BASE := Color("172731")
const INSET := Color("213b47")
const SECONDARY := Color("a7bcc4")
const BORDER := Color("546c76")

class DisclosureButton extends Button:
	var reading_tab := false
	var expanded := false:
		set(value):
			expanded = value
			set_meta("expanded", value)
			queue_redraw()

	func _draw() -> void:
		if reading_tab:
			if expanded:
				draw_line(Vector2(8, size.y - 2), Vector2(size.x - 8, size.y - 2), UiStyle.TERM_HIGHLIGHT, 2, true)
			return
		var center := Vector2(size.x - 20, size.y * .5)
		var points := PackedVector2Array([Vector2(-4, -2), Vector2(0, 2), Vector2(4, -2)]) if expanded else PackedVector2Array([Vector2(-2, -4), Vector2(2, 0), Vector2(-2, 4)])
		for index in points.size():
			points[index] += center
		draw_polyline(points, UiStyle.TERM_HIGHLIGHT if expanded or is_hovered() or has_focus() else SECONDARY, 1.8, true)

var title: Label
var attributes: HFlowContainer
var target: Label
var scroll: ScrollContainer
var effects: RichTextLabel
var glossary_box: PanelContainer
var glossary: RichTextLabel
var toggle: DisclosureButton
var effect_tab: DisclosureButton
var tabs: HBoxContainer
var controls: BoxContainer
var _scroll_positions := [0, 0]
var _reading_glossary := false
var _navigation_version := 0
var _glossary_text := ""
var _terms: Array[String] = []
static var _bold: FontVariation


static func touch_size(available: Vector2) -> Vector2:
	var width := minf(640 * minf(UiStyle.text_scale, 1.2), available.x - 20)
	var height := minf(460 * minf(UiStyle.text_scale, 1.2), available.y - 16)
	return Vector2(width, height)


static func target_label(detail: Dictionary) -> String:
	var key := str(detail.get("target", "self"))
	return str({"task": "单个任务", "self": "自身", "all_tasks": "全部任务", "unit": "一位同学"}.get(key, UiStyle.label(key)))


static func bold_font() -> Font:
	if _bold == null:
		_bold = FontVariation.new()
		_bold.base_font = load("res://assets/fonts/NotoSansCJKsc-Regular.otf") as Font
		_bold.variation_embolden = .65
	return _bold


static func panel_style(compact: bool = false) -> StyleBoxFlat:
	var style := UiStyle.surface(BASE, BORDER, 5)
	style.set_content_margin_all(12 if compact else 18)
	style.border_width_top = 2
	style.shadow_color = Color(0, 0, 0, .4)
	style.shadow_size = 12
	return style


static func style_action(button: Button, glossary_action: bool = false) -> void:
	for state in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
		var fill := INSET if glossary_action else BASE
		if state in ["hover", "hover_pressed", "pressed"]:
			fill = Color("2b4957")
		var border := UiStyle.TERM_HIGHLIGHT if state == "focus" else (Color("8c805f") if glossary_action else BORDER)
		var style := UiStyle.surface(Color.TRANSPARENT if state == "focus" else fill, border, 3)
		style.shadow_size = 0
		style.content_margin_left = 12
		style.content_margin_right = 36 if glossary_action else 12
		style.content_margin_top = 6
		style.content_margin_bottom = 6
		style.set_border_width_all(2 if state == "focus" else 1)
		button.add_theme_stylebox_override(state, style)
	button.custom_minimum_size.y = 44
	button.add_theme_font_size_override("font_size", roundi(14 * minf(UiStyle.text_scale, 1.25)))
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		button.add_theme_color_override(state, UiStyle.TERM_HIGHLIGHT if glossary_action else SECONDARY)
	button.add_theme_color_override("font_shadow_color", Color.TRANSPARENT)


static func style_reading_tab(button: Button, active: bool) -> void:
	if button.has_meta("reading_tab_active") and button.get_meta("reading_tab_active") == active:
		return
	button.set_meta("reading_tab_active", active)
	style_action(button)
	button.set("reading_tab", true)
	button.set("expanded", active)
	for state in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
		var style := UiStyle.surface(Color.TRANSPARENT if state in ["normal", "focus"] else INSET, UiStyle.TERM_HIGHLIGHT, 2)
		style.set_border_width_all(1 if state == "focus" else 0)
		style.shadow_size = 0
		style.content_margin_left = 8
		style.content_margin_right = 8
		button.add_theme_stylebox_override(state, style)
	button.add_theme_color_override("font_color", UiStyle.TERM_HIGHLIGHT if active else SECONDARY)
	button.add_theme_color_override("font_hover_color", UiStyle.CREAM)
	button.add_theme_color_override("font_pressed_color", UiStyle.TERM_HIGHLIGHT)
	button.add_theme_color_override("font_focus_color", UiStyle.CREAM)


## Format display text only. Free-form and multi-line editor copy stays complete.
static func render_glossary(label: RichTextLabel, text: String) -> void:
	label.clear()
	for raw in text.split("\n"):
		var line := str(raw).strip_edges()
		var separator := line.find("：")
		if separator < 0:
			separator = line.find(":")
		if separator > 0:
			if label.get_total_character_count() > 0:
				label.add_text("\n\n")
			label.push_font(bold_font())
			label.push_color(UiStyle.TERM_HIGHLIGHT)
			label.push_underline()
			label.add_text(line.left(separator).strip_edges())
			label.pop()
			label.pop()
			label.pop()
			label.add_text("\n" + line.substr(separator + 1).strip_edges())
		else:
			if label.get_total_character_count() > 0:
				label.add_text("\n")
			label.add_text(line)
	label.reset_size()
	label.update_minimum_size()


static func term_offset(label: RichTextLabel, term: String) -> int:
	var index := label.get_parsed_text().find(term + "\n")
	return roundi(label.get_line_offset(label.get_character_line(index))) if index >= 0 else 0


func configure(id: String, detail: Dictionary, text: String, keyword_help: String, relic: bool, compact: bool) -> void:
	name = "CardIntroduction"
	var factor := UiStyle.text_scale
	add_theme_constant_override("separation", roundi((6 if compact else 10) * minf(factor, 1.2)))
	title = _label(UiStyle.label(id), 19 if compact else 22, UiStyle.CREAM)
	title.name = "CardIntroductionTitle"
	title.add_theme_font_override("font", bold_font())
	attributes = HFlowContainer.new()
	attributes.name = "CardIntroductionAttributes"
	attributes.add_theme_constant_override("h_separation", 8)
	attributes.add_theme_constant_override("v_separation", 6)
	add_child(attributes)
	if not relic:
		_chip(UiStyle.label(str(detail.get("type", "work"))), SECONDARY)
		_chip("专注  %s" % detail.get("cost", 0), UiStyle.TERM_HIGHLIGHT)
		if int(detail.get("vitality_cost", 0)) > 0:
			_chip("精力  %s" % detail.vitality_cost, Color("e7b2a2"))
		if int(detail.get("upgrade_level", 0)) > 0:
			_chip("已升级", UiStyle.TERM_HIGHLIGHT)
		var target_name := target_label(detail)
		target = _label("作用目标   " + target_name, 14, SECONDARY)
		target.name = "CardIntroductionTarget"
	else:
		attributes.hide()
	var divider := HSeparator.new()
	var line := StyleBoxLine.new()
	line.color = Color("405864")
	line.thickness = 1
	divider.add_theme_stylebox_override("separator", line)
	add_child(divider)
	tabs = HBoxContainer.new()
	tabs.name = "CardIntroductionReadingTabs"
	tabs.add_theme_constant_override("separation", 8)
	add_child(tabs)
	move_child(tabs, 1)
	effect_tab = DisclosureButton.new()
	effect_tab.name = "CardIntroductionEffectTab"
	effect_tab.text = "饰品效果" if relic else "卡牌效果"
	effect_tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs.add_child(effect_tab)
	toggle = DisclosureButton.new()
	toggle.name = "CardIntroductionGlossaryToggle"
	toggle.text = "名词解释"
	toggle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs.add_child(toggle)
	style_reading_tab(effect_tab, true)
	style_reading_tab(toggle, false)
	tabs.visible = not keyword_help.strip_edges().is_empty()
	toggle.visible = tabs.visible
	scroll = ScrollContainer.new()
	scroll.name = "CardIntroductionScroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size.y = 32 if compact else 48
	add_child(scroll)
	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 14)
	scroll.add_child(body)
	_glossary_text = keyword_help
	_terms = UiContentText.glossary_terms(keyword_help)
	effects = _rich(body, "CardIntroductionEffects", 16 if compact else 17)
	effects.add_theme_constant_override("line_separation", 6)
	UiContentText.render_highlight_segments(effects, UiContentText.highlight_segments(body_text(detail, text, relic), _terms), true)
	glossary_box = PanelContainer.new()
	glossary_box.name = "CardIntroductionGlossary"
	glossary_box.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	body.add_child(glossary_box)
	glossary = _rich(glossary_box, "CardIntroductionGlossaryText", 15)
	glossary.add_theme_constant_override("line_separation", 5)
	render_glossary(glossary, keyword_help)
	glossary_box.hide()
	controls = HBoxContainer.new()
	controls.add_theme_constant_override("separation", 6)
	add_child(controls)
	if compact:
		# Keep all actions in the same row even when this card has no glossary.
		move_child(controls, 0)
		title.reparent(controls, false)
		title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		tabs.reparent(controls, false)
		if is_instance_valid(target):
			target.reparent(attributes, false)
			target.autowrap_mode = TextServer.AUTOWRAP_OFF
			target.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	toggle.pressed.connect(func(): set_glossary_open(true))
	effect_tab.pressed.connect(func(): set_glossary_open(false))
	effects.meta_clicked.connect(func(term: Variant): set_glossary_open(true, str(term)))


func set_glossary_open(open: bool, term: String = "") -> void:
	if _glossary_text.strip_edges().is_empty() or (open == _reading_glossary and term.is_empty()):
		return
	_scroll_positions[1 if _reading_glossary else 0] = scroll.scroll_vertical
	_reading_glossary = open
	_navigation_version += 1
	var navigation := _navigation_version
	glossary_box.visible = open
	effects.visible = not open
	attributes.visible = not open and attributes.get_child_count() > 0
	if is_instance_valid(target):
		target.visible = not open
	style_reading_tab(toggle, open)
	style_reading_tab(effect_tab, not open)
	_restore_reading_position(navigation, term)


func _restore_reading_position(navigation: int, term: String) -> void:
	# Wait for visibility and wrapped text to settle; stale navigation cannot scroll a newer page.
	for frame in 3:
		await get_tree().process_frame
	if is_inside_tree() and navigation == _navigation_version:
		scroll.scroll_vertical = _scroll_positions[1 if _reading_glossary else 0] if term.is_empty() else term_offset(glossary, term)


func natural_height() -> float:
	var reading_height := maxf(effects.get_content_height(), 180 * minf(UiStyle.text_scale, 1.2) if tabs.visible else 0)
	return get_combined_minimum_size().y + maxf(0, reading_height - scroll.custom_minimum_size.y)


func _label(text: String, pixels: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", roundi(pixels * UiStyle.text_scale))
	label.add_theme_color_override("font_color", color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(label)
	return label


func _chip(text: String, color: Color) -> void:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", roundi(14 * UiStyle.text_scale))
	label.add_theme_color_override("font_color", color)
	var skin := UiStyle.surface(INSET, Color("405864"), 3)
	skin.content_margin_left = 9
	skin.content_margin_right = 9
	skin.content_margin_top = 3
	skin.content_margin_bottom = 3
	skin.shadow_size = 0
	label.add_theme_stylebox_override("normal", skin)
	attributes.add_child(label)


func _rich(parent: Node, node_name: String, pixels: int) -> RichTextLabel:
	var label := RichTextLabel.new()
	label.name = node_name
	label.fit_content = true
	label.scroll_active = false
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.add_theme_font_size_override("normal_font_size", roundi(pixels * UiStyle.text_scale))
	label.add_theme_color_override("default_color", UiStyle.CREAM)
	label.add_theme_constant_override("line_separation", 3)
	parent.add_child(label)
	return label


## Display only. Keep editable text, numeric ratios and parenthesized conditions intact.
static func body_text(detail: Dictionary, text: String, relic: bool = false) -> String:
	var lines := text.split("\n")
	if not relic and not lines.is_empty():
		var first := str(lines[0]).strip_edges()
		var header := str(UiContentText.describe_card_default(detail).split("\n")[0])
		if first == header or first.begins_with(UiStyle.label(str(detail.get("type", "work"))) + " · 专注 "):
			lines.remove_at(0)
	var paragraphs := PackedStringArray()
	for line in lines:
		var current := ""
		var depth := 0
		for index in line.length():
			var character := line.substr(index, 1)
			if character in ["（", "(", "[", "【"]:
				depth += 1
			elif character in ["）", ")", "]", "】"]:
				depth = maxi(0, depth - 1)
			if character == "/" and depth == 0:
				var left := current.strip_edges().right(1)
				var right := line.substr(index + 1).strip_edges().left(1)
				if not (left.is_valid_int() and right.is_valid_int()):
					if not current.strip_edges().is_empty():
						paragraphs.append(current.strip_edges())
					current = ""
					continue
			current += character
		if not current.strip_edges().is_empty():
			paragraphs.append(current.strip_edges())
	return "\n".join(paragraphs)
