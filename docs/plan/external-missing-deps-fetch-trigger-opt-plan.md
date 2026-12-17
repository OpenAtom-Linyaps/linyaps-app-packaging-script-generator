# Plan: external-missing-deps-fetch 触发策略与外部库 deb URL 落盘路径优化

## Context

用户要求优化 `bin2linyaps.external-missing-deps-fetch` 的提示词命中策略：部分“外部库 deb URL 补充”场景没有通过该 skill 为工程创建 `missing_deps_urls.conf`，而是把外部库 deb URL 错误地直接写进了 `linglong.yaml`。

目标终态：

- 任何涉及外部库/第三方库/缺失动态库的依赖补充，以及用户或上游提供外部库 deb URL 的场景，都路由到 `bin2linyaps.external-missing-deps-fetch`。
- 外部库 deb URL 的唯一落盘位置是 `<project_dir>/missing_deps_urls.conf`；`templates/linglong.yaml` 只允许出现经 `apt-cache show` 核验的包名（`buildext.apt.depends`），禁止出现 deb URL。
- 没有 `missing_deps.*` 构建产物、但用户直接给出 deb URL 时，skill 仍可直接生成/合并 conf，不因缺少构建产物而绕过 skill。

## 根因（证据）

1. **skill 触发描述过窄且未覆盖 URL 直补场景**
   - `skills/bin2linyaps.external-missing-deps-fetch/SKILL.md` frontmatter 与 `## 触发场景` 仅围绕 `missing_deps.csv/json`、`ll-builder build` 缺少动态库、`compat-testing` step3 产物展开。
   - 未包含“外部库/第三方库 deb 下载 URL”“用户直接提供 deb URL”“无构建报告时补充外部库 URL”等提示词关键词，模型命中不了该 skill。
2. **描述本身容易误导为写入 linglong.yaml**
   - `SKILL.md` description 写“自动查找并补充外部依赖包到 linglong.yaml 模板的 buildext.apt.depends”，没有明确“deb URL 不得写入 linglong.yaml，只写 missing_deps_urls.conf”；模型可能把“补充外部库 deb URL”理解为直接编辑 `linglong.yaml`。
3. **agent 流程把 skill 绑定在 compat-testing 构建产物上，URL 补充场景不可达**
   - `agents/deb-linglong-packer.agent.md`:37 规定 compat-testing 仅在提示词含“兼容测试”时启用；:74 要求 `reports/<pkg>/build_meta.json` 的 `missing_deps_json`/`missing_deps_csv` 非 null 才调用 `fetch_missing_deps.sh`；:84 路径 A 也把 flow 固定为 `compat-testing → external-missing-deps-fetch`。
   - `for-multica/agent.md`:55-59 只在共享构建步骤罗列 `fetch_missing_deps.sh`，没有为“外部库 deb URL 补充”规定强制触发条件和调用参数。
   - 结果：用户直接要求补外部库 deb URL 时，流程跳过 skill，agent 只能手改 `linglong.yaml`。
4. **脚本能力缺口导致即使调用 skill 也无法传入 URL**
   - `skills/bin2linyaps.external-missing-deps-fetch/scripts/fetch_missing_deps.sh` 只接受 `--project-dir`/`--build-tmp-dir`；无 `missing_deps.*` 时在查找阶段直接 `exit 0`（L84-105）。无法接收用户已给出的 deb URL 并写入 `missing_deps_urls.conf`。
   - 现有 conf 生成逻辑只写本次通过 apt-file 新找出的包对应 URL，不合并既有 conf 中人工/历史 URL。
5. **仓库级 FAQ 与 skill 约束冲突**
   - `README.md`:423-425 回答“构建失败提示缺少依赖？”为“在 linglong.yaml 的 buildext.apt.depends 中添加缺失依赖”，未提 `bin2linyaps.external-missing-deps-fetch` / `missing_deps_urls.conf`，强化了直接改 `linglong.yaml` 的错误路径。
