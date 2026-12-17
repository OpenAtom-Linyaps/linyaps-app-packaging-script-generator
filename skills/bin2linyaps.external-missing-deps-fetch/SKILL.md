---
name: bin2linyaps.external-missing-deps-fetch
description: >
  分析玲珑构建生成的缺失依赖报告(missing_deps.csv/json)，或处理用户/上游直接提供的
  外部库/第三方库 deb 下载 URL（deb URL 补充、缺失动态库 .so 补齐），
  将经 apt-cache show 核验的包名追加到 linglong.yaml 模板的 buildext.apt.depends，
  并将全部 deb 下载 URL 生成为 <project_dir>/missing_deps_urls.conf；
  deb URL 禁止写入 linglong.yaml（仅写入 missing_deps_urls.conf），
  无需构建报告也可通过 --deb-url 直接补充外部库 URL。
user-invocable: false
---

# 外部缺失依赖获取

## 功能说明

处理两类输入，输出统一落盘到项目目录：

1. **构建缺失依赖报告**（`missing_deps.json` 或 `missing_deps.csv`）：对每个缺失的 `.so` 文件通过 `apt-file` 反向查找所属包名，逐包经 `apt-cache show` 核验后追加到 `templates/linglong.yaml` 的 `buildext.apt.depends`（保留 `${ll_version}` 等 envsubst 变量），并通过 `apt-get download --print-uris` 获取 deb URL 写入 `missing_deps_urls.conf`。
2. **显式外部库 deb URL**（`--deb-url=<url>`，可重复）：用户/上游直接提供外部库、第三方库的 `.deb` 下载 URL 时，URL 直接合并写入 `missing_deps_urls.conf`；从文件名解析出的包名经 `apt-cache show` 核验通过才追加 `buildext.apt.depends`，核验不通过/无法解析时仅保留 URL 到 conf。该模式**不要求存在 `missing_deps.*`**。

项目初始化时，静态脚本 `scripts/download_missing_deps.sh` 随 `bin2linyaps.binary.transfer` Step 7 的 `scripts/*.sh` 全量复制进入项目 `scripts/` 目录，
由 `pak_linyaps.sh` 在构建时调用，解析 `missing_deps_urls.conf` 并下载解压 deb 包。
该脚本是静态快照：若项目在源脚本修复 `usr/` 平铺（不再产生 `binary_dir/usr/…`，依赖的
`bin/`/`lib/` 直接落到 `binary_dir/bin|lib`）之前初始化，其 `scripts/` 内仍是旧副本，需重新执行
`bin2linyaps.binary.transfer` Step 7 的全量 `scripts/*.sh` 复制刷新（或 `validate_pak_script.sh --fix`）。

> **上下文效率**：项目初始化时 `download_missing_deps.sh` 随工程复制（`cp` 动作即可），agent **不读该脚本正文**；其 URL 列表（`missing_deps_urls.conf`）与下载逻辑全部在构建运行时由 `pak_linyaps.sh` 调用，无需 init 阶段进入上下文。缓存命中（`DEB_CACHE=/tmp/lingyaps-debs` 已存在）时脚本跳过下载，不重复列举。

## 关键约束

- **deb URL 唯一落盘位置**：外部库/第三方库/缺失依赖的 deb 下载 URL **只能**写入 `<project_dir>/missing_deps_urls.conf`；**禁止写入 `templates/linglong.yaml`**（含 `buildext`、`sources`、注释或任何额外字段）。
- **只修改 `<project_dir>/templates/linglong.yaml`**（含 envsubst 变量的源模板），且其中 `buildext.apt.depends` 只允许追加经 `apt-cache show` 核验的包名。
- **绝不修改 `build_tmp_dir` 中的任何文件**（`pak_linyaps.sh` 通过 `envsubst` 从模板生成的瞬态副本）。
- `missing_deps.*` 由 `ll-builder build` 在 `build_tmp_dir` 中生成，脚本通过 `--build-tmp-dir` 参数读取。
- **写入门禁**：`apt-file` 搜索到的包名，或 `--deb-url` 文件名解析出的包名，在追加进 `buildext.apt.depends` 前必须逐包通过 `apt-cache show` 核验其存在于当前 apt 仓库（以 stdout 出现 `Package:` 为准）；不存在的包一律剔除，禁止写入 `depends`（URL 仍保留到 conf）。
- **唯一执行入口**：外部库/缺失依赖补充只能通过 `scripts/fetch_missing_deps.sh` 执行；禁止 agent 手改 `linglong.yaml` 添加依赖或 URL 替代本 skill。

