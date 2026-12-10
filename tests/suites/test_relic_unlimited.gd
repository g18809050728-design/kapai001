extends RefCounted

var _failures: Array[String] = []
var _checks := 0


func run() -> Array[String]:
	var catalog := ContentDB.new("res://data/four_year")
	_check(catalog.load(RelicPilot.ROSTER).ok, "production RX catalog loads")
	var service := RunService.new(catalog)
	var created := service.create(StartRunRequest.new("P01", &"normal", RelicPilot.ROSTER, "42"))
	_check(created.ok, "new official run starts")
	if not created.ok:
		return _failures
	var run: RunState = created.data.state
	_check(run.relic_capacity_version == 2, "official run freezes unlimited capacity")
	var resolver := TransactionResolver.new(catalog)
	var definitions := ["RX-C01", "RX-C02", "RX-C03", "RX-C04", "RX-C05", "RX-C06"]
	for definition_id in definitions:
		var valid := resolver.validate_relic(run, definition_id, "", RelicCapacity.limit(run, service._rules(run)))
		_check(valid.ok, "distinct relic %s can be acquired beyond three" % definition_id)
		if valid.ok:
			resolver.add_relic(run, definition_id, "", valid.data)
	_check(run.relics.size() == 6 and run.validate(-1).is_empty(), "all six unique items stay equipped with stable slots")
	_check(service.make_view(run).relic_slots == -1, "public view explicitly represents unlimited capacity")
	var encoded := RunCodec.encode(run)
	var decoded := RunCodec.decode(encoded.data, catalog) if encoded.ok else encoded
	_check(decoded.ok and decoded.data.relic_capacity_version == 2 and decoded.data.relics.size() == 6, "six items survive save and continue")
	var battle_cards: Array[Dictionary] = []
	for card in run.cards:
		battle_cards.append({"card_id": card.card_id, "definition_id": card.definition_id, "upgrade_level": card.upgrade_level})
	var battle_input := {"battle_id": "unlimited-relic-battle", "node_id": "unlimited-relic-node", "encounter_id": "N01", "character_id": run.character_id, "difficulty": run.difficulty, "vitality": run.vitality, "max_vitality": run.max_vitality, "cards": battle_cards, "relics": run.relics.map(func(item): return item.definition_id), "rng_state": created.data.rng_states.duplicate(true)}
	var combat := BattleEngine.new(catalog).begin(battle_input)
	_check(combat.ok and combat.data.state.relics.size() == 6, "battle accepts all equipped triggers above three")
	if combat.ok:
		var battle_record := BattleCodec.encode(combat.data.state)
		var restored_battle := BattleCodec.decode(battle_record.data, catalog, -1) if battle_record.ok else battle_record
		_check(restored_battle.ok and restored_battle.data.relics == battle_input.relics, "battle save and reload keeps trigger order and count")
	var old_single: Dictionary = run.to_dictionary()
	old_single.erase("relic_capacity_version")
	var upgraded := RunCodec.decode(old_single, catalog)
	_check(upgraded.ok and upgraded.data.relic_capacity_version == 2, "old official single-player save upgrades on decoded copy")
	_check(not resolver.validate_relic(run, "RX-C07", run.relics[0].relic_id, -1).ok, "replacement is rejected in unlimited mode")
	_check(not resolver.validate_relic(run, "RX-C01", "", -1).ok, "same definition remains unique")
	var rewards := CampaignService.new(catalog)
	var candidates: Array = catalog.get_info().enabled.relic.filter(func(id): return RelicPilot.owns_definition(str(id), "P01") and not run.relics.any(func(item): return item.definition_id == id))
	for index in 3:
		var offer_id := "unlimited-offer-%d" % index
		run.campaign.pending = {"offer_id": offer_id, "kind": "relic", "source_node_id": "", "candidates": [candidates[index]]}
		run.campaign.triggered.append(offer_id)
		var claim := rewards.choose(run, {"offer_id": offer_id, "option_id": "claim", "candidate_id": candidates[index]})
		_check(claim.ok, "annual reward equips item beyond three")
	_check(run.relics.size() == 9, "multiple reward sources accumulate without replacement")
	var stale_replacement := run.copy_for_write()
	stale_replacement.campaign.pending = {"offer_id": "bad-replacement", "kind": "relic", "source_node_id": "", "candidates": [candidates[3]]}
	stale_replacement.campaign.triggered.append("bad-replacement")
	_check(not rewards.choose(stale_replacement, {"offer_id": "bad-replacement", "option_id": "claim", "candidate_id": candidates[3], "replace_relic_id": run.relics[0].relic_id}).ok, "stale replacement cannot remove an equipped item")
	var legacy_coop := run.copy_for_write()
	legacy_coop.run_id = "coop_legacy_fixture"
	legacy_coop.relic_capacity_version = 1
	legacy_coop.relics.resize(3)
	legacy_coop.nodes = CampaignProgression.expected_nodes(legacy_coop)
	var legacy_loaded := RunCodec.decode(legacy_coop.to_dictionary(), catalog)
	_check(legacy_loaded.ok and legacy_loaded.data.relic_capacity_version == 1 and legacy_loaded.data.relics.size() == 3, "legacy coop save retains three-slot capability: " + (str(legacy_loaded.error.to_dictionary()) if legacy_loaded.error else "state mismatch"))
	var roles: Array[String] = ["P01", "P04"]
	var started := CoopRun.start(catalog, "3cfb380e-e05a-4359-8ffa-a8675167e4cd", "42", roles, [1, 2], true, 2, 2)
	_check(started.ok, "new coop match starts with explicit capability")
	if started.ok:
		_check(started.data._relic_capacity_version == 2 and started.data._seats.all(func(seat): return seat.relic_capacity_version == 2), "coop seats share frozen unlimited capability")
		_check(int(started.data.view(1).personal.relic_slots) == -1, "coop live view reports unlimited equipment")
		var checkpoint := CoopCheckpoint.capture(_lobby_with_match(catalog, started.data), "3cfb380e-e05a-4359-8ffa-a8675167e4cd", catalog)
		var restored_room := CoopCheckpoint.restore_room(checkpoint, "3cfb380e-e05a-4359-8ffa-a8675167e4cd", catalog)
		_check(restored_room.ok and restored_room.data._match._relic_capacity_version == 2, "checkpoint reload preserves unlimited match capability")
	var legacy_started := CoopRun.start(catalog, "4c780723-60bc-47c2-a940-d5b703f90573", "42", roles, [1, 2])
	_check(legacy_started.ok and legacy_started.data._relic_capacity_version == 1, "missing allocation capability stays legacy")
	print("UNLIMITED_RELIC_CHECKS=", JSON.stringify({"checks": _checks, "failures": _failures}))
	return _failures


func _check(ok: bool, message: String) -> void:
	_checks += 1
	if not ok:
		_failures.append(message)


func _lobby_with_match(catalog: ContentDB, match: CoopRun) -> CoopLobby:
	var room := CoopLobby.new("3cfb380e-e05a-4359-8ffa-a8675167e4cd", catalog)
	room._match = match
	room._roster.assign([1, 2])
	return room