6. **缺少统一禁令**
   - `skills/bin2linyaps.constraints/SKILL.md` §5 只规定 `buildext.apt.depends` 的包名核验，未规定外部库 deb URL 的归属文件和唯一写入入口；各 agent/skill 也没有“禁止把 deb URL 写入 linglong.yaml”的硬约束。

## Approach
### Step 0：将本实施方案导出到本地 `docs/plan/`

执行任何代码/文档改动之前，将本计划文件 `local://external-missing-deps-fetch-trigger-opt-plan.md` 的完整内容复制为仓库文件：

- 目标路径：`docs/plan/external-missing-deps-fetch-trigger-opt-plan.md`
- 操作：`mkdir -p docs/plan && cp "<session local plan path>" docs/plan/external-missing-deps-fetch-trigger-opt-plan.md`
  - 若无法直接访问 `local://` 路径，则用 `write` 将本计划全文写入该目标文件；内容与本计划一致，不删减、不改写标题。
- 完成后 `test -s docs/plan/external-missing-deps-fetch-trigger-opt-plan.md` 通过，且目标文件首行以 `# Plan: external-missing-deps-fetch 触发策略与外部库 deb URL 落盘路径优化` 开头。
- 该副本仅作方案留档，不参与构建/测试；后续步骤在它落盘后再执行。

### Step 1：扩展 `fetch_missing_deps.sh`，支持外部库 deb URL 直补并合并 conf

文件：`skills/bin2linyaps.external-missing-deps-fetch/scripts/fetch_missing_deps.sh`

1. 参数解析新增可重复参数 `--deb-url=<url>`（累积保存到 `TEMP_DIR/explicit_urls.txt`，每行一个）；保留 `--project-dir`/`--build-tmp-dir`/`--help`。
   - URL 校验：必须以 `http://` 或 `https://` 开头且路径以 `.deb` 结尾（允许 `.deb` 前带百分号编码字符）；非法 URL 视为输入错误，打印 `[ERROR]` 到 stderr 并 `exit 1`，不修改任何文件。
2. 是否继续执行的门禁调整：
   - 查找 `missing_deps.*` 的现有逻辑保留；有无构建报告都不再直接提前退出，仅当“无 `missing_deps.*` 且无任何 `--deb-url`”时打印 info 并 `exit 0`。
   - `--deb-url` 存在时跳过“无 missing_deps 文件”的 exit 0；`--build-tmp-dir` 缺失时仍照常回退搜索 `<project_dir>/missing_deps.*`。
3. 缺失依赖处理（现有链路）保留：`missing_deps.json/csv` → 去重 `.so` → `apt-file` → `apt-cache show` 逐包核验 → 包名写入 `templates/linglong.yaml` 的 `buildext.apt.depends` → `apt-get download --print-uris` 获取 URL。
4. 显式 URL 处理：
   - 对每个 `--deb-url`：先做 URL 格式校验；将 URL 加入最终 URL 列表。
   - 从 URL basename 解码百分号编码（`urllib.parse.unquote`）后提取包名：按 `^([^_]+)_.*\.deb$` 取第一段；解析失败时 `log_warn` 并只保留 URL，不写 `depends`。
   - 解析出包名后执行 `apt-cache show <pkg> 2>/dev/null | grep -q '^Package:'`；通过则加入待写 `DEPENDS` 名单，不通过则 `log_warn` 并仅保留 URL（遵守 constraints §5，禁止写入不存在的包名）。
   - `--deb-url` 场景不调用 `apt-file` 反查该 URL 对应的 `.so`，不要求 `missing_deps.*` 存在。
5. 写 `templates/linglong.yaml`：
   - 保持只改 `<project_dir>/templates/linglong.yaml`，绝不修改 `build_tmp_dir`。
   - 写入内容仅为经核验的包名（来自 missing_deps 的 apt-file 结果 + 显式 URL 解析且核验通过的包名），合并去重后追加到 `buildext.apt.depends`；绝不写入任何 URL、`sources` 或 URL 注释到 YAML。
   - `templates/linglong.yaml` 不存在时仍 `exit 1`。
