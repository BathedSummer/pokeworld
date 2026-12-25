extends Node
## G3.5 本地素材发现 + 战斗 3D 舞台接线测试。
## 运行：godot --headless --path . res://gdscript/tests/battle/test_local_assets.tscn
## 没有本地素材的机器上素材断言会自动跳过，只验证占位回退与接线。

const LocalAssets := preload("res://gdscript/assets/local_assets.gd")
const ControllerScript := preload("res://gdscript/battle/battle_controller.gd")

const MODEL_KEYS := [
	"pikachu", "rattata", "rowlet", "decidueye", "charizard",
	"incineroar", "primarina", "mimikyu", "solgaleo", "necrozma",
]

var _passed := 0
var _failed := 0


func _ready() -> void:
	await _run()
	print("SUMMARY test_local_assets passed=%d failed=%d" % [_passed, _failed])
	get_tree().quit(1 if _failed > 0 else 0)


func _check(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		printerr("FAIL: " + label)


func _start_payload(self_species: String, opp_species: String) -> Dictionary:
	return {
		"battleId": "assets-1",
		"kind": "wild",
		"turn": 1,
		"self": {"speciesId": self_species, "level": 5, "hp": 80, "maxHp": 80,
			"moves": ["thunderbolt", "quickattack"]},
		"opponent": {"speciesId": opp_species, "level": 5, "hp": 60, "maxHp": 60},
	}


func _event(seq: int, event: Dictionary) -> Dictionary:
	return {"battleId": "assets-1", "seq": seq, "event": event}


func _run() -> void:
	# --- 纯映射（不依赖素材目录是否存在）---
	_check(LocalAssets.resolve_key("pikachu") == "pikachu", "resolve pikachu")
	_check(LocalAssets.resolve_key("25") == "pikachu", "resolve national id 25")
	_check(LocalAssets.resolve_key("Pikachu") == "pikachu", "resolve capitalized")
	_check(LocalAssets.resolve_key("rattataalola") == "rattata", "resolve alolan fallback")
	_check(LocalAssets.resolve_key("6") == "charizard", "resolve charizard 6")
	_check(LocalAssets.resolve_key("missingno") == "", "unknown species has no key")
	_check(LocalAssets.display_name("pikachu") == "皮卡丘", "Chinese display name")
	_check(LocalAssets.model_path("missingno") == "", "unknown species has no path")
	_check(LocalAssets.load_model("missingno") == null, "unknown species loads null")
	_check(LocalAssets.config_path() == "user://usum/local-assets.json", "config path documented")

	# --- 本地素材存在时检查实际文件 ---
	var available: bool = LocalAssets.available()
	if available:
		_check(LocalAssets.base_dir() != "", "base dir found")
		for key in MODEL_KEYS:
			_check(LocalAssets.has_model(key), "has model " + key)
		for probe in ["pikachu", "25", "rattata", "decidueye", "necrozma"]:
			var model: Node3D = LocalAssets.load_model(probe)
			_check(model != null, "load model " + probe)
			if model != null:
				var mesh_count := model.find_children("*", "MeshInstance3D", true, false).size()
				_check(mesh_count > 0, "model has meshes " + probe)
				model.free()
		_check(LocalAssets.cry_path("pikachu") != "", "cry path available")
		_check(LocalAssets.has_audio("c_0000"), "fallback cry audio available")
		_check(LocalAssets.load_text("species_en") != null, "species_en text parses")
		_check(LocalAssets.load_text("moves_zh") != null, "moves_zh text parses")

	# --- 控制器 -> UI -> 3D 舞台接线 ---
	var ctl = ControllerScript.new()
	ctl.name = "AssetBattle"
	add_child(ctl)
	await get_tree().process_frame
	ctl.setup(func(_payload): return true, func(_payload): return true)
	await get_tree().process_frame
	var stage: Variant = ctl.get_stage_3d()
	_check(stage != null, "controller creates stage")
	_check(stage is SubViewportContainer, "stage is SubViewportContainer")
	_check(stage.get_parent() != null and stage.get_parent().name == "StageHost", "stage hosted in UI")
	_check(stage.visible == false, "stage hidden before battle")

	_check(ctl.handle_start(_start_payload("pikachu", "rattata")) == true, "start with local species")
	await get_tree().process_frame
	await get_tree().process_frame
	_check(stage.visible and stage.is_stage_active(), "stage visible/active after start")
	_check(stage.get_self_species() == "pikachu", "stage self species")
	_check(stage.get_opponent_species() == "rattata", "stage opponent species")
	var self_holder: Node = stage.get_node_or_null("BattleViewport/StageWorld/SelfHolder")
	var opp_holder: Node = stage.get_node_or_null("BattleViewport/StageWorld/OpponentHolder")
	_check(self_holder != null and opp_holder != null, "stage holders exist")
	var self_has_mesh := false
	if self_holder != null:
		for node in self_holder.find_children("*", "MeshInstance3D", true, false):
			if (node as MeshInstance3D).mesh != null:
				self_has_mesh = true
				break
	_check(self_has_mesh, "self holder has visible mesh or placeholder")

	_check(ctl.handle_event(_event(1, {"type": "move", "side": "p1", "move": "thunderbolt", "name": "Thunderbolt"})) == true, "move event accepted")
	_check(ctl.handle_event(_event(2, {"type": "damage", "target": "p2", "amount": 38, "hp": 22, "maxHp": 60})) == true, "damage event accepted")
	_check(ctl.handle_event(_event(3, {"type": "faint", "target": "p2"})) == true, "faint event accepted")
	_check(ctl.handle_event(_event(4, {"type": "end", "winner": "p1", "reason": "faint"})) == true, "end event accepted")
	await get_tree().create_timer(1.0).timeout
	_check(stage.is_stage_active() and stage.visible, "stage still active after event playback")
	_check(ctl.handle_end({"battleId": "assets-1", "result": "win", "state": {"turn": 1}}) == true, "battle.end accepted")
	_check(ctl.is_finished(), "controller finished")
	ctl.dismiss()
	await get_tree().process_frame
	_check(not stage.visible and not stage.is_stage_active(), "stage hides after dismiss")

	# --- 没有本地素材的物种使用占位胶囊 ---
	_check(ctl.handle_start(_start_payload("pikachu", "missingno")) == true, "start with unknown opponent")
	await get_tree().process_frame
	var unknown_holder: Node = stage.get_node_or_null("BattleViewport/StageWorld/OpponentHolder")
	var placeholder: Variant = null
	if unknown_holder != null:
		placeholder = unknown_holder.find_child("PlaceholderCapsule", true, false)
	_check(placeholder != null, "unknown opponent falls back to capsule")
	_check(stage.get_opponent_species() == "missingno", "unknown opponent species recorded")
	ctl.queue_free()
	await get_tree().process_frame
