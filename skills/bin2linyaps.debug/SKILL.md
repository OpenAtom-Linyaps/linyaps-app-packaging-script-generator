---
name: bin2linyaps.debug
description: >
  【linyaps-app-packaging-script-generator / debug 节点】调试纠正 SKILL。
  调试已有玲珑构建工程：解压 layer → 对照分析 → 诊断问题 → 调用内部 skills 修复
  （结构问题交 bin2linyaps.fix，缺失动态库交 bin2linyaps.external-missing-deps-fetch）
  → 构建验证 + 运行验证 + 条件 Git 推送 → 输出修复报告。
  本体纯分析，修复通过调用内部 skills 完成。
user-invocable: false
---

# bin2linyaps.debug — 调试纠正 SKILL

调试纠正已有玲珑（Linyaps）构建工程。用户通过提示词注入已有构建工程打包出的 layer + 问题描述，本 skill 解压 layer 进行诊断，修复通过调用内部 skills 完成，完成后输出修复报告。

## 设计核心

- **纯分析**：本 skill 本体只做「解压 layer → 对照分析 → 问题诊断」，不做修复实现。
- **修复调用具体 skills**：修复动作通过调用 `skills/bin2linyaps.*` 下的内部 skills 完成。结构问题交 `bin2linyaps.fix`，缺失动态库（不可作为 runtime-depends）交 `bin2linyaps.external-missing-deps-fetch`。
- **无 assign_packer**：当前 agent 无 `linyaps-src-init-dispatch`，阶段五仅输出修复报告，不指派 packer。Git 推送为本 skill 职责终点。

## 目录约定

- 本 skill 无独立 scripts 目录；构建/运行验证由 LLM 直接执行 `ll-builder` / `pak_linyaps.sh` 命令。
- 构建工具选择：LLM 检测 `pak_linyaps.sh` 存在性选择 pak_linyaps（binary）或 ll-builder（source）。
- 内部资源（只读复用，路径相对于 WORKSPACE_ROOT）：
  - `skills/bin2linyaps.constraints/SKILL.md`（构建约束 + 运行期操作契约）
  - `skills/bin2linyaps.validate-structure/scripts/validate_project_structure.sh`
  - `skills/bin2linyaps.fix/scripts/fix_package_id.sh`、`validate_package_id.sh`
  - `skills/bin2linyaps.compat-testing/scripts/validate_linglong_yaml.py`
  - `skills/bin2linyaps.external-missing-deps-fetch/scripts/fetch_missing_deps.sh`
  - `skills/bin2linyaps.git-cleanup/scripts/clean_project_cache.sh`、`pre-commit-guard.sh`
  - `skills/config/base_runtime_whitelist.conf`、`skills/config/arch_mapping.json`

## 输入

| 名称 | 类型 | 必填 | 描述 |
|------|------|------|------|
| `layer_path` | string | 是 | 已有构建工程打包出的 layer 文件 |
| `problem_desc` | string | 是 | 问题描述（构建失败/运行异常/缺失依赖等） |
| `project_path` | string | 是 | 被纠正的工程目录（含 `linglong.yaml`，`CI_ll_<package_id>`） |
| `src_path` | string | 否 | 用户指定的源文件路径（本地 deb/tar/AppImage 路径） |
| `src_url` | string | 否 | 用户指定的源文件下载 URL |
| `agent_config_path` | string | 否 | agent 配置文件路径（默认 `WORKSPACE_ROOT/agent-config.json`） |
| `build_tmp_dir` | string | 否 | 构建临时目录（含 `missing_deps.*`）；未指定时从 `reports/<pkg>/build_meta.json` 读取 |

## 内部 skills 清单与用途

以下为修复 workflow 中可调用的内部 skills（均位于 `skills/bin2linyaps.*` 下）：

| Skill | 路径 | 用途（debug 修复时可调用场景） |
|-------|------|------------------------------|
| `bin2linyaps.constraints` | `skills/bin2linyaps.constraints/` | 构建约束 + 运行期操作契约（初始化读一次） |
| `bin2linyaps.validate-structure` | `skills/bin2linyaps.validate-structure/` | 项目结构验证（`validate_project_structure.sh --json`） |
| `bin2linyaps.fix` | `skills/bin2linyaps.fix/` | 修复结构验证问题（package_id、yaml 格式、base/runtime、desktop、图标、二进制权限） |
| `bin2linyaps.compat-testing` | `skills/bin2linyaps.compat-testing/` | YAML 校验（`validate_linglong_yaml.py`） |
| `bin2linyaps.external-missing-deps-fetch` | `skills/bin2linyaps.external-missing-deps-fetch/` | 缺失动态库依赖分析 + apt-file 反查 + 经核验包名追加 `buildext.apt.depends` + 全部 deb URL 生成 `missing_deps_urls.conf`；支持 `--deb-url` 直接补充外部库/第三方库 deb URL |
| `bin2linyaps.git-cleanup` | `skills/bin2linyaps.git-cleanup/` | Git 提交前缓存清理 + pre-commit 守卫 |

