# 合并 bin2linyaps.appimage.transfer / deb.project-gen / tar.transfer 为单一 skill

## Context

三个 skill 目前并存且高度重合：6 个共享脚本 md5 完全相同（`handle_special_paths.sh`、`dedup_desktop_files.sh`、`disable_desktop_path_key.sh`、`validate_bin_nesting.sh`、`analyze_entry_script.sh`、`download_missing_deps.sh`），`config/base_runtime_whitelist.conf` 三份相同，三个 `templates/pak_linyaps.sh`（1115/1015/881 行）主体一致，只在「解压方式、目录布局、入口解析、wrapper 命名」四处分支。

目标：合并为单一 skill 目录 `skills/bin2linyaps.binary.transfer/`，以 `--src_type=deb|tar|appimage` 单入口驱动全部三类 workflow，删除三个旧目录，并把仓库内所有引用（agent、batch_init、dispatch、README/docs）改到新名字。用户已确认：合并后 skill 名 = `bin2linyaps.binary.transfer`；`for-multica` 的 `workflow_type` 三条路径统一为新 skill 名。

## 目标目录结构

```
skills/bin2linyaps.binary.transfer/
├── SKILL.md                              # 合并后的单一 skill 文档
├── README.md                             # skill 局部说明（结构 + 类型表 + 脚本清单）
├── config/base_runtime_whitelist.conf    # 唯一副本（原三份均相同）
├── reference/files_res_structure.md      # 原 deb.project-gen/reference/
├── examples/build_config.example.json    # 原 tar.transfer/examples/（扩为三类型通用）
├── scripts/                              # 每脚本仅一份
│   ├── handle_special_paths.sh           # 双模式：--phase=paths / --phase=libfix
│   ├── dedup_desktop_files.sh
│   ├── disable_desktop_path_key.sh
│   ├── validate_bin_nesting.sh
│   ├── analyze_entry_script.sh
│   ├── download_missing_deps.sh
│   ├── scan_executables.sh               # tar/appimage 入口兜底
│   ├── extract_appimage.sh               # appimage 解压
│   ├── resolve_binary_path.sh            # appimage binary_name 定位
│   ├── resolve_exec_command.sh           # appimage desktop Exec 解析
│   ├── parse_appimage_metadata.sh        # appimage 元数据
│   ├── parse_build_config.sh             # 合并版：三类型字段联合
│   ├── validate_pak_script.sh            # 原 deb.project-gen
│   └── validate_base_runtime.sh          # 原 deb.project-gen
├── templates/
│   ├── linglong.yaml                     # 单一模板
│   ├── pak_linyaps.sh                    # 单一模板，--src_type 分派
│   └── files_res/                        # 骨架：share/{applications,icons/hicolor/512x512/apps,mime/packages,pixmaps}
└── tests/                                # 原 deb.project-gen/tests/* 迁入 + 新增类型分派用例
```

## Approach

### Step 0: 实施前导出实现方案到本地 `docs`

任何代码改动之前，先把本计划全文落盘为仓库内文档，作为本次合并的实现方案留档：

- 目标路径固定为 `docs/plan/bin2linyaps-binary-transfer-merge-plan.md`（与 `docs/plan/bin2linyaps-cross-skill-desktop-sync-plan.md` 等同级、同命名风格；`docs/plan/` 已被 git 跟踪，无 ignore 规则）。
- 内容为本计划**原文**，不得摘要、不得改写；用 `write` 直接写入该文件（`local://` 是会话内 URI，`cp` 在 shell 中不可解析）。
- 文件首行加一级标题 `# 合并 bin2linyaps.appimage.transfer / deb.project-gen / tar.transfer 为单一 skill`，其余原样。
- 若实现过程中方案发生偏离，在文件末尾追加 `## 实施偏差记录` 段落逐条记录（偏离点 + 原因 + 实际做法），**不修改**上文原计划。
- 该文件与 Step 1 的目录迁移一起纳入同一次提交：`refactor(bin2linyaps): merge appimage/deb/tar transfer skills into bin2linyaps.binary.transfer`。若采用两段式提交，文档提交为 `docs(plan): add binary.transfer merge implementation plan`。
- 该文档**不参与** Verification 第 1 项的悬空引用检查（它是计划快照，允许出现旧 skill 名）；该检查已内置 `grep -v '^./docs/plan/'`，无需额外过滤。

### Step 1: 建立新目录并迁移文件（`git mv`，保留历史）

在仓库根目录执行：

