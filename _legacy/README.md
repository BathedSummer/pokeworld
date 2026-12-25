# M1 遗留文件隔离说明

- `test.tscn.bak`：原工程根目录的 `test.tscn`，引用了当前不存在的 `res://sprite_2d.gd` 与 `res://sprite_2d1.gd`，且不是可运行的主场景。
  M1 未删除该实验场景内容，而是原样移动到本目录并把扩展名改为 `.bak`，使 Godot 不再将其作为场景扫描/加载，避免缺失引用污染启动日志。
- 如需恢复：把 `test.tscn.bak` 改回 `test.tscn` 并移回工程根目录，同时补齐它引用的两个脚本。

主场景现为 `res://scenes/main.tscn`（见 `docs/m1-architecture.md`）。
