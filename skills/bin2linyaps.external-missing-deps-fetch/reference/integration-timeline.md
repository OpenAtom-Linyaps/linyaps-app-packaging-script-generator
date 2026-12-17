# 端到端集成时序

本 skill 是 compat-testing → fetch → pak_linyaps 三阶段流水线的中间环节。除读取 compat-testing 产出的 `missing_deps.*` 外，也可由用户/上游通过 `fetch_missing_deps.sh --deb-url=<url>...` 直接补充外部库 deb URL（不依赖构建报告），URL 只写入 `missing_deps_urls.conf`，`templates/linglong.yaml` 只写经核验包名。

## 时序图

```mermaid
sequenceDiagram
    participant CT as compat-testing run_tasks.sh
    participant PK as pak_linyaps.sh
    participant LB as ll-builder build
    participant FM as fetch_missing_deps.sh
    participant FIX as bin2linyaps.fix
    participant DM as download_missing_deps.sh

    Note over CT: 阶段① 首次构建
    CT->>PK: step3 调用 pak_linyaps.sh --build_tmp_dir=<tmp>
    PK->>LB: 执行构建
    LB-->>PK: 生成 missing_deps.json / missing_deps.csv

    Note over CT: 阶段② 元数据归集
    CT->>CT: step3b 写 build_meta.json（reports/<pkg>/）

    Note over FM,FIX: 阶段③④ 修复（并列，可任意序）
    CT->>FM: fetch_missing_deps.sh --project-dir [--build-tmp-dir] [--deb-url=<url>...]
    FM->>FM: apt-file 反查 / URL 文件名解析 → apt-cache 核验 → 仅包名追加 buildext.apt.depends → 合并去重生成 missing_deps_urls.conf
    CT->>FIX: fix_package_id.sh（结构验证修复）

    Note over CT: 阶段⑤ 重新构建
    CT->>PK: build_pak() 第二次构建
    PK->>DM: 检测到 missing_deps_urls.conf → 调用 download_missing_deps.sh
    DM-->>PK: 下载解压 deb 到 binary_dir（非阻塞）
    PK->>PK: handle_special_paths.sh --phase=libfix（补 .so 软链）
    PK->>LB: 执行构建
    LB-->>PK: 构建完成
```

## 阶段表

| 阶段 | 执行者 | 关键产物 | 数据流向 |
|------|--------|----------|----------|
| ① 首次构建 | `compat-testing` step3（`run_tasks.sh` L196-255）调用 `pak_linyaps.sh --build_tmp_dir=<tmp>` | `missing_deps.json` / `missing_deps.csv` | `ll-builder build` 在 `<tmp>/<basename(project_dir)>/` 内生成 |
| ② 元数据归集 | `compat-testing` step3b（`run_tasks.sh` L441-466） | `build_meta.json`（`reports/<pkg>/`） | 字段 `build_tmp_dir` / `project_dir` / `missing_deps_json` / `missing_deps_csv` |
| ③ 依赖分析 | `fetch_missing_deps.sh --project-dir=<proj> [--build-tmp-dir=<tmp>] [--deb-url=<url>...]` | 更新的 `templates/linglong.yaml`（仅经核验包名）+ `missing_deps_urls.conf`（全部 URL，唯一落盘位置） | apt-file 反查 → apt-cache 核验 → ruamel.yaml 追加 → apt-get download --print-uris / 显式 URL → conf 合并去重；无报告有 `--deb-url` 也可执行 |
| ④ 结构修复（并列） | `bin2linyaps.fix`（`fix_package_id.sh`） | 修复后的结构文件 | 修复验证报告结构问题，与本 skill 并列 |
| ⑤ 重新构建 | `pak_linyaps.sh` `build_pak()` | 最终玲珑包 | download_missing_deps.sh（deb L1039-1048 / appimage L793-802 / tar L973-982）→ handle_special_paths.sh libfix（deb L1053 / appimage L807 / tar L987）→ `ll-builder build` |

## 数据流向说明

- ③（依赖分析）和 ④（结构修复）无数据依赖，可任意顺序或并行执行。
- ⑤（重新构建）必须在 ③ 完成后才有意义：`pak_linyaps.sh` 需检测到 `missing_deps_urls.conf` 才会触发 `download_missing_deps.sh`。
- 无 `missing_deps.*` 但提示词要求补充外部库 deb URL 时，③ 通过 `--deb-url` 直接生成/合并 conf，无需等待 compat-testing。

## 关键产物路径表

| 产物 | 路径 | 说明 |
|------|------|------|
| `missing_deps.json` | `<build_tmp_dir>/` | `ll-builder build` 生成的缺失依赖报告（JSON） |
| `missing_deps.csv` | `<build_tmp_dir>/` | `ll-builder build` 生成的缺失依赖报告（CSV） |
| `build_meta.json` | `reports/<pkg>/` | 元数据归集，含构建路径与 missing_deps 路径 |
| `missing_deps_urls.conf` | `<project_dir>/` | 全部 deb URL 的唯一落盘位置，与 `pak_linyaps.sh` 同级；URL 不进入 `linglong.yaml` |