6. 合并生成 `missing_deps_urls.conf`：
   - 最终 URL 列表 = 既有 `<project_dir>/missing_deps_urls.conf` 中 `MISSING_DEPS_URLS` 数组内容 ∪ 本次 missing_deps 包 `apt-get download --print-uris` 得到的 URL ∪ `--deb-url` 显式 URL，按字符串去重排序。
   - 若最终 URL 列表非空，按现有固定格式重写 conf：3 行注释头 + `MISSING_DEPS_URLS=(` + 每行双引号 URL + `)`；URL 已存在时重跑不产生重复行。
   - 若既无新 URL 也无既有 conf 内容，不创建 conf。
   - 摘要输出 `新增到 depends`、`获取/补充 URL 数`、`conf URL 总数`（或等价的现有 summary 字段），并明确打印 `templates/linglong.yaml` 与 `missing_deps_urls.conf` 路径。
7. 更新脚本顶部注释与 usage：说明 `--deb-url` 模式、URL 只落 conf、包名核验写入门禁。

> 实现注意：现有脚本里 `HAS_NEW_PKGS`、`UPDATE_RESULT`、`URL_COUNT` 的分支需检查完整（当前读取中 L166-232 有重复的 `if [ "${HAS_NEW_PKGS:-0}" -ne 0 ]` 与未闭合观感，实际编辑前先 `read` 确认完整结构，不要照搬截断片段）；重构时保持 set -euo pipefail 下不因空数组/空文件失败（使用 `|| true`/文件存在判断）。

### Step 2：重写 `SKILL.md` 的触发描述、约束与输入契约

文件：`skills/bin2linyaps.external-missing-deps-fetch/SKILL.md`

1. frontmatter description 改为同时覆盖两类输入且明确落盘边界，关键词包含：
   - `外部库`、`第三方库`、`外部依赖`、`deb 下载 URL`、`deb URL 补充`、`缺失动态库`、`missing_deps.csv/json`；
   - 明确“生成 `<project_dir>/missing_deps_urls.conf`，deb URL 禁止写入 `linglong.yaml`；`linglong.yaml` 仅追加经核验的包名到 `buildext.apt.depends`”。
2. `## 触发场景` 改为独立触发清单，不依赖 compat-testing：
   - `ll-builder build` 生成 `missing_deps.json/csv`，运行期缺动态库；
   - 用户/上游提示提供外部库、第三方库、缺失 `.so` 或 deb 下载 URL，要求“补充/添加/补齐外部库 deb URL”；
   - 外部库不能作为 apt runtime-depends，或包名不在当前 apt 仓库但有显式 deb URL；
   - 即使用户提示词不含“兼容测试”，只要命中上述场景也触发。
3. `## 关键约束` 增加硬规则：
   - 外部库 deb URL 只能写入 `<project_dir>/missing_deps_urls.conf`；禁止写入 `<project_dir>/templates/linglong.yaml`（包括 `buildext`、`sources`、注释、额外字段）。
   - `templates/linglong.yaml` 只允许追加经 `apt-cache show` 核验的包名到 `buildext.apt.depends`。
   - 外部库/缺失依赖补充的唯一执行入口是 `scripts/fetch_missing_deps.sh`；禁止 agent 手改 `linglong.yaml` 添加依赖或 URL。
4. `## 输入` 增加：
   ```bash
   bash skills/bin2linyaps.external-missing-deps-fetch/scripts/fetch_missing_deps.sh \
     --project-dir=<project_dir> \
     [--build-tmp-dir=<build_tmp_dir>] \
     [--deb-url=<deb_url>]...
   ```
   说明 `--deb-url` 可重复、无需 `missing_deps.*`；无 `missing_deps.*` 且无 `--deb-url` 时 exit 0。
