extends Node
## Loads all CS 1.6 weapons, categories, buy catalog & GLB paths from data/weapons.json.
## Automatically reloadable when OTA .pck balance patches are mounted!

var weapons: Dictionary = {}
var categories: Array = []
var catalog: Array = []
var player_constants: Dictionary = {}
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


func get_weapon(weapon_id: String) -> Dictionary:
	if weapons.has(weapon_id):
		return weapons[weapon_id]
	return weapons.get("usps", {})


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
