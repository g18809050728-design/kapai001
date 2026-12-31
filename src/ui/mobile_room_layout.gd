extends RefCounted

const Introduction = preload("res://src/ui/card_introduction.gd")
const GOLD := Color("f4d28b")
const MINT := Color("a0e6c5")


static func applies(page: UiPage) -> bool:
	if not UiStyle.web_touch:
		return false
	if page.screen == "campaign":
		var kind: String = page.view.get("campaign_offer", {}).get("kind", "")
		return kind in ["service", "familiar"] or (kind == "grand" and page._choices.get("campaign:category") == "deck")
	return page.screen in ["event", "rest", "shop"]


static func prepare(page: UiPage) -> void:
	var margins := page.body.get_parent() as MarginContainer
	for side in ["left", "right", "top", "bottom"]:
		margins.add_theme_constant_override("margin_" + side, 4)
	page.body.add_theme_constant_override("separation", 4 if page.size.y < 300 else 8)
	page.body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page.body.alignment = BoxContainer.ALIGNMENT_CENTER
	for row in page.footer.get_children():
		if row is HBoxContainer:
			row.add_theme_constant_override("separation", 5)
			for button in row.get_children():
				if button is Button:
					UiStyle.compact_button(button, 14, 70, 46)
					_skin(button, str(button.get_meta("skin_role", "")))
	for button in page.body.find_children("*", "Button", true, false):
		if button.has_meta("story_choice"):
			_choice(button, page.size.y < 300)
	var title := page.body.get_node_or_null("EventTitle") as Label
	var narrative := page.body.get_node_or_null("EventNarrative") as Label
	if title and narrative:
		_story(page, title, narrative)


static func option_caption(page: UiPage, option: Dictionary, title: String, blocked: String) -> String:
	var price: Dictionary = page._dict(option.get("cost"))
	var cost: String = page._cost_text(price)
	var effects: Array = page._array(option.get("effects"))
	var result := UiStyle.describe_effects(effects)
	if effects.size() == 1:
		var effect: Dictionary = effects[0]
		if effect.op == "upgrade_card" and effect.get("all_eligible", false):
			result = "升级%d张工作牌" % option.eligible_card_ids.size()
		elif effect.op == "remove_card" and effect.get("tag_filter") == "basic":
			result = "移除基础牌"
	if cost != "无":
		var payment := "消耗" + cost
		if price.size() == 1 and price.has("vitality"):
			payment = "−%d 精力" % price.vitality
		result = (result + " · " if not result.is_empty() else "") + payment
	var caption := title
	if not result.is_empty():
		caption += "\n" + result
	if not blocked.is_empty():
		caption += "\n" + blocked
	return caption


static func _skin(button: Button, role: String) -> void:
	var primary := role == "primary"
	var quiet := role == "quiet"
	for state in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		var fill := Color("795a31") if primary else Color("244550")
		var edge := Color("deba76") if primary else Color("537782")
		match state:
			"hover", "hover_pressed":
				fill = fill.lightened(.1)
				edge = GOLD
			"pressed":
				fill = fill.darkened(.25)
			"disabled":
				fill = Color("1b2c35", .76)
				edge = Color("455963")
			"focus":
				fill = Color.TRANSPARENT
				edge = GOLD
			"normal":
				if quiet:
					fill = Color.TRANSPARENT
					edge = Color.TRANSPARENT
		var skin := UiStyle.surface(fill, edge, 5)
		skin.set_content_margin_all(4)
		skin.content_margin_left = 10
		skin.content_margin_right = 10
		skin.shadow_size = 0
		if state == "focus":
			skin.set_border_width_all(2)
		button.add_theme_stylebox_override(state, skin)


