# tools/usum — 探针、格式研究与一次性转换 spike

- `usum_probe.py`：2026-12-25 的 USUM CCI 研究探针（依赖 pyctr；研究用，不是生产导入器）。
  用法：`uv run --with pyctr python tools/usum/usum_probe.py "<CCI 路径>" "<输出 JSON 路径>"`。
  **输出文件不入库**（`tools/usum/out/` 已 gitignore）；只读 CCI，不解密、不处理加密镜像。
- G1 起 World-Convert / Importer 可在此放一次性研究脚本（`bg_*`、`bch_*` 等），但生产代码在 `importer-java/`。
- 禁止：把 CCI、keys、提取的官方素材（模型/贴图/文本/音频）写入本目录或任何仓库路径。

G1-2 交付（BG/BCH → glTF）的报告模板：`docs/usum/qa/` 或 `docs/usum/evidence/`，需含来源条目、工具版本、命令、面数、贴图数、坐标范围、失败项。
