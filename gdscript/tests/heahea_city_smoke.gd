extends Node
## Simple smoke test for the built-in Heahea City scene (G3.6).
##
## Run with:
##   godot --headless --path . res://gdscript/tests/heahea_city_smoke.tscn
##
## Checks only what the scene needs to be usable: default map selection, terrain
## relief, a few landmark house nodes, player grounding and one short walk.

const WorldScene := preload("res://scenes/usum/usum_test.tscn")
const City := preload("res://gdscript/usum/usum_heahea_city.gd")

var _pass := 0
var _fail := 0
var _failed: Array[String] = []


func _ready() -> void:
	call_deferred("_run")


func _frames(count: int) -> void:
	for i in range(count):
		await get_tree().physics_frame


func _check(label: String, ok: bool, detail: String = "") -> void:
	if ok:
		_pass += 1
		print("PASS %s%s" % [label, "" if detail == "" else " :: " + detail])
	else:
		_fail += 1
		_failed.append(label)
		print("FAIL %s%s" % [label, "" if detail == "" else " :: " + detail])


func _run() -> void:
	var world: Node3D = WorldScene.instantiate()
	add_child(world)
	await _frames(6)

	_check("default_map_is_heahea", world.get_map_id() == "heahea_city", "map=%s" % world.get_map_id())
	var root: Node = world.get_map_root()
	_check("map_root_built", root != null and root.get_child_count() > 20, "children=%d" % (root.get_child_count() if root != null else -1))
	for node_name in ["House_West_South", "House_East_North", "Shop_Market", "Pokemon_Center"]:
		_check("landmark_%s" % node_name, root != null and root.find_child(node_name, true, false) != null)

	# Terrain relief: the northern hills must stay clearly above the coast.
	var north_h := City.height_at(-16.0, -20.0)
	var road_h := City.height_at(0.0, 3.2)
	var coast_h := City.height_at(18.0, 18.0)
	_check("terrain_has_relief", north_h > road_h + 0.8 and coast_h < road_h - 0.5, "north=%.2f road=%.2f coast=%.2f" % [north_h, road_h, coast_h])

	var spawn: Vector3 = world.get_current_spawn()
	await _frames(40)
	var feet: Vector3 = world.get_player_feet()
	_check("player_grounded_at_spawn", absf(feet.y - spawn.y) < 0.35 and feet.y > -0.5, "feet=%s spawn=%s" % [str(feet), str(spawn)])

	# One short walk: the player must actually move and stay above the terrain.
	var player: Node = world.player
	var before: Vector3 = world.get_player_feet()
	player.test_input_enabled = true
	player.test_input_screen = Vector2(0.0, -1.0)
	await _frames(55)
	player.test_input_screen = Vector2.ZERO
	player.test_input_enabled = false
	await _frames(2)
	var after: Vector3 = world.get_player_feet()
	var flat: float = Vector2(after.x - before.x, after.z - before.z).length()
	_check("player_walks", flat > 1.2, "moved=%.2f before=%s after=%s" % [flat, str(before), str(after)])
	_check("player_stays_on_map", after.y > -0.5, "y=%.3f" % after.y)

	print("SUMMARY pass=%d fail=%d" % [_pass, _fail])
	if _fail > 0:
		print("FAILED: %s" % ", ".join(_failed))
	get_tree().quit(1 if _fail > 0 else 0)
