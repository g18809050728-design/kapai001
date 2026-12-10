class_name CoopRun
extends RefCounted

var match_id: String
var phase := "route_vote"
var phase_id := "route_vote:1"
var deadline_at := 0

var _catalog: ContentDB
var _service: RunService
var _seats: Array[RunState] = []
var _roster: Array[int] = []
var _rng: Array[Dictionary] = []
var _battle: CoopBattle
var _random_targets := false
var _end_action_version := 1
var _relic_capacity_version := 1
var _serial := 1
var _votes := {}
var _confirmation := {}
var _care_targets: Array[int] = []
var _branch := ""
var _last_vote := {}
var _last_care: Array[Dictionary] = []
var _vote_seed: int
var _vote_state: int
var _preview_secret: String
var _public_events: Array[Dictionary] = []
var _seat_views := {}


func _init(catalog: ContentDB) -> void:
	_catalog = catalog
	_service = RunService.new(catalog)


static func start(
	catalog: ContentDB, id: String, seed: String, roles: Array[String], roster: Array[int], random_targets: bool = true, end_action_version: int = 1, relic_capacity_version: int = 1
) -> GameResult:
	if (
		not CoopProtocol.uuid(id) or roles.size() < CoopProtocol.MIN_SEATS
		or roles.size() > CoopProtocol.MAX_SEATS or roster.size() != roles.size()
		or relic_capacity_version not in [1, 2]
		or (relic_capacity_version == 2 and catalog.get_info().id != RelicPilot.ROSTER)
	):
		return _error(&"INVALID_ROSTER")
	var previous := 0
	for number in roster:
		if number <= previous or number > CoopProtocol.MAX_SEATS:
			return _error(&"INVALID_ROSTER")
		previous = number
	var run := CoopRun.new(catalog)
	run.match_id = id
	run._random_targets = random_targets
	run._end_action_version = end_action_version
	run._relic_capacity_version = relic_capacity_version
	run._roster.assign(roster)
	run._preview_secret = ("coop-preview:" + id + ":" + seed).sha256_text()
	run._vote_seed = int(RandomSource.new("coop_vote:" + seed).export_state().streams.map.seed)
	var vote_rng := RandomNumberGenerator.new()
	vote_rng.seed = run._vote_seed
	run._vote_state = vote_rng.state
	var annual_maps := {}
	var manifest_id := catalog.get_info().id
	for index in roles.size():
		var created := run._service.create({
			"character_id": roles[index], "difficulty": "normal",
			"manifest_id": manifest_id, "seed": seed,
		}, {}, "coop_%s_s%d" % [id, roster[index]], annual_maps)
		if not created.ok:
			return created
		created.data.state.relic_capacity_version = relic_capacity_version
		run._seats.append(created.data.state)
		var states: Dictionary = created.data.rng_states
		var personal := RandomSource.new("%s|seat:%d" % [seed, index + 1]).export_state()
		states.streams.reward = personal.streams.reward
		run._rng.append(states)
	return GameResult.success(run)


func submit(seat_no: int, action: String, payload: Dictionary, now: int) -> GameResult:
	if seat_no < 1 or seat_no > _seats.size():
		return _error(&"INVALID_SEAT")
	var work := _copy()
	var index := seat_no - 1
	var result: GameResult
	match action:
		"route.vote", "event.vote", "campaign.vote":
			result = work._vote(index, action, payload, now)
		"battle.action", "battle.confirm_choice":
			result = work._fight(index, action, payload)
		"shop.action":
			result = work._shop(index, payload)
		"rest.confirm", "event.confirm", "reward.confirm", "campaign.confirm":
			result = work._confirm(index, action, payload, now)
		_:
			return _error(&"ACTION_UNAVAILABLE")
	return GameResult.success(work) if result.ok else result


func expire(now: int) -> GameResult:
	if deadline_at == 0 or now < deadline_at:
		return GameResult.success(self)
	var work := _copy()
	var result: GameResult
	if phase in ["route_vote", "event_vote", "campaign_vote"]:
		result = work._resolve_vote()
	else:
		result = work._resolve_confirmation()
	return GameResult.success(work) if result.ok else result


