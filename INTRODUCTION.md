# linyaps-app-packaging-script-generator 项目介绍

## 项目定位

`linyaps-app-packaging-script-generator` 是一套面向 Linyaps（玲珑）应用打包的 AI Agent + Skills 集合，用于将 Linux 二进制包（deb / tar 归档 / AppImage）转换为可重复构建的玲珑打包工程。

- 默认导出 `.uab`；使用 `--export_type=layer` 时导出 `.layer`。
- tar 归档中检测到源码包（含 `CMakeLists.txt` / `Makefile` / `configure.ac` / `*.spec` / `meson.build` / `setup.py` 等构建特征文件）时，标记 `src_pending` 并跳过后续工程生成，**不生成**源码编译规则。
- 生成物为可持续构建的工程目录 `CI_ll_<package_id>/`，可手动修改并重复执行 `pak_linyaps.sh` 构建。

## 支持输入与输出

### 输入

| 输入类型 | 后缀 / 形式 | 说明 |
|----------|-------------|------|
| Debian 包 | `.deb` | 解压后按路径规则平铺到 `binary/` |
| tar 归档 | `.tar.zst` / `.tar.gz` / `.tar.xz` / `.tar.bz2` / `.tgz` | 解压后检测源码包，二进制包继续生成工程 |
| AppImage | `.AppImage` | 通过 `--appimage-extract` 解包，保留原始目录结构 |

源包类型由 `--src_type=deb|tar|appimage` 显式指定；未指定时按 `src_path` 后缀推断：`*.deb` → `deb`，`*.appimage`（不区分大小写）→ `appimage`，其余 → `tar`。

### 输出

- 玲珑软件包：`.uab`（默认）或 `.layer`（`--export_type=layer`）。
- 可持续构建工程 `CI_ll_<package_id>/`：包含 `linglong.yaml` 模板、`pak_linyaps.sh` 与完整 `scripts/` 脚本等。

## 环境与安装

### 构建环境

实体系统（`统信桌面操作系统V25专业版` 或 `deepin 25`）安装玲珑构建工具：

```bash
sudo apt update
sudo apt install linglong-builder
```

也可使用 `Release` 页面提供的专用 `linglong-bin` 与 `linglong-builder` 安装包（具体版本以该页面为准）。

Python 依赖：`python3-yaml`、`python3-ruamel.yaml`。

### 安装 Agents

1. 通过 git clone 或下载 zip 包拉取仓库最新 Tag。
2. 将仓库内 `agents`、`skills` 目录资源安装到 AI 工具可读取的位置。
   - 建议通过 AI 协助安装：部分 AI 客户端使用的目录并不统一。

### 开始使用

1. 在使用者 AI 工具中切换 agent 至 `linyaps-app-packaging-script-generator`。
2. 通过 JSON 任务列表等方式注入需要生成玲珑应用打包脚本的提示词。
3. 等待初始化完成。
4. 初始化完成后，按参数说明执行应用打包工程的 `pak_linyaps.sh` 进行打包。

## 快速开始

### 建议提示词

- 帮我把本地目录 `/path/to/your/file` 安装包转换为玲珑应用
- `https://example.com/download/app.deb` 是一个 Linux 应用，帮我转换为玲珑应用
- `/path/to/your/program-sources` 目录是我开发的 Linux 应用，帮我打包成玲珑应用

### Agent 触发方式

安装后由主 Agent 根据输入（目录 / CSV / JSON / 单包）自动识别源包类型，调度对应 skill 生成工程并完成校验。

### 构建工程使用示例

生成工程后直接执行 `pak_linyaps.sh`：

```bash
./pak_linyaps.sh \
  --linyaps_arch=x86_64 \
  --package_id=com.example.app \
  --origin_version="3.6.5" \
  --src_path="/path/to/package.deb" \
  --output_dir="/path/to/output" \
  --build_tmp_dir="/path/to/build-cache"
```

## Skills 能力介绍

