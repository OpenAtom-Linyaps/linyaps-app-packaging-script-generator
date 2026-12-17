---
name: bin2linyaps.binary.transfer
description: >
  將 Linux 二進制包（deb / tar 歸檔 / AppImage）轉換為玲瓏（Linglong）便捷打包工程
  （linglong.yaml + pak_linyaps.sh），以 --src_type 單入口驅動三類 workflow。
user-invocable: false
---

# 玲瓏工程生成（deb / tar / AppImage 三類型統一）

## 功能說明

將 Linux 二進制包轉換為玲瓏打包工程，產出 `pak_linyaps.sh`（完整構建腳本）與 `templates/linglong.yaml`（模板）。三種源包類型共用同一套腳本與模板，差異集中在「解壓方式、目錄佈局、入口解析、wrapper 命名」四處，由 `--src_type` 分派。

> **約束**：本 skill 遵循 `bin2linyaps.constraints` SKILL（wrapper/command 契約、`${ll_version}` 版本契約、package_id 契約、base/runtime 白名單、依賴核驗、模板完整性、運行期操作契約）。以下只保留本 skill 特有內容。

## 觸發詞

```
convert deb, convert tar, convert appimage, 轉換 deb, 轉換 tar, 轉換 appimage, 二進制包打包
```

## 輸入方式

支持兩種參數傳遞方式（優先級：JSON 配置文件 > 交互式傳參）。

### 方式一：JSON 配置文件（推薦）

```bash
eval "$(bash "${skill_root}/scripts/parse_build_config.sh" config.json)"
```

範例：`examples/build_config.example.json`。結構分為 `main`（必填）與 `optional`（可選）：

```json
{
  "main": {
    "src_url": "/path/to/app.deb",
    "app_name": "My Application",
    "package_id": "com.example.myapp",
    "description": "應用描述",
    "icon_url": "https://example.com/icon.png",
    "src_type": "deb"
  },
  "optional": {
    "binary_name": "",
    "app_version": "1.0.0",
    "base_id": "org.deepin.base",
    "base_version": "25.2.2",
    "runtime_id": "org.deepin.runtime.dtk",
    "runtime_version": "25.2.2",
    "linyaps_arch": "x86_64",
    "output_dir": "./output",
    "build_extra_args": "--skip-output-check",
    "export_type": "uab",
    "nested_script": ""
  }
}
```

**解析腳本行為**：驗證 JSON 格式與 `main`/`optional` 頂層結構；`app_name`/`package_id`/`description` 為必填；`src_url`/`appimage_file`/`appimage_url` 至少一個非空（統一輸出為 `src_path`）；`src_type` 為空時按 `src_path` 後綴推斷；未知欄位輸出警告；輸出扁平 `key=value`。

### 方式二：交互式傳參

| 參數 | 說明 | 必填 | 範例 |
|------|------|------|------|
| `src_path` | 源包路徑（deb / tar / AppImage） | ✅ | `/path/to/app.deb` |
| `app_name` | 應用名稱 | ✅ | `My Application` |
| `package_id` | 玲瓏包 ID（反向域名格式） | ✅ | `com.example.myapp` |
| `description` | 應用描述 | ✅ | `A sample application` |
| `icon_path` | 圖標下載 URL 或本地路徑 | ✅ | `https://example.com/icon.png` |
| `src_type` | 源包類型 `deb`/`tar`/`appimage`；空值按後綴推斷 | ❌ | `deb` |
| `binary_name` | 顯式指定可執行檔名 | ❌ | `demo-app` |
| `app_version` / `origin_version` | 版本號（`origin_version` 由 `generate_version_from_origin()` 歸一化為 `X.Y.Z.W`） | ❌ | `1.0.0` |
| `base_id` / `base_version` | base 層 ID/版本 | ❌ | `org.deepin.base` / `25.2.2` |
| `runtime_id` / `runtime_version` | runtime 層 ID/版本；`--runtime_id=` 或 `--runtime_id=-` 禁用 runtime（刪除 yaml 的 `runtime:` 字段） | ❌ | `org.deepin.runtime.dtk` |
| `linyaps_arch` | 目標架構（`x86_64` / `arm64` / `aarch64`） | ❌ | `x86_64` |
| `output_dir` | 輸出目錄（默認 `${project_root}/bins`） | ❌ | `./output` |
| `build_extra_args` | 原樣追加到 `ll-builder build`（默認 `--skip-output-check`） | ❌ | `--skip-output-check --skip-strip-symbols` |
| `export_type` | 導出類型 `uab`/`layer`（默認 `uab`；`uab` 執行 `ll-builder export`，`layer` 執行 `--no-develop --layer`） | ❌ | `uab` |
| `nested_script` | 嵌套腳本文件名（僅文件名，路徑自動拼接為 `${project_root}/<文件名>`），空值關閉 | ❌ | `my_launcher.sh` |
| `skip_special_paths` | `true` 時跳過文件名標準化（僅 deb/tar 生效） | ❌ | `false` |

