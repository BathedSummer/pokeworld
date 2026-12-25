extends Node
## Simple smoke test for the built-in Route 1 wild area (G3.7).
##
## Run with:
##   godot --headless --path . res://gdscript/tests/route_1_smoke.tscn
##
## Checks only the playable basics: map loads, terrain relief, wild-grass
## trigger exists, the portal back to Heahea is wired, and the player can walk.

const WorldScene := preload("res://scenes/usum/usum_test.tscn")
const Route := preload("res://gdscript/usum/usum_route_1.gd")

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
	world.set("start_map_id", "route_1")
	add_child(world)
	await _frames(8)

	_check("map_is_route_1", world.get_map_id() == "route_1", "map=%s" % world.get_map_id())
	var root: Node = world.get_map_root()
	_check("map_root_built", root != null and root.get_child_count() > 10, "children=%d" % (root.get_child_count() if root != null else -1))
	_check("wild_trigger_built", root != null and root.find_child("WildTrigger_0", true, false) != null)
	var trigger: Node = root.find_child("WildTrigger_0", true, false) if root != null else null
	_check("wild_trigger_has_battle_meta", trigger != null and bool(trigger.get_meta("battle", false)) and trigger.is_in_group("usum_trigger"))
	_check("tall_grass_built", root != null and root.find_child("TallGrass_0", true, false) != null)
	_check("portal_back_to_city", root != null and root.find_child("Portal_to_heahea_city", true, false) != null)
	_check("signpost_built", root != null and root.find_child("Interactable_sign", true, false) != null)

	var desc: Dictionary = Route.descriptor()
	var entrances: Array = desc.get("entrances", []) as Array
	_check("entrance_to_heahea", entrances.size() == 1 and str((entrances[0] as Dictionary).get("map_id", "")) == "heahea_city" and bool((entrances[0] as Dictionary).get("has_target_spawn", false)))
	_check("neighbor_heahea", (desc.get("neighbors", []) as Array).has("heahea_city"))

	var spawn_h := Route.height_at(0.0, 18.2)
	var hill_h := Route.height_at(15.0, -17.0)
	var stream_h := Route.height_at(19.0, 0.0)
	_check("terrain_has_relief", hill_h > spawn_h + 0.8 and stream_h < spawn_h - 0.5, "hill=%.2f spawn=%.2f stream=%.2f" % [hill_h, spawn_h, stream_h])

	var spawn: Vector3 = world.get_current_spawn()
	await _frames(35)
	var feet: Vector3 = world.get_player_feet()
	_check("player_grounded_at_spawn", absf(feet.y - spawn.y) < 0.35 and feet.y > -0.5, "feet=%s spawn=%s" % [str(feet), str(spawn)])

	var player: Node = world.player
	var before: Vector3 = world.get_player_feet()
	player.test_input_enabled = true
	player.test_input_screen = Vector2(0.0, -1.0)
	await _frames(50)
	player.test_input_screen = Vector2.ZERO
	player.test_input_enabled = false
	await _frames(2)
	var after: Vector3 = world.get_player_feet()
	var flat: float = Vector2(after.x - before.x, after.z - before.z).length()
	_check("player_walks", flat > 1.2, "moved=%.2f before=%s after=%s" % [flat, str(before), str(after)])
	_check("player_stays_on_terrain", after.y > -0.5, "y=%.3f" % after.y)

	print("SUMMARY pass=%d fail=%d" % [_pass, _fail])
	if _fail > 0:
		print("FAILED: %s" % ", ".join(_failed))
	get_tree().quit(1 if _fail > 0 else 0)