| skill | 职责 |
|-------|------|
| `bin2linyaps.binary.transfer` | deb / tar / AppImage 统一入口，生成 `linglong.yaml` 与 `pak_linyaps.sh`。 |
| `bin2linyaps.deb.analyze` | 解析 deb 元数据并解压，产出基础数据。 |
| `bin2linyaps.deb.collect-resources` | 收集 desktop、图标、appdata、补全脚本等资源到 `files_res/`。 |
| `bin2linyaps.validate-structure` | 验证工程目录结构和必要文件完整性。 |
| `bin2linyaps.compat-testing` | 可选，仅在用户提示词包含“兼容测试”时触发，执行 YAML 校验、结构校验、构建、运行时兼容性检测和报告生成。 |
| `bin2linyaps.external-missing-deps-fetch` | 处理缺失依赖报告或显式 deb URL；经 `apt-cache show` 核验的包名追加到 `buildext.apt.depends`，deb URL 仅写入工程 `missing_deps_urls.conf`，禁止写入 `linglong.yaml`。 |
| `bin2linyaps.fix` | 根据验证报告修复 YAML、desktop、图标目录结构、二进制权限等问题。 |
| `bin2linyaps.debug` | 对已有构建工程 / layer 做解压、诊断、修复验证。 |
| `bin2linyaps.git-cleanup` | 提交前清理构建缓存及产物（`linglong/`、`bins/`、`reports/`、`*.layer`、`*.uab` 等），并提供 pre-commit 守卫。 |
| `bin2linyaps.constraints` | 共享构建约束和运行期操作契约的唯一权威，非功能入口。 |

上述子 skill 均 `user-invocable: false`，由主 Agent 按流程调度。

## 工作流程

1. 初始化 / 识别输入类型（目录、CSV、JSON 或单包）。
2. 按类型生成工程：deb 路径先执行 analyze / collect-resources；tar 路径先检测源码包；AppImage 走解包与入口解析。
3. 结构校验。
4. 必要时修复。
5. 提示词包含“兼容测试”时执行兼容测试。
6. 存在缺失依赖或显式 deb URL 时执行依赖补齐。
7. 输出工程和报告。

## 可持续构建工程

```text
CI_ll_<package_id>/
├── config/
│   └── base_runtime_whitelist.conf
├── pak_linyaps.sh
├── reports/
│   ├── structure_validation.json
│   └── yaml_validation.json
├── scripts/
└── templates/
    ├── files_res/
    │   └── share/
    └── linglong.yaml
```

- `scripts/` 是从 `skills/bin2linyaps.binary.transfer/scripts/*.sh` 全量复制并赋予执行权限的运行期脚本集。
- 工程可手动修改、重复执行 `pak_linyaps.sh`；`pak_linyaps.sh` 负责解压、路径 / 入口处理、wrapper 生成、依赖处理、`ll-builder build` 和导出。

## pak_linyaps.sh 参数说明

| 参数 | 说明 |
|------|------|
| `--linyaps_arch` | 玲珑构建架构：`x86_64` / `arm64` / `loong64` |
| `--origin_version` | 上游版本 |
| `--src_path` | 源包本地路径 |
| `--output_dir` | 输出目录（默认 `${project_root}/bins`） |
| `--build_tmp_dir` | 构建临时目录 |
| `--package_id` | 必填，工程命名 / 包 ID 来源；也可用 `--ll_id` 覆盖 |
| `--export_type` | 导出类型：`uab`（默认）/ `layer` |
| `--build_extra_args` | 追加到 `ll-builder build` 的参数（默认 `--skip-output-check`） |
| `--nested_script` | 可选嵌套启动脚本文件名，空值关闭 |
| `--whitelist` | 白名单配置文件路径 |

\* 参数以当前工程内 `pak_linyaps.sh` 实际支持为准；LLM 生成脚本时可能删除部分参数，使用前请先确认。

## 相关文档

- [README](README.md)
- [bin2linyaps.binary.transfer.README](docs/bin2linyaps.binary.transfer.README.md)
- [HowToUse](examples/HowToUse.md)
- [bin2linyaps.binary.transfer SKILL](skills/bin2linyaps.binary.transfer/SKILL.md)
- [bin2linyaps.constraints SKILL](skills/bin2linyaps.constraints/SKILL.md)