## 工作流程（五阶段）

开始前先确认 workspace 根目录（含 `skills/` 与 `agents/`），记作 `WORKSPACE_ROOT`，所有脚本调用使用相对 `WORKSPACE_ROOT` 的路径，**不要** `cd` 后执行（运行期操作契约 §7）。初始化时载入 `skills/bin2linyaps.constraints/SKILL.md` 一次，后续按路径引用，不重述。

### 阶段一 · 解压 layer

```bash
ll-builder extract <layer_path> <workdir>
```

- 参考：`skills/bin2linyaps.debug/ll-builder.command.reference.md`
- 解压后定位 `<workdir>/files`，即 `linglong.yaml` 声明的 `$PREFIX` 内容。

### 阶段二 · 对照分析（纯分析，不改文件）

1. 读工程 `linglong.yaml`（package.id/name/version、command、build、buildext、modules）
2. 对照 `<workdir>/files/` 结构（bin/lib/share）+ `problem_desc`，判定问题类型：
   - **结构问题**：`linglong.yaml` 格式错误、base/runtime 不在白名单、package_id 不一致、desktop Icon 路径错误、图标目录结构不合规、二进制权限问题
   - **command 指向的可执行文件缺失**
   - **缺失动态库依赖**（核心检测点）：
     - 检查 `reports/<pkg>/build_meta.json` 的 `missing_deps_json`/`missing_deps_csv` 字段是否非 null
     - 检查 `build_tmp_dir` 下是否有 `missing_deps.json`/`missing_deps.csv`
     - 检查 `<workdir>/files/` 下 ELF 二进制的 `ldd` 输出是否有 `not found`
     - 检查 `problem_desc` 是否含 `cannot open shared object file` / `No such file or directory`（`.so` 相关）
     - 检查 `problem_desc` 或用户输入是否包含外部库/第三方库/缺失 `.so` 的 deb 下载 URL（`http(s)://...*.deb`）或“补充外部库 deb URL”诉求
   - **common res 缺失**：`share/applications/*.desktop`、`share/icons/hicolor/**`、`share/metainfo|appdata`、`share/locale`
   - **buildext 依赖缺失/多余**
3. 分类缺失动态库：
   - **可作为 runtime-depends**：标准 apt 包提供的 `.so`（如 `libgtk-3.so.0` → `libgtk-3-0`）→ 交由 `bin2linyaps.fix`
   - **不可作为 runtime-depends**：非标准包、私有 `.so`、第三方库，或 `problem_desc`/用户输入给出外部库/第三方库 deb 下载 URL → **交由 `bin2linyaps.external-missing-deps-fetch`**（有显式 URL 时追加 `--deb-url=<url>...`）
4. 输出结构化诊断清单（含问题类型 + 定位 + 依据 + 修复调度）

### 阶段三 · 修复（调用具体内部 skills）

| 诊断问题 | 调用的内部 skill | 核心动作 |
|---------|-----------------|---------|
| 结构验证问题 | `bin2linyaps.fix` | `fix_package_id.sh`、`validate_package_id.sh` 修复 |
| YAML 格式/base/runtime 错误 | `bin2linyaps.fix` | 修复 linglong.yaml 格式、base/runtime 白名单 |
| desktop/图标/权限问题 | `bin2linyaps.fix` | 修复 Icon 路径、图标目录、二进制权限 |
| 缺失动态库（可作为 runtime-depends） | `bin2linyaps.fix` | 追加到 `buildext.apt.depends` 或 `runtime.depends`（仅经 `apt-cache show` 核验的包名） |
| **缺失动态库 / 外部库 deb URL 补充（不可作为 runtime-depends）** | **`bin2linyaps.external-missing-deps-fetch`** | **`fetch_missing_deps.sh --project-dir=<dir> [--build-tmp-dir=<tmp>] [--deb-url=<url>...]`；deb URL 只写 `missing_deps_urls.conf`** |
| 修复后二次校验 | `bin2linyaps.validate-structure` + `bin2linyaps.compat-testing` | `validate_project_structure.sh --json` + `validate_linglong_yaml.py` |

**external-missing-deps-fetch 调用**：

