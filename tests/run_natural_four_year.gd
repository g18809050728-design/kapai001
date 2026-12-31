extends SceneTree
## Drive a new production game using only public previews and player commands.
## Optional native captures use the same session as the route driver.

var session: GameSession
var shell: GameShell
var store: SaveStore
var trace: FileAccess
var checked_year := 0
var stop_counts := [0, 0, 0, 0]
var offers := {}
var rooms := {}
var captures := {}
var capture_dir := ""
var last_error := ""
var latest: SessionView


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 4 or not args[3].is_absolute_path():
		printerr("Usage: -- <character> <difficulty> <seed> <absolute evidence directory>")
		quit(2)
		return
	capture_dir = args[3]
	DirAccess.make_dir_recursive_absolute(capture_dir)
	trace = FileAccess.open(capture_dir.path_join("commands.jsonl"), FileAccess.WRITE)
	if trace == null:
		quit(2)
		return
	store = SaveStore.new("user://natural-four-year-acceptance")
	session = GameSession.new(store)
	var settings := session.update_settings({"autosave": false,
		"presentation": {"text_scale": 100, "animation_speed": 0, "reduced_motion": true}})
	if not settings.ok:
		printerr(JSON.stringify(settings.error.to_dictionary()))
		quit(1)
		return
	if DisplayServer.get_name() != "headless":
		shell = GameShell.new()
		shell.session = session
		root.add_child(shell)
		await _capture("menu", "menu")
		shell._navigate("ui.new_run", {})
		await _capture("setup", "setup")
	var started := session.start_run(StartRunRequest.new(args[0], StringName(args[1]), "campus_four_year", args[2]))
	if not started.accepted:
		printerr(JSON.stringify(started.error.to_dictionary()))
		quit(1)
		return
	latest = started.view
	for _step in 2500:
		var view := latest
		await _capture_phase(view)
		if view.terminal_summary != null:
			break
		if view.screen == &"map" and view.run.term > checked_year:
			checked_year = view.run.term
			var saved := session.save_current()
			var expected := store.load("current_run")
			var resumed := GameSession.new(store)
			var result := resumed.continue_run() if saved.ok and expected.ok else saved
			if not saved.ok or not expected.ok or not result.ok:
				last_error = "Failed to save and resume year %d" % checked_year
				resumed.free()
				break
			var confirmed := resumed.save_current()
			var actual := store.load("current_run")
			if not confirmed.ok or not actual.ok or expected.data.checksum != actual.data.checksum:
				last_error = "State/RNG changed on year %d resume" % checked_year
				resumed.free()
				break
			trace.store_line(JSON.stringify({"resume_year": checked_year, "revision": view.revision, "checksum": actual.data.checksum}))
			if is_instance_valid(shell):
				shell.session = resumed
			session.free()
			session = resumed
			view = session.get_view()
			latest = view
		var move := _decide(view)
		if move.is_empty() or not _apply(view, move):
			if last_error.is_empty():
				last_error = "No legal command at %s %s" % [view.screen, view.run.current_node_id]
			break
	var final := latest
	var result := {
		"character": args[0], "difficulty": args[1], "seed": args[2], "visited_by_year": stop_counts,
		"offers": offers, "node_types": rooms, "terminal": final.terminal_summary,
		"visited": final.run.node_path, "year": final.run.term, "revision": final.revision,
		"autosave": false, "resume_years": checked_year, "thesis": final.run.campaign.thesis, "ending": final.run.campaign.destination,
		"vitality": final.run.vitality, "captures": captures.keys(), "error": last_error,
	}
	var ok: bool = (last_error.is_empty() and final.run.outcome == "won" and stop_counts == [12, 12, 14, 14]
		and offers.get("relic") == 8 and offers.get("grand") == 4 and checked_year == 4)
	result.passed = ok
	if ok:
		var saved := session.save_current()
		var resumed := GameSession.new(store)
		var restored := resumed.continue_run()
		result.passed = saved.ok and restored.ok and resumed.get_view().terminal_summary == final.terminal_summary
		result.terminal_restored = result.passed
		resumed.free()
	trace.close()
	var output := FileAccess.open(capture_dir.path_join("summary.json"), FileAccess.WRITE)
	output.store_string(JSON.stringify(result, "  ") + "\n")
	output.close()
	print("NATURAL_FOUR_YEAR ", JSON.stringify(result))
	if is_instance_valid(shell):
		shell.free()
	session.free()
	await process_frame
	quit(0 if result.passed else 1)


func _capture_phase(view: SessionView) -> void:
	if not is_instance_valid(shell):
		return
	var screen := str(view.screen)
	var key := screen if screen != "campaign" else str(view.run.campaign_offer.kind)
	if screen in ["map", "battle"]:
		key = "%s-year-%d" % [screen, view.run.term]
	await _capture(key, screen)


func _capture(key: String, screen: String) -> void:
	if captures.has(key):
		return
	shell.show_screen(screen)
	for _frame in 4:
		await process_frame
	await RenderingServer.frame_post_draw
	var filename := key + ".png"
	if root.get_texture().get_image().save_png(capture_dir.path_join(filename)) == OK:
		captures[key] = filename


