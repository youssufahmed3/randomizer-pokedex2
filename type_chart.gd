class_name TypeChart
extends RefCounted
## Type effectiveness for a defending Pokemon, following the rules of the log's generation:
## Gen 1 (no Dark/Steel, Ghost can't hit Psychic, Bug/Poison 2x each other, Ice 1x vs Fire),
## Gen 2-5 (Steel resists Ghost and Dark), Gen 6+ (Fairy).

const TYPES = ["NORMAL", "FIGHTING", "FLYING", "POISON", "GROUND", "ROCK", "BUG", "GHOST", "STEEL",
	"FIRE", "WATER", "GRASS", "ELECTRIC", "PSYCHIC", "ICE", "DRAGON", "DARK", "FAIRY"]

# Gen 6+ chart: attacking type -> {defending type: multiplier} (only non-1x entries).
const CHART = {
	"NORMAL": {"ROCK": 0.5, "GHOST": 0.0, "STEEL": 0.5},
	"FIGHTING": {"NORMAL": 2.0, "FLYING": 0.5, "POISON": 0.5, "ROCK": 2.0, "BUG": 0.5, "GHOST": 0.0, "STEEL": 2.0, "PSYCHIC": 0.5, "ICE": 2.0, "DARK": 2.0, "FAIRY": 0.5},
	"FLYING": {"FIGHTING": 2.0, "ROCK": 0.5, "BUG": 2.0, "STEEL": 0.5, "GRASS": 2.0, "ELECTRIC": 0.5},
	"POISON": {"POISON": 0.5, "GROUND": 0.5, "ROCK": 0.5, "GHOST": 0.5, "STEEL": 0.0, "GRASS": 2.0, "FAIRY": 2.0},
	"GROUND": {"FLYING": 0.0, "POISON": 2.0, "ROCK": 2.0, "BUG": 0.5, "STEEL": 2.0, "FIRE": 2.0, "GRASS": 0.5, "ELECTRIC": 2.0},
	"ROCK": {"FIGHTING": 0.5, "FLYING": 2.0, "GROUND": 0.5, "BUG": 2.0, "STEEL": 0.5, "FIRE": 2.0, "ICE": 2.0},
	"BUG": {"FIGHTING": 0.5, "FLYING": 0.5, "POISON": 0.5, "GHOST": 0.5, "STEEL": 0.5, "FIRE": 0.5, "GRASS": 2.0, "PSYCHIC": 2.0, "DARK": 2.0, "FAIRY": 0.5},
	"GHOST": {"NORMAL": 0.0, "GHOST": 2.0, "PSYCHIC": 2.0, "DARK": 0.5},
	"STEEL": {"ROCK": 2.0, "STEEL": 0.5, "FIRE": 0.5, "WATER": 0.5, "ELECTRIC": 0.5, "ICE": 2.0, "FAIRY": 2.0},
	"FIRE": {"ROCK": 0.5, "BUG": 2.0, "STEEL": 2.0, "FIRE": 0.5, "WATER": 0.5, "GRASS": 2.0, "ICE": 2.0, "DRAGON": 0.5},
	"WATER": {"GROUND": 2.0, "ROCK": 2.0, "FIRE": 2.0, "WATER": 0.5, "GRASS": 0.5, "DRAGON": 0.5},
	"GRASS": {"FLYING": 0.5, "POISON": 0.5, "GROUND": 2.0, "ROCK": 2.0, "BUG": 0.5, "STEEL": 0.5, "FIRE": 0.5, "WATER": 2.0, "GRASS": 0.5, "DRAGON": 0.5},
	"ELECTRIC": {"FLYING": 2.0, "GROUND": 0.0, "WATER": 2.0, "GRASS": 0.5, "ELECTRIC": 0.5, "DRAGON": 0.5},
	"PSYCHIC": {"FIGHTING": 2.0, "POISON": 2.0, "STEEL": 0.5, "PSYCHIC": 0.5, "DARK": 0.0},
	"ICE": {"FLYING": 2.0, "GROUND": 2.0, "STEEL": 0.5, "FIRE": 0.5, "WATER": 0.5, "GRASS": 2.0, "ICE": 0.5, "DRAGON": 2.0},
	"DRAGON": {"STEEL": 0.5, "DRAGON": 2.0, "FAIRY": 0.0},
	"DARK": {"FIGHTING": 0.5, "GHOST": 2.0, "PSYCHIC": 2.0, "DARK": 0.5, "FAIRY": 0.5},
	"FAIRY": {"FIGHTING": 2.0, "POISON": 0.5, "STEEL": 0.5, "FIRE": 0.5, "DRAGON": 2.0, "DARK": 2.0},
}