```bash
S=skills/bin2linyaps.binary.transfer
mkdir -p "$S"/{scripts,templates,config,reference,examples,tests}
git mv skills/bin2linyaps.deb.project-gen/templates/pak_linyaps.sh   "$S/templates/pak_linyaps.sh"
git mv skills/bin2linyaps.deb.project-gen/templates/linglong.yaml    "$S/templates/linglong.yaml"
git mv skills/bin2linyaps.deb.project-gen/scripts/handle_special_paths.sh \
         skills/bin2linyaps.deb.project-gen/scripts/dedup_desktop_files.sh \
         skills/bin2linyaps.deb.project-gen/scripts/disable_desktop_path_key.sh \
         skills/bin2linyaps.deb.project-gen/scripts/validate_bin_nesting.sh \
         skills/bin2linyaps.deb.project-gen/scripts/analyze_entry_script.sh \
         skills/bin2linyaps.deb.project-gen/scripts/download_missing_deps.sh \
         skills/bin2linyaps.deb.project-gen/scripts/validate_pak_script.sh \
         skills/bin2linyaps.deb.project-gen/scripts/validate_base_runtime.sh \
         "$S/scripts/"
git mv skills/bin2linyaps.appimage.transfer/scripts/extract_appimage.sh \
         skills/bin2linyaps.appimage.transfer/scripts/resolve_binary_path.sh \
         skills/bin2linyaps.appimage.transfer/scripts/resolve_exec_command.sh \
         skills/bin2linyaps.appimage.transfer/scripts/parse_appimage_metadata.sh \
         skills/bin2linyaps.tar.transfer/scripts/scan_executables.sh \
         "$S/scripts/"
git mv skills/bin2linyaps.tar.transfer/scripts/parse_build_config.sh "$S/scripts/parse_build_config.sh"
git mv skills/bin2linyaps.deb.project-gen/config/base_runtime_whitelist.conf "$S/config/"
git mv skills/bin2linyaps.deb.project-gen/reference/files_res_structure.md   "$S/reference/"
git mv skills/bin2linyaps.tar.transfer/examples/build_config.example.json    "$S/examples/"
git mv skills/bin2linyaps.deb.project-gen/tests/test_dedup_desktop_files.sh \
         skills/bin2linyaps.deb.project-gen/tests/test_disable_desktop_path_key.sh \
         skills/bin2linyaps.deb.project-gen/tests/test_handle_special_paths.sh \
         skills/bin2linyaps.deb.project-gen/tests/test_pak_linyaps.sh \
         skills/bin2linyaps.deb.project-gen/tests/test_task.sh \
         "$S/tests/"
```

随后删除残留（内容已被上面迁入或确认废弃）：

```bash
git rm -r skills/bin2linyaps.deb.project-gen skills/bin2linyaps.tar.transfer skills/bin2linyaps.appimage.transfer
```

`templates/files_res/` 为空骨架目录，git 不跟踪；由 Step 5 的文档 + 生成步骤 `mkdir -p` 保证。

### Step 2: 合并 `templates/pak_linyaps.sh` 为单入口分派脚本

以迁入的 deb 版为基底（函数最全、注释最完整），按下列改造。

**2.1 文件头与全局参数**

替换头部 `set -x` / `srcType="deb"` / `templateVer` 区块为：

```bash
#=============================================================================
# pak_linyaps.sh - Binary Package (deb / tar / AppImage) to Linglong Converter
#=============================================================================
# 由 --src_type 选择解压与目录布局策略：
#   deb      : dpkg -x           → handle_special_paths.sh --phase=paths
#   tar      : tar -xf           → handle_special_paths.sh --phase=paths
#   appimage : extract_appimage.sh → 保留 squashfs-root 到 lib/${app_prefix}/
# 未指定时按 src_path 后缀推断：*.deb → deb；*.appimage/*.AppImage → appimage；其余 → tar
#=============================================================================

srcType=""
templateVer="2026.12.9.1"

set -x
```

新增 `src_type=""` 与 `--src_type)` 参数分支（写在 `init_global_data()` 的 `case` 内，与其它 `--xxx` 同风格），并在 `case` 结束后、`runtime_disabled` 判定之前插入：

```bash
	# 类型判定：显式 --src_type 优先，否则按后缀推断
	resolve_src_type() {
		if [ -n "${src_type}" ]; then
			case "${src_type}" in
			deb | tar | appimage) ;;
			*)
				echo "錯誤: 不支援的 --src_type: ${src_type}（可用: deb|tar|appimage）" >&2
				exit 1
				;;
			esac
		else
			case "${src_path,,}" in
			*.deb) src_type="deb" ;;
			*.appimage) src_type="appimage" ;;
			*) src_type="tar" ;;
			esac
		fi
		srcType="${src_type}"
	}
	resolve_src_type
```

**2.2 架构映射**：`case "${linyaps_arch}"` 补 `"aarch64") binary_arch="arm64" ;;`（tar/appimage 版已有，deb 版缺；简化后三类型一致）。

**2.3 删除死代码**：`validate_src_path()` 与 `validate_binary_name()`（tar 版定义但从不调用；appimage 版 `data_regroup_check` 调用 `validate_src_path`，其检查与 `validate_required_fields()` 的 `src_path` 非空/存在两段完全重复）。`data_regroup_check()` 只保留 `version_check_regroup` + `validate_required_fields` 两次调用。

**2.4 `build_dir_init()` 统一 envsubst 变量集**（合并 deb 与 tar/appimage 两版，模板只依赖这一组）：