## 触发场景

命中以下任一场景即触发本 skill（**不依赖用户提示词是否包含“兼容测试”**）：

- 玲珑 `ll-builder build` 构建完成但运行时缺少动态库依赖；
- 存在 `missing_deps.json` 或 `missing_deps.csv`（可由 `bin2linyaps.compat-testing` 步骤 3 生成，也可以是工程/`build_tmp_dir` 中已有报告）；
- 用户/上游提示提供外部库、第三方库、外部依赖、缺失 `.so` 或 deb 下载 URL，要求“补充/添加/补齐外部库 deb URL”“外部库 deb URL 补充”；
- 外部库不能作为 apt runtime-depends，或包名不在当前 apt 仓库但有显式 deb 下载 URL；
- 需要将外部系统库纳入玲珑打包工程的 `depends` 和下载流程。

## 目录约定

- 主脚本：`scripts/fetch_missing_deps.sh`
- 静态下载脚本：`scripts/download_missing_deps.sh`（随 `bin2linyaps.binary.transfer` Step 7 全量复制到项目 `scripts/`）
- 模板文件（待修改）：`<project_dir>/templates/linglong.yaml`（仅包名）
- 生成文件：`<project_dir>/missing_deps_urls.conf`（全部 URL）
- `README.md`：人类入口文档（集成时序/fix协作/pak_linyaps集成/conf格式），详见「相关文档」
- `reference/`：分主题参考文档，详见「相关文档」

## 输入

```bash
bash skills/bin2linyaps.external-missing-deps-fetch/scripts/fetch_missing_deps.sh \
  --project-dir=<project_dir> \
  [--build-tmp-dir=<build_tmp_dir>] \
  [--deb-url=<deb_url>]...
```

参数：
- `--project-dir`：必须，指向 `CI_ll_xxx` 工程目录
- `--build-tmp-dir`：可选，指向 `pak_linyaps.sh` 构建时使用的临时目录（`ll-builder build` 在其中执行，生成 `missing_deps.*`）；未指定时回退搜索 `<project_dir>/missing_deps.*`
- `--deb-url`：可选、可重复，外部库 deb 下载 URL（`http://` 或 `https://` 开头且以 `.deb` 结尾）；无需 `missing_deps.*` 即可执行；URL 只写入 `missing_deps_urls.conf`，文件名解析出的包名经 `apt-cache show` 核验后才写入 `buildext.apt.depends`

门禁：既无 `missing_deps.*` 又无 `--deb-url` 时打印 info 并 `exit 0`；`--deb-url` 存在时跳过该提前退出。

## 工作流程

| 步骤 | 操作 | 实现 |
|------|------|------|
| 1 | 参数解析与校验 | `--project-dir` 存且为目录；`--deb-url` 逐个校验 `http(s)://...*.deb`，非法则 `[ERROR]` + exit 1（不修改任何文件） |
| 2 | 查找缺失依赖文件 | 优先 `--build-tmp-dir`，回退 `project_dir`；先 JSON 后 CSV；无报告但存在 `--deb-url` 时继续 |
| 3 | 提取去重 so 文件名（有报告时） | `jq -r` (JSON) / `awk -F,` (CSV) → `sort -u` |
| 4 | apt-file 并行搜索包名（有报告时） | `xargs -P $(nproc)` + `apt-file search -x` |
| 5 | 显式 `--deb-url` 处理 | URL 加入最终下载列表；文件名（百分号解码后）按 `^([^_]+)_.*\.deb$` 提取包名，`apt-cache show` 核验通过才进入 depends 候选 |
| 6 | **逐包核验 apt 仓库存在性** | 对 apt-file 结果与显式 URL 解析出的包名逐包 `apt-cache show`，不存在的剔除（URL 仍保留） |
| 7 | 更新 `<project_dir>/templates/linglong.yaml` | `ruamel.yaml` 追加经核验的包名到 `buildext.apt.depends`（去重），保留 envsubst 变量；绝不写 URL |
| 8 | 获取 deb 下载 URL | 对新增包 `apt-get download --print-uris`；与既有 conf URL、显式 `--deb-url` 合并去重排序 |
| 9 | 生成/重写 `missing_deps_urls.conf` | 生成到 `<project_dir>/`，固定 3 行注释头 + `MISSING_DEPS_URLS=(...)` |
| 10 | 输出摘要 | 包数、so 数、新增 depends 数、获取/补充 URL 数、conf URL 总数、文件路径 |

## 输出产物