## 類型判定與差異表

`--src_type` 未指定時按 `src_path` 後綴推斷：`*.deb` → `deb`；`*.appimage`（不區分大小寫）→ `appimage`；其餘 → `tar`。非法顯式值直接 `exit 1`（`不支援的 --src_type`）。

| 維度 | deb | tar | appimage |
|------|-----|-----|----------|
| 解壓方式 | `dpkg -x` | `tar -xf -C` | `extract_appimage.sh`（`--appimage-extract`） |
| 解壓產物 | `binary_tmp_dir/`（`/usr`、`/opt` 等） | `binary_tmp_dir/` | `binary_tmp_dir/squashfs-root/` |
| 目錄佈局 | `handle_special_paths.sh --phase=paths` 平鋪到 `binary/` | 同 deb | 保留原始結構安裝到 `binary/lib/${app_prefix}/` |
| `app_prefix` | 不使用（仍計算） | 不使用（仍計算） | `${package_id:-${binary_name:-${app_name:-app}}}` |
| 入口解析 | desktop `Exec=` 提取（無 scan 兜底） | desktop `Exec=` → `scan_executables.sh` | `resolve_binary_path.sh` → `AppRun` → `AppRun.wrapped` → `resolve_exec_command.sh` → 默認 `AppRun` |
| wrapper 名 | `${binary_name}.wrapper` | `${binary_name}.wrapper` | `${app_prefix}.wrapper` |
| 源碼包檢測 | 無 | 有（`source_package_detected`） | 無 |
| 元數據來源 | `deb_to_linglong.py` | 無 | `parse_appimage_metadata.sh` |

## 批量初始化

```bash
./scripts/batch_init.sh tasks.csv --projects_root=./projects    # CSV
./scripts/batch_init.sh task.json --projects_root=./projects    # JSON
./scripts/batch_init.sh tasks.csv --dry-run                     # 僅生成結構，不打包
```

**CSV 格式**：

```csv
包名,架構,版本,下載地址
com.example.app,x86_64,1.0.0,https://example.com/app.deb
```

**JSON 格式**：

```json
{
  "global": { "projects_root": "./projects" },
  "tasks": [
    { "pkgName": "com.example.app", "arch": "x86_64", "orig_version": "1.0.0", "src_url": "https://example.com/app.deb" }
  ]
}
```

每個任務生成 `CI_ll_<pkgName>` 目錄，含 `linglong.yaml`、`pak_linyaps.sh`（已注入 `ll_id` 與 `src_type`）、`scripts/`、`config/`（白名單）、`templates/files_res/` 骨架。

> **上下文效率**：生成工程後 agent **禁止整卷 read `CI_ll_<package_id>/` 全樹**。只讀 `linglong.yaml` + `scripts/` 目錄 listing；`pak_linyaps.sh`（1245 行模板正文）只在構建時由腳本自身執行，init 階段不進入 agent 上下文，僅 `grep '^ll_id=\|^binary_name=\|^src_type='` 確認注入正確。