```bash
	export prefix="\$PREFIX"
	export ll_id="${ll_id}"
	export ll_version="${ll_version}"
	export ll_architecture="${linyaps_arch}"
	export package_id="${package_id}"
	export app_name="${app_name:-${ll_id}}"
	export description="${description:-Linyaps packaging for ${ll_id}}"
```

（`app_name`/`description` 为空时回落到 `ll_id` 与固定文本，避免 `package.name: ""` 生成非法 yaml；这是合并前 deb 路径未覆盖的缺口。）保留原有 `${ll_version}` / `${ll_id}` 残留检测两段。

**2.5 拆出三个解压函数**（各自只负责产出 `${binary_dir}` 布局）

```bash
extract_deb() {
	mkdir -p "${binary_tmp_dir}"
	dpkg -x "${src_path}" "${binary_tmp_dir}/"
	run_handle_special_paths
}

extract_tar() {
	mkdir -p "${binary_tmp_dir}"
	tar -xf "${src_path}" -C "${binary_tmp_dir}"
	run_handle_special_paths
}

extract_appimage_payload() {
	mkdir -p "${binary_tmp_dir}"
	"${project_root}/scripts/extract_appimage.sh" "${src_path}" "${binary_tmp_dir}"
	[ -d "${binary_tmp_dir}/squashfs-root" ] || {
		echo "錯誤: AppImage 解壓失敗，squashfs-root 目錄不存在" >&2
		exit 1
	}
	mkdir -p "${binary_dir}/lib/${app_prefix}"
	cp -rf "${binary_tmp_dir}/squashfs-root"/* "${binary_dir}/lib/${app_prefix}/"
}

run_handle_special_paths() {   # 仅 deb/tar
	local sp_args=()
	[ "${skip_special_paths}" = "true" ] && sp_args+=(--skip_normalize)
	"${project_root}/scripts/handle_special_paths.sh" --phase=paths \
		"${binary_tmp_dir}" "${binary_dir}" "${sp_args[@]}"
}
```

`app_prefix` 在 `build_pak()` 开头定义（appimage 用，其余类型也计算但不使用）：

```bash
	app_prefix="${package_id:-${binary_name:-${app_name:-app}}}"
```

**2.6 入口解析统一为 `resolve_entry_target()`**，按 `src_type` 分支，行为逐类型保持现状：

```bash
resolve_entry_target() {
	binary_name_is_original=false
	if [ -n "${binary_name}" ]; then
		binary_name_is_original=true
	fi

	case "${src_type}" in
	deb)
		# 原 deb 行为：仅从 desktop 提取，无 scan 兜底
		if [ -z "${binary_name}" ]; then
			binary_name=$(extract_binary_name_from_desktop "${binary_dir}")
		fi
		resolve_rel_binary   # 候选循环，结果写入全局 rel_binary
		;;
	tar)
		# 原 tar 行为：desktop → scan_executables.sh
		if [ -z "${binary_name}" ]; then
			binary_name=$(extract_binary_name_from_desktop "${binary_dir}" "${build_tmp_dir}/files_res")
			binary_name_is_original=false
			if [ -z "${binary_name}" ] && [ -f "${project_root}/scripts/scan_executables.sh" ]; then
				binary_name=$("${project_root}/scripts/scan_executables.sh" "${binary_dir}" 2>/dev/null | head -1)
			fi
		fi
		resolve_rel_binary   # 候选循环，结果写入全局 rel_binary
		;;
	appimage)
		# 入口優先級：binary_name 定位 > AppRun > AppRun.wrapped > desktop Exec > 默认 AppRun
		# 依次執行：resolve_binary_path.sh → AppRun 存在性 → AppRun.wrapped 存在性
		#          → resolve_exec_command.sh（無結果時回落 AppRun）
		# 每段保留現有 echo 提示與兩處告警（未唯一命中 / 無執行權限）
		# 結果寫入全局 wrapper_target，供 create_wrapper() 拼接相對路徑
		;;
	esac
}
```

`deb` 分支同樣在提取 `binary_name` 後調用 `resolve_rel_binary`（與 `tar` 共用候選循環）。`resolve_rel_binary()` 即現 deb 版 `build_pak()` 內「`candidates=$(find ...)` → 逐候選 `readlink -f` → `check_elf_compatibility` → 選中 `actual_binary`/`real_binary`」整段，函數末尾 `rel_binary="${real_binary#${binary_dir}}"` 並 `echo "Warning: No valid binary found ..."`（沿用現文案）。

`wrapper_target`（appimage，相對 `lib/${app_prefix}/`）與 `rel_binary`（deb/tar，相對 `binary_dir`）均為**全局賦值**（不寫 `local`），使 `create_wrapper()` 與 Verification 第 4 項能讀到。

**2.7 wrapper 命名单一出口**（保持各类型现状，避免行为回归）：

```bash
wrapper_name() {
	case "${src_type}" in
	appimage) echo "${app_prefix}.wrapper" ;;
	*) echo "${binary_name}.wrapper" ;;
	esac
}
```

