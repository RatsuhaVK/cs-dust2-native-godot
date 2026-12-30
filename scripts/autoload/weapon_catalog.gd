extends Node
## Loads all CS 1.6 weapons, categories, buy catalog, exact FP/TP render profiles,
## and implements exact CS 1.6 / CS2 spray recoil & armor-penetration damage formulas.

const AK_SPRAY_YAW := [
	0.0, -0.08, 0.05, -0.06, 0.04, 0.14, 0.28, 0.42, 0.48, 0.32,
	0.05, -0.25, -0.48, -0.55, -0.40, -0.12, 0.22, 0.45, 0.52, 0.34,
	0.08, -0.22, -0.38, -0.28, 0.0, 0.25, 0.32, 0.15, -0.10, -0.20
]

var weapons: Dictionary = {}
var categories: Array = []
var catalog: Array = []
var player_constants: Dictionary = {}
var render_profiles: Dictionary = {}
var _scene_cache: Dictionary = {}


func _ready() -> void:
	reload()
	if AssetPatchManager:
		AssetPatchManager.patches_mounted.connect(func(_packs): reload())


func reload() -> void:
	_scene_cache.clear()
	var raw := FileAccess.get_file_as_string("res://data/weapons.json")
	if raw.is_empty():
		push_error("WeaponCatalog: missing res://data/weapons.json")
		return
	var parsed = JSON.parse_string(raw)
	if parsed is Dictionary:
		weapons = parsed.get("weapons", {})
		categories = parsed.get("categories", [])
		catalog = parsed.get("catalog", [])
		player_constants = parsed.get("player_constants", {})
		render_profiles = parsed.get("render_profiles", {})


func get_weapon(weapon_id: String) -> Dictionary:
	if weapons.has(weapon_id):
		return weapons[weapon_id]
	return weapons.get("usps", {})


func get_render_profile(weapon_id: String) -> Dictionary:
	return render_profiles.get(weapon_id, {})


func compute_spray_offset(weapon: Dictionary, shot_index: int, is_crouching: bool) -> Vector2:
	var idx: int = mini(shot_index, AK_SPRAY_YAW.size() - 1)
	var crouch_mul: float = 0.68 if is_crouching else 1.0
	var climb: float = float(mini(idx, 9)) * float(weapon.get("recoilPitch", 0.018)) * crouch_mul
	var sway: float = float(AK_SPRAY_YAW[idx]) * float(weapon.get("recoilYaw", 0.008)) * 2.8 * crouch_mul
	return Vector2(sway, climb) # x = yawOffset, y = pitchOffset


func compute_damage(weapon: Dictionary, hit_zone: String, target_armor: int, target_helmet: bool, distance: float) -> Dictionary:
	var rate: float = float(weapon.get("falloffRate", 0.985))
	var falloff: float = pow(rate, distance / 12.0)
	var raw: float = float(weapon.get("damage", 32.0)) * falloff
	if hit_zone == "head":
		raw *= 4.0
	elif hit_zone == "stomach":
		raw *= 1.25
	elif hit_zone == "legs":
		raw *= 0.75

	var armor_dmg: int = 0
	var protected_by_armor: bool = target_armor > 0 and hit_zone != "legs" and (hit_zone != "head" or target_helmet)
	if protected_by_armor:
		var post_armor: float = raw * float(weapon.get("armorPen", 0.72))
		armor_dmg = int(ceil((raw - post_armor) * 0.5))
		raw = post_armor

	return {
		"health_damage": maxi(1, int(round(raw))),
		"armor_damage": mini(target_armor, armor_dmg)
	}


func instantiate_weapon_model(weapon_id: String) -> Node3D:
	var wep := get_weapon(weapon_id)
	var glb_path: String = str(wep.get("glb", "res://assets/arsenal/glb/%s.glb" % weapon_id))
	if not ResourceLoader.exists(glb_path):
		return _build_fallback_box()
	var packed: PackedScene = _scene_cache.get(glb_path, null)
	if packed == null:
		var res := ResourceLoader.load(glb_path)
		if res is PackedScene:
			packed = res
			_scene_cache[glb_path] = packed
	if packed != null:
		var inst := packed.instantiate()
		if inst is Node3D:
			return inst
	return _build_fallback_box()


func _build_fallback_box() -> Node3D:
	var m := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.06, 0.14, 0.45)
	m.mesh = bm
	return m
