# gdscript/assets — 本地官方素材接入（G3.5）

本目录只包含**读取本地素材的代码**，不包含任何 ROM、key 或从 ROM 提取的模型/贴图/文本/音频。
素材始终留在仓库外（本机默认 `D:/Pokemon.onl/usum-local`），缓存随 `user://` 或本机目录删除重建。

## 文件

| 文件 | 职责 |
| --- | --- |
| `local_assets.gd` | 静态 RefCounted 工具：解析素材根、物种名到模型目录的映射、加载 GLB、查找叫声 WAV、读取 JSON 文本；缺素材时安全返回 null/空串。 |

## 素材根解析顺序

1. 环境变量 `POKEWORLD_LOCAL_ASSETS`；
2. Godot 用户目录 `user://usum/local-assets.json` 的 `{"baseDir": "..."}`；
3. 默认 `D:/Pokemon.onl/usum-local`。

目录约定：

```text
<baseDir>/
  models/<model_dir>/scene.glb + textures/ + meta.json
  audio/wav/*.wav
  text/*.json
```

## 模型映射

`LocalAssets.MODEL_ALIASES` 接受图鉴号、Showdown id、大小写及 `alolan` 前缀回退；`DISPLAY_NAMES` 提供中文名。

| key | 中文名 | 目录 | USUM PC 槽位（模型 / 贴图） |
| --- | --- | --- | --- |
| pikachu | 皮卡丘 | `pikachu` | 334 / 335 |
| rattata | 小拉达 | `rattata` | 235 / 236 |
| rowlet | 木木枭 | `rowlet` | 9307 / 9308 |
| decidueye | 狙射树枭 | `decidueye` | 9325 / 9326 |
| charizard | 喷火龙 | `charizard` | 64 / 65 |
| incineroar | 炽焰咆哮虎 | `incineroar` | 9352 / 9353 |
| primarina | 西狮海壬 | `primarina` | 9379 / 9380 |
| mimikyu | 谜拟丘 | `mimikyu` | 10198 / 10199 |
| solgaleo | 索尔迦雷欧 | `solgaleo` | 10351 / 10352 |
| necrozma | 奈克洛兹玛 | `necrozma` | 10432 / 10433 |

训练家模型来自 CM GARC `a/2/0/0`（槽位 2/4/6/8/10/12 → `trainer_2`…`trainer_12`），仅作为本地可选素材；**玩家默认不使用 USUM 主角/训练家模型**。玩家外观由 `LocalAssets.load_player_model()` 加载自定义 GLB：`POKEWORLD_PLAYER_MODEL` 环境变量 → `user://usum/local-assets.json` 的 `playerModel`（绝对路径或素材根下相对路径）→ `user://usum/player-model.glb`；没有配置时保留胶囊占位（见项目规划 2.4）。
**注意**：USUM 的模型槽位包含形态/性别/特典占位，不能写成 `1 + 9 * 全国图鉴号`。

## 运行时行为

- `LocalAssets.load_model("pikachu")` 使用 `GLTFDocument.append_from_file` + `generate_scene`；模型自带的变换/AABB 由调用方归一化（战斗舞台按高度缩放）。
- 玩家外观只通过 `load_player_model()` 加载自定义模型，按 1.62 m 归一化落地；不得自动套用 USUM 主角模型。
- 缺模型、GLB 解析失败或缺目录时返回 null；战斗舞台回退胶囊占位，玩家保留胶囊，不中断游戏或测试。
- `LocalAssets.cry_path(key)` 优先 `cry_<key>.wav`，否则回退 `c_0000.wav`（没有叫声时返回空串）。
- `LocalAssets.load_text("species_zh")` 读取 `text/<name>.json`；缺失或非法 JSON 返回 null。

## 本地验证入口

- `res://gdscript/tests/battle/test_local_assets.tscn`：映射、真实模型加载、文本、控制器→UI→3D 舞台接线、事件播放与回退；无素材时也能跑（只断言回退行为）。
- 独立查看器（不在仓库内）：`D:\Pokemon.onl\usum-local\godot-viewer`；展示 10 个模型、播放 BGM/叫声，并演示 Pikachu vs Rattata 战斗。运行截图保存在 `D:\Pokemon.onl\usum-local\screenshots`。
- `docs/usum/qa/g3-local-assets.md` 记录本地解析、转换、Godot 验证结果与已知差异。

## 已知差异 / 限制

- 转换器 `python/tools/usum/wc_convert.py` 目前只做静态网格；不应用非单位 UV 变换及采样器设置，部分贴图映射会与官方观感不同；无骨骼/蒙皮动画。
- 模型槽位只覆盖以上 10 个已核对的物种；其余物种会回退占位。
- 文本解析中 `species_zh.json` 的私用区字符尚未映射为标准 Unicode；`species_en`、招式/特性英文文本和剧情中文文本可读。
- 音频 BGM/ME 为 vgmstream 解码后的 WAV；BCSAR 内音效/叫声由扫描 CWAV 切出（编号 `c_0000`…，无官方文件名映射）。
