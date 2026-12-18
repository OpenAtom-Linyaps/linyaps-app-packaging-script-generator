# bin2linyaps.binary.transfer - 多客户端使用指南

## 概述

`bin2linyaps.binary.transfer` 是一个技能（Skill），用于将 Linux 二进制包（**deb** / **tar 归档** / **AppImage**）转换为玲珑（Linglong）打包工程。支持 OpenCode、Claude Code、Cline 等多种客户端环境。合并自原 deb 工程生成、tar 转换、AppImage 转换三个技能（详见 `docs/plan/bin2linyaps-binary-transfer-merge-plan.md`）。

## 安装配置

### 方式一：OpenCode（推荐）

#### 1. 复制 Agent 文件

```bash
# 项目级配置
mkdir -p .opencode/agents
cp agents/deb-linglong-packer.agent.md .opencode/agents/deb-linglong-packer.md

# 或全局配置
mkdir -p ~/.config/opencode/agents
cp agents/deb-linglong-packer.agent.md ~/.config/opencode/agents/deb-linglong-packer.md
```

#### 2. Skills 自动发现

仓库中 `.opencode/skills/` 目录包含指向 `skills/` 源目录的符号链接，OpenCode 的 skill 工具会自动发现并加载：

```
.opencode/skills/
├── bin2linyaps.deb.analyze           → ../../skills/bin2linyaps.deb.analyze
├── bin2linyaps.deb.collect-resources → ../../skills/bin2linyaps.deb.collect-resources
├── bin2linyaps.binary.transfer       → ../../skills/bin2linyaps.binary.transfer
├── bin2linyaps.compat-testing        → ../../skills/bin2linyaps.compat-testing
├── bin2linyaps.fix                   → ../../skills/bin2linyaps.fix
└── bin2linyaps.validate-structure    → ../../skills/bin2linyaps.validate-structure
```

> **注意**：所有子 skill 设置为 `user-invocable: false`，只能通过 agent 工作流间接使用。

### 方式二：Claude Code

```bash
mkdir -p .claude/skills
cp -r skills/bin2linyaps.deb.analyze           .claude/skills/
cp -r skills/bin2linyaps.binary.transfer       .claude/skills/
cp -r skills/bin2linyaps.deb.collect-resources .claude/skills/
cp -r skills/bin2linyaps.compat-testing        .claude/skills/
cp -r skills/bin2linyaps.fix                   .claude/skills/
cp -r skills/bin2linyaps.validate-structure    .claude/skills/
```

> Claude Code 没有内建的 `skill` 工具，Agent 会直接读取 `SKILL.md` 文件内容作为指令。

### 方式三：Cline

```bash
mkdir -p .agents/skills
cp -r skills/bin2linyaps.deb.analyze           .agents/skills/
cp -r skills/bin2linyaps.binary.transfer       .agents/skills/
cp -r skills/bin2linyaps.deb.collect-resources .agents/skills/
cp -r skills/bin2linyaps.compat-testing        .agents/skills/
cp -r skills/bin2linyaps.fix                   .agents/skills/
cp -r skills/bin2linyaps.validate-structure    .agents/skills/
```

## 使用方法

### 输入方式

#### 1. 指定包目录

```
使用 deb-linglong-packer 处理 /path/to/packages/
```

Agent 自动扫描目录下 `.deb` / `.tar.{zst,gz,xz,bz2}` / `.tgz` / `.AppImage`。

#### 2. 使用 CSV 配置文件

```csv
包名,架构,版本,下载地址
com.example.app,x86_64,1.0.0,https://example.com/app.deb
com.example.tgz,arm64,2.0.0,https://example.com/app.tar.zst
com.example.img,x86_64,1.2.3,https://example.com/App.AppImage
```

| 字段 | 必填 | 说明 |
|------|------|------|
| 包名 | 是 | 玲珑包名（ID，反向域名格式） |
| 架构 | 是 | 目标架构（x86_64 / arm64 / aarch64） |
| 版本 | 否 | 版本号（为空时从 URL 提取） |
| 下载地址 | 是 | 源包 URL 或本地路径；类型由后缀推断 |

#### 3. 直接构建

```bash
bash CI_ll_com.example.app/pak_linyaps.sh \
  --src_path=/path/to/app.deb \
  --package_id=com.example.app \
  --origin_version=1.0.0 \
  --linyaps_arch=x86_64 \
  --output_dir=./output
```

## 配置参数说明

### 必填参数（main 分组）

| 参数 | 说明 | 示例 |
|------|------|------|
| `app_name` | 应用名称 | `My Application` |
| `package_id` | 玲珑包 ID（反向域名格式） | `com.example.myapp` |
| `description` | 应用描述 | `A sample application` |

### 源包参数（main 分组，三选一）

| 参数 | 说明 |
|------|------|
| `src_url` | tar / deb 归档下载 URL 或本地路径 |
| `appimage_file` | AppImage 本地文件路径 |
| `appimage_url` | AppImage 下载 URL |