static func attacking_types(gen: int) -> Array:
	var types = TYPES.duplicate()
	if gen < 6:
		types.erase("FAIRY")
	if gen == 1:
		types.erase("DARK")
		types.erase("STEEL")
	return types

static func multiplier(attack: String, defend: String, gen: int) -> float:
	if gen < 6 and (attack == "FAIRY" or defend == "FAIRY"):
		return 1.0
	if gen < 6 and defend == "STEEL" and (attack == "GHOST" or attack == "DARK"):
		return 0.5
	if gen == 1:
		if attack == "GHOST" and defend == "PSYCHIC": return 0.0
		if attack == "BUG" and defend == "POISON": return 2.0
		if attack == "POISON" and defend == "BUG": return 2.0
		if attack == "ICE" and defend == "FIRE": return 1.0
	return CHART.get(attack, {}).get(defend, 1.0)

# {attacking type: total multiplier} against a Pokemon with the given types.
static func defensive_matchups(types: Array, gen: int) -> Dictionary:
	var result = {}
	var defenders = []
	for t in types:
		if not t.is_empty() and not defenders.has(t):
			defenders.append(t)
	for attack in attacking_types(gen):
		var m = 1.0
		for d in defenders:
			m *= multiplier(attack, d, gen)
		result[attack] = m
	return result

# Abilities that change what hits a Pokemon, as {name: [description, minimum generation]}.
const ABILITY_EFFECTS = {
	"LEVITATE": ["immune to Ground", 3],
	"FLASH FIRE": ["immune to Fire", 3],
	"WATER ABSORB": ["immune to Water", 3],
	"VOLT ABSORB": ["immune to Electric", 3],
	"MOTOR DRIVE": ["immune to Electric", 4],
	"LIGHTNING ROD": ["immune to Electric", 5],
	"LIGHTNINGROD": ["immune to Electric", 5],
	"STORM DRAIN": ["immune to Water", 5],
	"SAP SIPPER": ["immune to Grass", 5],
	"DRY SKIN": ["immune to Water, Fire hits harder", 4],
	"THICK FAT": ["Fire and Ice do half", 3],
	"HEATPROOF": ["Fire does half", 4],
	"WONDER GUARD": ["only super-effective moves hit", 3],
	"FILTER": ["super-effective hits do less", 4],
	"SOLID ROCK": ["super-effective hits do less", 4],
	"FLUFFY": ["contact does half, Fire hits harder", 7],
	"WATER BUBBLE": ["Fire does half", 7],
}

static func ability_note(ability: String, gen: int) -> String:
	var effect = ABILITY_EFFECTS.get(ability.to_upper(), [])
	if effect.is_empty() or gen < effect[1]:
		return ""
	return effect[0]

# Generation from the PokeAPI version group the app already detects ("9" = Platinum -> 4).
static func generation_from_version_group(version_group: String) -> int:
	var vg = int(version_group) if version_group.is_valid_int() else 0
	if vg <= 0: return 4
	if vg <= 2: return 1
	if vg <= 4: return 2
	if vg <= 7: return 3
	if vg <= 10: return 4
	if vg <= 14: return 5
	if vg <= 16: return 6
	return 7