static func _choice(button: Button, short: bool) -> void:
	# Only the child labels determine wrapping. Keep the native accessible name.
	button.add_theme_font_size_override("font_size", 1)
	button.clip_text = true
	var uid := str(button.get_meta("uid"))
	var leaving := uid == "event:option:leave"
	_skin(button, "quiet" if leaving else "secondary")
	var content := button.get_node("StoryChoiceCopy") as MarginContainer
	var words := content.get_child(0) as VBoxContainer
	var heading := words.get_child(0) as Label
	var inset := 1 if short else 5
	content.add_theme_constant_override("margin_left", 10 if leaving else 42)
	content.add_theme_constant_override("margin_top", inset)
	content.add_theme_constant_override("margin_bottom", inset)
	words.add_theme_constant_override("separation", 0)
	heading.add_theme_font_size_override("font_size", roundi(15 * minf(1.08 if short else 1.16, UiStyle.text_scale)))
	heading.add_theme_font_override("font", UiStyle.touch_reading_font())
	if words.get_child_count() > 1:
		var detail := words.get_child(1) as Label
		detail.add_theme_font_size_override("font_size", roundi(13 * minf(1.08 if short else 1.15, UiStyle.text_scale)))
		detail.add_theme_constant_override("line_spacing", 0)
		detail.add_theme_color_override("font_color", Color("d5e4e3"))
	if leaving:
		heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		heading.add_theme_color_override("font_color", Color("e0d9c9"))
		button.draw.connect(func():
			var mid := button.size * .5
			var half := heading.get_theme_font("font").get_string_size(heading.text, HORIZONTAL_ALIGNMENT_LEFT, -1, heading.get_theme_font_size("font_size")).x * .5 + 12
			if half < mid.x - 20:
				for direction in [-1, 1]:
					button.draw_line(mid + Vector2(direction * half, 0), mid + Vector2(direction * (mid.x - 14), 0), Color(GOLD, .42), 1))
		return
	var action := uid.get_slice(":", uid.count(":"))
	var glyph := "book"
	match action:
		"upgrade", "upgrade_work", "train": glyph = "summon"
		"drop", "remove", "remove_burden": glyph = "exhaust"
		"travel", "consult": glyph = "draw"
		"rest", "play_games", "heal", "service_desk": glyph = "heart"
		"money", "return_home", "return_card": glyph = "stamp"
	if button.disabled:
		heading.add_theme_color_override("font_color", Color("d2dcde"))
	button.draw.connect(func():
		var center := Vector2(21, floorf(button.size.y / 2))
		var accent := Color("9aacb4") if button.disabled else GOLD
		if not button.disabled:
			button.draw_texture_rect(UiStyle.gradient(Color("85ccd1", .1), Color("0a1822", .26)), Rect2(Vector2(2, 2), button.size - Vector2(4, 4)), false)
		EffectGlyph.paint(button, glyph, center, 11, accent))


static func _story(page: UiPage, title: Label, narrative: Label) -> void:
	var spread := HBoxContainer.new()
	spread.name = "StorySpread"
	spread.add_theme_constant_override("separation", 10)
	page.add_child(spread)
	var illustration: CampusRoomIllustration = page._room_illustration
	if page.size.x >= 790 and page.size.y >= 350:
		illustration.reparent(spread, false)
		illustration.custom_minimum_size.x = floorf(page.size.x * .205)
	else:
		illustration.hide()
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 3 if page.size.y < 300 else 6)
	spread.add_child(column)
	var heading := page.add_row(column)
	var cover := illustration.get_parent() != spread and not illustration.story_key.is_empty()
	if cover:
		var available := page.size.y - (54 if page.footer.get_child_count() else 0)
		heading.custom_minimum_size.y = clampf(available - 256, 44, 86)
		heading.draw.connect(_draw_cover.bind(heading, illustration.artwork))
	else:
		var space := Control.new()
		space.custom_minimum_size.y = 16 if page.footer.get_child_count() else 36
		column.add_child(space)
		column.move_child(space, 0)
	title.reparent(heading, false)
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", roundi(21 * minf(UiStyle.text_scale, 1.16)))
	title.add_theme_color_override("font_color", GOLD)
	var reading := ScrollContainer.new()
	reading.name = "StoryReading"
	reading.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	reading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reading.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(reading)
	narrative.reparent(reading, false)
	var base_size := 14 if cover else 15
	var compact_size := roundi(base_size * minf(UiStyle.text_scale, 1.16))
	narrative.add_theme_font_size_override("font_size", compact_size)
	narrative.text = narrative.text.replace("\n\n", "\n")
	narrative.add_theme_constant_override("line_spacing", 0 if page.size.y < 300 else 1)
	var toggle := page.add_button(heading, "story:read", "全文", {}, func():
		var expanded: bool = not spread.get_meta("expanded", false)
		spread.set_meta("expanded", expanded)
		page._scroll.visible = not expanded
		page.footer.visible = not expanded
		illustration.visible = not expanded and illustration.get_parent() == spread
		page._buttons["story:read"].text = "返回" if expanded else "全文"
		narrative.add_theme_font_size_override("font_size", roundi(16 * UiStyle.text_scale) if expanded else compact_size)
		layout(page))
	UiStyle.compact_button(toggle, 13, 48, 44)
	_skin(toggle, "quiet")
	toggle.size_flags_horizontal = Control.SIZE_SHRINK_END
	toggle.size_flags_vertical = Control.SIZE_SHRINK_CENTER


