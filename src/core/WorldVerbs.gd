class_name WorldVerbs
extends RefCounted

enum Verb {
	USE,
	ENTER,
	TAKE,
	BREAK,
	BURN,
	BUY,
	SELL,
	HIDE,
	DRIVE,
	RIDE,
	REPAIR,
	PAINT,
	TALK,
	FOLLOW,
	TRADE,
}

const _NAME_TO_VERB: Dictionary = {
	"USE": Verb.USE,
	"ENTER": Verb.ENTER,
	"TAKE": Verb.TAKE,
	"BREAK": Verb.BREAK,
	"BURN": Verb.BURN,
	"BUY": Verb.BUY,
	"SELL": Verb.SELL,
	"HIDE": Verb.HIDE,
	"DRIVE": Verb.DRIVE,
	"RIDE": Verb.RIDE,
	"REPAIR": Verb.REPAIR,
	"PAINT": Verb.PAINT,
	"TALK": Verb.TALK,
	"FOLLOW": Verb.FOLLOW,
	"TRADE": Verb.TRADE,
}

const _VERB_NAMES: Array[String] = [
	"USE",
	"ENTER",
	"TAKE",
	"BREAK",
	"BURN",
	"BUY",
	"SELL",
	"HIDE",
	"DRIVE",
	"RIDE",
	"REPAIR",
	"PAINT",
	"TALK",
	"FOLLOW",
	"TRADE",
]


static func verb_from_name(vname: String) -> int:
	var key: String = vname.strip_edges().to_upper()
	if _NAME_TO_VERB.has(key):
		return int(_NAME_TO_VERB[key])
	return -1


static func verb_name(verb: int) -> String:
	if verb >= 0 and verb < _VERB_NAMES.size():
		return _VERB_NAMES[verb]
	return ""


static func required_tag_for_verb(verb: int) -> int:
	match verb:
		Verb.ENTER:
			return WorldTags.ENTERABLE
		Verb.TAKE:
			return WorldTags.CARRYABLE
		Verb.BREAK:
			return WorldTags.BREAKABLE
		Verb.BURN:
			return WorldTags.FLAMMABLE
		Verb.BUY, Verb.SELL:
			return WorldTags.SELLABLE
		Verb.HIDE:
			return WorldTags.HIDEABLE
		Verb.DRIVE:
			return WorldTags.DRIVABLE
		Verb.RIDE:
			return WorldTags.RIDEABLE
		Verb.TALK:
			return WorldTags.TALKABLE
		_:
			return WorldTags.NONE
