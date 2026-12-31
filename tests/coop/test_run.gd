extends SceneTree

const MATCH_ID := "f6ac425b-5804-43e4-9332-aeb92457668f"
const ROLES := ["P01", "P04", "P03", "P02"]

var _catalog: ContentDB
var _failures: Array[String] = []
var _checks := 0
var _now := 1000
var _route_page: Control
var _route_room: CoopLobby
var _route_milestones := {}
var _ui_command := {}
var _network_moves: FileAccess
var _network_match_id := MATCH_ID
var _network_seats := 0


func _initialize() -> void:
	_test.call_deferred()


func _test() -> void:
	var loaded := GameSession.load_production_content()
	if not loaded.ok:
		push_error(JSON.stringify(loaded.error.to_dictionary()))
		quit(1)
		return
	_catalog = loaded.data
	var args := OS.get_cmdline_user_args()
	if args.size() == 4 and args[0] == "--network-route":
		_network_seats = int(args[1])
		_network_match_id = args[2]
		if _network_seats not in [2, 3, 4] or not CoopProtocol.uuid(_network_match_id):
			quit(2)
			return
		_network_moves = FileAccess.open(args[3], FileAccess.WRITE)
		if _network_moves == null:
			quit(2)
			return
		await _test_route(_network_seats)
		_network_moves.close()
		for message in _failures:
			push_error(message)
		print("Coop network route: %d checks, %d failures" % [_checks, _failures.size()])
		quit(0 if _failures.is_empty() and _checks > 0 else 1)
		return
	_test_vote_timeout()
	_test_tie_and_change()
	_test_event_confirmation()
	_test_rest_confirmation()
	if "--ui" in OS.get_cmdline_user_args():
		_open_route_page()
	for size in [2, 3, 4]:
		await _test_route(size)
	for message in _failures:
		push_error(message)
	print("Coop G4 run: %d checks, %d failures" % [_checks, _failures.size()])
	quit(0 if _failures.is_empty() and _checks > 0 else 1)


func _test_vote_timeout() -> void:
	var run := _start(3)
	if run == null:
		return
	var choices := run._vote_options()
	_check(not choices.is_empty(), "first route has a real node")
	_check(run.expire(10000).data == run, "zero votes have no deadline")
	_check(not run.submit(1, "route.vote", {"node_id": "unknown"}, _now).ok, "unreachable route is rejected")
	run = _submit(run, 1, "route.vote", {"node_id": choices[0]})
	var deadline := run.deadline_at
	_check(deadline == _now + 30000, "first valid vote opens 30 seconds")
	_check(run.expire(deadline - 1).data == run, "deadline is exclusive")
	var expired := run.expire(deadline)
	_check(expired.ok and expired.data.phase == "battle", "deadline enters voted node")
	if expired.ok:
		_check(expired.data._last_vote.abstentions == 2, "missing seats abstain")
		_check(expired.data._last_vote.counts[choices[0]] == 1, "timeout preserves the actual vote")


func _test_tie_and_change() -> void:
	var run := _start(4)
	if run == null:
		return
	var pivot := ""
	for node in run._seats[0].nodes:
		if node.next_ids.size() >= 2:
			pivot = node.node_id.get_slice("|", 1)
			break
	_check(not pivot.is_empty(), "seed has a route with more than one choice")
	for seat in run._seats:
		seat.current_node_id = seat.run_id + "|" + pivot
		seat.find_node(seat.current_node_id).status = "completed"
	var choices := run._vote_options()
	if choices.size() < 2:
		return
	var original_state := run._vote_state
	run = _submit(run, 1, "route.vote", {"node_id": choices[1]})
	run = _submit(run, 2, "route.vote", {"node_id": choices[1]})
	run = _submit(run, 1, "route.vote", {"node_id": choices[0]})
	run = _submit(run, 3, "route.vote", {"node_id": choices[0]})
	_check(run._vote_state == original_state and run._vote_counts()[choices[0]] == 2, "changing a vote neither adds a vote nor consumes RNG")
	var replay := _submit(run, 4, "route.vote", {"node_id": choices[1]})
	var repeated := _submit(run, 4, "route.vote", {"node_id": choices[1]})
	_check(replay._last_vote == repeated._last_vote and replay._vote_state == repeated._vote_state, "tie is deterministic from the stored vote RNG")
	_check(replay._last_vote.tied.size() == 2 and replay._vote_state != original_state, "one tie resolves from exactly two options")


