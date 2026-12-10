extends RefCounted

const REST_NAMES := {"heal": "自行休息", "upgrade": "升级卡牌", "train": "训练", "remove_burden": "移除负担"}
const OFFER_NAMES := {
	"grand": "学年大奖励", "relic": "学年纪念饰品", "service": "校园服务",
	"familiar": "校园熟人", "direction": "学习方向", "destination": "毕业去向",
}
const CHOICES := {
	"theory": "理论", "engineering": "工程", "competition": "竞赛", "practice": "实践",
	"job": "求职", "exam": "升学考试", "research": "科研", "abroad": "出国",
	"personal": "各自参加校园服务", "heal": "休息", "money": "参加活动",
	"progress": "整理毕设进度", "resources": "领取资源", "skip": "跳过",
	"upgrade": "升级卡牌", "remove": "移除卡牌", "claim": "领取饰品",
	"convert": "折算金钱", "card": "领取卡牌",
}


static func draw(page: Variant, phase: String) -> void:
	var room: Dictionary = page.room
	var personal: Dictionary = page.personal()
	var pane: VBoxContainer = page.room_panel(page.body)
	page._draw_team(pane)
	if phase != "event_personal" and room.get("confirmed_seats", []).has(room.seat_no):
		page.add_text(pane, "已确认，等候队友完成选择。", 18, UiStyle.BRASS)
		return
	match phase:
		"event_vote", "event_personal":
			_event(page, pane, room, personal, phase == "event_vote")
		"rest":
			_rest(page, pane, room, personal)
		"shop":
			_shop(page, pane, room, personal)
		"reward":
			_reward(page, pane, personal)
		"campaign_vote", "campaign_personal":
			_campaign(page, pane, room, personal, phase == "campaign_vote")