三者统一解析为 `src_path`。`src_type` 未指定时按 `src_path` 后缀推断：`*.deb` → `deb`；`*.appimage`（不区分大小写）→ `appimage`；其余 → `tar`。

### 可选参数（main 分组）

| 参数 | 说明 | 默认值 |
|------|------|--------|
| `src_type` | 源包类型 `deb`/`tar`/`appimage` | 按后缀推断 |
| `exec_command` | 显式指定 Exec 命令 | 自动提取 |
| `icon_url` | 图标下载 URL | 从源包提取 |

### 可选参数（optional 分组）

| 参数 | 说明 | 默认值 |
|------|------|--------|
| `binary_name` | 可执行文件名 | 自动检测 |
| `app_version` | 版本号 | 从文件名提取 |
| `base_id` | base 层 ID | `org.deepin.base` |
| `base_version` | base 层版本 | `25.2.2` |
| `runtime_id` | runtime 层 ID（`-` 或空值禁用） | `org.deepin.runtime.dtk` |
| `runtime_version` | runtime 层版本 | `25.2.2` |
| `linyaps_arch` | 目标架构 | `x86_64` |
| `output_dir` | 输出目录 | `./output` |
| `build_extra_args` | 追加到 `ll-builder build` | `--skip-output-check` |
| `export_type` | 导出类型 `uab`/`layer` | `uab` |
| `nested_script` | 嵌套脚本文件名（空值关闭） | `""` |

## 类型差异

| 维度 | deb | tar | appimage |
|------|-----|-----|----------|
| 解压 | `dpkg -x` | `tar -xf` | `extract_appimage.sh` |
| 目录布局 | `binary/` 平铺 | `binary/` 平铺 | `binary/lib/${app_prefix}/` 保留原始结构 |
| 入口解析 | desktop `Exec=` | desktop `Exec=` → `scan_executables.sh` | `resolve_binary_path.sh` → `AppRun` → `AppRun.wrapped` → desktop `Exec=` |
| wrapper 名 | `${binary_name}.wrapper` | `${binary_name}.wrapper` | `${app_prefix}.wrapper` |
| 源码包检测 | 无 | 有（`source_package_detected`） | 无 |

## 工作流程

### 阶段 1：输入验证与类型判定
1. 验证源包存在且格式正确
2. 验证必填参数完整性
3. 验证 package_id 格式
4. `--src_type` 未指定时按后缀推断

### 阶段 2：解压与元数据
1. 按类型解压（`dpkg -x` / `tar -xf` / `extract_appimage.sh`）
2. 元数据提取（deb 用 `deb_to_linglong.py`；appimage 用 `parse_appimage_metadata.sh`）
3. tar 源码包检测（`CMakeLists.txt` / `Makefile` / `meson.build` 等）

### 阶段 3：入口与资源
1. 入口解析（按类型分派）
2. Icon XDG 规范化（`files_res/share/icons/hicolor/...`）
3. desktop 与图标复制到 `files_res/`（只修 `Icon=`，禁改 `Exec=`）

### 阶段 4：工程生成
1. 创建 `CI_ll_<package_id>` 目录结构
2. 复制 `pak_linyaps.sh` / `linglong.yaml` / `scripts/` / `config/`
3. 注入 `ll_id`、`src_type`、`binary_name`

### 阶段 5：构建与验证
1. `validate_pak_script.sh` + `validate_linglong_yaml.py`
2. `ll-builder build` → 默认 `ll-builder export`（UAB）；layer 模式 `ll-builder export --no-develop --layer`

## 示例

### 示例 1：deb 包

```json
{
  "main": {
    "src_url": "/path/to/app_1.0.0_amd64.deb",
    "app_name": "My Application",
    "package_id": "com.example.myapp",
    "description": "A sample application"
  },
  "optional": { "app_version": "1.0.0.0" }
}
```

### 示例 2：tar 归档

```json
{
  "main": {
    "src_url": "https://example.com/app-1.0.0.tar.zst",
    "app_name": "My Application",
    "package_id": "com.example.myapp",
    "description": "A sample application",
    "src_type": "tar"
  },
  "optional": { "binary_name": "myapp" }
}
```

### 示例 3：AppImage

```json
{
  "main": {
    "appimage_url": "https://example.com/MyApp-1.2.3.AppImage",
    "app_name": "My Application",
    "package_id": "com.example.myapp",
    "description": "My awesome application"
  }
}
```

## 相关链接

- [技能定义](../skills/bin2linyaps.binary.transfer/SKILL.md)
- [技能说明](../skills/bin2linyaps.binary.transfer/README.md)
- [构建约束](../skills/bin2linyaps.constraints/SKILL.md)
- [合并实现方案](plan/bin2linyaps-binary-transfer-merge-plan.md)
- [玲珑官方文档](https://linglong.dev/)
- [ll-builder 文档](https://linglong.dev/docs/developer/ll-builder)
- [AppImage 官网](https://appimage.org/)

## 许可证

本项目采用 MIT 许可证，详见 [LICENSE](../LICENSE) 文件。