func _test_event_confirmation() -> void:
	var run := _fixture_room("event", "V04", [40, 40, 6, 40])
	if run == null:
		return
	var event := run._current_event_id()
	run = _all(run, "event.vote", func(_seat):
		return {"event_instance_id": event, "branch_id": "upgrade_work"}
	)
	_check(run.phase == "event_personal", "V04 paid option opens private confirmation")
	var accept := {"event_instance_id": event, "option_id": "upgrade_work"}
	var skip := {"event_instance_id": event, "option_id": "skip"}
	run = _submit(run, 1, "event.confirm", accept)
	_check(run._seats[0].vitality == 40, "V04 cost waits for room resolution")
	run = _submit(run, 2, "event.confirm", skip)
	var poor := run.submit(3, "event.confirm", accept, _now)
	_check(not poor.ok and poor.error.code == GameConstants.ERROR_INSUFFICIENT_RESOURCE, "unaffordable seat remains unconfirmed")
	_check(run.view(3).confirmation.is_empty() and run.view(2).confirmed_seats == [1, 2], "private acceptance exposes only teammate progress")
	var expired := run.expire(run.deadline_at)
	_check(expired.ok, "V04 timeout resolves once")
	if not expired.ok:
		return
	run = expired.data
	_check(run._seats.map(func(seat): return seat.vitality) == [34, 40, 6, 40], "only the consenting, qualifying seat pays six")
	for index in run._seats.size():
		var upgraded := run._seats[index].cards.filter(func(card): return card.upgrade_level == 1)
		_check(upgraded.size() >= 4 if index == 0 else upgraded.is_empty(), "V04 upgrades every eligible work card only on the paid seat")


func _test_rest_confirmation() -> void:
	var run := _fixture_room("rest", "", [50, 30, 65, 70])
	if run == null:
		return
	var node_id := run._seats[0].current_node_id.get_slice("|", 1)
	var heal := {"node_id": node_id, "option_id": "heal"}
	var care := {"node_id": node_id, "option_id": "care", "target_seat_no": 2}
	var first_card: String = run._seats[0].cards[0].card_id
	var third_card: String = run._seats[2].cards[0].card_id
	var forged := run.submit(3, "rest.confirm", {"node_id": node_id, "option_id": "upgrade", "card_instance_id": first_card}, _now)
	_check(not forged.ok and run._seats[2].cards[0].upgrade_level == 0, "another seat's card cannot be upgraded")
	var training := run.submit(3, "rest.confirm", {"node_id": node_id, "option_id": "train", "card_instance_id": third_card}, _now)
	_check(not training.ok, "training rejects a non-cooperation card")
	run = _submit(run, 1, "rest.confirm", care)
	for _i in 5:
		var duplicate := run.submit(1, "rest.confirm", care, _now)
		_check(not duplicate.ok and duplicate.error.code == &"ALREADY_CONFIRMED", "cannot use a second rest action")
	run = _submit(run, 2, "rest.confirm", heal)
	run = _submit(run, 3, "rest.confirm", {"node_id": node_id, "option_id": "upgrade", "card_instance_id": third_card})
	run = _submit(run, 4, "rest.confirm", care)
	_check(run._seats[1].vitality == 68 and run._seats[2].cards[0].upgrade_level == 1, "self-rest plus two care actions resolve alongside a personal upgrade")
	_check(run._last_care.map(func(result): return result.source_seat_no) == [1, 4], "care actions resolve in source seat order")