static func _event(page: Variant, pane: VBoxContainer, room: Dictionary, personal: Dictionary, voting: bool) -> void:
	var event: Dictionary = page._dict(personal.get("event"))
	var event_id := str(event.get("definition_id", ""))
	var row: HBoxContainer = page.add_row(pane)
	var event_title := UiStyle.label(event_id)
	var narrative := CampusRoomIllustration.narrative("E", event_id)
	var art := TextureRect.new()
	art.texture = _event_art(event_id)
	art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	art.custom_minimum_size = Vector2(64, 44) if UiStyle.web_touch else Vector2(240, 140)
	row.add_child(art)
	var text := VBoxContainer.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_child(text)
	var title_label: Label = page.add_text(text, event_title, 18 if UiStyle.web_touch else 25, UiStyle.BRASS)
	title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if UiStyle.web_touch:
		var story: Button = page._button(row, "coop:event:story", "查看剧情",
			func(): page.show_battle_detail(event_title, narrative, true))
		story.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		if voting:
			var tally: Label = page.add_text(row, "%d/%d 人已投" % [room.get("voted_seats", []).size(), room.seats.size()], 12, UiStyle.BRASS)
			row.move_child(tally, story.get_index())
			tally.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			tally.size_flags_horizontal = Control.SIZE_SHRINK_END
			tally.autowrap_mode = TextServer.AUTOWRAP_OFF
	else:
		page.add_text(text, narrative, 17, UiStyle.CREAM)
	var actions: HBoxContainer
	var ballots: Control = pane
	var confirmed: bool = room.get("confirmed_seats", []).has(room.seat_no)
	if voting and UiStyle.web_touch:
		var grid := GridContainer.new()
		grid.columns = clampi(event.get("options", []).size(), 1, 3)
		grid.add_theme_constant_override("h_separation", 6)
		grid.add_theme_constant_override("v_separation", 6)
		pane.add_child(grid)
		ballots = grid
	elif voting:
		var progress := "%d/%d 人已投" % [room.get("voted_seats", []).size(), room.seats.size()]
		page.add_text(text, progress, 13, UiStyle.BRASS)
	elif not confirmed:
		actions = page.add_row(page.footer)
		page._action(actions, "coop:event:skip", "本人跳过", "event.confirm", {"event_instance_id": room.event_instance_id, "option_id": "skip"})
	for option: Dictionary in event.get("options", []):
		var id := str(option.option_id)
		if not voting and room.get("event_branch") != id:
			continue
		var title := CampusRoomIllustration.option_title(event_id, id, EventText.option_name(id, str(option.get("label_key", ""))))
		var caption := title + "\n" + UiStyle.describe_effects(option.get("effects", []))
		var cost: Dictionary = option.get("cost", {})
		var amounts: Array[String] = []
		for resource in [["money", "金钱"], ["vitality", "精力"]]:
			if int(cost.get(resource[0], 0)) > 0:
				amounts.append("%d %s" % [int(cost[resource[0]]), resource[1]])
		if not amounts.is_empty():
			caption += "\n本人费用 " + " · ".join(amounts)
		if voting:
			_vote(page, ballots, room, "event.vote", id, caption, {"event_instance_id": room.event_instance_id, "branch_id": id})
			continue
		page.add_text(pane, "队伍选择 · " + title, 16, UiStyle.BRASS)
		if confirmed:
			page.add_text(pane, "你的选择已确认，等待其他玩家。", 16, UiStyle.CREAM)
			return
		page.add_text(pane, caption.trim_prefix(title + "\n"), 16, UiStyle.CREAM)
		var payload := {"event_instance_id": room.event_instance_id, "option_id": id, "selection_ids": []}
		var permitted: bool = option.get("enabled", false)
		for index in option.effects.size():
			var effect: Dictionary = option.effects[index]
			var key := "event:%d" % index
			if effect.op in ["upgrade_card", "remove_card"]:
				var choices: Array = option.get("eligible_card_ids", [])
				if effect.get("all_eligible", false):
					page.add_text(pane, "符合条件的卡牌 %d 张 · 每张升级一级" % choices.size(), 15, UiStyle.CREAM)
					_deck_picker(page, pane, "event:batch", personal, choices, true)
				else:
					var picked := _deck_picker(page, pane, key, personal, choices, effect.op == "upgrade_card")
					if not picked.is_empty():
						payload.selection_ids.append(picked)
					permitted = permitted and not picked.is_empty()
			elif effect.op == "gain_card":
				var choices: Array = option.get("candidates", {}).get(str(index), [])
				if not effect.has("card_id") and choices.size() > 1:
					var picked := _candidate_picker(page, pane, key, choices, option.get("candidate_details", {}))
					if not picked.is_empty():
						payload.selection_ids.append(picked)
					permitted = permitted and not picked.is_empty()
			elif effect.op == "gain_relic" and RelicCapacity.view_full(personal):
				var replacement := _relic_replacement(page, pane, personal, key)
				if not replacement.is_empty():
					payload.replace_relic_id = replacement
				permitted = permitted and not replacement.is_empty()
		var reason := ""
		if not option.get("enabled", false) and not option.get("blocking", []).is_empty():
			reason = page.error_text(str(option.blocking[0].code))
			page.add_text(pane, reason, 14, UiStyle.BRASS)
		var confirmation := "确认本人行动" if amounts.is_empty() else "确认 · 支付 " + "、".join(amounts)
		page._action(actions, "coop:event:confirm", confirmation, "event.confirm", payload, permitted, reason)


