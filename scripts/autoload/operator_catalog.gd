extends Node
## Loads all 7 rigged Meshy PBR operators (4 CT + 3 T) and portrait textures from data/operators.json.

var operators: Dictionary = {}
var team_operators: Dictionary = {"CT": [], "T": []}
var _scene_cache: Dictionary = {}


func _ready() -> void:
	reload()
	if AssetPatchManager:
		AssetPatchManager.patches_mounted.connect(func(_packs): reload())


func reload() -> void:
	_scene_cache.clear()
	var raw := FileAccess.get_file_as_string("res://data/operators.json")
	if raw.is_empty():
		push_error("OperatorCatalog: missing res://data/operators.json")
		return
	var parsed = JSON.parse_string(raw)
	if parsed is Dictionary:
		operators = parsed.get("operators", {})
		team_operators = parsed.get("team_operators", {"CT": [], "T": []})


func resolve_operator_id(team: String, skin_id: String) -> String:
	var list: Array = team_operators.get(team, team_operators.get("CT", []))
	if skin_id in list:
		return skin_id
	return str(list[0]) if not list.is_empty() else "gign"


func get_bot_operator_id(team: String, idx: int) -> String:
	var list: Array = team_operators.get(team, team_operators.get("CT", []))
	if list.is_empty():
		return "gign" if team == "CT" else "karachenko"
	return str(list[idx % list.size()])


func get_operator(skin_id: String) -> Dictionary:
	return operators.get(skin_id, {})


func instantiate_operator_model(team: String, skin_id: String) -> Node3D:
	var resolved := resolve_operator_id(team, skin_id)
	var op := get_operator(resolved)
	var glb_path: String = str(op.get("glb", "res://assets/characters/%s.glb" % resolved))
	if not ResourceLoader.exists(glb_path):
		return Node3D.new()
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
	return Node3D.new()
