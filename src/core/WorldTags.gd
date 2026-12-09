class_name WorldTags
extends RefCounted

const NONE: int = 0
const FLAMMABLE: int = 1 << 0
const BREAKABLE: int = 1 << 1
const ENTERABLE: int = 1 << 2
const OWNABLE: int = 1 << 3
const DRIVABLE: int = 1 << 4
const SELLABLE: int = 1 << 5
const EDIBLE: int = 1 << 6
const CARRYABLE: int = 1 << 7
const LOCKABLE: int = 1 << 8
const RIDEABLE: int = 1 << 9
const TALKABLE: int = 1 << 10
const HIDEABLE: int = 1 << 11

const _NAME_TO_BIT: Dictionary = {
	"FLAMMABLE": FLAMMABLE,
	"BREAKABLE": BREAKABLE,
	"ENTERABLE": ENTERABLE,
	"OWNABLE": OWNABLE,
	"DRIVABLE": DRIVABLE,
	"SELLABLE": SELLABLE,
	"EDIBLE": EDIBLE,
	"CARRYABLE": CARRYABLE,
	"LOCKABLE": LOCKABLE,
	"RIDEABLE": RIDEABLE,
	"TALKABLE": TALKABLE,
	"HIDEABLE": HIDEABLE,
}

const _ORDERED_BITS: Array[int] = [
	FLAMMABLE,
	BREAKABLE,
	ENTERABLE,
	OWNABLE,
	DRIVABLE,
	SELLABLE,
	EDIBLE,
	CARRYABLE,
	LOCKABLE,
	RIDEABLE,
	TALKABLE,
	HIDEABLE,
]

const _ORDERED_NAMES: Array[String] = [
	"FLAMMABLE",
	"BREAKABLE",
	"ENTERABLE",
	"OWNABLE",
	"DRIVABLE",
	"SELLABLE",
	"EDIBLE",
	"CARRYABLE",
	"LOCKABLE",
	"RIDEABLE",
	"TALKABLE",
	"HIDEABLE",
]


static func from_names(names: PackedStringArray) -> int:
	var mask: int = NONE
	for raw_name: String in names:
		var key: String = raw_name.strip_edges().to_upper()
		if _NAME_TO_BIT.has(key):
			mask |= int(_NAME_TO_BIT[key])
	return mask


static func has_all(mask: int, required: int) -> bool:
	return (mask & required) == required


static func has_any(mask: int, any_mask: int) -> bool:
	return (mask & any_mask) != 0


static func to_names(mask: int) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for i: int in range(_ORDERED_BITS.size()):
		if (mask & _ORDERED_BITS[i]) != 0:
			result.append(_ORDERED_NAMES[i])
	return result