static func _rest(page: Variant, pane: VBoxContainer, room: Dictionary, personal: Dictionary) -> void:
	var rest: Dictionary = page._dict(personal.get("rest"))
	var selected := str(page.selections.get("rest", ""))
	page.add_text(pane, "只能选一项。照应恢复队友精力上限的 15%，以对方缺少的精力为上限。", 16, UiStyle.CREAM)
	var options: HBoxContainer = page.add_row(pane)
	for option: Dictionary in rest.get("options", []):
		var id := str(option.option_id)
		var title := str(REST_NAMES.get(id, id))
		if id == "heal":
			title += " · +%d" % int(rest.get("effective_heal_amount", 0))
		var button: Button = _pick(page, options, "rest", id, title)
		button.disabled = not option.get("enabled", false)
		if button.disabled:
			button.tooltip_text = "当前没有可用目标"
	_pick(page, options, "rest", "care", "照应队友").disabled = room.get("care_targets", []).is_empty()
	var payload := {"node_id": room.current_node_id, "option_id": selected}
	var valid := not selected.is_empty()
	if selected == "care":
		var team: HBoxContainer = page.add_row(pane)
		for member: Dictionary in room.team:
			if not room.care_targets.has(member.seat_no):
				continue
			var capacity := int(member.max_vitality) - int(member.vitality)
			var maximum := floori(float(member.max_vitality) * .15)
			var shortened := "（已按上限截断）" if capacity < maximum else ""
			_pick(page, team, "care", str(int(member.seat_no)), "%s +%d%s" % [page.seat_label(int(member.seat_no)), mini(maximum, capacity), shortened])
		payload.target_seat_no = int(page.selections.get("care", "0"))
		valid = room.care_targets.has(payload.target_seat_no)
	elif selected not in ["", "heal"]:
		for option: Dictionary in rest.get("options", []):
			if option.option_id == selected:
				payload.card_instance_id = _deck_picker(page, pane, "rest:card", personal, option.eligible_card_ids, selected == "upgrade")
				valid = option.enabled and not payload.card_instance_id.is_empty()
	var footer: HBoxContainer = page.add_row(page.footer)
	page._action(footer, "coop:rest:skip", "跳过", "rest.confirm", {"node_id": room.current_node_id, "option_id": "skip"})
	page._action(footer, "coop:rest:confirm", "确认休整", "rest.confirm", payload, valid)


static func _shop(page: Variant, pane: VBoxContainer, room: Dictionary, personal: Dictionary) -> void:
	var shop: Dictionary = page._dict(personal.get("shop"))
	page.add_text(pane, "生活费 %d · 购买商品／移除卡牌" % int(personal.get("money", 0)), 15 if UiStyle.web_touch else 19, UiStyle.BRASS).tooltip_text = "升级卡牌可在休息或校园服务进行。"
	var row := _cards(page, pane)
	var stock_id := str(page.selections.get("shop", ""))
	var payload := {"node_id": room.current_node_id, "shop_id": shop.get("shop_id", "")}
	var valid := false
	for stock: Dictionary in shop.get("stocks", []):
		var key := str(stock.stock_id)
		var kind := str(stock.kind)
		var id := str(stock.definition_id)
		var price := int(stock.price)
		var sold: bool = stock.get("sold", false)
		var label := "%d 金钱%s" % [price, " · 已售" if sold else ""]
		if kind == "meal":
			_pick(page, row, "shop", key, "校园餐食\n" + label).disabled = sold
		else:
			var card := _card(page, row, "shop", key, id, page._dict(stock.get("detail")), label, kind == "relic")
			card.disabled = sold
		if stock_id != key:
			continue
		payload.type = "buy_item"
		payload.stock_id = key
		valid = not sold and price <= int(personal.get("money", 0))
		if kind == "relic" and RelicCapacity.view_full(personal):
			payload.replace_relic_id = _relic_replacement(page, pane, personal, key)
			valid = valid and not payload.replace_relic_id.is_empty()
	var removal: Dictionary = page._dict(shop.get("removal"))
	_pick(page, pane, "shop", "remove", "移除卡牌 · %d 金钱" % int(removal.get("price", 0))).disabled = not removal.get("available", false)
	if stock_id == "remove":
		payload.type = "remove_card"
		payload.card_instance_id = _deck_picker(page, pane, "shop:remove", personal, _all_cards(personal))
		valid = removal.get("available", false) and int(removal.price) <= int(personal.get("money", 0)) and not payload.card_instance_id.is_empty()
	var footer: HBoxContainer = page.add_row(page.footer)
	page._action(footer, "coop:shop:leave", "离开商店", "shop.action", {"type": "leave", "node_id": room.current_node_id})
	page._action(footer, "coop:shop:confirm", "确认交易", "shop.action", payload, valid)