`create_wrapper()` 用 `exec_target="$(wrapper_name)"`；wrapper 正文统一为：

```bash
cat >"${binary_dir}/bin/${exec_target}" <<WRAPPER_EOF
#!/bin/bash
# Wrapper script generated by pak_linyaps.sh (src_type=${src_type})
script_dir="\$(cd "\$(dirname "\$0")" && pwd)"
exec "\${script_dir}/../${escaped_rel}" "\$@"
WRAPPER_EOF
```

其中 `escaped_rel` = `shell_escape` 后的相对路径（appimage 为 `lib/${app_prefix}/${wrapper_target}`，deb/tar 为 `rel_binary`）。

**2.8 后续步骤保持单一实现**：`update_command()`、`update_desktop_exec()`（两优先级 `do_replace` + 风险参数过滤 + `binary_name_is_original`）、`inject_base_runtime()`、`run_postprocess()`（`dedup_desktop_files.sh` ×2、`validate_bin_nesting.sh --fix`、`missing_deps_urls.conf` 下载、`handle_special_paths.sh --phase=libfix`、`.linyaps_genius`、`disable_desktop_path_key.sh`）、`build_and_export()`（`ll-builder build ${build_extra_args}` + `export --no-develop --layer` + 移动 `*binary.layer`）逐字沿用 deb 版现状。

`build_pak()` 收敛为：

```bash
build_pak() {
	binary_tmp_dir="${build_tmp_dir}/tmp"
	binary_dir="${build_tmp_dir}/binary/"
	app_prefix="${package_id:-${binary_name:-${app_name:-app}}}"
	mkdir -p "${binary_dir}"

	case "${src_type}" in
	deb) extract_deb ;;
	tar) extract_tar ;;
	appimage) extract_appimage_payload ;;
	esac

	mkdir -p "${binary_dir}/bin"
	resolve_entry_target
	create_wrapper
	update_command
	update_desktop_exec
	inject_base_runtime
	run_postprocess
	build_and_export
}
```

**2.9 尾部守卫**（使 `source` 模板可测，不执行 `main`）：

```bash
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
	main "$@"
	exit 0
fi
```

删除 `main()` 中的 `rm -fr ${base_name}`（`base_name` 全仓库无定义，`set -u` 未开启时才不报错；属残留死代码）。

**2.10 白名单查找去硬编码**：`validate_base_runtime_whitelist()` 中 `[ -d "${search_dir}/bin2linyaps.deb.project-gen" ]` 改为 `[ -d "${search_dir}/bin2linyaps.binary.transfer" ]`；其余 5 级查找链（`--whitelist` → `LINGLONG_WHITELIST_FILE` → `${project_root}/config/` → 脚本同级 `config/` → 向上 `skills/config/`）原样保留。

### Step 3: 合并 `templates/linglong.yaml` 为单模板

以 appimage/tar 版为基础（去掉 SPDX 头，因其属于 deb 模板的拷贝残留），定稿内容：

```yaml
version: "${ll_version}"

package:
  id: ${ll_id}
  name: "${app_name}"
  version: ${ll_version}
  kind: app
  architecture: ${ll_architecture}
  description: |
    ${description}

base: ""
runtime: ""

buildext:
  apt:
    depends: []

command: ""

build: |
  ## Extract res
  # binary/ 的内容直接对应 $prefix/ (files/)
  shopt -s dotglob
  cp -rf /project/binary/* ${prefix}/
  shopt -u dotglob

  # 复制桌面文件、图标等资源
  cp -rf /project/files_res/* ${prefix}/

  # Add an identity for LLM
  touch ${prefix}/.linyaps_genius
  chmod -R 755 ${prefix}
```

要点：只使用 Step 2.4 导出的变量（`ll_version`/`ll_id`/`ll_architecture`/`package_id`/`app_name`/`description`/`prefix`）；`buildext.apt.depends` 改为空列表，删除 deb 模板中泄漏的示例依赖（`git`/`clang-format`/`libsecret-1-0`/`shfmt`/`golang-go`/`gopls`/`zsh`）——这些是某个具体工程的依赖，被误提交为默认值。`depends` 由 `fetch_missing_deps.sh` 以 ruamel 追加，空列表即可。

### Step 4: 合并 `scripts/parse_build_config.sh`

以 appimage 版为基底，改为三类型联合：