func _fixture_room(kind: String, event_id: String, vitality: Array) -> CoopRun:
	var run := _start(4)
	if run == null:
		return null
	var key := ""
	for node in run._seats[0].nodes:
		if node.kind == kind and (kind != "rest" or CampaignProgression.metadata(run._seats[0], node.node_id).subtype == "R"):
			key = node.node_id.get_slice("|", 1)
			break
	_check(not key.is_empty(), "seed provides a " + kind + " room")
	if key.is_empty():
		return null
	for index in run._seats.size():
		var player := run._seats[index]
		player.vitality = vitality[index]
		if not event_id.is_empty():
			player.seen_event_ids.assign(_catalog.get_info().enabled.event.filter(func(id): return id != event_id))
		var source := RandomSource.new()
		if not source.restore_state(run._rng[index]).ok:
			return null
		var opened := run._service._enter_node(player, {"node_id": player.run_id + "|" + key}, source, [], true)
		_check(opened.ok, "fixture enters existing " + kind + " using production service")
		if not opened.ok:
			return null
		run._rng[index] = source.export_state().to_dictionary()
	var advanced := run._advance()
	_check(advanced.ok, "fixture begins multiplayer " + kind + " phase")
	return run if advanced.ok else null


func _test_route(size: int) -> void:
	var run := _start(size)
	if run == null:
		return
	var entered := 0
	var relic_offers := 0
	var annual_rewards := 0
	var restored_year := 0
	var phases := {}
	var seed := str(run._seats[0].campaign.root_seed)
	for _step in 500:
		phases[run.phase] = true
		var current_phase := run.phase_id
		if size == 4 and _route_page != null:
			await _show_route_milestone(run)
		match run.phase:
			"route_vote":
				if run._seats[0].term > restored_year:
					restored_year = run._seats[0].term
					run = _checkpoint_roundtrip(run)
				var options := run._vote_options()
				_check(not options.is_empty(), "reachable route exists on year %d" % run._seats[0].term)
				if options.is_empty():
					break
				var chosen := _route_option(run, options)
				entered += 1
				run = _all(run, "route.vote", func(_seat): return {"node_id": chosen})
			"battle":
				run = _round(run)
			"reward":
				run = _all(run, "reward.confirm", func(seat): return _reward_choice(run, seat - 1))
			"rest":
				run = _all(run, "rest.confirm", func(seat):
					var state := run._seats[seat - 1]
					var node_id := state.current_node_id.get_slice("|", 1)
					if state.vitality >= state.max_vitality - 10:
						for card in state.cards:
							if card.definition_id in ["R3-C-01", "R3-P04-01", "R3-P01-02"] and card.upgrade_level == 0:
								return {"node_id": node_id, "option_id": "upgrade", "card_instance_id": card.card_id}
					return {"node_id": node_id, "option_id": "heal"}
				)
			"event_vote":
				var choices := run._vote_options()
				var event := run._current_event_id()
				var best: String = choices[0]
				for choice in ["rest", "play_games", "service_desk", "return_home", "return_card", "leave"]:
					if choices.has(choice):
						best = choice
						break
				run = _all(run, "event.vote", func(_seat): return {"event_instance_id": event, "branch_id": best})
			"event_personal":
				run = _all(run, "event.confirm", func(seat): return run._default_choice(seat - 1))
			"shop":
				run = _all(run, "shop.action", func(_seat):
					return {"node_id": run._seats[0].current_node_id.get_slice("|", 1), "type": "leave"}
				)
			"campaign_vote":
				var options := run._vote_options()
				run = _all(run, "campaign.vote", func(seat):
					return {"offer_id": run._seats[seat - 1].campaign.pending.offer_id, "option_id": options[0]}
				)
			"campaign_personal":
				var kind: String = run._seats[0].campaign.pending.kind
				relic_offers += int(kind == "relic")
				annual_rewards += int(kind == "grand")
				run = _all(run, "campaign.confirm", func(seat):
					var choice := run._default_choice(seat - 1)
					if kind == "grand":
						choice.option_id = "resources"
					elif kind == "relic":
						var state := run._seats[seat - 1]
						var candidates: Array = state.campaign.pending.candidates
						if (state.relic_capacity_version == 2 or state.relics.size() < 3) and not candidates.is_empty():
							choice.option_id = "claim"
							choice.candidate_id = candidates[0]
					elif kind == "service":
						var state := run._seats[seat - 1]
						var meta := CampaignProgression.metadata(state, state.current_node_id)
						choice.option_id = str({"C": "heal", "I": "money", "ST": "progress"}.get(meta.subtype, "skip"))
					return choice
				)
			"settled":
				break
		if run.phase_id == current_phase and run.phase != "settled":
			_check(false, "phase did not advance: " + current_phase)
			break
	if run.phase == "settled":
		run = _checkpoint_roundtrip(run)
	var final := run._seats[0]
	for map: Dictionary in final.campaign.years:
		_check(map == AnnualMapGenerator.generate(map.year, map.seed, map.profile, map.version), "four-year map matches the solo generator")
	print("COOP_ROUTE ", JSON.stringify({
		"size": size, "seed": seed, "outcome": final.outcome, "entered": entered,
		"relic_offers": relic_offers, "annual_rewards": annual_rewards,
		"reached_phases": phases.keys(), "paths": final.node_path, "year": final.term,
		"maps": final.campaign.years.map(func(map): return {"seed": map.seed, "profile": map.profile, "layers": map.layers}),
	}))
	_check(final.outcome == "won" and entered == 52 and relic_offers == 8 and annual_rewards == 4, "%d seats complete 52 stations and all 12 scheduled offers" % size)
	for state in run._seats:
		_check(state.campaign.years == final.campaign.years, "each seat has the same annual maps")
		_check(state.outcome == final.outcome, "team result agrees with personal outcome")