static func _draw_cover(heading: HBoxContainer, texture: Texture2D) -> void:
	var bounds := Rect2(Vector2.ZERO, heading.size)
	var art := Rect2(bounds.size.x * .22, 0, bounds.size.x * .78, bounds.size.y)
	var source := Rect2(Vector2.ZERO, texture.get_size())
	source.size.y = minf(source.size.y, source.size.x * art.size.y / maxf(1, art.size.x))
	source.position.y = (texture.get_height() - source.size.y) * .31
	heading.draw_rect(bounds, UiStyle.NIGHT)
	heading.draw_texture_rect_region(texture, art, source)
	var fade := Color(UiStyle.NIGHT, 0)
	heading.draw_texture_rect(UiStyle.gradient(UiStyle.NIGHT, fade, true), Rect2(art.position, Vector2(art.size.x * .53, art.size.y)), false)
	heading.draw_texture_rect(UiStyle.gradient(fade, UiStyle.NIGHT, true), Rect2(bounds.size.x * .66, 0, bounds.size.x * .34, bounds.size.y), false)
	heading.draw_line(Vector2(0, bounds.size.y), bounds.end, Color(GOLD, .55), 1)


static func layout(page: UiPage) -> void:
	var top := maxf(UiRunToolbar.HEIGHT + 2, page.header.offset_bottom)
	var bottom := page.footer.offset_top - 2 if page.footer.get_child_count() else -6.0
	page._scroll.offset_top = top
	page._scroll.offset_bottom = bottom
	var spread := page.get_node_or_null("StorySpread") as Control
	if spread:
		var expanded: bool = spread.get_meta("expanded", false)
		var split := floorf(page.size.x * (.61 if page.size.x >= 790 else .583))
		if expanded:
			split = page.size.x
			bottom = -6
		spread.position = Vector2(14, top + 2)
		spread.size = Vector2(split - 26, maxf(1, page.size.y + bottom - top - 4))
		if not expanded:
			page._scroll.offset_left = split
	elif page.screen == "rest" and is_instance_valid(page._room_illustration):
		var image: Control = page._room_illustration
		page._scroll.offset_left = page.size.x * .43
		image.position = Vector2(16, top + 8)
		image.size = Vector2(page._scroll.offset_left - 28, maxf(1, page.size.y + bottom - top - 16))


static func dock(page: UiPage, text: String) -> HBoxContainer:
	var row := page.add_row(page.footer)
	var summary := page.add_text(row, text, 14, UiStyle.CREAM)
	summary.name = "RoomSummary"
	summary.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	summary.add_theme_font_size_override("font_size", roundi(14 * minf(UiStyle.text_scale, 1.16)))
	row.draw.connect(func():
		row.draw_rect(Rect2(-16, -3, row.size.x + 32, row.size.y + 10), Color("122430", .95))
		row.draw_line(Vector2(0,-3), Vector2(row.size.x,-3), Color(UiStyle.BRASS,.48), 1))
	return row


static func fit_card(card: UiOfferCard, width: float) -> void:
	card._caption.hide()
	card.custom_minimum_size.x = width
	card._base_height = ceilf(width * card._face_ratio())
	card.custom_minimum_size.y = card._base_height
	card._fit_contents()


static func deck_grid(page: UiPage, grid: GridContainer) -> float:
	var width := page.size.x - 44
	var max_width := clampf((page.size.y - 138) / 1.46, 102, 152)
	grid.columns = clampi(ceili((width + 10) / (max_width + 10)), 3, 8)
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 12)
	return floorf((width + 10) / grid.columns) - 10


static func _face(detail: Dictionary) -> Dictionary:
	if detail.is_empty():
		return {"text": "已达最高等级", "meta": ""}
	var meta := "%s · %s费 · %s" % [UiStyle.label(str(detail.get("type", ""))), detail.get("cost", 0), Introduction.target_label(detail)]
	if int(detail.get("vitality_cost", 0)) > 0:
		meta += " · 精力 %s" % detail.vitality_cost
	return {"text": Introduction.body_text(detail, UiContentText.describe_card(detail)), "meta": meta}


static func compare_all(page: UiPage, eligible: Array) -> void:
	# Instance IDs differ even for identical starters. Group only when both
	# displayed faces match, including any changed costs, targets or card text.
	var groups := {}
	for card in page.view.get("cards", []):
		if not eligible.has(str(card.card_id)):
			continue
		var current := _face(card.detail)
		var upgraded := _face(page._dict(card.get("upgrade_detail")))
		var key := [card.definition_id, card.upgrade_level, current.text, current.meta, upgraded.text, upgraded.meta]
		if not groups.has(key):
			groups[key] = {"card": card, "current": current, "upgraded": upgraded, "count": 0}
		groups[key].count += 1
	for group in groups.values():
		_comparison(page, page.body, group.card, group.current, group.upgraded, group.count, groups.size() > 1)