| 文件 | 路径 | 说明 |
|------|------|------|
| 更新后的 `templates/linglong.yaml` | `<project_dir>/templates/linglong.yaml` | `buildext.apt.depends` 仅追加经核验包名，保留 `${ll_version}` 等变量；不含任何 URL |
| `missing_deps_urls.conf` | `<project_dir>/missing_deps_urls.conf` | 全部 deb 下载 URL 的唯一落盘位置（既有 conf URL + 新包 apt URL + `--deb-url` 合并去重），可人工编辑 |
| `download_missing_deps.sh` | 静态脚本，随 `bin2linyaps.binary.transfer` Step 7 全量复制到 `<project_dir>/scripts/` | 通用下载解压脚本，读取 conf 执行下载解压 |

## 错误处理

| 场景 | 行为 |
|------|------|
| `--project-dir` 目录不存在 | exit 1 |
| `--deb-url` 非 `http(s)://...*.deb` | 解析参数阶段 `[ERROR]`，exit 1，工程文件无变化 |
| 无 `missing_deps` 文件且未传 `--deb-url` | exit 0（info，非错误），不创建 conf、不改 YAML |
| `templates/linglong.yaml` 不存在（有需写 depends 的包名时） | exit 1，提示目标应为模板而非 build_tmp 副本 |
| apt-file 搜索无结果 | warning 到 stderr，跳过该 so |
| apt-file 命中但包不在当前 apt 仓库 | warning 到 stderr，剔除该包，不写入 depends |
| `--deb-url` 文件名无法解析包名 | warning 到 stderr，仅将 URL 写入 conf，不写 depends |
| `--deb-url` 解析出的包名不在当前 apt 仓库 | warning 到 stderr，仅保留 URL 到 conf，不写 depends |
| 包名已存在于 depends | 自动去重，不重复写入 |
| URL 已存在于 conf | 自动去重排序，重跑不产生重复行 |
| apt-get 获取 URL 失败 | warning 到 stderr，跳过该包 |
| 没有 `buildext` 或 `apt` 字段 | 自动创建 |

## 依赖工具

| 工具 | 用途 | 备注 |
|------|------|------|
| `jq` | 解析 missing_deps.json | |
| `awk` | 解析 missing_deps.csv | 回退方案 |
| `xargs` | 并行 apt-file 搜索 | `-P $(nproc)` |
| `apt-file` | so → 包名反向查找 | 需 `apt-file update` |
| `apt-cache` | 逐包核验包存在性 | 写入门禁，stdout 出现 `Package:` 为准 |
| `python3` + `ruamel.yaml` | 修改 linglong.yaml | 保留 YAML 格式和 envsubst 变量 |
| `python3` (urllib.parse) | URL 百分号解码提取包名 | 显式 `--deb-url` 模式 |
| `apt-get` | 获取 deb 下载 URL | `download --print-uris` |
| `wget` | 下载 deb | 用于静态下载脚本 `download_missing_deps.sh` |
| `dpkg` | 解压 deb | 用于静态下载脚本 `download_missing_deps.sh` |

## 注意事项

1. **目标文件确认**：脚本只修改 `<project_dir>/templates/linglong.yaml` 的 `buildext.apt.depends`（仅包名），该文件包含 `${ll_version}` 等 envsubst 变量。
2. **绝不修改 build_tmp 文件**：`build_tmp_dir/linglong.yaml` 是 `pak_linyaps.sh` 通过 `envsubst` 生成的瞬态副本，任何修改都会在下次构建时被覆盖。
3. **URL 不进入 linglong.yaml**：外部库 deb URL 只写 `missing_deps_urls.conf`；重跑会保留既有 conf 中的 URL 并与新来源合并去重。
4. `missing_deps.*` 由 `ll-builder build` 在 `build_tmp_dir` 中生成，需通过 `--build-tmp-dir` 参数传入；仅直接补 URL 时可不传。
5. 多次运行会自动去重，不会重复追加已存在的包名或 URL。

## 相关文档

- [README.md](README.md)：人类入口文档（概述/快速开始/脚本说明/工作流程/设计决策/故障排除）
- [端到端集成时序](reference/integration-timeline.md)：compat-testing → fetch → pak_linyaps 三阶段流水线时序
- [与 pak_linyaps.sh 的集成](reference/pak_linyaps_integration.md)：调用点/非阻塞语义/libfix 衔接/人工编辑重跑
- [missing_deps_urls.conf 格式规范](reference/missing_deps_urls_conf_format.md)：注释头/数组/百分号编码/加载机制