func abandon(reason: String = "coop_suspend_expired") -> CoopRun:
	var work := _copy()
	for index in _seats.size():
		var state := _seats[index].copy_for_write()
		if _battle != null:
			state.vitality = int(_battle._seats[index].player.vitality)
		_service._finalize(state, "abandoned", reason)
		work._seats[index] = state
	work._battle = null
	work._set_phase("settled")
	return work


func _vote(index: int, action: String, payload: Dictionary, now: int) -> GameResult:
	var expected := {"route_vote": "route.vote", "event_vote": "event.vote", "campaign_vote": "campaign.vote"}
	if action != expected.get(phase):
		return _error(&"STALE_PHASE")
	var choice: Variant
	match phase:
		"route_vote":
			if payload.size() != 1:
				return _error(&"INVALID_COMMAND")
			choice = payload.get("node_id")
		"event_vote":
			if payload.size() != 2 or payload.get("event_instance_id") != _current_event_id():
				return _error(&"INVALID_TARGET")
			choice = payload.get("branch_id")
		"campaign_vote":
			if payload.size() != 2 or payload.get("offer_id") != _seats[index].campaign.pending.offer_id:
				return _error(&"INVALID_TARGET")
			choice = payload.get("option_id")
	if not choice is String or not _vote_options().has(choice):
		return _error(&"INVALID_TARGET")
	_votes[index] = choice
	if _votes.size() == _seats.size():
		return _resolve_vote()
	if deadline_at == 0:
		deadline_at = now + CoopProtocol.VOTE_WINDOW_MS
	return GameResult.success(null)


func _vote_options() -> Array:
	match phase:
		"route_vote":
			return _seats[0].reachable_node_ids().map(func(id): return str(id).get_slice("|", 1))
		"event_vote":
			return _event_options()
		"campaign_vote":
			match _seats[0].campaign.pending.kind:
				"service":
					return ["personal"] + CampaignService.DIRECTIONS.map(func(direction): return "direction_" + direction)
				"direction":
					return CampaignService.DIRECTIONS
			return CampaignService.DESTINATIONS
	return []


func _vote_counts() -> Dictionary:
	var counts := {}
	for option in _vote_options():
		counts[option] = 0
	for chosen in _votes.values():
		counts[chosen] += 1
	return counts


func _resolve_vote() -> GameResult:
	var counts := _vote_counts()
	var top: int = counts.values().max()
	var tied: Array = counts.keys().filter(func(key): return counts[key] == top)
	tied.sort()
	var choice: String = tied[0]
	if tied.size() > 1:
		var rng := RandomNumberGenerator.new()
		rng.seed = _vote_seed
		rng.state = _vote_state
		choice = tied[rng.randi_range(0, tied.size() - 1)]
		_vote_state = rng.state
	_last_vote = {
		"phase_id": phase_id, "counts": counts, "selected_id": choice,
		"tied": tied if tied.size() > 1 else [], "abstentions": _seats.size() - _votes.size(),
	}
	_public_events.append({"type": "vote_resolved", "data": _last_vote.duplicate(true)})
	match phase:
		"route_vote":
			return _enter_node(choice)
		"event_vote":
			return _open_event_branch(choice)
		"campaign_vote":
			if _seats[0].campaign.pending.kind == "service":
				_set_phase("campaign_personal")
				if choice != "personal":
					_branch = choice
				return GameResult.success(null)
			for index in _seats.size():
				var picked := _apply_run(index, "choose_campaign", {
					"offer_id": _seats[index].campaign.pending.offer_id, "option_id": choice,
				})
				if not picked.ok:
					return picked
			return _advance()
	return _error(&"STALE_PHASE")


func _enter_node(node_key: String) -> GameResult:
	_last_care.clear()
	var inputs: Array[Dictionary] = []
	var encounter_rng := {}
	for index in _seats.size():
		var entered := _apply_run(index, "enter_node", {"node_id": _seats[index].run_id + "|" + node_key})
		if not entered.ok:
			return entered
		var step: RunStep = entered.data
		if step.battle_input is Dictionary:
			var input: Dictionary = step.battle_input
			input.battle_id = "coop_%s|%s" % [match_id, node_key]
			input.node_id = input.battle_id
			inputs.append(input)
			if index == 0:
				encounter_rng = step.rng_states.streams.map
		if index > 0 and not encounter_rng.is_empty() and step.rng_states.streams.map != encounter_rng:
			return _error(&"COOP_MAP_DIVERGED")
	if not inputs.is_empty():
		var begun := CoopBattle.begin(_catalog, inputs, _random_targets)
		if not begun.ok:
			return begun
		_battle = begun.data.battle
		_battle._end_action_version = _end_action_version
	return _advance()


