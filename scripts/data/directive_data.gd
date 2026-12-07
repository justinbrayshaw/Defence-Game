class_name DirectiveData
extends RefCounted

const DIRECTIVES: Array[Dictionary] = [
	{
		"id": "austerity",
		"short": "AUSTERITY",
		"title": "Municipal Concrete Austerity Act",
		"desc": "All concrete foundations are legally permanent. Turret selling is prohibited (NO REFUND); starting cash increased by +12%.",
		"valuation_bonus": 0.10,
	},
	{
		"id": "procurement",
		"short": "REDACTED x2",
		"title": "Subcommittee Procurement Freeze",
		"desc": "Redacts 2 of 7 weapon systems for this sector (Vulcan MG and at least two anti-air systems always remain authorized).",
		"valuation_bonus": 0.16,
	},
	{
		"id": "bus_lane",
		"short": "DEREGULATED",
		"title": "Express Bus-Lane Deregulation",
		"desc": "All ground and air hostiles move +20% faster. Hellfire Air Strike cooldown is reduced by 20% (28.8s).",
		"valuation_bonus": 0.14,
	},
	{
		"id": "fog_of_committee",
		"short": "NO INTEL",
		"title": "Classified Threat Redaction Order",
		"desc": "Next-Wave Intel hides upcoming unit counts and threat classifications under subcommittee secrecy mandate.",
		"valuation_bonus": 0.10,
	},
	{
		"id": "subsidy_armor",
		"short": "HVY PLATING",
		"title": "Foreign Reactive-Armor Tariff Loophole",
		"desc": "All enemies gain +10% flat armor (max 82%) and APS Trophy shields gain +35% capacity and regen.",
		"valuation_bonus": 0.18,
	},
	{
		"id": "glass_hq",
		"short": "1-HP CONSERVATORY",
		"title": "Single-Glazed Heritage Conservatory HQ",
		"desc": "Command HQ starts at 1/1 Integrity regardless of difficulty. A single unauthorized vehicular or aerial leak is instant defeat.",
		"valuation_bonus": 0.24,
	},
]

static func get_all_directives() -> Array[Dictionary]:
	return DIRECTIVES

static func get_directive_by_id(id: String) -> Dictionary:
	for d in DIRECTIVES:
		if String(d["id"]) == id:
			return d
	return {}

static func compute_bonus_sum(active_ids: Array[String]) -> float:
	var total: float = 0.0
	for id in active_ids:
		var d := get_directive_by_id(id)
		if not d.is_empty():
			total += float(d["valuation_bonus"])
	return total

static func compute_bonus_pct(active_ids: Array[String]) -> int:
	return int(round(compute_bonus_sum(active_ids) * 100.0))

static func compute_effective_start_cash(base_start_cash: int, active_ids: Array[String]) -> int:
	if active_ids.has("austerity"):
		return int(round(float(base_start_cash) * 1.12 / 5.0)) * 5
	return base_start_cash

# Deterministic per-sector procurement ban that NEVER bans VULCAN, NEVER bans both
# MISSILE and LASER, and always leaves at least 3 anti-air capable systems available.
static func get_banned_turrets(map_id: String) -> Array[TurretData.TurretType]:
	var pool_a: Array[TurretData.TurretType] = [
		TurretData.TurretType.MISSILE,
		TurretData.TurretType.LASER,
		TurretData.TurretType.DRONE,
	]
	var pool_b: Array[TurretData.TurretType] = [
		TurretData.TurretType.CRYO,
		TurretData.TurretType.CANNON,
		TurretData.TurretType.MLRS,
	]
	var h: int = absi(map_id.hash())
	var pick_a: TurretData.TurretType = pool_a[h % pool_a.size()]
	var pick_b: TurretData.TurretType = pool_b[(int(h / 7) + map_id.length()) % pool_b.size()]
	return [pick_a, pick_b]

static func get_banned_turret_names(map_id: String) -> String:
	var banned := get_banned_turrets(map_id)
	var names: PackedStringArray = PackedStringArray()
	for t_type in banned:
		var cfg := TurretData.get_config(t_type)
		names.append(String(cfg.get("name", "UNKNOWN")))
	return ", ".join(names)
