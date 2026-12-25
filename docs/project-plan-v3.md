# PokemonWorld V3.0 项目规划（USUM／阿罗拉 · 2.5D 宝可梦网游）

> 项目团队：`pokemonworld-v2`  
> 文档版本：V3.0（2026-12-25）  
> 状态：当前唯一执行规划；取代 V2.1 中的“丰缘单机 3D”内容  
> 技术主方案：[安卓-USUM-阿罗拉实施方案.md](file:///D:/DSH%20space/宝可梦游戏分析/安卓-USUM-阿罗拉实施方案.md)  
> 实测证据：`D:\DSH space\宝可梦游戏分析\usum-inventory.json`、`python/usum/usum_probe.py`  
> 首版 ROM 基线：`D:\Pokemon.onl\精灵宝可梦：究极之日.cci`（3,695,591,424 字节，产品码 `CTR-P-A2AA`，Title ID `00040000001B5000`）  
> 旧版备份：[PokemonWorld_V2.0_项目规划_V2.1_备份_20261225.md](file:///D:/Downloads/PokemonWorld_V2.0_项目规划_V2.1_备份_20261225.md)  
> 性质：个人、非公开分发的同人项目。仓库、安装包和团队共享空间不存放 ROM、官方素材、密钥或解密密钥。

---

## 0. 一页结论

| 项目 | 当前决定 |
|---|---|
| 玩法 | 自己玩的宝可梦风格联网 RPG；首版局域网，PC 开服，Android 客户端 |
| 世界观与内容 | 首版使用 **USUM《究极之日》/ 阿罗拉 / 第七世代**；不再做丰缘 16 城镇主线 |
| 美术与地图 | 使用本机 USUM CCI 内的 3D 地图、模型、贴图，经导入器和缓存管线转换；不是自行重建阿罗拉全图 |
| 视角 | 3D 地图 + 固定俯视 2.5D 镜头（默认 yaw 45°、pitch 40°、FOV 30°，可缩放，不自由旋转） |
| 无缝范围 | 单地图内部无缝；跨地图做邻图预加载 + 0.5–1 秒转场；不承诺全阿罗拉一次载入 |
| 战斗 | 服务端使用 Showdown Gen7 规则 sidecar；首版只做 **1v1 野生宝可梦 PvE** |
| 客户端 | Godot 4.8 + GDScript（Android 与 PC 开发版共用） |
| 导入器 | Java 原生库 / AAR + PC 命令行版；处理 NCSD、NCCH、RomFS、CRAG、LZ11 等 |
| 服务端 | Java + WebSocket + SQLite；局域网先跑 `ws://` |
| ROM 与密钥 | 用户在本机用系统文件选择器选 CCI；**App 不内置 keys、不提供密钥输入、不联网取 key**；只接受已解密的 CCI |
| 首版不做 | 公网、PvP、全四岛、训练家、Z 招式、Mega、天气、交换/交易、公会、Switch 素材、加密 CCI |
| 当前仓库 | `D:\Code\pokemworld` 仍是丰缘单机原型（M1 未白镇 + Stage 2 分块世界进行中）；需先冻结为 legacy 分支再开新线 |

**当前最重要的一句话：** 先把“读 USUM CCI → 转出一张阿罗拉地图 → 在 Godot 2.5D 里走起来”跑通，再谈 Android 联机和战斗。不要在验证 BG/BCH 转换前先写全地区内容或重构全部旧代码。

---

## 1. 项目定位与首版范围

### 1.1 首版玩家闭环

```
安装 App
→ 首次启动：选择本机 USUM CCI → 导入器校验（已解密）→ 生成最小缓存
→ 输入 PC 服务端地址并登录
→ 进入美乐美乐岛的一张地图（默认候选：好奥乐市一带）
→ 看到其他玩家、移动、聊天
→ 走到邻接地图；预加载后短转场
→ 遇到野生宝可梦 → 服务端创建 1v1 Gen7 战斗 → 选择技能/精灵球/逃跑
→ 服务端推进并返回事件 → 客户端播放
→ 战斗结束 → 回地图；服务端写存档
```

### 1.2 首版必须交付（MVP）

1. **导入**：Android 通过 SAF 选择 CCI；Java 读取并生成本地缓存；PC 开发版提供同逻辑命令行工具。
2. **一张 USUM 地图的 2.5D 可玩场景**：3D 地图、固定俯视镜头、可行走、有高低差、相机遮挡处理。
3. **两张地图连续切换**：邻图预加载、短转场、位置由服务端确认。
4. **最少联机**：登录、同图可见、位置/朝向/名字同步、聊天、地图切换广播、断线提示。
5. **一条 PvE 战斗闭环**：1v1 野生、技能、精灵球、逃跑、伤害/状态、结算回写。
6. **Android APK**：能启动、导入、登录、同图多人可见；不内置 keys。

### 1.3 首版明确不做

- 不做公网部署、PvP、排位、交易、好友、公会、聊天频道体系。
- 不做全阿罗拉四岛一次性开放；不做完整剧情、训练家战、道馆、联盟、支线。
- 不做 Z 招式、Mega、天气、场地、双打、特性/道具的完整 UI 暴露（规则引擎可以支持，首版 UI 不暴露）。
- 不做加密 CCI 的密钥输入或自动解密；不做 Switch ROM/素材。
- 不做 iOS、主机、桌面发行版、商业化、上架。
- 不把旧丰缘世界、未白镇、16 城镇路线图移植到新方案；它们只作为可复用工程参考。

### 1.4 “2.5D”和“无缝”的可验收定义

- **2.5D**：世界是真实 3D 模型；镜头固定俯视，不自由旋转；支持距离/FOV 缩放；地图和角色有纵深、遮挡、高低差。
- **无缝（首版）**：同一张地图内部不切场景；靠近连接点时后台加载相邻地图；跨图使用短淡入/镜头推移遮住切换；不出现长时间黑屏。
- **高低地形**：来自 USUM 的 BG/BCH 网格与简化碰撞；不是 Gen5 式 2D 高度场，也不是程序化丰缘地形。
- **不可承诺**：整个阿罗拉一镜到底、无读盘、无预加载；手机端全资源常驻。

---

## 2. 硬约束与非目标

### 2.1 法律与分发边界

- 本项目仅个人/局域网朋友游玩，不公开分发 ROM、官方模型、贴图、文本、音频或 keys。
- **团队仓库禁止提交**：`*.cci`、`*.3ds`、`*.gba`、`*.nds`、`*.cia`、`*.xci`（Switch）、`boot9.bin`、`*.keys` 及任何从 ROM 提取的模型/贴图/文本/音频。
- 从 ROM 提取的缓存只存放在用户本机 `user://usum/`（Android 对应 App 私有存储）；缓存可随时删除重建。
- 服务端不保存、不接收、不转发 ROM 与官方素材。
- 团队成员没有个人 CCI 时，使用**合成测试数据**和现有工程冒烟测试；不能拿他人的提取缓存当共享素材。
- 不内置 keys；不实现密钥输入；不自动联网获取 key。遇到加密 CCI 只提示“请先自行解密”。

### 2.2 技术与平台边界

- 首版内容源：仅 USUM `究极之日` CCI；`究极之月` 未在本机验证，不写入首版验收。
- 客户端：Godot 4.8 + GDScript；Android 使用 Java 原生插件，不引入 Kotlin 之外的未知运行时。
- 服务端：Java；战斗规则用 Node.js 版 Showdown Gen7 sidecar；客户端不计算权威战斗结果。
- 文件选择：Android SAF；只拿文件描述符，不把 3.4 GiB 整个复制进 App 目录。
- 缓存：Android 上必须可清理、可重建；首版只导入当前岛/当前阶段所需资源，不做全量复制。
- 平台优先级：PC 开发运行 → Android。未跑通 PC 前不开始调 Android 构建链。

### 2.3 服务端权威边界（首版）

| 领域 | 首版权威方 | 说明 |
|---|---|---|
| 地图切换/入口/出生点 | 服务端 | 客户端请求，服务端校验后广播并给出生点 |
| 战斗结果、伤害、捕获、掉落 | 服务端 | 客户端只发“技能/球/逃跑”等选择，不发送伤害值 |
| 玩家位置 | 服务端校验 | 首版不做完整物理仿真；服务端按速度、地图可行走范围校验并广播。后续再升级为服务端 tick 驱动 |
| 账号/存档 | 服务端 | 客户端本地只保存登录 token、设置和缓存 |
| ROM 解析与缓存 | 用户本机 | 服务端不参与 |

---

## 3. 已实测的 USUM 资源基线

以下为 2026-12-25 对本机 CCI 的实测结论；团队以 `usum-inventory.json` 为准，不依赖网上固定路径表。

### 3.1 容器与偏移

| 项目 | 实测 |
|---|---|
| CCI 大小 | 3,695,591,424 字节（约 3.44 GiB） |
| NCSD 头 | 文件偏移 `0x100` |
| 分区表 | 文件偏移 `0x120`；分区 0 偏移 `0x20` 个媒体单位，即文件偏移 `0x4000` |
| NCCH | 基址 `0x4000`；产品码 `CTR-P-A2AA`；`NoCrypto` 已置位，读取不需要 keys |
| RomFS | 绝对偏移 `0x641000`，大小 3,686,924,288 字节 |
| RomFS 文件数据基址 | `0x64E420`（`0x641000 + 0xD420`）；读文件必须加 `data_offset` |
| 文件数 | 747 个（RomFS 内），合计 3,658,060,824 字节 |
| GARC 容器 | 747 个文件中有 333 个 `CRAG`（GARC v6） |
| 顶层目录 | `a/` 333 文件 / 2790.9 MiB；`data/` 271 / 515.9 MiB；`m/` 9 / 172.1 MiB；根目录 133 / 9.6 MiB |

### 3.2 已确认的资源目录

条目数为“总槽位 / 非空槽位”。

| RomFS 路径 | 条目 | 大小（B） | 用途（按魔数/字符串初判） |
|---|---:|---:|---|
| `a/0/8/6` | 1500 / 1118 | 77,505,016 | **地图** BG 模型容器，含 `gfmodel`、`Map01_ground01GREF` 等 |
| `a/0/8/2` | 3696 / 2752 | 483,096,584 | 地图物件/场景资源混合：`BG`、`TR`、`AC`、`ED` 等 |
| `a/0/8/7` | 6917 / 5438 | 178,763,096 | Z 招式/战斗特效/入场资源，部分入口魔数 `SPBD` |
| `a/0/9/4` | 10549 / 7906 | 1,334,871,316 | **宝可梦模型**，PC v5 容器；可见 `pm0001_00_BodyA1.tga` 等 |
| `a/0/9/8` | 1222 / 916 | 55,090,480 | 阴影/特效材质 |
| `a/1/7/4` | 316 / 233 | 114,500,600 | 战斗/过场 NPC 与道具模型（CM） |
| `a/2/0/0` | 604 / 444 | 74,460,408 | 大地图 NPC 模型（CM） |
| `a/0/9/9` | 33 / 15 | 146,296,284 | 布局/UI 资源（`ALYT` 等） |
| `a/0/8/1` | 168 / 126 | 14,619,516 | 战斗背景（如 `btl_G_kaza`） |
| `a/0/3/0` | 127 / 95 | 2,972,496 | 0x10 字节自定义头，待识别 |

`a/0/8/3` 在这份 USUM 中为空；网上 Gen7 资源表里 `a/0/8/2`、`a/0/8/3` 可能因版本互换。**导入器必须读本机清单，不写死社区表。**

### 3.3 已确认的格式与关键坑

- **GARC 外层**：`CRAG`；头长在 `+0x04`；数据区偏移在 `+0x10`；OTAF 在 `头 + header_size`；条目数在 OTAF `+8`（u16）；BTAF 在 OTAF 之后；每个条目的 BTAF 位置 = `BTAF 起 + rel + 0xC`，先读 u32 `bits`，再读若干 `(start, end, length)`。
- **LZ11**：首字节 `0x11`，后 3 字节为解压长度；标志位 **1 = 压缩块、0 = 字面量**；长度/位移有三种编码分支，必须分别实现。地图/BG/PC 条目多数经 LZ11 压缩。
- **RomFS 偏移**：`RomFSReader.data_offset = 0xD420`；文件位置 = `0x641000 + 0xD420 + 条目相对偏移`。早期按 `0x641000 + 条目 offset` 读出的乱码都是漏加 `data_offset`。
- **地图是 BG 容器，不是高度图**：解压后是 `BG` 类容器，内部是模型/纹理/材质引用。转换路线为 BG/BCH → glTF/OBJ + 贴图；不能直接当 2D 瓦片或高度场使用。
- **模型/贴图**：`PC` 系列容器（如 `PC\x05\x00`、`PC\x0b\x00`）；贴图常以 PC v5 形式存在，具体 BFLIM/BCLIM 路径需在 Phase 1 用真实条目验证。
- **加密 CCI**：本机文件已解密；其它未解密的 CCI 直接拒收并提示，不在 App 内做密钥输入。

### 3.4 仍未验证、必须在 Phase 1 关闭的问题

1. **起点地图槽位**：好奥乐市“地点编号 `0x12`”不等于 `a/0/8/6` 的资源槽位。需用地图表、入口点、地标招牌/建筑/道路视觉交叉确认。
2. **BG → glTF 的完整可行性**：模型壳、材质、贴图、骨骼/动画、碰撞、UV、法线；先转一张图，再决定是否批量。
3. **主角与 NPC 模型**：玩家使用哪个 CM 槽位；临时胶囊体是否先顶上。
4. **文本/名字**：地名、宝可梦名、招式名、特性名、道具名的文本容器和编码；与 Showdown 英文 ID 的映射。
5. **遇敌/野生表、地图连接、传送点**：来源表与格式。
6. **Android 本机转换耗时**：BG→glTF 若在手机上过慢，是否需要“PC 预生成缓存后拷贝到手机”的备选（见第 12 节）。
7. **Showdown Gen7 数据与 USUM 数据差异**：需建立差异清单。

---

## 4. 总体架构

```
┌──────────────────────────── Android 手机 / PC 开发客户端 ────────────────────────────┐
│ Godot 4.8 (GDScript)                                                                 │
│   ├─ 2.5D 相机 / 输入 / 碰撞 / 寻路 / 遮挡收起                                       │
│   ├─ USUM 地图加载（glTF + 贴图 + 碰撞 + meta）                                      │
│   ├─ 战斗表现（消费服务端事件流，不算规则）                                          │
│   ├─ 网络客户端（WebSocket，JSON 帧；后续可换二进制）                                 │
│   └─ Java 原生插件 / AAR（Android）                                                 │
│         ├─ SAF 选 CCI                                                               │
│         ├─ NCSD / NCCH / RomFS 解析（仅已解密镜像，无 keys）                          │
│         ├─ CRAG / LZ11 / PC / BG / BCH / BFLIM 读取与转换                             │
│         └─ 本地缓存（user://usum/）与 manifest                                       │
└──────────────────────────────────┬──────────────────────────────────────────────────┘
                                   │ WebSocket（局域网 ws://；后续 TLS）
┌──────────────────────────────────▼──────────────────────────────────────────────────┐
│ 局域网 PC 服务端（Java）                                                             │
│   ├─ 账号 / 角色 / 存档（SQLite）                                                    │
│   ├─ 世界状态：玩家位置、可见性、聊天、入口/地图切换                                  │
│   ├─ 战斗会话：PvE 编排、校验、事件广播                                               │
│   └─ Showdown 第七世代规则 sidecar（本机 Node.js 进程；Java 管理生命周期）            │
│         └─ 只做规则判定：属性、伤害、命中、状态、能力、天气、Z 招式等                  │
└─────────────────────────────────────────────────────────────────────────────────────┘
```

### 4.1 组件职责

| 组件 | 职责 | 不负责 |
|---|---|---|
| Godot 客户端 | 表现、输入、预测/插值、UI、播放战斗事件 | 权威伤害、存档最终状态、地图入口裁决 |
| Java 导入核心 `usum-core` | CCI 结构校验、RomFS、GARC、LZ11、PC/BG 抽取与转换入口 | 战斗、账号、联网 |
| Android AAR | 把 `usum-core` 接到 SAF，提供线程和进度回调 | 在 Godot 主线程做重 I/O |
| Java 服务端 | 登录、房间、地图切换、玩家同步、世界权威、存档、战斗会话 | 解析 ROM、渲染、向客户端发素材 |
| Showdown sidecar | Gen7 规则判定、回合推进、事件输出 | 账号、地图、存档、UI |
| 研究工具 `python/usum/` | Python 探针、格式验证、一次性转换 spike | 不能作为生产依赖上 Android |

### 4.2 关键技术选择

1. **表现与权威分离**：Godot 不算伤害；Showdown 只在服务端。
2. **Java 导入核**：吸收字节层复杂性；GDScript 只读索引、缓存和转换结果；Android 与 PC 开发版共用同一套算法与测试向量。
3. **转换尽量发生在导入期**：地图/模型在缓存生成时转换；运行时只读 glTF/贴图/碰撞/meta。首版不追求运行时实时从 CCI 渲染全部资源。
4. **先 PC 后 Android**：PC 端 2.5D 原型验证通后，再将同一导入核心包进 AAR。
5. **先单图后全岛**：Phase 1 只验证一张地图的转换、加载、行走和相机，不做全阿罗拉批量转换。
6. **协议先冻结后并行**：Phase 2 开始时先冻结 `protocol/` schema；客户端、服务端按同一 schema 编码，禁止各自发明消息名。

### 4.3 最小网络协议（Phase 2 实现前冻结）

统一信封：

```json
{"v":1,"id":"c-000123","type":"chat.send","payload":{"text":"你好"}}
```

| 方向 | type | 用途 | 首版要求 |
|---|---|---|---|
| C→S | `auth.login` | 本地账号登录 | 是 |
| S→C | `auth.ok` | 返回 token、角色摘要 | 是 |
| C→S | `world.enter` | 请求进入地图/入口 | 是 |
| S→C | `world.snapshot` | 当前地图、坐标、玩家列表 | 是 |
| C→S | `player.move` | 移动意图/位置上报 | 是 |
| S→C | `player.move` | 其他玩家位置/朝向 | 是 |
| C→S | `world.map_change` | 请求通过连接点切图 | 是 |
| S→C | `world.map_changed` | 确认切图并给出生点 | 是 |
| C↔S | `chat.send` / `chat.message` | 地图聊天 | 是 |
| C→S | `battle.action` | 选择技能/精灵球/逃跑 | 是 |
| S→C | `battle.start` / `battle.event` / `battle.end` | 战斗开始、事件流、结算 | 是 |
| C→S / S→C | `ping` / `pong` | 心跳 | 是 |
| S→C | `error` | 可展示错误码与消息 | 是 |

- 首版文本 JSON 便于调试；事件中不要放不可信 HTML。后续大数据量可换二进制，但 schema 版本 `v` 必须保留。
- 玩家移动首版采用“客户端上报 + 服务端速度/边界校验 + 广播”，不做逐帧物理仿真；服务端对地图切换、战斗结果、掉落和存档保持权威。
- 所有消息必须带 `type`、`v`；服务端按连接会话做速率限制。

### 4.4 存档模型（服务端，首版建议）

SQLite 表（字段可随实现调整，但语义固定）：

- `accounts(id, username, password_hash, created_at)`
- `characters(id, account_id, name, created_at)`
- `player_state(character_id, map_id, x, y, z, yaw, updated_at)`
- `party(character_id, slot, species_id, level, moves_json, hp, status, ...)`
- `inventory(character_id, item_id, count)`
- `flags(character_id, key, value)`（剧情/事件/已捕获标记）
- `battle_sessions(id, character_id, state_json, updated_at)`（断线重连）

密码不存明文；本地局域网首版也使用哈希。客户端本地只保存 token 和设置，不保存权威存档。

### 4.5 缓存布局（用户本机）

```
user://usum/
  manifest.json                # 产品码、Title ID、ROM 指纹、版本、导入时间
  maps/<mapId>/
    scene.gltf | scene.glb
    textures/*.png | *.ktx
    collision.bin | collision.json
    walkable.json              # 可行走区域/斜率/边界
    meta.json                  # 入口、NPC 点、传送点、BGM、遇敌表引用
  species/<id>/
    model.glb
    textures/*
  npcs/<id>/*
  text/zh-hans.json
  audio/*
```

- `manifest.json` 至少记录 CCI 的 size、Title ID、产品码、导入器版本、缓存版本；建议加 SHA-256（可按文件大小分段或全量，取决于 Android 性能）。
- 缓存可删；原始 CCI 永远只读；不要复制整份 CCI 到 App 目录。
- 首版只导入“美乐美乐岛当前路线用到的地图 + 约 30 个宝可梦模型 + 所需 NPC/训练家模型”，不做 3.4 GiB 全量导入。
- 导入进度按文件数/字节数上报；重 I/O 与转换在 Java 线程，不阻塞 Godot 主线程。

---

## 5. 2.5D 世界与导入管线

### 5.1 导入流程（从 CCI 到 Godot 场景）

1. **选文件**：Android SAF / PC 文件对话框。
2. **校验**：NCSD 头 `0x100`、分区表 `0x120`、NCCH `0x4000`；校验产品码与 `NoCrypto`；不通过就明确报错。
3. **定位 RomFS**：`0x641000`、`data_offset 0xD420`；解析目录，建立 747 条路径索引。
4. **读取 map GARC**：`a/0/8/6` 按需取条目；解 LZ11；输出 BG 容器。
5. **模型/贴图转换**：BG/BCH + 贴图 → glTF/GLB + PNG/KTX2；记录转换日志（源条目、字节数、三角面数、贴图数）。
6. **碰撞与可行走**：从三角面生成简化碰撞；按坡度、台阶高度、水域、边界生成 `walkable`；人工修地图连接点与建筑入口。
7. **元数据**：地图 ID、显示名、连接点、入口/出生点、NPC 点、遇敌表、BGM；来源必须可追溯。
8. **写缓存与 manifest**：供 Godot 加载；失败可重试、可回滚。

### 5.2 地图转换的交付物（单张图）

```
mapId/
  scene.glb
  textures/*.png
  collision.json 或 collision.bin
  walkable.json
  meta.json
  conversion-report.json
```

- `conversion-report.json` 记录：源 GARC 路径/条目号、原始字节、解压后字节、三角面数、材质数、贴图数、坐标范围、转换工具及版本、失败项。
- `meta.json` 至少包含：`mapId`、`displayName`、`neighbors[]`、`entrances[]`、`spawn`、`bgm`、`encounterTable`（首版可空）。
- **地图显示名不要硬编码在 GDScript**；统一由 meta 或服务端内容表提供。

### 5.3 镜头与角色

- 镜头：透视相机，默认 `yaw = 45°`、`pitch = 40°`、`FOV = 30°`；支持缩放（FOV 24°–40° 或按距离缩放，实现前定一个）；不自由旋转。
- 跟随：平滑跟随玩家，保持屏幕中角色的可见区域；不穿进建筑/墙体；靠近墙体/树冠时做遮挡处理。
- 遮挡：从相机向玩家做射线/球体检测；命中最近遮挡物时，将遮挡物临时降透明或 cutaway；碰撞体保持启用。首版可沿用旧工程 cutaway 思路，但不要直接复制未测试的旧代码。
- 玩家：优先游戏内模型；在确认槽位前允许**胶囊体占位**（用户尚待确认，默认允许）。胶囊半径/高度以 Godot 单位测出后写入常量与测试。
- 移动：WASD/方向键 + 左摇杆；相机相对方向；八方向归一化；Shift/按钮奔跑；坡度限制；不做跳跃、攀爬、游泳。
- 寻路：首版只做玩家自由移动 + NPC 点到点；用简化 walkable 网格或 NavigationMesh；不承诺自动处理复杂立体地形。

### 5.4 无缝与地图切换

- 同一地图内部：不分块切场景（与旧 Stage 2 的 32m 区块方案不同）；整图或按需加载内部子块可后续优化。
- 跨地图：玩家进入连接点 → 客户端显示“前往下一区域”轻提示 → 邻图已在后台预加载则 0.5–1 秒淡入/镜头推移；未就绪则排队，不黑屏。
- 预加载触发：距连接点一定半径（建议 15–25m，按实际地图调）即开始；切换前检查资源、collision、meta 完整。
- 服务端确认切图后才把玩家放入新地图并广播；客户端不得自行把角色瞬移进未授权地图。
- 区域图由 `meta.json` 的 `neighbors[]`/`entrances[]` 描述；不把地图 ID 写死在业务代码里。

### 5.5 首版地图选择与验收

- **候选起点**：美乐美乐岛 · 好奥乐市一带（游戏内地点编号 `0x12`）；若后续确认资源/入口更适合，改利利小镇不影响架构。
- **关键限制**：地点编号 ≠ `a/0/8/6` 资源槽位。必须用游戏内地图表 + 入口点 + 地标视觉交叉对齐；不要直接把 `0x12` 当成 GARC 条目。
- **Phase 1 验收不是“已还原好奥乐市”**，而是“任意一张阿罗拉地图可稳定转出、加载、行走、看镜头”；跑通后再锁定首版起点。

### 5.6 性能预算（先定目标，Phase 1 实测后回填）

| 指标 | 目标 |
|---|---|
| PC 开发机 | 1080p、60 FPS；单图缓存加载 ≤ 5 秒（目标值，待实测） |
| Android 中端机 | 720p、30 FPS；内存峰值与加载时间在 Phase 2 实测后定硬预算 |
| 单图转换 | 首次导入可慢，但需显示进度、可中断/重试 |
| 运行时不卡主线程 | 地图/模型转换在 Java 线程；Godot 线程只做缓存读取和场景挂载 |

---

## 6. 战斗系统：Showdown Gen7 + PvE 先行

### 6.1 为什么用 Showdown

第七世代的属性、能力等级、状态、天气、Z 招式、命中/闪避、异常、道具等规则组合多，自研容易“差一点”。Showdown 的 Gen7 规则经过大量对战验证；作为服务端规则引擎比自研稳，且 PvE/PvP 共用同套规则，后续开 PvP 不用重写。

### 6.2 首版 PvE 闭环（只做一条）

```
野外地图触发点
→ 服务端按遇敌表创建野生宝可梦（首版可先固定 1 只）
→ 服务端创建 Showdown Gen7 单打会话（1v1）
→ 客户端显示战斗场景、血条、技能/精灵球/逃跑按钮
→ 玩家选择 → C→S battle.action
→ 服务端校验并推进 → S→C battle.start / battle.event / battle.end
→ 客户端播放事件
→ 击败/捕获/逃跑 → 回地图；写存档
```

**首版范围：**

- 1v1 野生；无训练家、无天气、无 Z 招式、无 Mega。
- 道具只做精灵球；首版经验/升级/学技能可后置（规则引擎可配置，但 UI 不暴露）。
- 训练家 AI 暂不做；后续用简单策略（最高伤害、优先克制、血量低时回复/换人），不伪装成复杂 AI。
- 战斗事件用结构化事件，不解析自然语言日志；Showdown 的 `|...|` 协议由 sidecar 归一化。

### 6.3 sidecar 集成

- Java 服务端启动并监控一个本地 Node.js 进程；首版用 **stdio JSON 行** 或仅监听 `127.0.0.1` 的内部端口，不对外暴露。
- 建议直接封装 `pokemon-showdown` 的 Gen7 sim/BattleStreams（只做规则判定），不要为了“像 Showdown 服务器”再起一套玩家登录系统。
- 服务端持有战斗种子、双方队伍、回合状态；sidecar 只返回权威事件；进程崩溃时把进行中的战斗标记为可恢复/作废并写日志。
- 客户端**只发送选择**（技能序号、精灵球、逃跑），绝不发送“我造成了多少伤害”。
- 断线重连：服务端从 `battle_sessions` 恢复或重发当前战斗快照；首版支持“重连后继续当前回合”。

### 6.4 数据映射

- 宝可梦名、招式名、特性、道具文本从 ROM 文本表导入；与 Showdown 的英文 ID 建立映射。
- 首版验证集：阿罗拉图鉴前约 30 只 + 御三家 + 常见鸟/虫/鼠；不要一上来做全图鉴。
- 若 Showdown Gen7 与 USUM 游戏内数据有差异，以 USUM 游戏内数据为准修正；差异写入 `data/usum/mapping/differences.md`，不静默吞掉。
- 映射表与差异记录属于项目自有数据，不包含官方文本全文；缓存中的文本只在用户本机。

### 6.5 验收向量

- 至少覆盖：属性克制、麻痹、睡眠、天气（晴/雨）各 3 例；使用固定种子和固定队伍，对比游戏内结果或可复核的规则期望。
- 服务端返回的事件序列可重放；同一输入 + 同一种子在测试中结果一致。
- 客户端断线重连后不重复扣血、不重复结算。

---

## 7. 现有仓库基线与迁移方案

### 7.1 仓库现状（2026-12-25 检查）

- 路径：`D:\Code\pokemworld`；**当前没有 `.git` 仓库**。
- 引擎：Godot 4.8；项目配置 `features = ["4.8", "Mobile"]`；主场景 `res://scenes/main.tscn`，启动加载未白镇。
- 已有：M1 未白镇室外原型（固定斜俯视正交相机、玩家控制器、遮挡 cutaway、327 棵树、建筑/研究所/池塘）、Stage 2 分块世界（32m 区块、流式加载、`world_streamer`/`chunk_math`/`chunk_planner`、测试与文档，文档标注“进行中”）。
- 资产与数据：`data/world/h01_region.json`、`assets/littleroot`、`assets/world` 等均为旧丰缘/未白镇内容。
- 这套工程是**单机丰缘原型**，与新方案（USUM/阿罗拉、联网、ROM 导入、Java 服务端）不兼容；不能直接当作新主线继续堆内容。

### 7.2 复用、归档与替换

| 旧工程内容 | 处置 | 说明 |
|---|---|---|
| Godot 4.8 工程、测试与文档文化 | 保留 | 继续使用 Godot 4.8；保留“运行通过才算完成”的验收方式 |
| `scripts/isometric_camera_rig.gd` | 参考/改造 | 固定相机和跟随逻辑可借用；新方案默认透视 FOV 30°，需另做相机 rig 或改造后对比 |
| `scripts/player_controller.gd` | 参考/改造 | 输入与移动手感可复用；适配新碰撞/坡度/服务端位置校验 |
| `scenes/littleroot/scripts/littleroot_occluders.gd` | 参考 | cutaway 思路可迁移；新方案优先透明/隐藏遮挡，需重做射线检测 |
| `scripts/world/world_streamer.gd` 等 Stage 2 流式调度 | 仅参考调度思路 | 新方案地图是导入的完整 BG 模型，不再用程序化 32m 高度区块；调度/预算思想可保留 |
| `scripts/common/world/*` 程序化树/花/小屋/地面 | 仅测试/兜底 | 可用来搭无 CCI 的临时测试场景或转换失败时的占位场景；**不作为阿罗拉正式内容** |
| 未白镇场景、`h01_region.json`、旧美术与剧情 | 归档 | 不删除；冻结为 legacy；不把内容迁进新主线 |
| 单机本地存档 | 替换 | 联机后位置/队伍/背包/flag 由服务端保存；客户端只留设置与 token |
| 旧启动流程（直接进未白镇） | 替换 | 新启动流程：检查缓存 → 导入引导 → 登录 → 进入 USUM 地图 |

### 7.3 迁移步骤（Phase 0 必须完成）

1. **冻结旧基线**：初始化 Git（或至少做完整压缩备份）；把当前状态提交为基线；建立 `legacy/hoenn-v2.1` 分支或 tag。旧测试继续可跑，证明冻结前是绿的。
2. **禁止继续扩旧内容**：除迁移/复用改造外，不再给丰缘/未白镇加新地图、建筑、剧情；所有新功能进新模块。
3. **建立 `.gitignore`**：忽略 `.godot/`（按团队习惯决定是否提交导入缓存）、`*.cci`、`*.3ds`、`*.cia`、`*.xci`、`*.gba`、`*.nds`、`boot9.bin`、`*.keys`、`user://` 缓存拷贝、提取出的模型/贴图/文本/音频、构建产物。
4. **把方案与证据纳入仓库**：复制 `安卓-USUM-阿罗拉实施方案.md` 到 `docs/usum/`（或 `docs/decisions/` 归档），复制 `usum-inventory.json` 到 `docs/usum/evidence/`，复制 `usum_probe.py` 到 `python/usum/`；本文件同步为 `docs/project-plan-v3.md`。
5. **建新目录骨架**：见 7.4；每个目录放 README，写清职责、负责人、禁止事项。
6. **记录 ADR**：ADR-001“采用 USUM/阿罗拉 + 2.5D + 方案 A”；ADR-002“模块目录与 Godot 工程暂留根目录”；ADR-003“协议/缓存 schema 版本策略”。
7. **保持旧入口可用**：Phase 1 之前不把 `scenes/main.tscn` 改成 USUM 场景以免影响旧测试；新增 `scenes/usum/` 独立入口，稳定后再切换默认启动。

### 7.4 建议目录骨架（Phase 0 结果）

```text
D:\Code\pokemworld\
  project.godot                       # Godot 客户端；暂留根目录，不整体搬迁
  addons/                             # godot_ai（现有）+ 后续 Java Android 插件
  gdscript/                           # 新：GDScript 客户端代码（2026-12-25 起按语言分目录，ADR-004）
    usum/                             # 新：USUM 地图加载、缓存读取、世界元数据客户端
    net/                              # 新：WebSocket 客户端、消息编解码
    battle/                           # 新：战斗表现、事件队列
    ui/                               # 新：登录/导入/战斗/HUD
    tests/                            # 新：合成向量测试、Godot 冒烟、集成测试
  java/                               # 新：Java 代码
    importer/                         # 新：Java Gradle 多模块（usum-core、cli、android）
    server/                           # 新：Java 服务端（Gradle）
  javascript/                         # 新：JavaScript / Node.js 代码
    showdown-sidecar/                 # 新：Node.js Gen7 规则适配
  python/                             # 新：Python 代码
    usum/                             # 新：探针、格式研究、一次性转换 spike
  scenes/                             # Godot 场景资源（非代码）
    usum/                             # 新：USUM 测试入口与后续正式入口
    ui/
    littleroot/, stage2/              # 旧：冻结
  data/usum/                          # 新：映射表、内容表（不含 ROM 原始素材）
  shaders/usum/                       # 新：如有（GDShader）
  protocol/                           # 新：JSON Schema、样例、变更记录
  scripts/                            # 旧：legacy GDScript（common/, stage2/, world/），冻结
  tests/                              # 旧：legacy 测试，冻结
  tools/                              # 旧：legacy 工具，冻结
  docs/
    usum/                             # 新：方案、ADR、验收、风险
    legacy/                           # 旧 M1/Stage 2 文档索引
  _legacy/                            # 现有旧文件隔离区
```

- 暂不把 Godot 工程迁到 `client/`，避免大规模路径改动和团队冲突；等 Phase 2 稳定后再评估。
- `java/importer/`、`java/server/` 的 Gradle wrapper 各自独立，避免 Android 与后端 JDK/插件版本互相污染。

### 7.5 环境基线（已确认 / 待补齐）

| 项目 | 现状 |
|---|---|
| Godot | `D:\DevTool\Godot_v4.8-stable_win64.exe\Godot_v4.8-stable_win64_console.exe`（4.8.stable） |
| 当前 Godot 项目 | `D:\Code\pokemworld`，Mobile 渲染；Windows 开发机 |
| Android Studio | 2026.2.3.7；`D:\DevTool\Android\Android Studio` |
| Android SDK | `D:\DevTool\Android\Sdk`；platforms android-36/37.2；build-tools 36.0.0/37.0.0；platform-tools 37.0.3；NDK 30.0.16248370；CMake 3.31.6 |
| Android JDK | 当前 JBR 25.0.4.1（Android Studio 自带）；Godot Android/Gradle 对 JDK 版本敏感，建议另备 JDK 17 或 21 并锁定到构建脚本 |
| Java 服务端/导入器 | 推荐 JDK 21 LTS（需安装/确认）；Gradle 用 wrapper 锁定版本 |
| Node.js | sidecar 需要；推荐 Node 20 LTS（需安装/确认版本） |
| Godot Android 导出模板 | 此前检查尚未安装；Phase 2 前需安装与 Godot 4.8 匹配的模板 |
| 可用设备 | 本机 Windows 开发；Android 真机/模拟器待确认；尚无 AVD |
| 旧工程验证命令 | `Godot --headless --path D:\Code\pokemworld res://tests/m1_smoke.tscn` 等（见 repo README；只用于 legacy 回归） |

> 说明：Godot Android 构建的 JDK/Gradle/AGP 版本组合是高风险点。先锁定一组可构建版本，写进 `java/importer/android/README.md`，不要每个成员各自试版本。

---

## 8. 团队 `pokemonworld-v2` 协作方式

### 8.1 建议角色与所有权

可一人多职；下表是**默认所有权**，文件冲突时以它为准。角色名称可按实际 AgentTeams 成员调整。

| 角色 | 主要职责 | 建议独占/主写路径 |
|---|---|---|
| Lead / 架构 | 范围控制、协议与 ADR、集成、最终验收 | `docs/usum/`、`protocol/`、本规划 |
| Client-World | Godot 2.5D 相机、地图加载、碰撞/行走、遮挡、视觉 | `gdscript/usum/`、`scenes/usum/`、`shaders/usum/` |
| Client-Net | WebSocket 客户端、登录、HUD、战斗 UI、事件播放 | `gdscript/net/`、`gdscript/battle/`、`gdscript/ui/`、`scenes/ui/` |
| Importer | Java `usum-core`、CLI、Android AAR、SAF、缓存 | `java/importer/`、`python/usum/` |
| World-Convert | BG/BCH/PC → glTF、贴图、碰撞/walkable、地图 meta | `java/importer/` 中转换子模块、`python/usum/`（与 Importer 共用需协调） |
| Server | Java 服务端、SQLite、房间/同步/存档、sidecar 进程管理 | `java/server/` |
| Battle | Showdown Gen7 sidecar、事件归一化、数据映射、战斗测试向量 | `javascript/showdown-sidecar/`、`docs/usum/battle/` |
| QA / Integration | 回归、验收证据、性能记录、构建复现 | `gdscript/tests/`、`docs/usum/qa/` |

### 8.2 工作规则

1. **文档先行**：接口、协议、缓存格式、地图 meta 字段先在 `docs/usum/` / `protocol/` 写清，再写实现；变更走 ADR 或协议变更记录。
2. **先契约后并行**：任何跨模块工作必须先确认输入/输出/验收命令；没有验收标准的任务不分派。
3. **小步合并**：分支 `feat/<area>-<topic>`、`fix/...`、`spike/...`；每个 PR 只做一件事，附测试命令和结果。
4. **不跨所有权改文件**：需要改别人路径时先通知 owner；共享文件（`project.godot`、`protocol/`、本规划、依赖版本）由 Lead 合并。
5. **代码评审**：实现者不能自己批准自己的实现；关键路径（ROM 解析、协议、战斗、存档）至少一名其他成员 review。QA 不修实现，除非任务被重新分配。
6. **证据优先**：结论附命令、日志、截图、转换报告；不写“应该能跑”。遇到未知格式，先写最小探针。
7. **时间盒**：BG/BCH 转换或 Showdown 接入若连续 3 个工作日无进展，升级给 Lead 讨论替代方案；不要静默拖延。
8. **不污染仓库**：每次提交前检查 `git status`；发现 ROM、密钥或提取素材混入，立即移除并轮换相关文件（如涉及密钥则按安全流程处理）。
9. **不删旧成果**：旧未白镇/Stage 2 代码只归档不改写历史；删除大文件前先确认无引用。

### 8.3 任务卡模板

每个任务（或 AgentTeams task）至少包含：

- **目标**：一句话可验收的结果。
- **输入/前置**：依赖的文档、ROM 条目、接口。
- **交付物**：文件/命令/报告。
- **验收标准**：可检查的条目（建议 3–6 条）。
- **验证命令**：实际可执行的命令及其预期结果。
- **范围外**：明确不做什么，防止膨胀。
- **风险/未知**：需要 Lead 决策的事项。

### 8.4 质量门（与 AgentTeams 配合时）

- 实现任务必须提供 `verify` 命令与验收证据；不能执行的测试要写明原因和替代检查。
- 关键质量门顺序：实现 → 验证 → 评审 → 集成。评审通过前不得合并到主线。
- 修复任务必须关联评审发现；修复后重新评审，不跳过。
- 没有用户明确批准，不启动部署、公网暴露或把 ROM 上传到任何服务。
- 若使用 AgentTeams：Captain 在 staged 阶段给出完整 DAG 和成员名单；成员按 task claim 工作；任务卡使用 objective / acceptance / verify / inScope / outOfScope；由 Captain 或指定 reviewer 审核，不自行改契约。

### 8.5 Definition of Done

- 代码可构建，既有测试仍通过；新增/修改行为有测试或可复现检查。
- 对应文档、ADR、协议 schema 已更新。
- 无 ROM/keys/官方素材进入仓库或构建产物。
- 运行/性能/已知限制写进报告；未完成项有明确后续任务。

---

## 9. 推进路线与任务分解

### 9.1 里程碑总览

| 阶段 | 周期（估算） | 目标 | 出口门 |
|---|---|---|---|
| **G0 / Phase 0** | 0.5–1 天 | 冻结旧工程、建立新结构与基线 | 旧测试绿、新目录/文档就位、无 ROM 入库 |
| **G1 / Phase 1（方案 A 的 Phase A）** | 1–2 周 | PC 单地图 2.5D 原型 | 一张 USUM 地图转换成功、能走、有高低差、双图切换、镜头验收 |
| **G2 / Phase 2** | 2–4 周 | Android + 局域网联机 | 安卓能导入并登录；两个客户端同图可见、聊天；断线/重启可恢复 |
| **G3 / Phase 3** | 4–8 周 | PvE 战斗闭环 | 1v1 野生战斗可完成；规则测试向量通过；可重连 |
| **G4 / Phase 4** | 之后 | 内容扩展 | 第二/三岛、训练家、更多宝可梦；Z/Mega/PvP/公网另行评估 |

> 周期是参考，不是承诺；每个出口门未通过不得对外宣称完成。尤其不要为了赶 G2 跳过 G1 的地图转换验证。

### 9.2 Phase 0（立即执行）

**目标**：把“旧丰缘单机工程”和“新 USUM 方案”分开，团队可以无冲突开工。

**任务：**

1. 备份/初始化 Git；基线提交；`legacy/hoenn-v2.1` 分支或 tag。
2. 将 USUM 方案、inventory、探针纳入 repo（路径见 7.3）。
3. 建立 7.4 目录骨架与 README。
4. `.gitignore` 与“禁止提交清单”。
5. 写 ADR-001（范围）、ADR-002（目录/Godot 暂留根）、ADR-003（协议版本/缓存 manifest）。
6. 确认环境：JDK 17/21、Node 20 LTS、Godot 导出模板、Android 真机/模拟器；记录在 `docs/usum/environment.md`。

**验收**：

- `git status` 干净；基线可检出；旧 M1 测试仍绿（或记录原有的失败项）。
- 新增目录存在且各有 README；本规划与主方案进入 docs。
- 团队每个成员能从仓库 README 找到启动命令、测试命令、当前阶段入口。

### 9.3 Phase 1 / G1（PC 单地图 2.5D 原型）

**目标**：验证“CCI → 一张地图 → Godot 可玩”的最短路径。

**A. 导入器核心（Java）**

- 读取 NCSD/NCCH/RomFS/GARC/LZ11，本机 CCI 上通过清单统计；
- 先用 `a/0/8/6` 的 1 个真实条目与 `a/0/9/4` 的 1 个模型条目做样例；
- 单测使用合成字节，不依赖 CCI；真实 CCI 集成测试标记 `requires-local-rom`，CI 默认跳过。

**B. 地图转换 spike（BG/BCH）**

- 从 `a/0/8/6` 选择 1 张候选图，解出 BG、贴图与模型；
- 输出 `scene.glb` + 贴图 + `conversion-report.json`；
- 记录工具、版本、命令、失败项；若直接用现有查看器导出，必须记录“来源条目 + 工具版本”，不可只留成品。

**C. Godot 场景**

- 新增 `scenes/usum/usum_test.tscn`，接入 glTF 与碰撞；
- 2.5D 固定镜头、玩家胶囊占位、行走、坡度/台阶、水域阻挡；
- 1 个 NPC 占位、1 个触发点、1 条占位对话；
- 两张地图的预加载/短转场（可先用同一地图的两个入口验证机制）。

**G1 验收：**

- 任意一台没有 keys 的电脑，用同一 CCI 和导入器能生成相同缓存统计。
- 一张 USUM 地图稳定转换并加载；报告中有面数/贴图数/坐标范围/耗时。
- 玩家能在地图中连续行走 1 分钟以上，不穿地、不卡边界；高低差和相机遮挡正常。
- 双图预加载切换不黑屏（或 ≤ 1 秒转场）；切换后位置正确。
- 删除缓存后，能从真实入口重新导入；错误信息可读。
- 形成第一份性能读数（PC 1080p/60fps 是否达标，否则记录偏差）。

### 9.4 Phase 2 / G2（Android + 局域网）

**目标**：让另一个人在同一张图里看到你。

**任务：**

1. `importer-android` AAR：SAF 选 CCI、进度、缓存写入 `user://usum/`、错误处理；用 `FileChannel`/分段读取，不整文件进内存。
2. 服务端最小闭环：登录/角色、世界入口/地图切换、玩家同步、聊天、SQLite 存档。
3. Godot 网络客户端：连接/重连、快照、插值、错误 UI。
4. Android 设备/模拟器真机验证：启动、导入、登录、同图显示、聊天。

**G2 验收：**

- 两台客户端（Android+Android 或 Android+PC）同图互见、移动、聊天；第三台加入能看到前两者。
- 一台全部关闭并重启服务端后，客户端给出“服务器不可用/重连中”，不崩溃；重连后恢复位置/存档。
- APK 内无 keys、无 ROM；安装包体积不因官方素材暴涨；缓存可在设置中清理。
- 记录安卓目标设备上的帧率/内存/导入耗时。

### 9.5 Phase 3 / G3（PvE 战斗）

**目标**：跑通一场 1v1 野生战斗并正确回写。

**任务：**

1. 服务端接入 Showdown Gen7 sidecar；完成 start / action / event / end 编解码。
2. 战斗状态机、断线恢复、战斗日志（服务端）。
3. 客户端战斗 UI：血条、技能按钮、精灵球、逃跑、事件播放。
4. 数据映射：物种/招式/特性/道具，至少验证集 30 只。
5. 规则测试向量与差异记录。

**G3 验收：**

- 用固定种子和固定队伍，属性克制/麻痹/睡眠/天气各 3 例结果符合预期。
- 完整闭环：遇敌 → 选技能 → 回合推进 → 击败/捕获/逃跑 → 回地图 → 存档可读。
- 客户端发送 `battle.action`；服务端不接受客户端伤害数值；抓包检查。
- 断线重连恢复到当前回合，不重复伤害或结算。
- 战斗期间主线程不卡；事件播放可跳过/加速（可选）。

### 9.6 Phase 4 / G4（之后）

- 第二/第三岛、更多宝可梦、训练家战、Z 招式、Mega、天气、双打、PvP、公网、反外挂、账号体系。
- Switch 素材可行性单独立项；不与 USUM 首版混合。
- 在单区稳定后，再评估“同岛连续大世界”；跨岛用船/飞行等自然加载。

### 9.7 第一周行动清单（建议）

| 天 | 工作 | 负责 | 产出 |
|---|---|---|---|
| D1 | 备份/初始化 Git；冻结旧工程；建立目录、README、`docs/usum/` | Lead + QA | legacy 分支/tag；基线提交；目录骨架 |
| D1 | 确认 JDK/Node/导出模板/Android 设备；写环境记录 | Lead + Server + Importer | `docs/usum/environment.md` |
| D2 | Java 导入器：NCSD/NCCH/RomFS/GARC/LZ11 读取；合成单测 | Importer | `usum-core` 初版 + 单测 |
| D3–D4 | 从 `a/0/8/6` 取一个真实地图条目，解析 BG/贴图/模型；转出 glTF | World-Convert + Importer | `conversion-report.json` + `scene.glb` |
| D4–D5 | Godot 2.5D 测试场景：加载、镜头、胶囊行走、碰撞 | Client-World | `scenes/usum/usum_test.tscn` 可运行 |
| D5–D6 | 第一次验收：无 keys 导入、行走、高低差、遮挡；记录性能 | QA | G1 预验收记录（可带未关闭项） |
| D6–D7 | 复盘：锁定起点地图、转换路线、下一步任务卡 | Lead | 更新规划与任务板；启动 G2 准备 |

---

## 10. 验证、测试与验收

### 10.1 测试分层

| 层 | 跑在哪里 | 数据 | 是否进入 CI |
|---|---|---|---|
| 导入器单元测试 | Java 本地/CI | 合成 GARC/LZ11 字节、固定样例 | 是 |
| 服务端单元/集成测试 | Java 本地/CI | 内存/SQLite 临时库、内存 WebSocket | 是 |
| 协议契约测试 | 任意 | JSON Schema 样例 | 是 |
| Godot 逻辑/场景冒烟 | Godot headless | 合成/占位数据 | 是 |
| 真实 CCI 集成 | 有 CCI 的机器 | 用户本机 CCI | 否；本地手动运行并记录 |
| 真机/局域网验收 | Android + PC | 真实缓存 | 否；记录设备、版本、截图 |

### 10.2 不可妥协的检查

- **无密钥检查**：仓库、APK、服务端均无 `boot9`/`keys`/密钥输入代码路径；代码扫描与人工 review 双重确认。
- **无 ROM 检查**：`git status`、APK 解包、缓存体积；发现即阻断。
- **无客户端伤害权威**：协议与代码检查客户端不发送伤害；服务端对所有战斗动作校验。
- **服务端重启/断线**：至少一次杀服务端进程，确认客户端不崩溃、可重连。
- **地图边界**：玩家不能掉出地图、穿过建筑、进入未加载邻图时被卡住。

### 10.3 证据保存

- 验收报告放 `docs/usum/qa/`；包含 commit、环境、命令、输出摘要、截图/日志路径。
- 截图只保存在团队内部文档/验收目录，不公开发布含官方画面的大图；不把提取素材提交到仓库。
- 性能记录含硬件、分辨率、帧率、导入耗时、内存峰值；没有实测就写“未测”。

---

## 11. 风险与应对

| 风险 | 概率 | 影响 | 应对 | 责任 |
|---|---|---|---|---|
| BG/BCH 转换比预期难 | 中高 | G1 卡住 | 先只做 1 张图；用现成查看器/工具导出并记录；3 天时间盒；必要时用旧程序化场景只做引擎联调，不冒充阿罗拉内容 | World-Convert |
| 起点地图槽位对不上 | 高 | 首图选错/返工 | 以实际地图表 + 入口 + 地标交叉验证；不把地点编号当资源槽位；G1 先做“任意一张图” | Lead + World-Convert |
| Android 本机 BG 转换过慢/内存不足 | 中高 | G2 体验差 | 先测真实转换耗时；只导当前岛；贴图降采样、LOD；若手机端转换不可行，评估 PC 预生成缓存拷贝方案（需用户确认） | Importer + Client-World |
| JDK/Gradle/Android 构建链不兼容 | 中 | APK 构建失败 | 锁定 JDK 17/21 与 Gradle/AGP 版本；先在最小样例打通；写入环境文档 | Server + QA |
| Showdown Gen7 与 USUM 数据差异 | 中 | 战斗结果偏差 | 以游戏内数据为准建差异表；首版只验证小集合；记录版本 | Battle |
| Showdown sidecar 进程崩溃/挂起 | 中 | 战斗中断 | Java 监控和重启；战斗可恢复/作废并记录；sidecar 不对外暴露端口 | Server + Battle |
| 团队没有个人 CCI | 中 | 无法本地联调 | 用合成测试和占位场景；真实导入只在有 CCI 的机器执行；不共享 ROM/缓存 | Lead |
| 旧工程与新方案并行导致冲突 | 高 | 合并困难/返工 | Phase 0 冻结 legacy；禁止扩旧地图；新功能只进新目录；旧代码复用需单独任务 | Lead |
| 当前无 Git，团队并发覆盖 | 高 | 丢代码 | Phase 0 立即初始化 Git/基线备份；分支与评审；关键文件独占 | Lead |
| 范围膨胀到全阿罗拉/全图鉴/PvP | 中高 | 首版永远发不出 | 严格按 G0–G3 门；MVP 清单外置为 G4；任何加范围需用户确认 | Lead |
| 法律/分发风险 | 中 | 项目风险 | 仅个人/局域网；不公开分发 ROM/素材/密钥；仓库禁令；不上架 | Lead |
| 网络协议/缓存格式返工 | 中 | 联调停滞 | 先写 schema 和样例；版本字段；变更评审；客户端/服务端共用契约测试 | Lead + Server |
| 手机性能不达标 | 中 | 体验差 | 先 PC 后手机；只导单岛；LOD/降采样；实测后定预算 | Client-World + QA |

---

## 12. 待确认决策（默认值）

| # | 决策 | 当前默认 | 影响 |
|---|---|---|---|
| 1 | 首版起点 | 好奥乐市一带（地点编号 0x12；资源槽位待验证） | 仅内容选择，不改架构 |
| 2 | 是否允许临时胶囊体主角 | 允许 | 不阻塞世界/联机；主角模型后补 |
| 3 | PC 服务端是否放本机 | 是 | 局域网开服；公网放 G4 |
| 4 | 若 Android 本地转换过慢，是否允许 PC 预生成缓存后拷贝到手机 | 默认先以 Android 本机完成为目标；若实测不可行，再经用户确认后评估 PC 预生成缓存 | 影响 G2 导入栈和验收；需用户确认 |
| 5 | JDK/Node 版本 | 建议 JDK 21 LTS + Node 20 LTS | 构建链稳定性 |
| 6 | 是否把 Godot 工程迁到 `client/` | 暂不迁，保持根目录 | 降低迁移风险；Phase 2 后再评估 |
| 7 | 首版官方验证集 | 阿罗拉图鉴前约 30 只 + 御三家 + 常见鸟/虫/鼠 | 战斗数据量 |
| 8 | 是否接受先做“占位战斗 UI”再替换 3D 战斗场景 | 接受（建议） | 先跑通事件流，不阻塞 UI 美术 |

> 若用户未另行指定，团队按以上默认推进；任何默认变更需在 `docs/usum/decisions/` 留记录。

---

## 13. 附录

### 附录 A：建议的首批任务卡（可直接转为任务板）

| ID | 任务 | 负责 | 交付/验收 | 依赖 |
|---|---|---|---|---|
| G0-1 | 冻结旧工程、初始化 Git、基线备份 | Lead + QA | 基线提交；legacy 分支/tag；旧测试结果记录 | 无 |
| G0-2 | 目录骨架与文档入库 | Lead | 7.4 目录、README、方案/inventory/探针进 docs/tools | G0-1 |
| G0-3 | 环境与构建矩阵确认 | Server + QA | JDK/Node/模板/设备已确认并写入 `docs/usum/environment.md` | 无 |
| G0-4 | 协议与缓存 schema v1 | Lead + Server + Importer | `protocol/` JSON Schema + 样例 + 变更规则 | G0-2 |
| G1-1 | Java 导入核心（NCSD/NCCH/RomFS/GARC/LZ11） | Importer | 合成单测通过；真实 CCI 清单统计匹配 | G0-4 |
| G1-2 | 首张地图 BG 转换 spike | World-Convert | 1 张图 glTF + 贴图 + conversion-report；有来源/工具记录 | G1-1 |
| G1-3 | Godot 2.5D 场景加载/行走/相机 | Client-World | 60FPS 基线；可行走、坡度/台阶、遮挡；冒烟测试 | G1-2 |
| G1-4 | 双图预加载/转场 | Client-World | 不黑屏；≤1s 转场；边界正确 | G1-3 |
| G2-1 | Android AAR + SAF 导入 | Importer | 真机选 CCI、生成缓存、可清理、无 keys | G1 |
| G2-2 | 服务端最小房间 | Server | 登录、同图同步、聊天、地图切换、SQLite 存档 | G0-4 |
| G2-3 | Godot 网络客户端与 UI | Client-Net | 两台客户端互见/聊天；断线提示；重连 | G2-2 |
| G3-1 | Showdown sidecar 接入 | Battle + Server | 1v1 会话、事件流、测试向量；异常恢复 | G2 |
| G3-2 | 战斗 UI 与 PvE 闭环 | Client-Net + Battle | 遇敌→战斗→捕获/逃跑→回地图；断线重连 | G3-1 |
| QA-1 | G1/G2/G3 门禁验收 | QA | 验收报告 + 证据；未通过项列表 | 各阶段 |

### 附录 B：外部参考资料

- USUM 地点编号（第七世代）: https://wiki.52poke.com/wiki/地点编号（第七世代）
- GARC 解析参考（romkit）: https://docs.rs/romkit/0.1.1/src/romkit/formats/garc.rs.html
- LZ11 解码参考（mtheall/decompress）: https://raw.githubusercontent.com/mtheall/decompress/master/source/lz11.c
- 3DS 容器/NoCrypto 相关参考：3dbrew NCSD/NCCH 文档、Citra 相关资料（以实际文件头验证为准）

### 附录 C：文件与证据索引

- 主方案：`D:\DSH space\宝可梦游戏分析\安卓-USUM-阿罗拉实施方案.md`
- 早期技术方案（已被 USUM 方案取代）：`D:\DSH space\宝可梦游戏分析\宝可梦网游-技术方案.md`
- 早期合众方案（不再作为主线）：`D:\DSH space\宝可梦游戏分析\安卓-Gen5-合众实施方案.md`
- 实测清单：`D:\DSH space\宝可梦游戏分析\usum-inventory.json`
- 研究探针：`D:\DSH space\宝可梦游戏分析\tools\usum_probe.py`
- 旧规划备份：`D:\Downloads\PokemonWorld_V2.0_项目规划_V2.1_备份_20261225.md`
- 当前旧工程：`D:\Code\pokemworld`（无 git；以 2026-12-25 检查为准）

### 附录 D：修订记录

| 版本 | 日期 | 说明 |
|---|---|---|
| V2.1 | 2026-12-24 | 环境校准与丰缘布局修订（单机 3D，已归档） |
| V3.0 | 2026-12-25 | 团队 `pokemonworld-v2`；切换为 USUM/阿罗拉 2.5D 方案 A；加入 ROM 导入、Java 服务端、Android、Showdown Gen7、旧工程迁移与任务分解；旧版完整备份 |