func _fight(index: int, action: String, payload: Dictionary) -> GameResult:
	if phase != "battle" or _battle == null:
		return _error(&"STALE_PHASE")
	var round_index: int = _battle._shared.round_index
	if payload.get("battle_id") != _battle._shared.battle_id or payload.get("round_index") != round_index:
		return _error(&"STALE_PHASE")
	var body := payload.duplicate(true)
	body.erase("battle_id")
	body.erase("round_index")
	var type := &"confirm_choice"
	if action == "battle.action":
		type = StringName(str(body.get("type", "")))
		body.erase("type")
		if type not in [&"play_card", &"end_turn", &"set_ally_target", &"cancel_end_turn"]:
			return _error(&"INVALID_COMMAND")
	var applied := _battle.submit(index + 1, ActionDraft.new(type, body))
	if not applied.ok:
		return applied
	_battle = applied.data.battle
	_record_public_battle_events(applied.data.events, _roster[index])
	var result := _battle.result_for_seat(index + 1)
	if result.is_empty():
		if _battle._shared.round_index != round_index:
			_set_phase("battle")
		return GameResult.success(null)
	for seat in _seats.size():
		var outcome := _battle.result_for_seat(seat + 1)
		outcome.battle_id = _seats[seat].active_battle_id
		var rng := _rng[seat].duplicate(true)
		rng.streams.battle = _battle._rng_state.streams.battle
		var settled := _service.settle_battle(_seats[seat], outcome, rng)
		if not settled.ok:
			return settled
		_commit(seat, settled.data)
	_battle = null
	return _advance()


func _record_public_battle_events(events: Array[RuleEvent], acting_seat: int) -> void:
	const fields := {
		"completion_applied": ["shield_before", "shield_after", "work_before", "work_after"],
		"pressure_applied": ["vitality_before", "vitality_after", "relax_before", "relax_after"],
		"card_played": ["definition_id"],
		"relax_changed": ["before", "after"],
		"focus_changed": ["before", "after"],
		"vitality_changed": ["before", "after"],
		"shield_changed": ["before", "after"],
		"status_gained": ["status_definition_id", "amount"],
		"task_summoned": ["definition_id", "phase_key", "work_remaining"],
		"task_advanced": ["definition_id", "phase_key", "work_remaining"],
		"ddl_ticked": ["before", "after"],
		"round_started": ["round_index"],
		"battle_finished": ["result", "reason"],
		"seat_ended_action": [],
		"seat_resumed_action": [],
		"task_completed": [],
	}
	var players := {}
	for index in _battle._seats.size():
		players[_battle._seats[index].player.entity_id] = _roster[index]
	for event in events:
		var kind := str(event.type)
		if not fields.has(kind):
			continue
		var data := {}
		var targets: Array[String] = []
		for key in fields[kind]:
			if event.data.has(key):
				data[key] = event.data[key]
		var source := ""
		if _battle._shared.source_registry.get(event.source_id, {}).get("kind") == "task":
			source = event.source_id
		for target in event.target_ids:
			if _battle._shared.source_registry.get(target, {}).get("kind") == "task":
				targets.append(target)
			elif players.has(target):
				data["target_seat_no"] = players[target]
		if kind == "pressure_applied" and not data.has("target_seat_no"):
			continue
		if kind in ["relax_changed", "focus_changed", "vitality_changed"] and not data.has("target_seat_no"):
			continue
		if kind == "card_played":
			data["seat_no"] = acting_seat
		if kind in ["seat_ended_action", "seat_resumed_action"]:
			data["seat_no"] = _roster[int(event.data.seat_no) - 1]
		_public_events.append({"type": kind, "source_id": source, "target_ids": targets, "data": data})