## 工作流程

### Step 1: 類型判定與解壓驗證

```bash
file "${src_path}"     # 驗證文件格式（deb: Debian binary package；tar: 壓縮歸檔；appimage: ELF/AppImage）
```

`src_type` 未指定時按上表後綴規則推斷；顯式值非法立即失敗。

### Step 2: 元數據提取

| 類型 | 命令 |
|------|------|
| deb | `python3 "${skill_root}/../bin2linyaps.deb.analyze/scripts/deb_to_linglong.py" <deb> --base <base> --extract-dir <tmp>` |
| appimage | `eval "$("${skill_root}/scripts/parse_appimage_metadata.sh" "${src_path}" "${extract_dir}/squashfs-root")"` |
| tar | 無（由 Step 4 自 desktop 或 scan 得出） |

`parse_appimage_metadata.sh` 輸出 `app_name`（desktop `Name=`，空則文件名推導）、`package_id`（desktop 文件名推導）、`description`（`Comment=`）、`binary_name`（`Exec=`）、`icon_name`（`Icon=`）、`version`。

### Step 3: 源碼包檢測（僅 tar）

解壓後檢查 `CMakeLists.txt` / `Makefile` / `configure.ac` / `*.spec` / `meson.build` / `setup.py`：

- 命中 → 設置 `source_package_detected=true` 與 `source_file_type`，**不終止**，由上層 workflow 指派源碼初始化智能體。
- 未命中 → `source_package_detected=false`，繼續。

### Step 4: 入口解析

| 類型 | 命令 |
|------|------|
| deb | `extract_binary_name_from_desktop "${binary_dir}"` |
| tar | 同上，另加 `"${skill_root}/scripts/scan_executables.sh" <dir>` 兜底（與 `files_res/` 一併搜索） |
| appimage | `"${skill_root}/scripts/resolve_binary_path.sh" <squashfs-root> "${binary_name}"`（`-maxdepth 3 -type f` 唯一命中才採用）→ `AppRun` → `AppRun.wrapped` → `"${skill_root}/scripts/resolve_exec_command.sh" <squashfs-root>` → 默認 `AppRun` |

`resolve_exec_command.sh` 支持 `Exec=AppRun %U`、`AppRun.wrapped`、直接二進制、`${HERE}` 變量、帶引號路徑；失敗默認 `AppRun`。

### Step 5: Icon 處理（XDG 規範）

參考 `bin2linyaps.fix` 的 `fix_icon_directory_structure` / `fix_desktop_icon`。

**定位優先級**：desktop `Icon=` 字段 → 解壓目錄全量 `find`（`.png/.svg/.svgz/.xpm/.jpg/.jpeg/.tiff/.tif/.gif/.bmp/.ico/.xbm`）→ `--icon-url` 下載。**均未找到 → 任務終止並報錯**。

**放置規則**：`.svg` → `files_res/share/icons/hicolor/scalable/apps/`；`.png`/`.xpm` → `files_res/share/icons/hicolor/<size>/apps/`（尺寸取 `file` 輸出，其次 `identify`，無法判斷默認 `128x128`；標準尺寸 `16x16`…`512x512`、`scalable`）。

**Desktop `Icon=` 修正**：去除路徑前綴與擴展名，只留 stem（`Icon=/usr/share/icons/hicolor/256x256/apps/myapp.png` → `Icon=myapp`）。

### Step 6: 資源收集

```bash
desktop_file=$(find "${extract_dir}" -maxdepth 1 -name "*.desktop" -type f 2>/dev/null | head -1)
[ -n "${desktop_file}" ] && cp "${desktop_file}" "${project_dir}/templates/files_res/share/applications/"
[ -n "${icon_file}" ] && mkdir -p "${project_dir}/templates/files_res/share/icons/hicolor/" && cp "${icon_file}" "${project_dir}/templates/files_res/share/icons/hicolor/"
```

