extends RefCounted
## 本地 USUM 素材发现与加载（不进入 git）。
##
## 素材根目录解析顺序：
##  1. 环境变量 `POKEWORLD_LOCAL_ASSETS`（绝对路径）；
##  2. `user://usum/local-assets.json` 的 `baseDir` 字段；
##  3. 本机默认值 `D:/Pokemon.onl/usum-local`。
##
## 目录约定（都由本地解析脚本生成，不在仓库内）：
##   models/<key>/scene.glb
##   audio/wav/*.wav
##   text/species_en.json 等 10 个 JSON
##
## 没有本地素材时所有查询返回空字符串/false/null，调用方必须保留占位回退。

const ENV_VAR := "POKEWORLD_LOCAL_ASSETS"
const DEFAULT_BASE := "D:/Pokemon.onl/usum-local"
const CONFIG_PATH := "user://usum/local-assets.json"

const MODEL_ALIASES := {
	"25": "pikachu",
	"pikachu": "pikachu",
	"19": "rattata",
	"rattata": "rattata",
	"rattataalola": "rattata",
	"722": "rowlet",
	"rowlet": "rowlet",
	"724": "decidueye",
	"decidueye": "decidueye",
	"6": "charizard",
	"charizard": "charizard",
	"727": "incineroar",
	"incineroar": "incineroar",
	"730": "primarina",
	"primarina": "primarina",
	"778": "mimikyu",
	"mimikyu": "mimikyu",
	"791": "solgaleo",
	"solgaleo": "solgaleo",
	"800": "necrozma",
	"necrozma": "necrozma",
	"trainer": "trainer_2",
	"trainer_2": "trainer_2",
	"trainer_4": "trainer_4",
	"trainer_6": "trainer_6",
	"trainer_8": "trainer_8",
	"trainer_10": "trainer_10",
	"trainer_12": "trainer_12",
}

const DISPLAY_NAMES := {
	"pikachu": "皮卡丘",
	"rattata": "小拉达",
	"rowlet": "木木枭",
	"decidueye": "狙射树枭",
	"charizard": "喷火龙",
	"incineroar": "炽焰咆哮虎",
	"primarina": "西狮海壬",
	"mimikyu": "谜拟丘",
	"solgaleo": "索尔迦雷欧",
	"necrozma": "奈克洛兹玛",
	"trainer_2": "训练家",
	"trainer_4": "训练家",
	"trainer_6": "训练家",
	"trainer_8": "训练家",
	"trainer_10": "训练家",
	"trainer_12": "训练家",
}


static func config_path() -> String:
	return CONFIG_PATH


## 返回配置的素材根目录；找不到时返回空字符串（不保证目录存在）。
static func base_dir() -> String:
	var env_value := OS.get_environment(ENV_VAR).strip_edges()
	if env_value != "" and DirAccess.dir_exists_absolute(env_value):
		return env_value.trim_suffix("/")
	if FileAccess.file_exists(CONFIG_PATH):
		var parsed: Variant = JSON.parse_string(_read_text(CONFIG_PATH))
		if typeof(parsed) == TYPE_DICTIONARY:
			var base := str((parsed as Dictionary).get("baseDir", "")).strip_edges()
			if base != "" and DirAccess.dir_exists_absolute(base):
				return base.trim_suffix("/")
	if DirAccess.dir_exists_absolute(DEFAULT_BASE):
		return DEFAULT_BASE
	return ""


static func available() -> bool:
	var base := base_dir()
	return base != "" and DirAccess.dir_exists_absolute(base + "/models")


static func models_dir() -> String:
	return base_dir() + "/models"


static func audio_dir() -> String:
	return base_dir() + "/audio/wav"


static func text_dir() -> String:
	return base_dir() + "/text"