func _open_route_page() -> void:
	var phone := "--phone" in OS.get_cmdline_user_args()
	root.size = Vector2i(800, 450) if phone else Vector2i(1280, 800)
	UiStyle.web_touch = phone
	var scale := OS.get_environment("KAPAI_TEST_TEXT_SCALE")
	UiStyle.text_scale = scale.to_float() if not scale.is_empty() else 1.0
	_route_page = load("res://src/ui/coop_page.gd").new()
	_route_page.theme = UiStyle.make_theme()
	root.add_child(_route_page)
	_route_page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_route_page.render({"coop_create": true, "presentation": {"animation_speed": 0}})
	_route_page.transport_requested.connect(func(operation: String, message: Variant):
		if operation == "send":
			_ui_command = message
	)
	_route_page.receive({"type": "opening", "data": {"room_id": MATCH_ID, "invite_code": ""}})
	_route_room = CoopLobby.new(MATCH_ID, _catalog)
	for number in range(1, 5):
		_route_room.join(str(number), ROLES[number - 1])
		_route_room.attach(str(number), _now)
		_route_room._seats[number].character_id = ROLES[number - 1]
		_route_room._roster.append(number)


func _show_route_milestone(run: CoopRun) -> void:
	var key := run.phase
	if run.phase in ["campaign_vote", "campaign_personal"]:
		key += "-" + str(run._seats[0].campaign.pending.kind)
	elif run.phase not in ["reward", "settled"]:
		return
	if _route_milestones.has(key):
		return
	_route_milestones[key] = true
	_route_room._match = run
	_route_room._revision += 1
	var snapshot: Dictionary = RunCodec.normalize_numbers(JSON.parse_string(JSON.stringify(_route_room.snapshot("1"))))
	_route_page.receive({"type": "room_snapshot", "data": snapshot})
	var button := ""
	var action := ""
	match run.phase:
		"reward":
			var reward: Dictionary = snapshot.personal.pending_reward.items[0]
			button = "coop:reward:skip:" + str(reward.item_id)
			action = "reward.confirm"
		"campaign_vote":
			button = "coop:campaign.vote:" + str(snapshot.vote_options[0])
			action = "campaign.vote"
		"campaign_personal":
			var choices: Dictionary = snapshot.personal.campaign_offer.previews
			for preview: String in choices:
				if choices[preview].get("ok", false) and preview.ends_with("||"):
					if _route_page.press("coop:pick:campaign:" + preview.get_slice("|", 0)):
						button = "coop:campaign:confirm"
						action = "campaign.confirm"
						break
		"settled":
			_check(snapshot.personal.outcome == "won" and snapshot.result_route.size() == 52,
				"graduation renders the real 52-stop result")
			button = "coop:result:deck"
	for _frame in 3:
		await process_frame
	if run.phase in ["reward", "settled"]:
		var primary: Button = _route_page._buttons.get(button)
		_check(is_instance_valid(primary) and _route_page.footer.is_ancestor_of(primary)
			and primary.size.y >= 44 and Rect2(Vector2.ZERO, Vector2(root.size)).encloses(primary.get_global_rect()),
			"milestone action fits the fixed footer " + key)
	var directory := OS.get_environment("KAPAI_TEST_CAPTURES")
	if not directory.is_empty() and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		var path := directory.path_join("route-%s-%sx%s.png" % [key, root.size.x, root.size.y])
		_check(root.get_texture().get_image().save_png(path) == OK, "capture " + key)
	_ui_command = {}
	_check(not button.is_empty() and _route_page.press(button), "milestone control " + key)
	if not action.is_empty():
		_check(_ui_command.get("action") == action, "milestone emits the normal command " + key)
		_route_page.receive({"type": "receipt", "data": {"accepted": true, "revision": snapshot.revision}})
	print("COOP_UI_MILESTONE ", key)