5. `## 工作流程`/`## 输出产物`/`## 错误处理` 补充显式 URL 行为与非法 URL `exit 1`、包名解析失败/不在 apt 仓库时仅写 conf 不写 depends、既有 conf URL 合并去重。

### Step 3：把外部依赖 URL 归属写入全局约束

文件：`skills/bin2linyaps.constraints/SKILL.md`

在 `## 5. 依赖存在性核验` 下新增子条（或紧邻规则）：

- “外部库/缺失依赖的 deb 下载 URL 必须由 `bin2linyaps.external-missing-deps-fetch` 写入 `<project_dir>/missing_deps_urls.conf`；禁止把 deb URL 写入 `templates/linglong.yaml`（含 `sources`、`buildext`、注释等任意位置）。”
- “`templates/linglong.yaml` 的 `buildext.apt.depends` 只允许写经 `apt-cache show` 核验的包名；外部库补充场景也必须先经该 skill，不得手改 YAML 替代。”

### Step 4：修正 agent 工作流与触发路由

文件：`agents/deb-linglong-packer.agent.md`

1. `## 约束` 中“兼容测试开关”附近增加外部依赖路由硬约束：
   - 提示词涉及外部库/第三方库 deb URL 补充、缺失动态库、或给出 deb URL 时，**必须**调用 `bin2linyaps.external-missing-deps-fetch`；禁止绕过 skill 直接在 `linglong.yaml` 写 URL。
2. 共享子流程 `external-missing-deps-fetch` 条目（当前 L74）改为两条独立触发条件：
   - 构建产物：`reports/<pkg>/build_meta.json` 的 `missing_deps_json`/`missing_deps_csv` 非 null → `fetch_missing_deps.sh --project-dir=<dir> --build-tmp-dir=<build_meta 的 build_tmp_dir>`；
   - 提示词/用户输入直接给外部库 deb URL 或要求补充外部库 URL → `fetch_missing_deps.sh --project-dir=<dir> [--build-tmp-dir=<tmp>] --deb-url=<url>...`（可重复传多个 `--deb-url`）；
   - 两者均说明输出：`templates/linglong.yaml` 仅更新经核验 `buildext.apt.depends`，`missing_deps_urls.conf` 承载全部 URL；绝不修改 `build_tmp_dir`。
3. 路径 A 步骤 4（当前 L84）改为：
   `validate-structure → fix（按需）→ compat-testing（仅兼容测试开启时）→ external-missing-deps-fetch（条件：missing_deps 产物非 null 或提示词命中外部库 deb URL 补充）→ fix`。
   路径 B/C 共享步骤已引用共享子流程，无需新增重复展开。
4. Skills 表中 `bin2linyaps.external-missing-deps-fetch` 的调度列由“共享（条件）”改为“共享（条件：missing_deps 产物 / 外部库 deb URL 补充）”，入口脚本列补 `--deb-url` 说明（可短写）。

文件：`for-multica/agent.md`

1. 共享构建步骤（当前 L55）中的 `external-missing-deps-fetch（fetch_missing_deps.sh）` 改为强制描述：
   - 触发：`reports/<pkg>/build_meta.json` 的 `missing_deps_*` 非 null，或任务/提示词要求补充外部库/第三方库 deb URL；
   - 调用：`fetch_missing_deps.sh --project-dir=<proj> [--build-tmp-dir=<build_meta 的 build_tmp_dir>] [--deb-url=<url>...]`；
   - URL 只写 `<proj>/missing_deps_urls.conf`，禁止写入 `templates/linglong.yaml`；`templates/linglong.yaml` 只写经核验包名到 `buildext.apt.depends`。
2. 路径 A/B/C（L57-59）保持调用共享步骤，不重复粘贴脚本实现；只在共享步骤处单一声明。

文件：`skills/bin2linyaps.debug/SKILL.md`