- `REQUIRED_FIELDS=("app_name" "package_id" "description")`
- `MAIN_KNOWN_FIELDS=("src_url" "appimage_file" "appimage_url" "app_name" "package_id" "description" "icon_url" "exec_command" "src_type")`
- `OPTIONAL_KNOWN_FIELDS=("binary_name" "app_version" "base_id" "base_version" "runtime_id" "runtime_version" "linyaps_arch" "output_dir" "build_extra_args" "nested_script")`
- `OPTIONAL_FIELDS` 默认值与现 appimage 版一致，另加 `["build_extra_args"]="--skip-output-check"`、`["nested_script"]=""`、`["src_type"]=""`。
- 源字段校验：`src_url` / `appimage_file` / `appimage_url` 至少一个非空，否则 `<error>缺少源包字段</error>` 退出 1。
- `output_results()`：统一输出 `src_path=<解析值>`（优先级 `src_url` → `appimage_file` → `appimage_url`）与 `src_type=<显式值或按后缀推断>`；随后输出 `binary_name`/`app_version`/`base_*`/`runtime_*`/`linyaps_arch`/`output_dir`/`build_extra_args`/`nested_script`（非空才输出，语义同现版）。
- `usage()` 文本改为三类型说明，不再出现 `bin2linyaps.appimage.transfer`/`bin2linyaps.tar.transfer` 字样。

### Step 5: 重写 `SKILL.md`（新目录）

front-matter：

```yaml
---
name: bin2linyaps.binary.transfer
description: >
  将 Linux 二进制包（deb / tar 归档 / AppImage）转换为玲珑（Linglong）便捷打包工程
  （linglong.yaml + pak_linyaps.sh），以 --src_type 单入口驱动三类 workflow。
user-invocable: false
---
```

正文按下列章节组织（内容由三份现有 SKILL 合并去重，共享约束只写一次并引用 `bin2linyaps.constraints`）：

1. **功能说明** + 触发词（三类型合并：`convert deb|tar|appimage`、`转换 deb|tar|appimage`、`打包`）。
2. **输入方式**：JSON 配置文件（`main`/`optional` 结构，字段表 = Step 4 的字段集）与交互式参数合并为一张参数表，含 `src_type`、`src_url`/`appimage_file`/`appimage_url`、`binary_name`、`nested_script`、`build_extra_args`、`skip_special_paths` 等全部 CLI 参数（与 `init_global_data()` 的 `case` 分支一一对应）。
3. **批量初始化**：`./scripts/batch_init.sh tasks.csv --projects_root=./projects`（CSV/JSON 示例，`src_type` 由 `src_url` 后缀推断）。
4. **类型判定与差异表**（核心）：列为 `deb | tar | appimage`，行为「解压方式、目录布局、入口解析链、wrapper 名、源码包检测、元数据来源」，逐格给出确定值（取自 Step 2.5–2.7）；明确 `--src_type` 未指定时的后缀推断规则。
5. **工作流程 Step 1–8**：类型判定与解压验证 → 元数据提取（deb 用 `deb_to_linglong.py`；appimage 用 `parse_appimage_metadata.sh`；tar 无）→ 源码包检测（仅 tar：`CMakeLists.txt`/`Makefile`/`configure.ac`/`*.spec`/`meson.build`/`setup.py` → `source_package_detected=true` + `source_file_type`，不终止）→ 入口解析 → Icon XDG 规范化（原 appimage/tar Step 5/6 合并）→ 资源收集（只修 `Icon=`，禁改 `Exec=`）→ 工程生成（`ll_id`/`binary_name` 的 `sed` 注入 + 脚本拷贝 + 白名单拷贝，指令与现版一致，仅路径改为新 skill 根）→ 生成后验证（`validate_pak_script.sh`、`validate_linglong_yaml.py` + 自检清单）。
6. **职责边界表**（skill vs 构建时 `pak_linyaps.sh`，合并三份）。
7. **`pak_linyaps.sh` 构建流程**（`main()` 调用图，含 `--src_type` 分派）。
8. **嵌套脚本支持**（`--nested_script`，`${wrapper}` 约定 + 回退策略，三类型一致）。
9. **约束条件**：引用 `bin2linyaps.constraints`（wrapper/command、`${ll_version}`、package_id、base/runtime 白名单、依赖核验、模板完整性），加本 skill 特有项（禁止在 SKILL 阶段直接调 `ll-builder`；`binary_name` 只能经 `sed` 替换 `init_global_data()` 内唯一声明；icon 找不到即终止）。
10. **依赖**：脚本清单（每项一句职责）、外部工具（`dpkg`/`tar`/`jq`/`envsubst`/`desktop-file-validate`/`ll-builder`）、配置文件（`config/base_runtime_whitelist.conf`、`templates/*`、`examples/build_config.example.json`）。

同时写 `skills/bin2linyaps.binary.transfer/README.md`：目录树 + 三类型差异表 + 脚本清单（不重复 SKILL.md 的流程叙述）。

### Step 6: 更新仓库内全部引用