static func compare(page: UiPage, parent: Node, card: Dictionary, upgrade: bool) -> void:
	var upgraded := _face(page._dict(card.get("upgrade_detail"))) if upgrade else {}
	_comparison(page, parent, card, _face(card.detail), upgraded, 1, false)


static func _comparison(page: UiPage, parent: Node, card: Dictionary, current: Dictionary, upgraded: Dictionary, count: int, multiple: bool) -> void:
	var column := page.add_panel(parent)
	var panel := column.get_parent() as PanelContainer
	panel.name = "CardComparison"
	var skin := UiStyle.surface(Color("172c37", .95), Color("776b50"), 5)
	skin.set_content_margin_all(6 if multiple else 10)
	if multiple and page.size.y < 300:
		skin.content_margin_top = 3
		skin.content_margin_bottom = 3
	skin.shadow_size = 3
	panel.add_theme_stylebox_override("panel", skin)
	var row := page.add_row(column)
	row.add_theme_constant_override("separation", 12)
	if not multiple:
		var side := clampf((page.size.y - 158) * .65, 76, 144)
		var art := page.add_art(row, str(card.definition_id), Vector2(side, side))
		art.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.alignment = BoxContainer.ALIGNMENT_CENTER
	info.add_theme_constant_override("separation", 3 if multiple else 6)
	row.add_child(info)
	var header := page.add_row(info)
	var name: String = page._card_name(card)
	if count > 1:
		name += "  ×%d" % count
	var title := _label(page, header, name, 16 if multiple else 18, GOLD)
	title.name = "ComparisonTitle"
	title.add_theme_font_override("font", Introduction.bold_font())
	var common: bool = upgraded.is_empty() or current.meta == upgraded.meta
	if common:
		var meta := _label(page, header, current.meta, 13, UiStyle.MUTED)
		meta.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		meta.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if not multiple:
		info.add_child(HSeparator.new())
	var pair := page.add_row(info)
	pair.add_theme_constant_override("separation", 6)
	_effect(page, pair, current, false, common, multiple)
	if not upgraded.is_empty():
		var arrow := Control.new()
		arrow.custom_minimum_size.x = 26
		arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pair.add_child(arrow)
		arrow.draw.connect(func():
			var center := arrow.size * .5
			EffectGlyph.line(arrow, center, 11, [[-1,0],[.8,0],[.25,-.5],[.8,0],[.25,.5]], GOLD))
		_effect(page, pair, upgraded, true, common, multiple)


static func _effect(page: UiPage, pair: HBoxContainer, face: Dictionary, upgraded: bool, common: bool, multiple: bool) -> void:
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 1)
	pair.add_child(column)
	if not multiple:
		var heading := _label(page, column, "升级后" if upgraded else "当前", 13, MINT if upgraded else UiStyle.MUTED)
		heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var effect := _label(page, column, face.text, 14 if multiple else 16, MINT if upgraded else UiStyle.CREAM)
	effect.name = "UpgradeEffect" if upgraded else "CurrentEffect"
	effect.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	if not common:
		_label(page, column, face.meta, 13, UiStyle.MUTED).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER


static func _label(page: UiPage, parent: Node, text: String, pixels: int, color: Color) -> Label:
	var label := page.add_text(parent, text, pixels, color)
	var scale := minf(UiStyle.text_scale, 1.08 if page.size.y < 300 else 1.18)
	label.add_theme_font_size_override("font_size", roundi(pixels * scale))
	label.add_theme_constant_override("line_spacing", 0)
	return label


