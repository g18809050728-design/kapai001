class_name RelicCapacity
extends RefCounted

## Capability 1 reads the historical ruleset; 2 equips every distinct RX relic.
const UNLIMITED := -1


static func limit(run: RunState, rules: Dictionary) -> int:
	return UNLIMITED if run.relic_capacity_version == 2 else int(rules.run.relic_slots)


static func full(count: int, slots: int) -> bool:
	return slots >= 0 and count >= slots


static func view_full(data: Dictionary) -> bool:
	return full(data.get("relics", []).size(), int(data.get("relic_slots", 3)))


static func caption(count: int, slots: int) -> String:
	return "%d 件 · 无上限" % count if slots < 0 else "%d / %d 件" % [count, slots]


static func rules_for(run: RunState, rules: Dictionary) -> Dictionary:
	if run.relic_capacity_version != 2:
		return rules
	var result := rules.duplicate(true)
	result.run.relic_slots = UNLIMITED
	return result