| 文件 | 改动 |
|------|------|
| `agents/deb-linglong-packer.agent.md` | L49/51/52 三行 skill 表合并为一行 `bin2linyaps.binary.transfer`（入口 `templates/pak_linyaps.sh`、`scripts/parse_build_config.sh`）；L84/91/96 路径 A/B/C 描述改为「类型分支 deb/tar/appimage」，脚本引用改为新目录 |
| `for-multica/agent.md` L63 | `workflow_type` 三条路径统一为 `bin2linyaps.binary.transfer` |
| `for-multica/skills/linyaps-binary-init-dispatch/SKILL.md` L45 | 同上，枚举改为单值 `bin2linyaps.binary.transfer`，并说明类型由 `project_dir`/`src_url` 后缀体现 |
| `scripts/batch_init.sh` | L11/40/60 `DEFAULT_TEMPLATE_DIR` 改新目录；L313/321/322 共享脚本源改 `skills/bin2linyaps.binary.transfer/scripts/`；`deployable_scripts` 增加 `disable_desktop_path_key.sh`、`scan_executables.sh`、`extract_appimage.sh`、`resolve_binary_path.sh`、`resolve_exec_command.sh`（appimage 工程构建期需要）；`generate_pak_linyaps()` 追加按 `src_url` 后缀写入 `src_type="..."`（`sed 's|^[[:space:]]*src_type=""|src_type="<推断值>"|'`） |
| `scripts/sync_scripts.sh` | L4/9/10/24/39/40 规范源改为 `skills/bin2linyaps.binary.transfer/scripts`；`TARGETS` 只保留 `skills/bin2linyaps.external-missing-deps-fetch/scripts|download_missing_deps.sh` |
| `scripts/test_linyaps_detection.sh` L10 | `HANDLE_SCRIPT` 改新目录 |
| `README.md` | L17/21/22 目录树合并为一行；L62/82/87 单 skill 用法改为 `--src_type` 示例；L117/129/154–157 AppImage 章节改指新 skill 与新 doc；L248 流程框、L483/486/495 脚本路径改新目录 |
| `NewToHere.md` L15/16/20 | 三条合并为一条 |
| `skills/bin2linyaps.deb.analyze/SKILL.md` L222/225/228 | 引用改 `skills/bin2linyaps.binary.transfer/SKILL.md` |
| `skills/bin2linyaps.fix/SKILL.md` L136/161/190/424 | `validate_pak_script.sh` 路径改新目录 |
| `skills/bin2linyaps.fix/scripts/README.md` L163–174 | 集成说明改新 skill 名 |
| `skills/bin2linyaps.validate-structure/SKILL.md` L17/144 | 流程框与触发场景改新 skill 名 |
| `skills/bin2linyaps.external-missing-deps-fetch/README.md` L80、`reference/pak_linyaps_integration.md` L8/20/24 | 脚本来源与行号引用改为「单一模板 `skills/bin2linyaps.binary.transfer/templates/pak_linyaps.sh`」，删除三分支行号对照 |
| `docs/bin2linyaps.appimage.transfer.README.md` + `docs/deb-linglong-packer.README.md` | 合并为 `docs/bin2linyaps.binary.transfer.README.md`（安装配置 + 三类型参数 + 工作流程 + 白名单配置），删除原两份 |

不改：`docs/plan/**`（历史计划，描述当时状态）、`skills/config/**`（全局参考副本保留）、`examples/**`（gitignored 本地样本）。

### Step 7: 修复并扩展测试

现有 `tests/test_pak_linyaps.sh` 用 `source <(grep -A30 '...()' ...)` 提取函数，行数一变就断（当前已有 7 例失败），且 `source '${TEMPLATE_FILE}'` 会执行 `main`。改造：

1. 全部 `source <(grep ...)` 改为直接 `source "${TEMPLATE_FILE}"`（Step 2.9 的 `BASH_SOURCE` 守卫保证不执行 `main`）。
2. `init_global_data` 相关用例补 `--src_type`（`deb`/`tar` 各一例），并断言 `srcType` 与 `binary_arch`。
3. 新增 `test_src_type_dispatch()`：
   - 后缀推断：`/tmp/x.deb → deb`、`/tmp/x.AppImage → appimage`、`/tmp/x.tar.zst → tar`；
   - 非法值：`--src_type=rpm` 退出非 0 且 stderr 含 `不支援的 --src_type`；
   - `wrapper_name()`：`src_type=appimage` + `package_id=com.a.b` → `com.a.b.wrapper`；`src_type=deb` + `binary_name=demo` → `demo.wrapper`。
4. 新增 `test_resolve_entry_target_appimage()`：构造 `squashfs-root/{AppRun,AppRun.wrapped,*.desktop}` 假目录，断言入口优先级（binary_name 命中 > AppRun > AppRun.wrapped > desktop Exec > 默认 AppRun）。
5. `tests/test_task.sh` 的标题字符串改 `bin2linyaps.binary.transfer`。

## Critical files & anchors

- `skills/bin2linyaps.binary.transfer/templates/pak_linyaps.sh`：`init_global_data()`（参数 `case`）、`build_pak()`（类型分派）、`validate_base_runtime_whitelist()`（硬编码目录探测）、文件尾 `main` 守卫——合并主体。
- `skills/bin2linyaps.binary.transfer/templates/linglong.yaml`：envsubst 变量集必须与 `build_dir_init()` 的 `export` 完全一致，否则 `package.name` 变空。
- `scripts/batch_init.sh:296-398`（`create_project_structure`/`generate_linglong_yaml`/`generate_pak_linyaps`）：批量路径依赖硬编码的旧 skill 目录与 `ll_id` sed 注入。
- `for-multica/skills/linyaps-binary-init-dispatch/scripts/dispatch.sh:44,172,200`：`--workflow_type` 只做「必填 + 拼进评论/日志」，改值无需改脚本逻辑。
- `agents/deb-linglong-packer.agent.md:41-97`：skill 表与路径 A/B/C 是 agent 的执行契约。