```bash
# 从 build_meta.json 获取 build_tmp_dir（若未显式传入）
build_tmp_dir=$(jq -r '.build_tmp_dir // empty' "reports/<pkg>/build_meta.json")

# 调用 fetch_missing_deps.sh（有显式外部库 deb URL 时追加 --deb-url，可重复）
"${skills_root}/bin2linyaps.external-missing-deps-fetch/scripts/fetch_missing_deps.sh" \
  --project-dir="<project_path>" \
  [--build-tmp-dir="${build_tmp_dir}"] \
  [--deb-url="<外部库 deb URL>"]...
```

**约束**：
- `fetch_missing_deps.sh` 只修改 `<project_path>/templates/linglong.yaml`（仅追加经 `apt-cache show` 核验的包名到 `buildext.apt.depends`），并生成/合并 `<project_path>/missing_deps_urls.conf`；**绝不修改 `build_tmp_dir`**
- **禁止将 deb URL 写入被修复工程的 `linglong.yaml`**（含 `sources`、`buildext`、注释）；外部库 deb URL 唯一落盘位置为 `<project_path>/missing_deps_urls.conf`
- 只执行一次（constraints 要求）
- 遵循 constraints §5 依赖核验门禁：`apt-cache show` 核验不存在的包自动剔除（URL 仍保留到 conf）
- `bin2linyaps.fix` 与 `bin2linyaps.external-missing-deps-fetch` 是并列关系，建议先 fix 后 fetch（fix 的 ruamel.yaml dump 可能重排格式，fetch 在已格式化文件上追加避免冲突）

**修复后二次校验**：

```bash
# 结构验证
"${skills_root}/bin2linyaps.validate-structure/scripts/validate_project_structure.sh" \
  "<project_path>" --json

# YAML 校验
python3 "${skills_root}/bin2linyaps.compat-testing/scripts/validate_linglong_yaml.py" \
  --input "<project_path>/linglong.yaml" \
  --exec-name "<command_field>" --json
```

- 退出码 0 → 校验通过，继续阶段四
- 退出码非 0 → 按错误修复后重新校验，直至通过或判定无法修复

### 阶段四 · 构建验证 + 运行验证 + 条件 Git 推送

二次校验通过后，先构建验证 + 运行验证，再根据结果决定 Git 推送方式。

#### 4.1 构建验证

##### 4.1.0 获取源文件

获取源文件的优先级：**用户指定 > projects_root 搜索**。

- 用户指定 `src_path`（本地 deb/tar/AppImage）→ 直接使用
- 用户指定 `src_url`（下载 URL）→ 直接使用
- 两者均无 → 从 `linglong.yaml` 的 `package.id` 推导包名，若 `agent-config.json` 有 `projects_root` 则在 `<projects_root>/` 下搜索对应二进制包（`.deb`/`.tar.{zst,gz,xz,bz2}`/`.tgz`/`.AppImage`）；找不到 → 跳过构建验证，`build_verify="skipped"`

##### 4.1.1 构建工具选择

```bash
if [[ -f "<project_path>/pak_linyaps.sh" ]]; then
  build_tool="pak_linyaps"   # binary 类型（当前 agent 主要场景）
else
  build_tool="ll-builder"    # source 类型（fallback）
fi
```

##### 4.1.2 构建执行

记录开始时间，用于后续产物文件检测（`ll_id` 取 `linglong.yaml` 的 `package.id`，`ll_version` 取 `${build_tmp_dir}/linglong.yaml` 或工程目录 `linglong.yaml` 的 `version:` 值，`linyaps_arch` 取构建参数）：

```bash
start_time=$(date +%s)
```

**binary 分支（`build_tool == "pak_linyaps"`）**：

LLM **必须先读取项目目录下的 `pak_linyaps.sh` 脚本**，理解其支持的参数和用法，再根据当前上下文（arch、orig_version、src_path、output_dir）构造正确的调用命令。不得跳过读取直接硬编码参数。`output_dir` 默认可用 `<project_path>/output`，由 LLM 读取脚本后确定。