static func _reward(page: Variant, pane: VBoxContainer, personal: Dictionary) -> void:
	var offer: Dictionary = page._dict(personal.get("pending_reward"))
	for item: Dictionary in offer.get("items", []):
		if item.get("status") != "pending":
			continue
		var key := str(item.item_id)
		var relic: bool = item.kind == "relic"
		var target := _candidate_picker(page, pane, "reward:" + key, item.get("candidates", []), item.get("candidate_details", {}), relic)
		var payload := {"offer_id": offer.offer_id, "item_id": key, "candidate_id": target, "option_id": "claim"}
		var valid: bool = not target.is_empty() or item.get("candidates", []).is_empty()
		if relic and RelicCapacity.view_full(personal):
			payload.replace_relic_id = _relic_replacement(page, pane, personal, "reward:" + key)
			valid = valid and not payload.replace_relic_id.is_empty()
		var row: HBoxContainer = page.add_row(page.footer)
		var skip := "跳过 · +%d 金钱" % int(item.rx_skip_bonus) if item.has("rx_skip_bonus") else "跳过此项"
		if item.get("skippable", false):
			page._action(row, "coop:reward:skip:" + key, skip, "reward.confirm", {"offer_id": offer.offer_id, "item_id": key, "option_id": "skip"})
		page._action(row, "coop:reward:confirm:" + key, "领取", "reward.confirm", payload, valid)


static func _campaign(page: Variant, pane: VBoxContainer, room: Dictionary, personal: Dictionary, voting: bool) -> void:
	var offer: Dictionary = page._dict(personal.get("campaign_offer"))
	var kind := str(offer.get("kind", ""))
	if offer.is_empty():
		return
	var meta: Dictionary = offer.get("node_meta", {})
	var title := str(meta.get("title", OFFER_NAMES.get(kind, "学年选择"))) if kind == "service" else str(OFFER_NAMES.get(kind, "学年选择"))
	page.add_text(pane, title, 23, UiStyle.BRASS)
	if kind in ["service", "familiar"]:
		page.add_text(pane, CampusRoomIllustration.narrative(str(meta.get("subtype", "FAMILIAR"))), 16, UiStyle.CREAM)
	if voting:
		for raw: String in room.get("vote_options", []):
			var change := raw.begins_with("direction_")
			var id := raw.trim_prefix("direction_")
			var caption := str(CHOICES.get(id, id))
			if change:
				caption = "转向" + caption + " · 由一席支付 30 金钱"
			var quote: Dictionary = offer.get("previews", {}).get(raw + "||", {})
			if quote.has("consequence"):
				caption += "\n" + str(quote.consequence)
			_vote(page, pane, room, "campaign.vote", raw, caption, {"offer_id": offer.offer_id, "option_id": raw})
		return
	var direction := str(room.get("direction_change", ""))
	if direction.begins_with("direction_"):
		page.add_text(pane, "队伍选择转向%s。由一席支付 30 金钱。" % CHOICES.get(direction.trim_prefix("direction_"), ""), 16, UiStyle.CREAM)
		page._action(pane, "coop:campaign:pay", "由我付款", "campaign.confirm", {"offer_id": offer.offer_id, "option_id": direction}, int(personal.get("money", 0)) >= 30)
		page._action(pane, "coop:campaign:skip", "不付款", "campaign.confirm", {"offer_id": offer.offer_id, "option_id": "skip"})
		return
	var previews: Dictionary = offer.get("previews", {})
	var types: Array = []
	for key: String in previews:
		var id := key.get_slice("|", 0)
		if not id.begins_with("direction_") and previews[key].get("ok", false) and id not in types:
			types.append(id)
	var selected := str(page.selections.get("campaign", ""))
	for id: String in types:
		_pick(page, pane, "campaign", id, str(CHOICES.get(id, id)))
	if not selected in types:
		return
	var payload := {"offer_id": offer.offer_id, "option_id": selected}
	var target := ""
	var replacement := ""
	if selected in ["upgrade", "remove"]:
		var eligible: Array = []
		for id: String in _all_cards(personal):
			if previews.get("%s|%s|" % [selected, id], {}).get("ok", false):
				eligible.append(id)
		target = _deck_picker(page, pane, "campaign:" + selected, personal, eligible, selected == "upgrade")
	elif selected in ["card", "claim", "convert"]:
		target = _candidate_picker(page, pane, "campaign:" + selected, offer.candidates, offer.details, kind == "relic")
		if selected == "claim" and RelicCapacity.view_full(personal):
			replacement = _relic_replacement(page, pane, personal, "campaign:" + target)
	if not target.is_empty():
		payload.candidate_id = target
	if not replacement.is_empty():
		payload.replace_relic_id = replacement
	var quote: Dictionary = previews.get("%s|%s|%s" % [selected, target, replacement], {})
	var valid: bool = quote.get("ok", false)
	if valid:
		page.add_text(pane, "本人效果 · 金钱 %+d · 精力 %+d · 牌组 %+d 张" % [quote.money_delta, quote.vitality_delta, quote.deck_delta], 16, UiStyle.CREAM)
	page._action(page.footer, "coop:campaign:confirm", "确认此项", "campaign.confirm", payload, valid)