func _decide(view: SessionView) -> Dictionary:
	var run: Dictionary = view.run
	if view.pending_choice != null:
		var choice := view.pending_choice
		var selected: Array = []
		for index in choice.min_count:
			selected.append(choice.candidates[index].id)
		return _move("confirm_choice", {"choice_id": choice.choice_id, "selected_ids": selected})
	if view.battle is Dictionary:
		return _fight(view.battle)
	if view.node is Dictionary and view.node.status == "active" and view.screen not in [&"shop", &"reward", &"campaign"]:
		var leave := _move("leave_node", {"node_id": run.current_node_id})
		if _legal(leave):
			return leave
	match view.screen:
		&"campaign":
			var offer: Dictionary = run.campaign_offer
			var option := str({"direction": "theory", "destination": "job", "grand": "resources", "relic": "claim", "familiar": "money"}.get(offer.kind, "skip"))
			var candidate := ""
			if offer.kind == "relic":
				candidate = str(offer.candidates[0])
			elif offer.kind == "service":
				var subtype := str(offer.node_meta.subtype)
				option = str({"C": "heal", "ST": "progress", "I": "money"}.get(subtype, "skip"))
				if subtype in ["T", "LAB", "L"]:
					var upgraded := _upgrade(run, "choose_campaign", {"offer_id": offer.offer_id, "option_id": "upgrade"}, "candidate_id")
					if not upgraded.is_empty():
						return upgraded
			return _move("choose_campaign", {"offer_id": offer.offer_id, "option_id": option, "candidate_id": candidate})
		&"reward":
			var offer: Dictionary = run.pending_reward
			for item in offer.items:
				if item.status != "pending":
					continue
				var best := str(item.candidates[0])
				if item.kind == "card":
					for id in item.candidates:
						if _card_value(item.candidate_details[id]) > _card_value(item.candidate_details[best]):
							best = id
					if item.skippable and _card_value(item.candidate_details[best]) < 7:
						return _move("skip_reward", {"offer_id": offer.offer_id, "item_id": item.item_id})
				return _move("claim_reward", {"offer_id": offer.offer_id, "item_id": item.item_id, "candidate_id": best})
		&"event":
			var best := _move("choose_event", {"event_instance_id": run.event.event_instance_id, "option_id": "leave"})
			var best_score := 0.0
			for option in run.event.options:
				var move := _move("choose_event", {"event_instance_id": run.event.event_instance_id, "option_id": option.option_id})
				var score := 0.0
				for effect in option.get("effects", []):
					var op := str(effect.op)
					var amount := int(effect.get("amount", 0))
					match op:
						"heal": score += minf(amount, run.max_vitality - run.vitality)
						"gain_money": score += amount * 0.12
						"lose_money": score -= amount * 0.12
						"lose_vitality": score -= amount * 2
						_: score -= 10
				score -= float(option.get("cost", {}).get("vitality", 0)) * 2
				score -= float(option.get("cost", {}).get("money", 0)) * 0.12
				if score > best_score and _legal(move):
					best = move
					best_score = score
			return best
		&"shop":
			for kind in ["meal", "card", "relic"]:
				for stock in run.shop.stocks:
					if stock.kind != kind:
						continue
					if kind == "meal" and stock.get("detail", {}).get("heal_amount", 0) < 10:
						continue
					if kind == "card" and _card_value(stock.get("detail", {})) < 9.0:
						continue
					var move := _move("buy_item", {"shop_id": run.shop.shop_id, "stock_id": stock.stock_id})
					if _legal(move):
						return move
			return _move("leave_node", {"node_id": run.current_node_id})
		&"rest":
			if run.max_vitality - run.vitality >= 12:
				return _move("take_rest", {"node_id": run.current_node_id, "option_id": "heal"})
			var upgrade := _upgrade(run, "take_rest", {"node_id": run.current_node_id, "option_id": "upgrade"}, "card_instance_id")
			return upgrade if not upgrade.is_empty() else _move("take_rest", {"node_id": run.current_node_id, "option_id": "heal"})
		&"map":
			var nodes := {}
			var cache := {}
			for node in run.nodes:
				nodes[node.node_id] = node
			var best := ""
			var value := -INF
			for id in run.reachable_node_ids:
				var score := _path_value(id, nodes, cache, run)
				if score > value:
					best = id
					value = score
			if not best.is_empty():
				return _move("enter_node", {"node_id": best})
	return {}


func _upgrade(run: Dictionary, action: String, payload: Dictionary, field: String) -> Dictionary:
	var ordered: Array = run.cards.duplicate()
	ordered.sort_custom(func(a, b): return _card_value(a.detail) > _card_value(b.detail))
	for card in ordered:
		var move := _move(action, payload.merged({field: card.card_id}))
		if card.upgrade_level == 0 and _legal(move):
			return move
	return {}