**禁止**修改 desktop 的 `Exec=`（由 `pak_linyaps.sh` 構建時處理）；只修復 `Icon=`。

### Step 7: 生成玲瓏工程

```bash
skill_root="${WORKSPACE_ROOT}/skills/bin2linyaps.binary.transfer"
project_dir="CI_ll_${package_id}"
mkdir -p "${project_dir}/templates/files_res" "${project_dir}/scripts" "${project_dir}/config"

# 模板與腳本（完整複製，不得簡化）
cp "${skill_root}/templates/pak_linyaps.sh" "${project_dir}/" && chmod +x "${project_dir}/pak_linyaps.sh"
cp "${skill_root}/templates/linglong.yaml" "${project_dir}/templates/"
cp -rf "${skill_root}/templates/files_res" "${project_dir}/templates/"
cp "${skill_root}/scripts/"*.sh "${project_dir}/scripts/" && chmod +x "${project_dir}/scripts/"*.sh
cp "${skill_root}/config/base_runtime_whitelist.conf" "${project_dir}/config/"
# 工程 scripts/ 必须与 skill scripts/ 全量一致，禁止按类型或旧 deb 清单选择性复制。
# pak_linyaps.sh 运行期引用的 10 个脚本：analyze_entry_script.sh、dedup_desktop_files.sh、
# disable_desktop_path_key.sh、download_missing_deps.sh、extract_appimage.sh、
# handle_special_paths.sh、resolve_binary_path.sh、resolve_exec_command.sh、
# scan_executables.sh、validate_bin_nesting.sh（均须存在且可执行）。

# 注入 ll_id / src_type / binary_name（sed 精確替換 init_global_data() 內唯一聲明行）
sed -i 's/^[[:space:]]*ll_id=""/ll_id="'"${package_id}"'"/' "${project_dir}/pak_linyaps.sh"
sed -i 's|^[[:space:]]*src_type=""|src_type="'"${src_type}"'"|' "${project_dir}/pak_linyaps.sh"
if [ -n "${binary_name}" ]; then
  sed -i 's|^[[:space:]]*binary_name=""|binary_name="'"${binary_name}"'"|' "${project_dir}/pak_linyaps.sh"
fi

# 預填充已知靜態值（package.id 保持 ${ll_id} 變量，由 pak_linyaps envsubst 替換）
sed -i "s|\${package_id}|${package_id}|g" "${project_dir}/templates/linglong.yaml"
sed -i "s|\${app_name}|${app_name}|g" "${project_dir}/templates/linglong.yaml"
sed -i "s|\${description}|${description}|g" "${project_dir}/templates/linglong.yaml"
```

**重要**：
- 工程目錄命名 `CI_ll_<package_id>`；`ll_id` 必須非空（`--package_id` 主入口，`--ll_id` 可覆蓋）。
- `package.id` 必須保持 `${ll_id}` 變量；`version` / `package.version` 必須保持 `${ll_version}`。
- **🚫 禁止在 `pak_linyaps.sh` 頂部另插 `binary_name=...`**：與 `init_global_data()` 內聲明形成雙重聲明，默認值會覆蓋注入值。
- `command` 保持空佔位符，由 wrapper 機制 sed 注入。

### Step 8: 生成後驗證（必做）

```bash
"${skill_root}/scripts/validate_pak_script.sh" "${project_dir}"
"${skill_root}/scripts/validate_pak_script.sh" "${project_dir}" --fix
python3 "${skill_root}/../bin2linyaps.compat-testing/scripts/validate_linglong_yaml.py" \
  --input "${project_dir}/templates/linglong.yaml" --exec-name "${binary_name}"
```