1. 阶段二/阶段三分类中补充：`problem_desc` 或用户输入包含外部库/第三方库 deb 下载 URL 时，归入 `external-missing-deps-fetch`，调用时追加 `--deb-url=<url>...`。
2. 阶段三约束增加：不得将 deb URL 写入被修复工程的 `linglong.yaml`，只允许 `missing_deps_urls.conf` 与经核验的 `buildext.apt.depends` 包名。
3. 删除/改写任何暗示直接在 `linglong.yaml` 补充外部依赖 URL 的表述。

### Step 5：同步人类文档与 FAQ

文件：`README.md`

- 更新 L423-425 的 FAQ 答案：构建失败缺少依赖时调用 `bin2linyaps.external-missing-deps-fetch`；外部库 deb URL 写入 `<project>/missing_deps_urls.conf`，包名经 `apt-cache show` 核验后写入 `templates/linglong.yaml` 的 `buildext.apt.depends`，禁止直接把 URL 写入 `linglong.yaml`。

文件：`skills/bin2linyaps.external-missing-deps-fetch/README.md` 与 `reference/`

- README 增加“直接提供外部库 deb URL”快速开始示例：
  ```bash
  bash skills/bin2linyaps.external-missing-deps-fetch/scripts/fetch_missing_deps.sh \
    --project-dir=<project_dir> \
    --deb-url="https://pools.example.org/.../libfoo_1.0_amd64.deb"
  ```
- 说明 `--deb-url` 可重复，自动合并既有 `missing_deps_urls.conf` 并去重；无 `missing_deps.*` 也可执行。
- `reference/integration-timeline.md` / `reference/pak_linyaps_integration.md` / `reference/missing_deps_urls_conf_format.md` 同步“URL 唯一落盘位置为 conf、URL 不进入 linglong.yaml、`--deb-url` 直补场景不依赖构建报告、conf 合并去重规则”。

## Critical files & anchors

- `skills/bin2linyaps.external-missing-deps-fetch/scripts/fetch_missing_deps.sh`：参数解析（L32-75）、missing_deps 查找与 early-exit（L84-105）、apt-file/apt-cache（L121-159）、YAML 更新（L161-216）、URL/conf（L218-248）——需要新增 `--deb-url` 并重构提前退出与 conf 合并逻辑。
- `skills/bin2linyaps.external-missing-deps-fetch/SKILL.md`：frontmatter description、`## 触发场景`（L30-34）、`## 关键约束`（L23-28）、`## 输入`（L45-55）、`## 输出产物`/`## 错误处理`——决定提示词命中与禁止写入 linglong.yaml 的契约。
- `agents/deb-linglong-packer.agent.md`：L37 兼容测试开关、L53 skills 表、L74 共享子流程、L84 路径 A 步骤——把条件路由从“仅构建产物”扩为“构建产物或外部库 deb URL 补充”。
- `for-multica/agent.md`：L55-59 共享构建步骤及路径 A/B/C 调用——确保多 agent 入口同样强制执行 skill。
- `skills/bin2linyaps.constraints/SKILL.md`：§5 依赖核验区——新增“deb URL 只能落 conf、禁止写 linglong.yaml、唯一入口 fetch_missing_deps.sh”的全局约束。

## Verification

1. 语法检查：
   ```bash
   bash -n skills/bin2linyaps.external-missing-deps-fetch/scripts/fetch_missing_deps.sh
   ```
