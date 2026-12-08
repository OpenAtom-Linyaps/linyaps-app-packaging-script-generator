# bin2linyaps.binary.transfer 技能

## 概述

`bin2linyaps.binary.transfer` 將 Linux 二進制包（**deb** / **tar 歸檔** / **AppImage**）轉換為玲瓏（Linyaps）便捷打包工程，以 `--src_type` 單入口驅動三類 workflow。合併自原 deb 工程生成、tar 轉換、AppImage 轉換三個技能（詳見 `../../docs/plan/bin2linyaps-binary-transfer-merge-plan.md`）。

## 為什麼合併

三個技能原本各自維護一份 `pak_linyaps.sh`（1115 / 1015 / 881 行）與 6 個共享腳本，差異僅限四處：解壓方式、目錄佈局、入口解析鏈、wrapper 命名。合併後：

- 共享腳本與白名單配置只有一份，`scripts/sync_scripts.sh --check` 不再需要跨目錄比對。
- 三類型共用同一構建流程，修復一處即三類型同時受益。
- 新增源包類型只需擴展 `resolve_src_type` 與 `extract_*` 分支。

## 目錄結構

```
bin2linyaps.binary.transfer/
├── SKILL.md                              # 技能定義（三類型 workflow）
├── README.md                             # 本文檔
├── config/
│   └── base_runtime_whitelist.conf       # base/runtime 白名單（唯一副本）
├── reference/
│   └── files_res_structure.md            # files_res/ 目錄規範
├── examples/
│   └── build_config.example.json          # JSON 構建配置範例
├── scripts/
│   ├── handle_special_paths.sh            # 雙模式：--phase=paths / --phase=libfix
│   ├── dedup_desktop_files.sh
│   ├── disable_desktop_path_key.sh
│   ├── validate_bin_nesting.sh
│   ├── analyze_entry_script.sh
│   ├── download_missing_deps.sh
│   ├── scan_executables.sh
│   ├── extract_appimage.sh
│   ├── resolve_binary_path.sh
│   ├── resolve_exec_command.sh
│   ├── parse_appimage_metadata.sh
│   ├── parse_build_config.sh
│   ├── validate_pak_script.sh
│   └── validate_base_runtime.sh
├── templates/
│   ├── linglong.yaml                      # 單一模板
│   ├── pak_linyaps.sh                     # 單一構建腳本（--src_type 分派）
│   └── files_res/                         # 資源骨架
│       └── share/{applications,icons/hicolor/512x512/apps,mime/packages,pixmaps}
└── tests/
    ├── test_task.sh                       # 測試入口
    ├── test_pak_linyaps.sh                # 模板函數單測
    ├── test_handle_special_paths.sh
    ├── test_dedup_desktop_files.sh
    └── test_disable_desktop_path_key.sh
```

## 三類型差異

| 維度 | deb | tar | appimage |
|------|-----|-----|----------|
| 解壓 | `dpkg -x` | `tar -xf -C` | `extract_appimage.sh` |
| 目錄佈局 | `binary/` 平鋪 | `binary/` 平鋪 | `binary/lib/${app_prefix}/` 保留原始結構 |
| 入口解析 | desktop `Exec=` | desktop `Exec=` → `scan_executables.sh` | `resolve_binary_path.sh` → `AppRun` → `AppRun.wrapped` → `resolve_exec_command.sh` |
| wrapper 名 | `${binary_name}.wrapper` | `${binary_name}.wrapper` | `${app_prefix}.wrapper` |
| 源碼包檢測 | 無 | 有 | 無 |

`--src_type` 未指定時按 `src_path` 後綴推斷：`*.deb` → deb、`*.appimage` → appimage、其餘 → tar。

## 快速使用

```bash
# 1. 解析配置JSON（可選）
eval "$(bash skills/bin2linyaps.binary.transfer/scripts/parse_build_config.sh build_config.json)"

# 2. 生成工程（由 agent 按 SKILL.md Step 7 執行，或在已有工程目錄直接運行）
bash CI_ll_com.example.app/pak_linyaps.sh \
  --src_path=/path/to/app.deb \
  --package_id=com.example.app \
  --origin_version=1.0.0 \
  --linyaps_arch=x86_64 \
  --output_dir=./output
```

## 測試

```bash
bash skills/bin2linyaps.binary.transfer/tests/test_task.sh
```

## 相關文檔

- [技能定義](SKILL.md)
- [構建約束](../bin2linyaps.constraints/SKILL.md)
- [合併實現方案](../../docs/plan/bin2linyaps-binary-transfer-merge-plan.md)