**自檢清單**：
- [ ] 工程 `scripts/` 与 skill `scripts/` 全量一致（`validate_pak_script.sh` 返回 0 或 2）；`pak_linyaps.sh` 引用的每个 `${project_root}/scripts/<name>` 在工程 `scripts/` 中存在且可执行
- [ ] `build_dir_init()` 無 `export command=` / `export base_id=` 行
- [ ] 模板路徑為 `${project_root}/templates/linglong.yaml`、`${project_root}/templates/files_res`
- [ ] `base_id`/`runtime_id` 使用 `DEFAULT_*` + CLI 覆蓋，無自引用
- [ ] `validate_base_runtime_whitelist()` 已定義並調用；白名單已複製到工程 `config/`
- [ ] `version` 保持 `${ll_version}`（未絕對化）

## 職責邊界

| 階段 | 負責方 | 操作 |
|------|--------|------|
| Step 1–3 | 本 skill | 類型判定、解壓驗證、元數據提取、源碼包標記 |
| Step 4–6 | 本 skill | 入口解析、Icon XDG 規範化、資源收集（只修 `Icon=`） |
| Step 7–8 | 本 skill | 工程目錄生成、變量注入、生成後驗證 |
| 構建時 | `pak_linyaps.sh` | 解壓（按 `src_type`）→ 路徑轉換 → 入口定位 → `analyze_entry_script.sh` 風險檢測 → wrapper 創建 → `command` / desktop `Exec` / base+runtime 注入 → desktop 去重 → 嵌套 bin/ 修復 → 缺失依賴解壓 → `.so` 軟鏈修復 → `ll-builder build` → 默認 `ll-builder export`（UAB）；`--export_type=layer` 時 `ll-builder export --no-develop --layer` |

## pak_linyaps.sh 構建流程

```
main()
  ├─ init_global_data()          # 解析 CLI，類型判定（resolve_src_type）
  ├─ data_regroup_check()        # src_path 絕對化、版本歸一化、必填校驗
  ├─ build_dir_init()            # 複製 files_res/ 與 scripts/、envsubst 生成 linglong.yaml
  └─ build_pak()
      ├─ case ${src_type}        # extract_deb | extract_tar | extract_appimage_payload
      ├─ App ID 對齊（/opt/apps/<id>/ 檢測）
      ├─ 入口解析                 # resolve_appimage_entry | auto_detect_binary_name + resolve_rel_binary
      ├─ create_wrapper()         # bin/<wrapper_name>，相對路徑 exec
      ├─ update_command()         # yaml command 數組格式
      ├─ update_desktop_exec()    # 兩優先級替換 + 風險參數過濾
      ├─ inject_base_runtime()    # sed 延遲注入 base/runtime
      ├─ run_postprocess()        # 去重、嵌套修復、缺失依賴、.so 軟鏈、標識文件、Path 鍵
     └─ build_and_export()       # ll-builder build / export，默認移動 *.uab（UAB），layer 模式移動 *binary.layer 到 output_dir
```

## 嵌套腳本支持（Nested Script）

最終入口可為用戶提供的嵌套 bash 腳本，形成 `command/desktop → 嵌套腳本 → wrapper → 實際二進制` 啟動鏈：

- 腳本置於工程根目錄（與 `pak_linyaps.sh` 同級），腳本內用 `${wrapper}` 代指 wrapper。
- 開啟：`./pak_linyaps.sh ... --nested_script=my_launcher.sh`。
- 構建時 `${wrapper}` 替換為同目錄 wrapper 文件名（deb/tar 為 `<binary_name>.wrapper`，appimage 為 `${app_prefix}.wrapper`），複製到 `${prefix}/bin/` 並賦執行權限。

**回退策略**（告警並保持 `command`/`Exec=` 指向原 wrapper）：嵌套腳本不存在 / 腳本內未找到 `${wrapper}`。未指定時行為不變。

## 約束條件

