class_name CoopProtocol
extends RefCounted

const VERSION := 1
const RULES_VERSION := 1
const MIN_SEATS := 2
const MAX_SEATS := 4
const VOTE_WINDOW_MS := 30_000
const PERSONAL_WINDOW_MS := 60_000
const BATTLE_DISCONNECT_MS := 60_000
const SUSPENSION_EXPIRY_MS := 7 * 24 * 60 * 60 * 1000
const CARE_HEAL_PERCENT := 15
const MAX_REVISION := 9_007_199_254_740_991

const COMMAND_FIELDS := [
	"type", "protocol_version", "room_id", "match_id", "command_id", "phase_id",
	"expected_revision", "expected_seat_revision", "action", "payload",
]


static func uuid(value: Variant) -> bool:
	if not value is String or value.length() != 36:
		return false
	for index in value.length():
		if index in [8, 13, 18, 23]:
			if value[index] != "-":
				return false
		elif not "0123456789abcdef".contains(value[index]):
			return false
	return true


static func new_uuid() -> String:
	var bytes := Crypto.new().generate_random_bytes(16)
	bytes[6] = (bytes[6] & 15) | 64
	bytes[8] = (bytes[8] & 63) | 128
	var hex := bytes.hex_encode()
	return "%s-%s-%s-%s-%s" % [
		hex.substr(0, 8), hex.substr(8, 4), hex.substr(12, 4),
		hex.substr(16, 4), hex.substr(20),
	]


static func valid_envelope(command: Dictionary) -> bool:
	return (
		command.size() == COMMAND_FIELDS.size()
		and command.has_all(COMMAND_FIELDS)
		and command.type == "command"
		and command.protocol_version is int
		and uuid(command.room_id)
		and (command.match_id == null or uuid(command.match_id))
		and uuid(command.command_id)
		and command.phase_id is String
		and command.phase_id.length() in range(1, 65)
		and revision(command.expected_revision)
		and revision(command.expected_seat_revision)
		and command.action is String
		and command.action.length() in range(1, 65)
		and command.payload is Dictionary
	)


static func revision(value: Variant) -> bool:
	return value is int and value >= 0 and value <= MAX_REVISION


static func failure(code: String, revision_no: int = 0) -> Dictionary:
	return {"accepted": false, "error": code, "revision": revision_no}