## Verification

全部命令在仓库根目录 `/media/ut005422/Data-2/linyaps-project/ai-labs/repos.git/repo.gitlab/linyaps-app-packaging-script-generator.master` 执行，前置：`dpkg`、`tar`、`jq`、`envsubst`、`desktop-file-validate`、`ll-builder`（本机 1.14.3 已装）、`gcc`。

1. **无悬空引用**
   ```bash
   grep -rn "bin2linyaps\.deb\.project-gen\|bin2linyaps\.tar\.transfer\|bin2linyaps\.appimage\.transfer" \
     --include='*.md' --include='*.sh' --include='*.py' --include='*.json' . \
     | grep -v '^./.git/' | grep -v '^./docs/plan/' | grep -v '^./examples/'
   ```
   期望：无输出。

2. **脚本语法与权限**
   ```bash
   bash -n skills/bin2linyaps.binary.transfer/templates/pak_linyaps.sh
   bash -n skills/bin2linyaps.binary.transfer/scripts/*.sh
   bash -n scripts/batch_init.sh scripts/sync_scripts.sh
   bash -n for-multica/skills/linyaps-binary-init-dispatch/scripts/dispatch.sh
   ./scripts/sync_scripts.sh --check   # 期望「所有共享脚本与规范源一致」
   ```
   `bash -n` 对 `templates/pak_linyaps.sh` 期望 rc=0（注意该文件含 `${str//\$/\\\$}`，`bash -n` 可解析）。

3. **模板单测（含新增类型分派用例）**
   ```bash
   bash skills/bin2linyaps.binary.transfer/tests/test_task.sh
   ```
   期望：`失败: 0`（当前基线为 16 例中 7 例失败，改造后全绿）。

4. **三类型端到端冒烟（真实 `ll-builder build`）**

   构造 deb 夹具：
   ```bash
   rm -rf /tmp/merge_fx && mkdir -p /tmp/merge_fx/debroot/DEBIAN /tmp/merge_fx/debroot/usr/bin /tmp/merge_fx/debroot/usr/share/applications
   printf 'Package: demo-app\nVersion: 1.0.0\nArchitecture: amd64\nMaintainer: t <t@example.com>\nDescription: demo application\n' > /tmp/merge_fx/debroot/DEBIAN/control
   printf '#!/bin/sh\necho demo\n' > /tmp/merge_fx/debroot/usr/bin/demo-app && chmod +x /tmp/merge_fx/debroot/usr/bin/demo-app
   printf '[Desktop Entry]\nType=Application\nName=Demo\nExec=demo-app\nIcon=demo-app\n' > /tmp/merge_fx/debroot/usr/share/applications/demo-app.desktop
   dpkg-deb --build /tmp/merge_fx/debroot /tmp/merge_fx/demo-app_1.0.0_amd64.deb
   ```

   生成工程（三类型各一，`--src_type` 由 `batch_init.sh` 写入；此处直接构造工程以隔离批量脚本）：
   ```bash
   S=skills/bin2linyaps.binary.transfer
   for t in deb tar appimage; do
     P=/tmp/merge_fx/CI_ll_com.example.$t
     mkdir -p "$P"/{scripts,templates,config}
     cp "$S/templates/pak_linyaps.sh" "$P/"; chmod +x "$P/pak_linyaps.sh"
     cp "$S/templates/linglong.yaml" "$P/templates/"
     cp "$S/scripts/"*.sh "$P/scripts/"; chmod +x "$P/scripts/"*.sh
     cp "$S/config/base_runtime_whitelist.conf" "$P/config/"
     sed -i 's|^[[:space:]]*ll_id=""|ll_id="com.example.'"$t"'"|' "$P/pak_linyaps.sh"
     sed -i 's|^[[:space:]]*src_type=""|src_type="'"$t"'"|' "$P/pak_linyaps.sh"
   done
   ```

   deb 与 tar 用例（`tar` 夹具 = 把 `debroot/usr` 打成 tar，模拟二进制归档）：
   ```bash
   (cd /tmp/merge_fx/debroot && tar -czf /tmp/merge_fx/demo-app.tar.gz usr)
   bash /tmp/merge_fx/CI_ll_com.example.deb/pak_linyaps.sh \
     --src_path=/tmp/merge_fx/demo-app_1.0.0_amd64.deb --package_id=com.example.deb \
     --origin_version=1.0.0 --linyaps_arch=x86_64 --output_dir=/tmp/merge_fx/out
   bash /tmp/merge_fx/CI_ll_com.example.tar/pak_linyaps.sh \
     --src_path=/tmp/merge_fx/demo-app.tar.gz --package_id=com.example.tar \
     --origin_version=1.0.0 --linyaps_arch=x86_64 --output_dir=/tmp/merge_fx/out
   ```
   期望：日志出现 `Created wrapper script: bin/demo-app.wrapper`，`Updated linglong.yaml command to array format: [demo-app.wrapper]`，`Updated Exec= in: .../demo-app.desktop`，最终 `/tmp/merge_fx/out/*binary.layer` 存在（`ls /tmp/merge_fx/out`）。若 `ll-builder build` 因拉取 base 失败，改用 `--build_extra_args="--skip-output-check --skip-pull-depend --offline"` 重跑；两处日志与 layer 产物仍是判定依据。

   AppImage 用例：仓库与宿主均无可用的真实 `.AppImage` 夹具（`appimagetool` 未安装），**不做 e2e**；改为验证解压入口契约与入口解析：
  ```bash
  S=$PWD/skills/bin2linyaps.binary.transfer
  mkdir -p /tmp/merge_fx/sq/squashfs-root/usr/bin
  printf '#!/bin/sh\necho hi\n' > /tmp/merge_fx/sq/squashfs-root/usr/bin/demo
  chmod +x /tmp/merge_fx/sq/squashfs-root/usr/bin/demo
  printf '[Desktop Entry]\nType=Application\nName=Demo\nExec=demo\n' \
    > /tmp/merge_fx/sq/squashfs-root/demo.desktop
  bash -c '
    source "'"${S}"'/templates/pak_linyaps.sh"
    src_type=appimage; package_id=com.example.app; binary_name=demo
    binary_tmp_dir=/tmp/merge_fx/sq; binary_dir=/tmp/merge_fx/sq/squashfs-root
    project_root="'"${S}"'"
    resolve_entry_target
    echo "wrapper_target=${wrapper_target}"
    echo "wrapper_name=$(wrapper_name)"
  '
  ```
  期望两行：`wrapper_target=usr/bin/demo`（binary_name 唯一命中，`resolve_binary_path.sh` 的相对路径）、`wrapper_name=com.example.app.wrapper`。
  **实现约束**：`resolve_entry_target` 必须用全局赋值 `wrapper_target=...`（不加 `local`），否则本用例取不到值——该断言即为此约束的回归保护。

