extends SceneTree

const BASELINE := "res://tests/fixtures/coop/production.json"

var _failures: Array[String] = []
var _checks := 0


func _initialize() -> void:
	_verify.call_deferred()


func _verify() -> void:
	var expected = RunCodec.normalize_numbers(JSON.parse_string(FileAccess.get_file_as_string(BASELINE)))
	var loaded := GameSession.load_production_content()
	if not loaded.ok or not expected is Dictionary:
		push_error("Coop catalog or frozen baseline could not be loaded")
		quit(1)
		return
	var catalog: ContentDB = loaded.data
	var info := catalog.get_info()
	var authority := CoopAuthority.new(catalog)
	var metadata := authority.handle({"op": "info"})
	var session := GameSession.new()
	var solo_setup := session.get_setup_options()
	session.free()
	if not solo_setup.ok:
		push_error(JSON.stringify(solo_setup.error.to_dictionary()))
		quit(1)
		return
	var solo: Dictionary = solo_setup.data.manifests[0]
	for key in ["manifest_id", "content_version", "content_hash", "map_version"]:
		_check(metadata[key] == expected[key], key)
	_check(solo.id == metadata.manifest_id, "same default manifest as solo setup")
	_check(solo.content_hash == info.content_hash, "same content hash as solo setup")
	_check(solo.content_version == info.content_version, "same content version as solo setup")
	_check(info.ruleset_id == expected.ruleset_id, "same ruleset as frozen manifest")
	_check(info.enabled.keys().size() == expected.enabled.keys().size(), "definition kinds")
	for kind in expected.enabled:
		var enabled: Array = info.enabled.get(kind, []).duplicate()
		enabled.sort()
		_check(enabled == expected.enabled[kind], "exact %s IDs" % kind)
		for id in enabled:
			var definition := catalog.get_definition(kind, id)
			_check(definition.ok and definition.data.id == id, "enabled reference %s/%s" % [kind, id])
	var rules: Dictionary = catalog.get_definition("ruleset", info.ruleset_id).data
	for key in ["minimum_deck_size", "rest_heal_percent", "max_card_upgrades"]:
		_check(rules.run[key] == expected[key], key)
	_verify_openings(catalog, expected)
	for message in _failures:
		push_error(message)
	print("Coop G2 content: %d checks, %d failures, %s" % [_checks, _failures.size(), info.content_hash])
	quit(0 if _failures.is_empty() and _checks > 0 else 1)


func _verify_openings(catalog: ContentDB, expected: Dictionary) -> void:
	var service := RunService.new(catalog)
	var solo_map := {}
	for character in expected.enabled.character:
		var result := service.create({
			"character_id": character, "difficulty": "normal", "manifest_id": expected.manifest_id,
			"seed": "42",
		})
		_check(result.ok, "create run for " + character)
		if not result.ok:
			continue
		var run: RunState = result.data.state
		_check(run.campaign.version == expected.campaign_version, "campaign version")
		_check(run.campaign.map_version == expected.map_version, "run map version")
		_check(result.data.rng_states.algorithm_version == expected.rng_version, "random version")
		_check(result.data.rng_states.streams.keys() == RandomSource.STREAMS, "original stream names")
		_check(run.cards.size() == 12 and run.relics.is_empty(), "starter loadout " + character)
		var definition: Dictionary = catalog.get_definition("character", character).data
		_check(run.cards.slice(-2).map(func(card): return card.definition_id) == definition.starter_cards, "starter definitions " + character)
		if solo_map.is_empty():
			solo_map = run.campaign.years[0]
		_check(run.campaign.years[0] == solo_map, "same team map input " + character)
		_check(run.campaign.years[0].layers == expected.layers[0], "first year length")


func _check(ok: bool, description: String) -> void:
	_checks += 1
	if not ok:
		_failures.append(description)