```bash
for attempt in 1 2; do
  echo "== 构建尝试 $attempt/2 (pak_linyaps) =="
  timeout 1800 <pak_linyaps_command>  # LLM 读取脚本后构造的实际命令
  build_rc=$?

  # 退出码 124 = timeout 命令超时，需消歧
  if [[ $build_rc -eq 124 ]]; then
    if pgrep -x ll-builder >/dev/null 2>&1 || pgrep -x fuse-overlayfs >/dev/null 2>&1 || pgrep -x erofsfuse >/dev/null 2>&1; then
      echo "== 构建仍在进行，继续等待 =="
      wait
      build_rc=$?
    else
      echo "== 构建进程已退出（超时无活跃进程），判定挂起 =="
    fi
  fi

  if [[ $build_rc -eq 0 ]]; then
    echo "== 构建成功 =="
    break
  fi

  [[ $attempt -lt 2 ]] && sleep 10 && echo "== 重试构建 =="
done

if [[ $build_rc -eq 0 ]]; then
  uab_file=$(find <output_dir> -maxdepth 1 -name "${ll_id}_${ll_version}_${linyaps_arch}_main.uab" -type f -newermt "@$start_time" 2>/dev/null | head -1)
  layer_file=$(find <output_dir> -maxdepth 1 -name "${ll_id}_${ll_version}_${linyaps_arch}_binary.layer" -type f -newermt "@$start_time" 2>/dev/null | head -1)
  if [[ -n "$uab_file" || -n "$layer_file" ]]; then
    build_verify="passed"
  else
    build_verify="failed"
  fi
else
  build_verify="failed"
fi
```

**source 分支（`build_tool == "ll-builder"`）**：

```bash
for attempt in 1 2; do
  echo "== 构建尝试 $attempt/2 =="
  timeout 1800 ll-builder build --skip-output-check --build-dir <project_path>
  build_rc=$?

  # 退出码 124 消歧（同上）
  if [[ $build_rc -eq 124 ]]; then
    if pgrep -x ll-builder >/dev/null 2>&1 || pgrep -x fuse-overlayfs >/dev/null 2>&1 || pgrep -x erofsfuse >/dev/null 2>&1; then
      echo "== 构建仍在进行，继续等待 =="
      wait
      build_rc=$?
    else
      echo "== 构建进程已退出（超时无活跃进程），判定挂起 =="
    fi
  fi

  if [[ $build_rc -eq 0 ]]; then break; fi
  [[ $attempt -lt 2 ]] && sleep 10
done

if [[ $build_rc -ne 0 ]]; then
  build_verify="failed"
else
  timeout 1800 ll-builder export --layer --no-develop -z zstd --build-dir <project_path>
  export_rc=$?
  # 退出码 124 消歧（同上）
  if [[ $export_rc -eq 124 ]]; then
    if pgrep -x ll-builder >/dev/null 2>&1 || pgrep -x fuse-overlayfs >/dev/null 2>&1 || pgrep -x erofsfuse >/dev/null 2>&1; then
      wait; export_rc=$?
    fi
  fi
  if [[ $export_rc -eq 0 ]]; then
    layer_file=$(find <project_path> -maxdepth 1 -name "*.layer" -type f -newermt "@$start_time" 2>/dev/null | head -1)
    build_verify=$([[ -n "$layer_file" ]] && echo "passed" || echo "failed")
  else
    build_verify="failed"
  fi
fi
```

#### 4.2 运行验证

根据 `build_tool` 选择运行验证方式。构建验证失败时跳过（`run_verify="skipped"`）。

**binary 分支（`build_tool == "pak_linyaps"`）**：

LLM 读取 `linglong.yaml` 的 `command` 字段构造运行命令，从 `pak_linyaps` 的 `output_dir` 运行产物：

```bash
if [[ "$build_verify" == "passed" ]]; then
  # 优先运行 .uab 产物（chmod +x 后直接执行）；否则按 layer 的 ll-builder run 方式运行
  if [[ -n "$uab_file" ]]; then
    chmod +x "$uab_file"
    timeout 30 "$uab_file"
  else
    timeout 30 <run_command>
  fi
  run_rc=$?

  # 退出码 0 = 正常退出（通过）；124 = timeout 触发但进程可能仍在运行（视为通过）
  if [[ $run_rc -eq 0 || $run_rc -eq 124 ]]; then
    run_verify="passed"
  else
    run_verify="failed"
  fi
else
  run_verify="skipped"
fi
```

**source 分支（`build_tool == "ll-builder"`）**：

```bash
if [[ "$build_verify" == "passed" ]]; then
  timeout 30 ll-builder run --build-dir <project_path>
  run_rc=$?

  if [[ $run_rc -eq 0 || $run_rc -eq 124 ]]; then
    run_verify="passed"
  else
    run_verify="failed"
  fi
else
  run_verify="skipped"
fi
```

#### 4.3 条件 Git 推送

使用当前 agent 的 git-cleanup 模式（`for-multica/agent.md` A7/B5/C5 模式），非 `linyaps-git-workflow`（当前仓库无此 skill）。

**成功（`build_verify="passed"` 且 `run_verify` 为 `"passed"` 或 `"skipped"`）**：

