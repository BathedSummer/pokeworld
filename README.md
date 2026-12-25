# PokemonWorld V2.0 · M1 未白镇原型

Godot 4.8（Mobile 渲染 / D3D12 / Jolt Physics）的第一阶段可运行原型：固定 45° 斜俯视正交镜头下，在 3D 未白镇中探索。当前只包含 M1 探索范围，不含战斗、联网、Android 导出或后续阶段功能。

## 打开与运行

引擎：`D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe`（Godot 4.8.stable）。

```powershell
# 编辑器打开（项目根目录 D:\Code\pokemworld）
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64.exe' --editor --path 'D:\Code\pokemworld'

# 直接启动主场景（真实渲染，D3D12 / Mobile）
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --path 'D:\Code\pokemworld'

# 无头启动主场景 30 帧（冒烟）
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --headless --path 'D:\Code\pokemworld' --quit-after 30
```

主场景为 `res://scenes/main.tscn`，启动即加载 `LittlerootTown`，玩家出生在镇中心广场 `(0.75, 0.10, 1.15)`。`godot_ai` 插件与 `_mcp_game_helper` 自动加载保留；旧 `test.tscn` 已隔离到 `_legacy/test.tscn.bak`，不会参与启动。

## 操作

| 操作 | 按键 |
| --- | --- |
| 移动（八方向，斜向已归一化） | `W` `A` `S` `D` 或方向键 `↑` `←` `↓` `→` |
| 奔跑（×1.6，可配置 `sprint_multiplier`） | 按住 `Shift` |

相机为固定朝南 45° 的正交斜俯视（`size=27`、偏移 `(0,22,22)`），平滑跟随玩家但不随玩家转向；当前无鼠标旋转、缩放、跳跃或交互键。走到地标附近时底部提示会切换为对应名称/说明（自己家、邻居家、小田卷研究所、小镇池塘、101 号道路）。

## 当前 M1 范围

- 未白镇室外：自己家、邻居家、小田卷研究所、101 号道路北侧拱门、参考花圃/信箱/告示牌，以及明确标注为 M1 原创景观扩展的小池塘；327 棵程序化树与四向镇界。
- t1 胶囊占位玩家、输入与相机；灰色盒地面/边界/参照物已清理。
- 前景遮挡自动收起：玩家走到建筑北侧、北门招牌下或镇界被树冠挡住时，只收起挡住玩家的那部分视觉；碰撞体保持启用。
- 中文 HUD：右上未白镇铭牌、底部上下文提示、左上操作提示。

## 通用世界构造工具

未白镇的地板、树、花丛和小屋已抽成不依赖具体城镇的可复用模块，放在 `scripts/common/world/`，后续城镇直接调用即可：

| 模块 | 用途 |
| --- | --- |
| `ground_builder.gd` | 地形碰撞、重复平铺地表（草坪/沙地）、整幅喷绘地面 |
| `tree_builder.gd` + `nature_palette.gd` | 4 种树型 × 8 叶团、可调色板/细分参数、可选树干碰撞 |
| `flower_patch_builder.gd` | 可配数量/配色/随机种子的低模花丛 |
| `cottage_builder.gd` + `shaders/roof_tiles.gdshader` | 可配宽深高、台基、门窗、瓦顶、材质、颜色、招牌的小屋，自动重排碰撞 |
| `world_kit.gd` | 上述模块共用的材质、网格、3D 标签与静态碰撞原语 |

调用方式、可配置参数、默认造型公式与兼容约定见 [docs/world-tools.md](docs/world-tools.md)。未白镇的 `littleroot_kit.gd` / `littleroot_buildings.gd` / `littleroot_nature.gd` 保留为薄兼容包装；未白镇专属的研究所、池塘、HUD 与遮挡逻辑仍留在 `scenes/littleroot/`。

## 测试

```powershell
# 通用世界工具独立结构测试：14 项
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --headless --path 'D:\Code\pokemworld' res://tests/world_tools_smoke.tscn

# t1 基线 + t4 集成回归：49 项（含 5 项前景遮挡）
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --headless --path 'D:\Code\pokemworld' res://tests/m1_smoke.tscn

# t3 未白镇真实物理探索回归：35 项
& 'D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe' --headless --path 'D:\Code\pokemworld' res://tests/littleroot_smoke.tscn
```

## 资源来源

未白镇布局、参考元格图集、地图数据与提取/验证方法见 [docs/assets-littleroot.md](docs/assets-littleroot.md) 与 `assets/littleroot/`。3D 场景为基于参考拓扑的原创低模程序化重建，未把原始 ROM/压缩包/可执行文件复制进工程；池塘为原创景观扩展，非参考地图原有内容。来源与授权注意以 `docs/assets-littleroot.md` 为准。

## 文档

- [docs/m1-architecture.md](docs/m1-architecture.md)：M1 架构、节点树、接口、控制键、运行命令与各阶段验证记录（§9 为最终集成态）。
- [docs/m1-integration-report.md](docs/m1-integration-report.md)：t4 集成与验收报告、实机读数与截图。
- [docs/littleroot-build.md](docs/littleroot-build.md)：未白镇 3D 场景设计、蓝图与构建说明。
- [docs/world-tools.md](docs/world-tools.md)：通用世界构造工具的 API、配置项、默认造型与复用约定。
- `docs/screenshots/`：各阶段真实渲染截图（`t4-littleroot-*.png` 为最终态）。

## 已知限制

- 前景遮挡处理是即时收起/恢复（cutaway），不是渐隐；隐藏整栋建筑后原址会露出草地/小径，碰撞仍有效。
- 遮挡判定基于固定南向相机和屏幕投影包围盒/叶团球；极少数边缘位置可能多隐藏一棵树或少隐藏一点叶团边角，后续若引入可旋转相机会需要调整 `scenes/littleroot/scripts/littleroot_occluders.gd`。
- 移动是相对世界轴（因相机永不旋转，当前等价于屏幕方向）；没有跳跃、战斗、联网、存档、室内场景、NPC 对话或 Android 导出。
- 未白镇内建筑室内、后续道路等后续阶段内容不在 M1 范围；地标提示会说明“后续开放”。