func _checkpoint_roundtrip(run: CoopRun) -> CoopRun:
	var room := CoopLobby.new(_network_match_id, _catalog)
	room._match = run
	room._roster.assign(run._roster)
	var checkpoint := CoopCheckpoint.capture(room, _network_match_id, _catalog)
	var wire: Dictionary = RunCodec.normalize_numbers(JSON.parse_string(JSON.stringify(checkpoint)))
	var restored := CoopCheckpoint.restore_room(wire, _network_match_id, _catalog)
	_check(restored.ok, "checkpoint restores %s year %d: %s" % [
		run.phase, run._seats[0].term, "" if restored.ok else JSON.stringify(restored.error.to_dictionary()),
	])
	if not restored.ok:
		return run
	var recovered: CoopLobby = restored.data
	var rebuilt := CoopCheckpoint.capture(recovered, _network_match_id, _catalog)
	_check(rebuilt.checksum == checkpoint.checksum, "checkpoint keeps exact state and RNG")
	return recovered._match


func _reward_choice(run: CoopRun, index: int) -> Dictionary:
	var choice := run._default_choice(index)
	var offer: RewardOffer = run._seats[index].pending_reward
	if offer.items.is_empty():
		return choice
	var best := 25
	for id in offer.items[0].candidates:
		var card: Dictionary = _catalog.get_definition("card", id).data
		if str(card.type) != "work":
			continue
		var score := 0
		for effect: Dictionary in card.effects:
			if effect.op == "complete":
				score += int(effect.get("amount", 0)) * 5
		score -= (int(card.cost) - 1) * 20
		if score > best:
			best = score
			choice.option_id = "claim"
			choice.candidate_id = id
	return choice


func _route_option(run: CoopRun, options: Array) -> String:
	var priority := {"rest": 6, "event": 5, "shop": 4, "normal": 3, "elite": 0, "boss": 8}
	var best: String = options[0]
	var state := run._seats[0]
	for choice in options:
		var current := state.find_node(state.run_id + "|" + best)
		var candidate := state.find_node(state.run_id + "|" + str(choice))
		if int(priority.get(candidate.kind, 0)) > int(priority.get(current.kind, 0)):
			best = choice
	return best