static func shop(page: UiPage, shop_data: Dictionary) -> void:
	var stocks: Array = shop_data.get("stocks", [])
	var selected := str(page._choices.get("shop:stock", ""))
	var money := int(page.view.get("money", 0))
	for stock in stocks:
		if str(stock.stock_id) == selected:
			_product(page, shop_data, stock, money)
			return
	var tableau := GridContainer.new()
	tableau.name = "ShopTableau"
	tableau.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	tableau.add_theme_constant_override("h_separation", 8)
	tableau.add_theme_constant_override("v_separation", 12)
	page.body.add_child(tableau)
	var width := page.size.x - 40
	tableau.columns = maxi(1, mini(stocks.size(), floori((width + 8) / 82)))
	var item_width := floorf(minf((width + 8) / tableau.columns - 8, clampf((page.size.y - 175) / 1.46, 68, 152)))
	for stock in stocks:
		var id := str(stock.stock_id)
		var item := VBoxContainer.new()
		item.custom_minimum_size.x = item_width
		item.add_theme_constant_override("separation", 5)
		tableau.add_child(item)
		var pick := func(): page._choose("shop:stock", id)
		if stock.kind == "card":
			var card := page.add_card(item, "shop:pick:" + id, str(stock.definition_id), stock.detail, UiStyle.label(str(stock.definition_id)), false, pick)
			fit_card(card, item_width)
		else:
			var meal: bool = stock.kind == "meal"
			var name := "校园餐食" if meal else UiStyle.label(str(stock.definition_id))
			var button := page.add_button(item, "shop:pick:" + id, name, {}, pick)
			button.icon = UiStyle.texture("campus_meal" if meal else str(stock.definition_id))
			button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
			button.vertical_icon_alignment = VERTICAL_ALIGNMENT_TOP
			button.expand_icon = true
			button.add_theme_font_size_override("font_size", 14)
			button.custom_minimum_size = Vector2(item_width, ceilf(item_width * 244 / 168))
			var skin := UiStyle.surface(Color("243843"), UiStyle.BRASS, 4)
			skin.set_content_margin_all(4)
			button.add_theme_stylebox_override("normal", skin)
			UiStyle.compact_button(button, 13, item_width, ceilf(item_width * 244 / 168))
		var sold := bool(stock.get("sold", false))
		var available := not sold and int(stock.price) <= money
		var price := page.add_text(item, "◉ %s" % stock.price, 15, GOLD if available else Color("ffaca0"))
		price.name = "StockPrice_" + id.validate_node_name()
		price.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		if not available:
			price.add_theme_font_size_override("font_size", 13)
			price.text += " 售罄" if sold else " 不足"
		var skin := UiStyle.surface(Color("172834"), Color("a78c59"), 4)
		skin.set_content_margin_all(3)
		skin.shadow_size = 0
		price.add_theme_stylebox_override("normal", skin)
	var row := dock(page, "校园商店")
	var removal: Dictionary = shop_data.get("removal", {})
	page._local_button(row, "shop:removal", "移除卡牌  ◉ %s" % removal.get("price", 0), "shop:mode", "remove")
	page.add_button(row, "shop:leave", "离开商店", page._leave())


static func _product(page: UiPage, shop_data: Dictionary, stock: Dictionary, money: int) -> void:
	var meal: bool = stock.kind == "meal"
	var relic: bool = stock.kind == "relic"
	var name := "校园餐食" if meal else UiStyle.label(str(stock.definition_id))
	var id := str(stock.stock_id)
	var row := page.add_row(page.body)
	row.set_meta("short_relic_cards", relic)
	var width := clampf((page.size.y - 146) / 1.46, 84, 164)
	if meal:
		var art := page.add_art(row, "campus_meal", Vector2(width, width))
		art.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	else:
		var card := page.add_card(row, "shop:pick:" + id, str(stock.definition_id), stock.detail, name, true, func():
			page._preview_card = page._buttons["shop:pick:" + id]
			page._show_card_preview(true), relic)
		fit_card(card, width)
		card.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var info := page.add_panel(row)
	info.alignment = BoxContainer.ALIGNMENT_CENTER
	page.add_text(info, name, 21, GOLD)
	var detail: Dictionary = stock.get("detail", {})
	if meal:
		page.add_text(info, "实际回复 %s 精力" % detail.get("heal_amount", 0), 18)
	elif relic:
		page.add_text(info, UiContentText.describe_relic(detail), 16)
	else:
		page.add_text(info, UiContentText.describe_card(detail), 16)
	var payload := {"shop_id": shop_data.shop_id, "stock_id": id}
	if relic and page._relics_full():
		page._replacement_picker(page.body, "shop:" + id, id + ":replace")
		if page._choices.has(id + ":replace"):
			payload.replace_relic_id = page._choices[id + ":replace"]
	var balance := money - int(stock.price)
	var status := "余额 %d" % balance if balance >= 0 else "还差 %d 金钱" % -balance
	if stock.get("sold", false):
		status = "已售罄"
	var dock_row := dock(page, "价格 %s  ·  %s" % [stock.price, status])
	page._local_button(dock_row, "shop:back", "返回货架", "shop:stock", "")
	page.add_button(dock_row, "shop:confirm", "确认购买", page._action("buy_item", payload))