static func _vote(page: Variant, parent: Node, room: Dictionary, action: String, id: String, caption: String, payload: Dictionary) -> void:
	var voted: bool = room.get("vote") == id
	var count := "%d 票%s" % [int(room.vote_counts.get(id, 0)), " · 你已投" if voted else ""]
	var pieces := caption.split("\n", true, 1)
	var label := pieces[0] + " · " + count
	if pieces.size() > 1:
		label += "\n" + pieces[1]
	var button: Button = page._action(parent, "coop:" + action + ":" + id, label, action, payload, not voted)
	UiStyle.story_choice(button, UiStyle.web_touch and action == "event.vote")
	if voted:
		button.add_theme_stylebox_override("disabled", UiStyle.surface(Color("303b38"), UiStyle.BRASS, 5))


static func _pick(page: Variant, parent: Node, key: String, id: String, caption: String) -> Button:
	var active: bool = page.selections.get(key) == id
	var button: Button = page._button(parent, "coop:pick:" + key + ":" + id, ("✓ " if active else "") + caption, func(): page.choose(key, id))
	button.toggle_mode = true
	button.set_pressed_no_signal(active)
	return button


static func _cards(page: Variant, parent: Node) -> HBoxContainer:
	var scroll := MobileScroll.TapScroll.new()
	MobileScroll.prepare_node(scroll)
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.follow_focus = true
	parent.add_child(scroll)
	return page.add_row(scroll)


static func _card(page: Variant, row: Node, key: String, value: String, id: String, detail: Dictionary, caption: String, relic: bool = false) -> UiOfferCard:
	return page.add_card(row, "coop:pick:" + key + ":" + value, id, detail, caption, page.selections.get(key) == value, func():
		if not row.get_parent().has_method("allows_activation") or row.get_parent().allows_activation():
			page.choose(key, value), relic)


static func _candidate_picker(page: Variant, parent: Node, key: String, candidates: Array, details: Dictionary, relic: bool = false) -> String:
	if candidates.is_empty():
		return ""
	var row := _cards(page, parent)
	for raw in candidates:
		var id := str(raw.get("candidate_id", raw.get("definition_id", ""))) if raw is Dictionary else str(raw)
		_card(page, row, key, id, id, page._dict(details.get(id)), UiStyle.label(id), relic)
	return str(page.selections.get(key, ""))