func _path_value(id: String, nodes: Dictionary, cache: Dictionary, run: Dictionary) -> float:
	if cache.has(id):
		return cache[id]
	var node: Dictionary = nodes[id]
	var score: float = {"normal": -10, "elite": -70, "event": 10, "shop": 14, "rest": 2}.get(node.kind, 0)
	match str(node.get("subtype", "")):
		"ST":
			score += 40
		"R":
			score += 40 + minf(20, run.max_vitality - run.vitality)
		"C":
			score += 16
		"T", "LAB":
			score += 38 if run.term == 4 and run.campaign.thesis < 2 else 10
		"I":
			score += 14
	var next_best := 0.0 if node.next_ids.is_empty() else -INF
	for next in node.next_ids:
		next_best = maxf(next_best, _path_value(next, nodes, cache, run))
	var full_score := score + 0.9 * next_best
	cache[id] = full_score
	return full_score


func _fight(battle: Dictionary) -> Dictionary:
	var best := {}
	var best_score := 0.0
	var danger := 0
	for task: Dictionary in battle.tasks:
		danger += int(task.get("effective_pressure", 0))
	danger = maxi(0, danger - int(battle.player.get("relax", 0)))
	for card in battle.hand:
		var targets: Array = [[]]
		targets.append_array(battle.tasks.map(func(task): return [task.task_id]))
		targets.append_array(battle.units.map(func(unit): return [unit.unit_id]))
		for selected in targets:
			var move := _move("play_card", {"card_instance_id": card.card_id, "target_ids": selected, "replace_unit_id": null})
			var quote := session.preview_action(ActionDraft.new(&"play_card", move.payload))
			if not quote.ok or not quote.data.can_submit:
				continue
			var score := 0.0
			for effect in quote.data.known_effects:
				var amount := float(effect.get("amount", 0))
				match str(effect.op):
					"complete":
						score += amount * 5
						for target in battle.tasks:
							if target.task_id in selected:
								score += mini(16, int(target.get("effective_pressure", 0))) * 0.7
								if amount >= int(target.work_remaining) + int(target.get("shield", 0)):
									score += 20 + int(target.get("effective_pressure", 0)) * 3
								else:
									score -= minf(amount, float(target.get("shield", 0))) * 1.5
					"apply_status":
						score += float(effect.get("stacks", 0)) * (5 if effect.get("status", "") == "erosion" else 2)
					"summon_partner":
						score += 36 if battle.units.is_empty() else 23
					"heal":
						score += minf(amount, battle.player.max_vitality - battle.player.vitality) * 8
					"draw", "gain_focus", "focus":
						score += 16 + amount * 3
					"relax":
						score += minf(amount, danger) * (6.0 if danger >= int(battle.player.vitality) else 3.0)
					"block", "shield":
						score += amount
					"paper_open", "publish":
						score += 25
			var cost := float(quote.data.costs.get("focus", 0))
			score -= 5 * cost
			if score > best_score:
				best = move
				best_score = score
	if not best.is_empty():
		return best
	return _move("end_turn", {"retained_card_ids": []})


func _card_value(card: Dictionary) -> float:
	var value := 0.0
	for effect in card.get("effects", []):
		match str(effect.op):
			"complete": value += float(effect.get("amount", 0))
			"summon_partner": value += 18
			"apply_status":
				if effect.get("status", "") == "erosion":
					value += float(effect.get("stacks", 0)) * 2
	return value / maxf(float(card.get("cost", 1)), 0.6)


func _move(action: String, payload: Dictionary) -> Dictionary:
	return {"action": action, "payload": payload}


func _legal(move: Dictionary) -> bool:
	var quote := session.preview_action(ActionDraft.new(StringName(move.action), move.payload))
	return quote.ok and quote.data.can_submit


func _apply(view: SessionView, move: Dictionary) -> bool:
	var reply := session.submit(CommandContext.new(str(view.run_id), view.revision), GameAction.new(StringName(move.action), move.payload))
	trace.store_line(JSON.stringify({"year": view.run.term, "screen": view.screen, "node": view.run.current_node_id,
		"revision": reply.revision, "accepted": reply.accepted, "move": move,
		"error": null if reply.accepted else reply.error.to_dictionary()}))
	if not reply.accepted or reply.revision != view.revision + 1:
		last_error = JSON.stringify({"move": move, "accepted": reply.accepted, "error": null if reply.accepted else reply.error.to_dictionary()})
		return false
	if reply.persistence != GameConstants.PERSISTENCE_NOT_ATTEMPTED:
		last_error = "Per-command autosave unexpectedly enabled"
		return false
	latest = reply.view
	if move.action == "enter_node":
		stop_counts[view.run.term - 1] += 1
		var after := reply.view
		var kind := str(after.node.kind)
		rooms[kind] = rooms.get(kind, 0) + 1
		print("Entered year %d stop %d (%s) vitality %d" % [view.run.term, stop_counts[view.run.term - 1], kind, after.run.vitality])
	elif move.action == "choose_campaign":
		var kind := str(view.run.campaign_offer.kind)
		offers[kind] = offers.get(kind, 0) + 1
	return true