func _round(run: CoopRun) -> CoopRun:
	var initial_round: int = run._battle.view(1).round_index
	for seat in range(1, run._seats.size() + 1):
		while run.phase == "battle":
			var view := run._battle.view(seat)
			if view.round_index != initial_round or view.team[seat - 1].retired:
				break
			var common := {"battle_id": view.battle_id, "round_index": view.round_index}
			var choice = view.personal.choice
			if choice != null:
				var selected: Array = []
				for i in int(choice.min_count):
					selected.append(choice.candidates[i].id)
				var previous := run
				run = _submit(run, seat, "battle.confirm_choice", common.merged({
					"choice_id": choice.choice_id, "selected_ids": selected,
				}))
				if previous == run:
					return run
				continue
			var play := _best_play(run, seat, view)
			if play.is_empty():
				var end := {"type": "end_turn"}
				if _network_moves != null:
					end["confirm_round_end"] = true
				run = _submit(run, seat, "battle.action", common.merged(end))
				break
			var previous := run
			run = _submit(run, seat, "battle.action", common.merged(play))
			if run == previous:
				return run
	return run


func _best_play(run: CoopRun, seat: int, view: Dictionary) -> Dictionary:
	var best := {}
	var score := 0
	for card: Dictionary in view.personal.hand:
		for targets in [[]] + view.tasks.map(func(task): return [task.task_id]):
			var draft := ActionDraft.new(&"play_card", {"card_instance_id": card.card_id, "target_ids": targets})
			var quote := run._battle.preview(seat, draft)
			if not quote.ok or not quote.data.can_submit:
				continue
			var value := 0
			for effect: Dictionary in quote.data.known_effects:
				match effect.op:
					"complete":
						value += int(effect.get("amount", 0)) * 5
					"apply_status":
						value += int(effect.get("stacks", 0)) * 4 if effect.get("status") == "erosion" else 1
					"summon_partner":
						value += 30 if view.personal.units.size() < 2 else 0
					"relax":
						value += int(effect.get("amount", 0))
					"paper_open":
						value += 20
					"publish":
						value += 35
			if value > score:
				score = value
				best = draft.payload.merged({"type": "play_card"})
			break
	return best


func _all(run: CoopRun, action: String, payload: Callable) -> CoopRun:
	for seat in range(1, run._seats.size() + 1):
		run = _submit(run, seat, action, payload.call(seat))
	return run


func _start(size: int) -> CoopRun:
	var roles: Array[String] = []
	roles.assign(ROLES.slice(0, size))
	var roster: Array[int] = []
	roster.assign(range(1, size + 1))
	var capability := 2 if _network_moves != null else 1
	var started := CoopRun.start(_catalog, _network_match_id, "42", roles, roster, true, capability, capability)
	_check(started.ok, "start %d real roles" % size)
	return started.data if started.ok else null


func _submit(run: CoopRun, seat: int, action: String, payload: Dictionary) -> CoopRun:
	_now += 1
	var applied := run.submit(seat, action, payload, _now)
	if applied.ok and _network_moves != null:
		var offer := str(run._seats[seat - 1].campaign.pending.get("kind", "")) if action in ["campaign.vote", "campaign.confirm"] else ""
		_network_moves.store_line(JSON.stringify({"seat": seat, "action": action, "payload": payload,
			"year": run._seats[seat - 1].term, "phase": run.phase_id, "next_phase": applied.data.phase_id, "offer": offer}))
	_check(applied.ok, "%s %s seat %d %s" % [
		run.phase_id, action, seat, "" if applied.ok else JSON.stringify(applied.error.to_dictionary()),
	])
	return applied.data if applied.ok else run


func _check(ok: bool, message: String) -> void:
	_checks += 1
	if not ok:
		_failures.append(message)