func preview(seat_no: int, payload: Dictionary) -> GameResult:
	if phase != "battle" or _battle == null or payload.get("type") != "play_card":
		return _error(&"STALE_PHASE")
	if payload.get("battle_id") != _battle._shared.battle_id or payload.get("round_index") != _battle._shared.round_index:
		return _error(&"STALE_PHASE")
	var body := payload.duplicate(true)
	for field in ["type", "battle_id", "round_index", "preview_id"]:
		body.erase(field)
	var checked := _battle.preview(seat_no, ActionDraft.new(&"play_card", body))
	if not checked.ok:
		return checked
	var quote: ActionPreview = checked.data
	var public_info := {
		"can_submit": quote.can_submit, "costs": quote.costs,
		"known_effects": quote.known_effects, "effective_card": quote.effective_card,
		"required_selections": quote.required_selections,
		"blocking_errors": quote.blocking_errors.map(func(error): return error.to_dictionary()),
	}
	if quote.can_submit:
		var fingerprint := JSON.stringify([phase_id, _roster[seat_no - 1], body, public_info])
		public_info.preview_id = (_preview_secret + fingerprint).sha256_text()
	return GameResult.success(public_info)


func _event_options() -> Array:
	var node := _seats[0].find_node(_seats[0].current_node_id)
	var event: EventState = node.context.event
	var definition: Dictionary = _catalog.get_definition("event", event.definition_id).data
	return definition.options.map(func(option): return option.option_id)


func _event_branch(choice: String) -> Dictionary:
	var node := _seats[0].find_node(_seats[0].current_node_id)
	var event: EventState = node.context.event
	var definition: Dictionary = _catalog.get_definition("event", event.definition_id).data
	for option: Dictionary in definition.options:
		if option.option_id == choice:
			return option
	return {}


func _current_event_id() -> String:
	return "event|" + _seats[0].current_node_id.get_slice("|", 1)


func _open_event_branch(choice: String) -> GameResult:
	var option := _event_branch(choice)
	var has_personal: bool = not option.cost.is_empty() or option.effects.any(
		func(effect): return effect.op not in ["heal", "gain_money"]
	)
	if has_personal:
		_set_phase("event_personal")
		_branch = choice
		return GameResult.success(null)
	for index in _seats.size():
		var state := _seats[index]
		var node := state.find_node(state.current_node_id)
		var applied := _apply_run(index, "choose_event", {
			"event_instance_id": node.context.event.event_instance_id, "option_id": choice,
		})
		if not applied.ok:
			return applied
	return _leave()


func _shop(index: int, payload: Dictionary) -> GameResult:
	if phase != "shop" or payload.get("node_id") != _seats[index].current_node_id.get_slice("|", 1):
		return _error(&"INVALID_TARGET")
	if _confirmation.has(index):
		return _error(&"ALREADY_CONFIRMED")
	var type: Variant = payload.get("type")
	if type == "leave":
		if payload.size() != 2:
			return _error(&"INVALID_COMMAND")
		_confirmation[index] = {}
		return _leave() if _confirmation.size() == _seats.size() else GameResult.success(null)
	if type not in ["buy_item", "remove_card"]:
		return _error(&"INVALID_COMMAND")
	var body := payload.duplicate(true)
	body.erase("node_id")
	body.erase("type")
	var result := _apply_run(index, type, body)
	return GameResult.success(null) if result.ok else result


func _confirm(index: int, action: String, payload: Dictionary, now: int) -> GameResult:
	var expected := {"rest": "rest.confirm", "event_personal": "event.confirm", "reward": "reward.confirm", "campaign_personal": "campaign.confirm"}
	if action != expected.get(phase):
		return _error(&"STALE_PHASE")
	if _confirmation.has(index):
		return _error(&"ALREADY_CONFIRMED")
	if phase == "campaign_personal" and _branch.begins_with("direction_"):
		if payload.get("option_id") == _branch:
			return _pay_for_direction(index, payload)
		if payload.get("option_id") != "skip":
			return _error(&"INVALID_TARGET")
	var checked := _personal_step(index, payload)
	if not checked.ok:
		return checked
	_confirmation[index] = payload.duplicate(true)
	if _confirmation.size() == _seats.size():
		return _resolve_confirmation()
	if deadline_at == 0:
		deadline_at = now + CoopProtocol.PERSONAL_WINDOW_MS
	return GameResult.success(null)