## 把 speciesId（数字图鉴号、Showdown id 或中文/英文名）解析成模型目录 key。
static func resolve_key(value: Variant) -> String:
	var raw := str(value).strip_edges().to_lower()
	if raw == "":
		return ""
	if MODEL_ALIASES.has(raw):
		return str(MODEL_ALIASES[raw])
	# Showdown/form ids such as "Pikachu" already lower-cased above; also strip spaces.
	var compact := raw.replace(" ", "").replace("-", "").replace("_", "")
	if MODEL_ALIASES.has(compact):
		return str(MODEL_ALIASES[compact])
	for key in DISPLAY_NAMES:
		if str(DISPLAY_NAMES[key]) == str(value).strip_edges():
			return str(key)
	return ""


static func model_path(value: Variant) -> String:
	var key := resolve_key(value)
	if key == "":
		return ""
	var base := base_dir()
	if base == "":
		return ""
	return base + "/models/" + key + "/scene.glb"


static func has_model(value: Variant) -> bool:
	var path := model_path(value)
	return path != "" and FileAccess.file_exists(path)


static func display_name(value: Variant) -> String:
	var key := resolve_key(value)
	if key != "" and DISPLAY_NAMES.has(key):
		return str(DISPLAY_NAMES[key])
	return str(value).strip_edges()


## 加载本地 GLB；调用方负责 add_child 与释放。没有素材或加载失败返回 null。
static func load_model(value: Variant) -> Node3D:
	return _load_glb(model_path(value))


## 自定义玩家外观 GLB：不使用 USUM 主角模型，缺省回到胶囊占位。
## 查找顺序：POKEWORLD_PLAYER_MODEL 环境变量 → 配置 `playerModel` →
## 素材根下的相对路径 → `user://usum/player-model.glb`。
static func player_model_path() -> String:
	var env_value := OS.get_environment("POKEWORLD_PLAYER_MODEL").strip_edges()
	if env_value != "" and FileAccess.file_exists(env_value):
		return env_value
	var config_value := ""
	if FileAccess.file_exists(CONFIG_PATH):
		var parsed: Variant = JSON.parse_string(_read_text(CONFIG_PATH))
		if typeof(parsed) == TYPE_DICTIONARY:
			config_value = str((parsed as Dictionary).get("playerModel", "")).strip_edges()
	if config_value != "":
		if FileAccess.file_exists(config_value):
			return config_value
		var base := base_dir()
		if base != "":
			var joined := base + "/" + config_value.trim_prefix("/")
			if FileAccess.file_exists(joined):
				return joined
	if FileAccess.file_exists("user://usum/player-model.glb"):
		return "user://usum/player-model.glb"
	return ""


## 加载自定义玩家外观；没有配置或加载失败返回 null。
static func load_player_model() -> Node3D:
	return _load_glb(player_model_path())


static func _load_glb(path: String) -> Node3D:
	if path == "" or not FileAccess.file_exists(path):
		return null
	var document := GLTFDocument.new()
	var gltf_state := GLTFState.new()
	if document.append_from_file(path, gltf_state) != OK:
		return null
	var scene := document.generate_scene(gltf_state)
	if scene == null:
		return null
	return scene as Node3D


static func audio_path(name: String) -> String:
	var clean := name.strip_edges()
	if clean == "":
		return ""
	if clean.ends_with(".wav"):
		clean = clean.trim_suffix(".wav")
	var base := base_dir()
	if base == "":
		return ""
	return base + "/audio/wav/" + clean + ".wav"


static func has_audio(name: String) -> bool:
	var path := audio_path(name)
	return path != "" and FileAccess.file_exists(path)


## 物种叫声：优先 cry_<key>.wav，再回退到已解析出来的 c_0000.wav。
static func cry_path(value: Variant) -> String:
	var key := resolve_key(value)
	if key != "":
		var specific := audio_path("cry_" + key)
		if FileAccess.file_exists(specific):
			return specific
	var fallback := audio_path("c_0000")
	if FileAccess.file_exists(fallback):
		return fallback
	return ""


static func text_path(name: String) -> String:
	var base := base_dir()
	if base == "":
		return ""
	return base + "/text/" + name + ".json"


static func load_text(name: String) -> Variant:
	var path := text_path(name)
	if path == "" or not FileAccess.file_exists(path):
		return null
	var parsed: Variant = JSON.parse_string(_read_text(path))
	return parsed


static func _read_text(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ""
	return file.get_as_text()