遵循 `bin2linyaps.constraints` SKILL 的通用約束（wrapper/command、`${ll_version}`、package_id、base/runtime 白名單、依賴核驗、模板完整性）。本 skill 特有：

1. **不要過度分析結構**：只需定位入口，路徑解析由 `pak_linyaps.sh` 處理。
2. **Icon 嚴格驗證**：無有效 icon 時任務終止。
3. **🚫 禁止干預 ll-builder 構建**：SKILL 層（Step 1–8）只負責資源收集與工程準備，不得在 SKILL 執行過程中調用 `ll-builder` 或修改構建流程。
4. **`pak_linyaps.sh` 是完整構建腳本**：執行 `bash pak_linyaps.sh --src_path ... --package_id ...` 後自動完成解壓到導出（默認 `.uab`，`--export_type=layer` 導出 `.layer`）全流程。
5. **構建環境隔離**：`build_tmp_dir` 為構建沙箱，完成後自動清理（`auto_clean` 非 `false` 時）。

## 依賴

### 構建腳本（scripts/）

| 腳本 | 職責 |
|------|------|
| `handle_special_paths.sh` | 雙模式綜合腳本：`--phase=paths` 路徑層級剝離 + 特殊字符標準化 + 軟鏈修復；`--phase=libfix` 非標準目錄 `.so` 軟鏈與 SONAME 補全 |
| `dedup_desktop_files.sh` | desktop 兩步去重（binary vs files_res + files_res 內部），`NoDisplay=true` 始終保留 |
| `disable_desktop_path_key.sh` | 註釋 desktop 的 `Path=` 鍵（宿主絕對路徑沙箱內無效） |
| `validate_bin_nesting.sh` | 檢測並修復 `binary/bin/bin/` 嵌套 |
| `analyze_entry_script.sh` | 檢測入口是否為使用 `$1/$2` 的風險腳本（JSON 輸出） |
| `download_missing_deps.sh` | 讀 `missing_deps_urls.conf` 下載解壓缺失 deb 到 `binary_dir`（非阻塞） |
| `scan_executables.sh` | 掃描可執行非 `.so` 文件，`file` 架構比對 + 15s 運行測試（tar/appimage 兜底） |
| `extract_appimage.sh` | AppImage 解壓（`--appimage-extract`），產出 `squashfs-root/` |
| `resolve_binary_path.sh` | 按 `binary_name` 定位唯一可執行文件（排除同名 bundle 目錄） |
| `resolve_exec_command.sh` | 從 desktop `Exec=` 提取入口（去引號/佔位符/`${HERE}`） |
| `parse_appimage_metadata.sh` | 從 AppImage 與 desktop 提取 `app_name`/`package_id`/`description`/`binary_name`/`icon_name`/`version` |
| `parse_build_config.sh` | JSON 構建配置解析（三類型聯合，輸出 `src_path` + `src_type`） |
| `validate_pak_script.sh` | 校驗 `pak_linyaps.sh` 內 base/runtime/ll_id 定義（`--fix` 自動修復） |
| `validate_base_runtime.sh` | 校驗 `linglong.yaml` 與腳本的 base/runtime 一致性（`--fix`） |

### 外部工具

`dpkg` / `dpkg-deb`（deb）、`tar`（tar）、`jq`（配置解析）、`envsubst`（yaml 生成）、`desktop-file-validate`（desktop 校驗）、`ll-builder`（build + export）。

### 配置文件

- `config/base_runtime_whitelist.conf`：本 skill 自包含白名單副本（全局 `skills/config/` 為參考副本），生成時複製到工程 `config/`。
- `templates/linglong.yaml`：玲瓏工程模板（含 `build` 段）。
- `templates/files_res/`：資源骨架（`share/{applications,icons/hicolor/512x512/apps,mime/packages,pixmaps}`）。
- `examples/build_config.example.json`：JSON 配置範例（`main`/`optional` 分組）。
- `reference/files_res_structure.md`：`files_res/` 目錄規範。