func _resolve_confirmation() -> GameResult:
	var used_service := false
	var is_service: bool = phase == "campaign_personal" and _seats[0].campaign.pending.kind == "service"
	for index in _seats.size():
		var payload: Dictionary = _confirmation.get(index, _default_choice(index))
		var checked := _personal_step(index, payload)
		if not checked.ok:
			return checked
		_commit(index, checked.data)
		used_service = used_service or is_service and payload.option_id in CampaignService.COUNTED_SERVICE_OPTIONS
	if used_service:
		for state in _seats:
			state.coop_used_services[state.current_node_id] = true
	if phase == "rest":
		_last_care.clear()
		for index in _seats.size():
			var payload: Dictionary = _confirmation.get(index, {})
			if payload.get("option_id") == "care":
				var target_index := _roster.find(payload.target_seat_no)
				var recipient := _seats[target_index].copy_for_write()
				var amount := floori(recipient.max_vitality * CoopProtocol.CARE_HEAL_PERCENT / 100.0)
				var before := recipient.vitality
				recipient.vitality = mini(recipient.max_vitality, recipient.vitality + amount)
				_seats[target_index] = recipient
				_last_care.append({
					"source_seat_no": _roster[index], "target_seat_no": payload.target_seat_no,
					"amount": recipient.vitality - before,
				})
	if phase in ["rest", "event_personal", "reward"] or (
		phase == "campaign_personal" and _seats[0].find_node(_seats[0].current_node_id).status == "active"
	):
		return _leave()
	return _advance()


func _pay_for_direction(payer: int, payload: Dictionary) -> GameResult:
	if payload.size() != 2:
		return _error(&"INVALID_COMMAND")
	var paid := _apply_run(payer, "choose_campaign", payload)
	if not paid.ok:
		return paid
	for index in _seats.size():
		if index == payer:
			continue
		var acknowledged := _apply_run(index, "choose_campaign", _default_choice(index))
		if not acknowledged.ok:
			return acknowledged
		var seat := _seats[index]
		seat.campaign.direction = _seats[payer].campaign.direction
		seat.campaign.direction_changed = true
		seat.campaign.history[-1].option_id = _branch
	return _leave()


func _personal_step(index: int, payload: Dictionary) -> GameResult:
	var state := _seats[index]
	var body := payload.duplicate(true)
	var type := ""
	match phase:
		"rest":
			if body.get("node_id") != state.current_node_id.get_slice("|", 1):
				return _error(&"INVALID_TARGET")
			var option: Variant = body.get("option_id")
			if option in ["care", "skip"]:
				if option == "care":
					var target: Variant = body.get("target_seat_no")
					if body.size() != 3 or not target is int or target == _roster[index] or not _care_targets.has(target):
						return _error(&"INVALID_TARGET")
				elif body.size() != 2:
					return _error(&"INVALID_COMMAND")
				var changed := state.copy_for_write()
				changed.find_node(changed.current_node_id).context = {"used": true, "option_id": option}
				return GameResult.success(RunStep.new(changed, [], null, null, _rng[index]))
			if option == "heal" and body.size() != 2:
				return _error(&"INVALID_COMMAND")
			body.node_id = state.current_node_id
			type = "take_rest"
		"event_personal":
			if body.get("event_instance_id") != _current_event_id() or body.get("option_id") not in [_branch, "skip"]:
				return _error(&"INVALID_TARGET")
			if body.option_id == "skip":
				if body.size() != 2:
					return _error(&"INVALID_COMMAND")
				var changed := state.copy_for_write()
				var event: EventState = changed.find_node(changed.current_node_id).context.event
				event.resolved_option_id = "leave"
				return GameResult.success(RunStep.new(changed, [], null, null, _rng[index]))
			body.event_instance_id = state.find_node(state.current_node_id).context.event.event_instance_id
			type = "choose_event"
		"reward":
			var offer: RewardOffer = state.pending_reward
			if body.get("offer_id") != offer.offer_id or body.get("option_id") not in ["claim", "skip"]:
				return _error(&"INVALID_TARGET")
			type = "claim_reward" if body.option_id == "claim" else "skip_reward"
			body.erase("option_id")
			if not body.has("item_id") and offer.items.size() == 1:
				body.item_id = offer.items[0].item_id
		"campaign_personal":
			type = "choose_campaign"
			# Changing academic direction is a team decision and needs an explicit payer.
			if str(body.get("option_id", "")).begins_with("direction_"):
				return _error(&"ACTION_UNAVAILABLE")
	return _service.apply(state, {"type": type, "payload": body}, _rng[index])