5. **类型推断与批量初始化**
   ```bash
   printf 'demo-app,x86_64,1.0.0,https://example.com/demo-app_1.0.0_amd64.deb\n' > /tmp/merge_fx/tasks.csv
   bash scripts/batch_init.sh /tmp/merge_fx/tasks.csv --projects_root=/tmp/merge_fx/projects
   grep -n '^src_type=' /tmp/merge_fx/projects/CI_ll_demo-app/pak_linyaps.sh   # 期望 src_type="deb"
   grep -n 'architecture:' /tmp/merge_fx/projects/CI_ll_demo-app/templates/linglong.yaml
   ```
   期望：`src_type="deb"`；`linglong.yaml` 中 `architecture: x86_64`（`${ll_architecture}` 已被 sed 替换）。

6. **validate-structure / fix 契约未破坏**
   ```bash
   bash skills/bin2linyaps.validate-structure/scripts/validate_project_structure.sh \
     /tmp/merge_fx/projects/CI_ll_demo-app --json | jq '.passed'
   bash skills/bin2linyaps.binary.transfer/scripts/validate_pak_script.sh /tmp/merge_fx/projects/CI_ll_demo-app
   ```
   期望：`validate_project_structure.sh` 的 `scripts/dedup_desktop_files.sh`、`scripts/handle_special_paths.sh`、`scripts/validate_bin_nesting.sh`、`templates/linglong.yaml`、`pak_linyaps.sh` 五项 `status=pass`（`desktop`/`icon` 两项对空骨架可能 fail，仅记录）；`validate_pak_script.sh` rc=0 或 2（0=通过、2=已自动修复），不得为 1。

## Assumptions & contingencies

- 合并后 skill 名 = `bin2linyaps.binary.transfer`，三旧目录直接删除、不留兼容 shim（用户已确认）。
- `for-multica` 的 `workflow_type` 三值统一为新 skill 名（用户已确认）；`dispatch.sh` 只把该值拼入评论与 `assignment.log`，无需改脚本逻辑。
- 默认保留各类型现有 wrapper 文件名（deb/tar=`${binary_name}.wrapper`、appimage=`${app_prefix}.wrapper`）以避免行为回归；若后续要求统一命名，只需改 `wrapper_name()` 一处。
- `buildext.apt.depends` 默认值改为 `[]`（删除 deb 模板泄漏的工程示例依赖）；若某下游流程依赖这些默认依赖，改为在生成阶段由 `deb_to_linglong.py` 的 `Depends` 解析注入，而不是模板硬编码。
- AppImage e2e 验证依赖真实 `.AppImage` 夹具，当前环境无 `appimagetool` 且仓库无样本：只做入口解析与解压契约验证，**e2e 未验证**，如实记录。