2. 直接 URL 模式端到端（临时工程，使用本仓库模板；前提：`python3` + `ruamel.yaml`、`apt-cache` 可用）：
   ```bash
   tmp=$(mktemp -d)
   proj="$tmp/CI_ll_com.example.app"
   mkdir -p "$proj/templates"
   cp skills/bin2linyaps.binary.transfer/templates/linglong.yaml "$proj/templates/linglong.yaml"
   sed -i 's/\${ll_id}/com.example.app/g; s/\${app_name}/Demo/g; s/\${description}/Demo/g' "$proj/templates/linglong.yaml"
   bash skills/bin2linyaps.external-missing-deps-fetch/scripts/fetch_missing_deps.sh \
     --project-dir="$proj" \
     --deb-url="https://pools.example.org/pool/main/b/bash/bash_5.2-2_amd64.deb"
   test -f "$proj/missing_deps_urls.conf"
   grep -F 'bash_5.2-2_amd64.deb' "$proj/missing_deps_urls.conf"
   ! grep -q 'https://' "$proj/templates/linglong.yaml"
   grep -A5 '^buildext:' "$proj/templates/linglong.yaml" | grep -q 'bash'
   ```
   - 再传一个当前 apt 仓库不存在的包 URL（如 `https://pools.example.org/pool/main/n/nonexistent-nonexistent_1.0_amd64.deb`）：期望 conf 出现该 URL、`linglong.yaml` 不出现该 URL，也不写入不存在的包名（若 `apt-cache show` 无 `Package:`）。
   - 对同一命令重复执行两次：期望 `missing_deps_urls.conf` 中每个 URL 仅出现一次、YAML 包名不重复。
   - 非法 URL（`--deb-url=not-a-url` 或非 `.deb`）：期望 stderr 输出 `[ERROR]`、退出码 1、工程文件无变化。
   - 无 `missing_deps.*` 且不传 `--deb-url`：期望退出码 0、不创建 conf、不修改 `templates/linglong.yaml`。
3. 约束/路由静态校验：
   ```bash
   rg -n -- '--deb-url' skills/bin2linyaps.external-missing-deps-fetch/SKILL.md \
     skills/bin2linyaps.external-missing-deps-fetch/README.md \
     skills/bin2linyaps.external-missing-deps-fetch/reference \
     agents/deb-linglong-packer.agent.md for-multica/agent.md
   rg -n 'missing_deps_urls\.conf|禁止.*linglong\.yaml|不得.*linglong\.yaml|URL.*linglong\.yaml' \
     skills/bin2linyaps.constraints/SKILL.md \
     skills/bin2linyaps.external-missing-deps-fetch/SKILL.md \
     agents/deb-linglong-packer.agent.md for-multica/agent.md README.md
   ! rg -n 'A: 在 `linglong.yaml` 的 `buildext.apt.depends` 中添加缺失依赖' README.md
   ```
4. 人工核对 skill description/触发场景包含关键词“外部库/第三方库/deb 下载 URL/deb URL 补充/缺失动态库”，且 `agents/deb-linglong-packer.agent.md` 的路径 A 不再要求 compat-testing 才可触发 external-missing-deps-fetch。

## Assumptions & contingencies

- 运行环境已有 `python3` + `ruamel.yaml`、`apt-cache`、`bash`；若当前环境缺 `ruamel.yaml`，不改变依赖策略，按 skill 既有依赖声明由环境准备后再跑 Step 2 验证。
- 显式 `--deb-url` 的包名无法从文件名解析时：仅将该 URL 写入 `missing_deps_urls.conf` 并输出 warning，不写 `buildext.apt.depends`（回退为纯下载解压，不阻断）。
- 显式 URL 对应包名不在当前 apt 仓库时：保留 URL 到 conf（供 `download_missing_deps.sh` 下载解压），不写 `buildext.apt.depends`，不修改 apt 源。
- 既有 `missing_deps_urls.conf` 存在时：读取其 `MISSING_DEPS_URLS` 数组并与新 URL 合并去重，重写为固定 3 行注释头 + 数组格式；既有自定义注释不保留（保持仓库既有单一样式）。
- 既有 `missing_deps.*` 流程行为保持：apt-file 反查、apt-cache show 核验、仅改 `templates/linglong.yaml`、绝不改 `build_tmp_dir`；Step 1 只新增显式 URL 分支与 conf 合并，不改变已有成功路径的写入位置。