func _default_choice(index: int) -> Dictionary:
	var state := _seats[index]
	match phase:
		"rest":
			return {"node_id": state.current_node_id.get_slice("|", 1), "option_id": "skip"}
		"event_personal":
			return {"event_instance_id": _current_event_id(), "option_id": "skip"}
		"reward":
			return {"offer_id": state.pending_reward.offer_id, "option_id": "skip"}
		"campaign_personal":
			return {"offer_id": state.campaign.pending.offer_id, "option_id": "skip"}
	return {}


func _leave() -> GameResult:
	for index in _seats.size():
		var result := _apply_run(index, "leave_node", {"node_id": _seats[index].current_node_id})
		if not result.ok:
			return result
	return _advance()


func _advance() -> GameResult:
	var seat := _seats[0]
	var node := seat.find_node(seat.current_node_id)
	if not seat.outcome.is_empty():
		_set_phase("settled")
	elif not seat.campaign.pending.is_empty():
		var kind: String = seat.campaign.pending.kind
		var direction_service: bool = (
			kind == "service" and seat.term == 2 and node.layer >= 7 and not seat.campaign.direction_changed
		)
		_set_phase("campaign_vote" if kind in ["direction", "destination"] or direction_service else "campaign_personal")
	elif _battle != null:
		_set_phase("battle")
	elif seat.pending_reward is RewardOffer and not seat.pending_reward.is_complete():
		_set_phase("reward")
	elif node != null and node.status == "active":
		match node.kind:
			"event":
				_set_phase("event_vote")
			"rest":
				_set_phase("rest")
				for index in _seats.size():
					if _seats[index].vitality < _seats[index].max_vitality:
						_care_targets.append(_roster[index])
			"shop":
				_set_phase("shop")
			_:
				return _error(&"INVALID_PHASE")
	else:
		_set_phase("route_vote")
	return GameResult.success(null)


func _set_phase(next: String) -> void:
	phase = next
	_serial += 1
	phase_id = "%s:%d" % [phase, _serial]
	deadline_at = 0
	_votes.clear()
	_confirmation.clear()
	_care_targets.clear()
	_branch = ""


func _apply_run(index: int, type: String, payload: Dictionary) -> GameResult:
	var result := _service.apply(_seats[index], {"type": type, "payload": payload}, _rng[index])
	if result.ok:
		_commit(index, result.data)
	return result


func _commit(index: int, step: RunStep) -> void:
	_seats[index] = step.state
	_rng[index] = step.rng_states