```bash
# 1. 清理构建缓存
"${skills_root}/bin2linyaps.git-cleanup/scripts/clean_project_cache.sh" "<project_path>"
# 2. 同步上游（若已绑定 git 仓库且有 projects_repo）
#    sync_upstream: git fetch origin → stash -u → rebase → stash pop
# 3. 暂存
git add .
# 4. pre-commit 守卫
"${skills_root}/bin2linyaps.git-cleanup/scripts/pre-commit-guard.sh" "<project_path>"
# 5. 提交（commit message 按 for-multica 约定）
git commit -m "fix: update packaging for <pkg>"
# 6. 推送
git push
```

**失败（`build_verify="failed"` 或 `run_verify="failed"`）**：

```bash
# 1. 仍推送修复（先清理 + 守卫 + 提交 + 推送，同上）
"${skills_root}/bin2linyaps.git-cleanup/scripts/clean_project_cache.sh" "<project_path>"
git add .
"${skills_root}/bin2linyaps.git-cleanup/scripts/pre-commit-guard.sh" "<project_path>"
git commit -m "fix: update packaging for <pkg>"
git push
# 2. 记录警告（若在 for-multica 上下文且有 MULTICA_ISSUE_TASK_ID）
if [[ -n "${MULTICA_ISSUE_TASK_ID:-}" ]]; then
  multica issue comment add "$MULTICA_ISSUE_TASK_ID" \
    --content "⚠️ build/run verification failed: build=$build_verify run=$run_verify"
fi
```

**约束**：
- `clean_project_cache.sh` 必须在 `git add` 之前执行
- `pre-commit-guard.sh` 必须在 `git commit` 之前执行
- commit message：单修改 `fix: update packaging for <pkg>`；无 `CI_ll_` 前缀 `chore: update packaging scripts`
- `sync_upstream` 冲突时记 `blocked:rebase_conflict`，禁 push

### 阶段五 · 输出修复报告

（无 assign_packer — 当前 agent 无 `linyaps-src-init-dispatch`）

修复报告：
- 诊断问题（问题类型 + 定位 + 依据）
- 缺失动态库分类（可作为 runtime-depends / 不可作为 runtime-depends）
- 调用的 skill + 改动 before/after
- `bin2linyaps.external-missing-deps-fetch` 执行结果（追加的 `buildext.apt.depends` + 生成的 `missing_deps_urls.conf`）
- 校验结果（结构验证 + YAML 校验）
- 构建验证结果（passed/failed/skipped + .layer 文件路径）
- 运行验证结果（passed/failed/skipped + 退出码）
- Git 推送结果（committed + commit_sha + 是否追加 multica 警告评论）

## 约束

1. **`files/` 即 `$PREFIX`**：解压出的 `<workdir>/files` 目录就是 `linglong.yaml` 声明的安装前缀。
2. **遵循 constraints SKILL**：wrapper/command 契约（禁止手动设 `command`）、version 契约（`${ll_version}`）、package_id 契约（`CI_ll_<id>`）、base/runtime 白名单、依赖核验（§5）、模板完整性、运行期操作契约（禁止 `cd`、禁止具名 skill 调用）。
3. **修复后必须校验**：任何改动必须通过 `validate_project_structure.sh` + `validate_linglong_yaml.py` 校验。
4. **清理临时目录**：临时解压目录处理完清理。
5. **仅调用仓库内 skills**：修复仅能调用 `skills/bin2linyaps.*` 下内部 skills。
6. **external-missing-deps-fetch 约束**：`fetch_missing_deps.sh` 只修改 `templates/linglong.yaml`，**绝不修改 `build_tmp_dir`**；只执行一次；`build_tmp_dir` 从 `build_meta.json` 或显式参数获取。
7. **构建验证重试限制**：`pak_linyaps.sh` / `ll-builder build` + `ll-builder export` 各最多 2 次尝试（含首次），超时 1800 秒/次。退出码 124 时必须检查 `ll-builder`/`fuse-overlayfs`/`erofsfuse` 进程活跃性，不得仅凭超时判失败。
8. **运行验证超时**：超时 30 秒；退出码 0/124 = 通过，其他非零 = 失败。
9. **Git 推送条件性**：构建+运行验证通过 → 正常推送；验证失败 → 仍推送但追加 multica 警告评论（若有 `MULTICA_ISSUE_TASK_ID`）。
10. **Git 推送用 git-cleanup 模式**：`clean_project_cache.sh` → `git add` → `pre-commit-guard.sh` → `git commit` → `git push`；不用 `linyaps-git-workflow`（当前仓库无此 skill）。