static func _deck_picker(page: Variant, parent: Node, key: String, personal: Dictionary, eligible: Array, upgrading: bool = false) -> String:
	if eligible.is_empty():
		return ""
	var picked := str(page.selections.get(key, ""))
	if upgrading:
		for card: Dictionary in personal.get("cards", []):
			if str(card.card_id) == picked and picked in eligible:
				_upgrade_comparison(page, parent, key, card)
	var row := _cards(page, parent)
	for card: Dictionary in personal.get("cards", []):
		if card.card_id in eligible:
			var id := str(card.definition_id)
			var offer := _card(page, row, key, str(card.card_id), id, page._dict(card.get("detail")), UiStyle.label(id))
			if upgrading:
				offer.pressed.connect(page.focus_upgrade_comparison)
	return picked if picked in eligible else ""


static func _upgrade_comparison(page: Variant, parent: Node, key: String, card: Dictionary) -> void:
	var after: Dictionary = page._dict(card.get("upgrade_detail"))
	if after.is_empty():
		page.add_text(parent, "这张卡已无下一等级。", 16, UiStyle.BRASS)
		return
	var pane: VBoxContainer = page.room_panel(parent)
	pane.name = "UpgradeComparison"
	page.add_text(pane, "%s · 等级 %d → %d" % [UiStyle.label(str(card.definition_id)), int(card.get("upgrade_level", 0)), int(card.get("upgrade_level", 0)) + 1], 14 if UiStyle.web_touch else 17, UiStyle.BRASS)
	var compact: bool = UiStyle.web_touch or page.size.x < 1000
	var current: Dictionary = page._dict(card.get("detail"))
	var which := str(page.selections.get(key + ":face", "current"))
	var controls: HBoxContainer = page.add_row(pane)
	if compact:
		for id: String in ["current", "after"]:
			var button := _pick(page, controls, key + ":face", id, "当前" if id == "current" else "升级后")
			if id == which:
				button.set_pressed_no_signal(true)
				if not button.text.begins_with("✓"):
					button.text = "✓ " + button.text
				UiStyle.button_skin(button, "selected", true)
	var surfaces: Array = [which] if compact else ["current", "after"]
	var row: HBoxContainer = page.add_row(pane)
	for id: String in surfaces:
		var column := VBoxContainer.new()
		column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(column)
		var detail := current if id == "current" else after
		if not compact:
			page.add_text(column, "当前" if id == "current" else "升级后", 16, UiStyle.BRASS)
		var surface: Node = page.add_row(column) if compact else column
		var face := CardFaceView.new()
		face.configure(CardDisplayModel.from_card(detail, str(card.definition_id)))
		face.custom_minimum_size = Vector2(88, 111) if compact else Vector2(170, 247)
		face.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		face.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		surface.add_child(face)
		page.add_text(surface, UiContentText.describe_card(detail), 14 if compact else 15, UiStyle.CREAM)
	var before_text := UiContentText.describe_card(current)
	var after_text := UiContentText.describe_card(after)
	if before_text != after_text:
		var changes: Array[String] = []
		for line in after_text.split("\n"):
			if not before_text.split("\n").has(line):
				changes.append(line)
		page.add_text(pane, "★ 变化：" + "；".join(changes), 13, UiStyle.BRASS)


static func _all_cards(personal: Dictionary) -> Array:
	return personal.get("cards", []).map(func(card: Dictionary): return str(card.card_id))


static func _relic_replacement(page: Variant, parent: Node, personal: Dictionary, key: String) -> String:
	page.add_text(parent, "饰品槽已满。选择一件要替换的饰品。", 16, UiStyle.CREAM)
	var key_id := key + ":replace"
	var row: HBoxContainer = page.add_row(parent)
	for relic: Dictionary in personal.get("relics", []):
		_pick(page, row, key_id, str(relic.relic_id), UiStyle.label(str(relic.definition_id)))
	return str(page.selections.get(key_id, ""))


static func _event_art(event_id: String) -> Texture2D:
	var path := str(CampusRoomIllustration.details("E", event_id).get("art", ""))
	return load(path) as Texture2D if not path.is_empty() and ResourceLoader.exists(path) else null