func view(seat_no: int, live: bool = true) -> Dictionary:
	var index := seat_no - 1
	var player := _seats[index]
	var info := _catalog.get_info()
	var map := CampaignProgression.year_info(player, player.term)
	map.erase("seed")
	var seat_view := _seat_view(index, player)
	var route: Array[Dictionary] = []
	if phase == "settled":
		for id: String in player.node_path:
			var visited := player.find_node(id)
			if visited != null:
				var entry := CampaignProgression.metadata(player, id)
				route.append({"id": id.get_slice("|", 1), "year": visited.term,
					"layer": visited.layer, "kind": visited.kind, "title": entry.get("title", "")})
	var team: Array[Dictionary] = []
	for i in _seats.size():
		team.append({
			"seat_no": _roster[i], "vitality": _seats[i].vitality,
			"max_vitality": _seats[i].max_vitality,
		})
	var room_view := {
		"phase": phase, "deadline_at": deadline_at, "vote_counts": _vote_counts(),
		"vote": _votes.get(index), "last_vote": _last_vote.duplicate(true),
		"rules_version": CoopProtocol.RULES_VERSION, "manifest_id": info.id,
		"content_version": info.content_version, "content_hash": info.content_hash,
		"map_version": player.campaign.map_version, "campaign_version": player.campaign.version,
		"rng_version": GameConstants.RANDOM_ALGORITHM_VERSION,
		"reachable_node_ids": _vote_options() if phase == "route_vote" else [],
		"vote_options": _vote_options(),
		"year": player.term,
		"current_node_id": player.current_node_id.get_slice("|", 1),
		"node_path": player.node_path.map(func(id): return str(id).get_slice("|", 1)),
		"map": map, "team": team, "result_route": route,
		"route_nodes": seat_view.route_nodes,
		"event_instance_id": _current_event_id() if phase in ["event_vote", "event_personal"] else null,
		"event_branch": _branch if phase == "event_personal" else "",
		"direction_change": _branch if phase == "campaign_personal" else "",
		"personal": seat_view.personal, "confirmation": _confirmation.get(index, {}).duplicate(true),
		"confirmed_seats": _confirmation.keys().map(func(i): return _roster[i]),
		"care_targets": _care_targets.filter(func(no): return no != _roster[index]),
		"care_results": _last_care.duplicate(true),
		"battle": _battle_view(seat_no, live) if _battle != null else null,
	}
	if live:
		room_view["voted_seats"] = _votes.keys().map(func(i): return _roster[i])
	if live:
		room_view["end_action_version"] = _end_action_version
		room_view["relic_capacity_version"] = _relic_capacity_version
	return room_view


func _seat_view(index: int, player: RunState) -> Dictionary:
	var cached: Dictionary = _seat_views.get(index, {})
	if cached.get("state") != player:
		var source := _service.make_view(player)
		var personal := {}
		for field in [
			"character_id", "vitality", "max_vitality", "money", "cards", "relics",
			"shop", "event", "rest", "pending_reward", "campaign_offer", "outcome", "relic_slots",
		]:
			personal[field] = source.get(field)
		personal["graduation"] = str(player.campaign.get("destination", "")) if player.outcome == "won" else ""
		for node: Dictionary in source.nodes:
			node.node_id = str(node.node_id).get_slice("|", 1)
			node.next_ids = node.next_ids.map(func(id): return str(id).get_slice("|", 1))
			node.erase("event_definition_id")
		cached = {"state": player, "view": {"personal": personal, "route_nodes": source.nodes}}
		_seat_views[index] = cached
	return cached.view.duplicate(true)


func _battle_view(seat_no: int, live: bool) -> Dictionary:
	var battle := _battle.view(seat_no, live)
	for teammate: Dictionary in battle.team:
		teammate.seat_no = _roster[teammate.seat_no - 1]
	for task: Dictionary in battle.tasks:
		if task.target_seat_no != null:
			task.target_seat_no = _roster[task.target_seat_no - 1]
	if battle.pending_seat_no != 0:
		battle.pending_seat_no = _roster[battle.pending_seat_no - 1]
	return battle


func _copy() -> CoopRun:
	var work := CoopRun.new(_catalog)
	work.match_id = match_id
	work.phase = phase
	work.phase_id = phase_id
	work.deadline_at = deadline_at
	work._seats.assign(_seats)
	work._seat_views = _seat_views.duplicate()
	work._roster.assign(_roster)
	work._rng.assign(_rng)
	work._battle = _battle
	work._random_targets = _random_targets
	work._end_action_version = _end_action_version
	work._relic_capacity_version = _relic_capacity_version
	work._serial = _serial
	work._votes = _votes.duplicate()
	work._confirmation = _confirmation.duplicate(true)
	work._care_targets.assign(_care_targets)
	work._branch = _branch
	work._last_vote = _last_vote.duplicate(true)
	work._last_care.assign(_last_care.duplicate(true))
	work._vote_seed = _vote_seed
	work._vote_state = _vote_state
	work._preview_secret = _preview_secret
	return work


static func _error(code: StringName) -> GameResult:
	return GameResult.failure(ApiError.new(code, "coop.run." + str(code).to_lower()))
