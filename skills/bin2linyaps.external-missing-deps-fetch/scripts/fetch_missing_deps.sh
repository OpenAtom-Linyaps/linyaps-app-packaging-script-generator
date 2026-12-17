#!/bin/bash
# bin2linyaps.external-missing-deps-fetch
# 分析 missing_deps 文件或显式外部库 deb URL，补充 buildext.apt.depends 与 missing_deps_urls.conf
# 约束：
#   - 只修改 <project_dir>/templates/linglong.yaml（保留 envsubst 变量的源模板）
#   - 绝不修改 build_tmp_dir 中的任何文件（envsubst 后的瞬态副本）
#   - missing_deps.* 由 ll-builder build 在 build_tmp_dir 中生成
#   - 外部库 deb URL 只写入 <project_dir>/missing_deps_urls.conf，禁止写入 linglong.yaml
#   - linglong.yaml 的 buildext.apt.depends 只写经 apt-cache show 核验的包名
set -euo pipefail

print_usage() {
	cat <<EOF
用法: $(basename "$0") --project-dir=<project_dir> [--build-tmp-dir=<build_tmp_dir>] [--deb-url=<url>]...

分析 missing_deps 文件 / 显式外部库 deb URL，核验包名后更新 templates/linglong.yaml 的
buildext.apt.depends，并将全部 deb 下载 URL 写入 missing_deps_urls.conf（不写入 linglong.yaml）。

参数:
  --project-dir=<dir>     玲珑构建工程目录（CI_ll_xxx），必填
  --build-tmp-dir=<dir>   构建临时目录（ll-builder 执行目录），可选
                          未指定时搜索 <project_dir>/missing_deps.*
  --deb-url=<url>         外部库 deb 下载 URL（http:// 或 https://，以 .deb 结尾），可重复；
                          无需 missing_deps.* 即可执行，URL 只写入 missing_deps_urls.conf，
                          文件名解析出的包名经 apt-cache show 核验后才写入 buildext.apt.depends
EOF
}

log_info() { echo "[INFO]  $*" >&2; }
log_warn() { echo "[WARN]  $*" >&2; }
log_error() { echo "[ERROR] $*" >&2; }

cleanup() { rm -rf "$TEMP_DIR"; }
TEMP_DIR=$(mktemp -d)
trap cleanup EXIT

PROJECT_DIR=""
BUILD_TMP_DIR=""
EXPLICIT_URL_LIST="${TEMP_DIR}/explicit_urls.txt"
: >"$EXPLICIT_URL_LIST"

while [[ $# -gt 0 ]]; do
	case "$1" in
	--project-dir=*)
		PROJECT_DIR="${1#*=}"
		shift
		;;
	--build-tmp-dir=*)
		BUILD_TMP_DIR="${1#*=}"
		shift
		;;
	--deb-url=*)
		url="${1#*=}"
		if [[ ! "$url" =~ ^https?://.+\.deb$ ]]; then
			log_error "非法 deb URL（须为 http(s):// 开头且以 .deb 结尾）: $url"
			exit 1
		fi
		printf '%s\n' "$url" >>"$EXPLICIT_URL_LIST"
		shift
		;;
	--help | -h)
		print_usage
		exit 0
		;;
	*)
		log_error "未知参数: $1"
		print_usage
		exit 1
		;;
	esac
done

if [ -z "$PROJECT_DIR" ]; then
	log_error "缺少 --project-dir 参数"
	print_usage
	exit 1
fi
if [ ! -d "$PROJECT_DIR" ]; then
	log_error "项目目录不存在: $PROJECT_DIR"
	exit 1
fi
PROJECT_DIR="$(cd "$PROJECT_DIR" && pwd)"

if [ -n "$BUILD_TMP_DIR" ]; then
	if [ ! -d "$BUILD_TMP_DIR" ]; then
		log_warn "构建临时目录不存在: $BUILD_TMP_DIR，将仅搜索项目目录"
		BUILD_TMP_DIR=""
	else
		BUILD_TMP_DIR="$(cd "$BUILD_TMP_DIR" && pwd)"
	fi
fi

log_info "项目目录:       $PROJECT_DIR"
log_info "构建临时目录:    ${BUILD_TMP_DIR:-未指定}"

SO_LIST="${TEMP_DIR}/so_list.txt"
PKG_LIST="${TEMP_DIR}/pkg_list.txt"
VERIFIED_PKG_LIST="${TEMP_DIR}/verified_pkg_list.txt"
URL_FILE="${TEMP_DIR}/urls.txt"
MISSING_DEPS_FILE=""
: >"$SO_LIST"
: >"$PKG_LIST"
: >"$VERIFIED_PKG_LIST"
: >"$URL_FILE"

# 优先 build_tmp_dir（ll-builder 的产物）
if [ -n "$BUILD_TMP_DIR" ]; then
	if [ -f "${BUILD_TMP_DIR}/missing_deps.json" ]; then
		MISSING_DEPS_FILE="${BUILD_TMP_DIR}/missing_deps.json"
	elif [ -f "${BUILD_TMP_DIR}/missing_deps.csv" ]; then
		MISSING_DEPS_FILE="${BUILD_TMP_DIR}/missing_deps.csv"
	fi
fi

# 回退 project_dir
if [ -z "$MISSING_DEPS_FILE" ]; then
	if [ -f "${PROJECT_DIR}/missing_deps.json" ]; then
		MISSING_DEPS_FILE="${PROJECT_DIR}/missing_deps.json"
	elif [ -f "${PROJECT_DIR}/missing_deps.csv" ]; then
		MISSING_DEPS_FILE="${PROJECT_DIR}/missing_deps.csv"
	fi
fi

SO_COUNT=0
if [ -n "$MISSING_DEPS_FILE" ]; then
	log_info "读取缺失依赖报告: $MISSING_DEPS_FILE"
	case "$MISSING_DEPS_FILE" in
	*.json) jq -r '.[].dependency' "$MISSING_DEPS_FILE" 2>/dev/null | sort -u >"$SO_LIST" ;;
	*.csv) awk -F',' 'NR>1{print $1}' "$MISSING_DEPS_FILE" 2>/dev/null | sort -u >"$SO_LIST" ;;
	esac
	SO_COUNT=$(wc -l <"$SO_LIST")
	log_info "提取到 $SO_COUNT 个唯一的 .so 依赖"
else
	log_info "未找到 missing_deps 文件"
fi

EXPLICIT_URL_COUNT=0
if [ -f "$EXPLICIT_URL_LIST" ]; then
	EXPLICIT_URL_COUNT=$(grep -c . "$EXPLICIT_URL_LIST" 2>/dev/null || true)
fi

if [ "$SO_COUNT" -eq 0 ] && [ "$EXPLICIT_URL_COUNT" -eq 0 ]; then
	log_info "没有 missing_deps 文件且未提供 --deb-url，无需处理"
	exit 0
fi

# ==== missing_deps 链路：apt-file 反查包名 ====
PKG_COUNT=0
if [ -n "$MISSING_DEPS_FILE" ] && [ "$SO_COUNT" -gt 0 ]; then
	log_info "开始通过 apt-file 搜索包名..."
	search_package() {
		local so_name="$1"
		local result
		result=$(apt-file search -x "/${so_name}$" 2>/dev/null | cut -d: -f1 | sort -u || true)
		[ -n "$result" ] && echo "$result" || log_warn "未找到提供 $so_name 的包"
	}
	export -f search_package log_warn
	cat "$SO_LIST" | xargs -P "$(nproc)" -I{} bash -c 'search_package "$@"' _ {} | sort -u >"$PKG_LIST" || true
	PKG_COUNT=$(wc -l <"$PKG_LIST")
	[ "$PKG_COUNT" -eq 0 ] && log_info "没有搜索到任何包名"
fi

# ==== 写入门禁：存在性校验主防线 ====
# apt-file 可能命中 Contents 索引中存在、但当前 apt 仓库中不存在/无法下载的包名。
# 逐包独立通过 apt-cache show 核验（以 stdout 出现 "Package:" 为准，不依赖 rc/本地化文案）；
# 不存在的包一律剔除，不允许写入 buildext.apt.depends。
if [ "$PKG_COUNT" -gt 0 ]; then
	log_info "开始逐包核验 apt 仓库存在性（${PKG_COUNT} 个包）..."
	TOTAL_PKGS_SAVED=$PKG_COUNT
	while IFS= read -r pkg; do
		[ -z "$pkg" ] && continue
		if apt-cache show "${pkg%% *}" 2>/dev/null | grep -q '^Package:'; then
			echo "$pkg" >>"$VERIFIED_PKG_LIST"
		else
			log_warn "包 $pkg 在当前 apt 仓库中不存在，已剔除"
		fi
	done <"$PKG_LIST"
	KEPT_COUNT=$(wc -l <"$VERIFIED_PKG_LIST")
	log_info "核验后保留 $KEPT_COUNT 个可用包（剔除 $((TOTAL_PKGS_SAVED - KEPT_COUNT)) 个）"
fi

# ==== 显式外部库 deb URL：URL 必入 conf，包名核验后写入 depends ====
if [ "$EXPLICIT_URL_COUNT" -gt 0 ]; then
	log_info "处理显式外部库 deb URL（${EXPLICIT_URL_COUNT} 个）..."
	while IFS= read -r url; do
		[ -z "$url" ] && continue
		# URL 无条件进入最终下载列表（只写入 missing_deps_urls.conf）
		printf '%s\n' "$url" >>"$URL_FILE"
		# 从解码后的文件名提取包名：<pkg>_<ver>_<arch>.deb
		url_basename="${url##*/}"
		decoded_name=$(python3 -c 'import sys, urllib.parse; print(urllib.parse.unquote(sys.argv[1]))' "$url_basename")
		if [[ "$decoded_name" =~ ^([^_]+)_.*\.deb$ ]]; then
			pkg="${BASH_REMATCH[1]}"
			if apt-cache show "$pkg" 2>/dev/null | grep -q '^Package:'; then
				echo "$pkg" >>"$VERIFIED_PKG_LIST"
				log_info "显式 URL 对应包 $pkg 核验通过，将写入 buildext.apt.depends"
			else
				log_warn "显式 URL 对应包 $pkg 在当前 apt 仓库中不存在，仅保留 URL 到 missing_deps_urls.conf，不写入 depends"
			fi
		else
			log_warn "无法从文件名解析包名: $decoded_name，仅保留 URL 到 missing_deps_urls.conf"
		fi
	done <"$EXPLICIT_URL_LIST"
fi

sort -u "$VERIFIED_PKG_LIST" -o "$VERIFIED_PKG_LIST"
PKG_LIST="$VERIFIED_PKG_LIST"
PKG_COUNT=$(wc -l <"$PKG_LIST")

# ==== 只修改 templates/linglong.yaml（源模板），不碰 build_tmp 中的副本 ====
YAML_FILE="${PROJECT_DIR}/templates/linglong.yaml"
HAS_NEW_PKGS=0
if [ "$PKG_COUNT" -gt 0 ]; then
	if [ ! -f "$YAML_FILE" ]; then
		log_error "未找到 templates/linglong.yaml（模板文件）: $YAML_FILE"
		log_error "目标必须是 templates/linglong.yaml（含 \${ll_version} 等 envsubst 变量）"
		exit 1
	fi
	log_info "更新模板文件: $YAML_FILE"

	if ! python3 -c "
import sys
from ruamel.yaml import YAML
ry = YAML()
ry.preserve_quotes = True
ry.width = 4096

with open('${YAML_FILE}') as f:
    data = ry.load(f)

existing = set()
for dep in data.get('buildext', {}).get('apt', {}).get('depends', []) or []:
    if dep: existing.add(dep)

new_pkgs = []
with open('${PKG_LIST}') as f:
    for line in f:
        line = line.strip()
        if line and line not in existing:
            new_pkgs.append(line)
            existing.add(line)

if not new_pkgs:
    print('NO_NEW_PKGS')
    sys.exit(0)

data.setdefault('buildext', {}).setdefault('apt', {}).setdefault('depends', [])
data['buildext']['apt']['depends'].extend(new_pkgs)

with open('${YAML_FILE}', 'w') as f:
    ry.dump(data, f)

print('\n'.join(new_pkgs))
" >"${TEMP_DIR}/update_result.txt" 2>"${TEMP_DIR}/update_error.txt"; then
		log_error "更新 templates/linglong.yaml 失败:"
		cat "${TEMP_DIR}/update_error.txt" >&2
		exit 1
	fi

	UPDATE_RESULT=$(cat "${TEMP_DIR}/update_result.txt")
	if [ "$UPDATE_RESULT" = "NO_NEW_PKGS" ]; then
		log_info "所有包名已存在于 depends 中，无需更新"
	elif [ -z "$UPDATE_RESULT" ]; then
		HAS_NEW_PKGS=0
	else
		HAS_NEW_PKGS=$(echo "$UPDATE_RESULT" | wc -l)
		log_info "新增 $HAS_NEW_PKGS 个包到 buildext.apt.depends:"
		echo "$UPDATE_RESULT" | while IFS= read -r pkg; do log_info "  + $pkg"; done
		echo "$UPDATE_RESULT" >"${TEMP_DIR}/new_pkgs_for_url.txt"
	fi
else
	log_info "没有可写入 buildext.apt.depends 的核验包名，跳过 YAML 更新"
fi

# ==== 合并既有 conf URL + 新包 apt URL + 显式 URL ====
CONF_FILE="${PROJECT_DIR}/missing_deps_urls.conf"
CONF_URL_LIST="${TEMP_DIR}/conf_urls.txt"
APT_URL_LIST="${TEMP_DIR}/apt_urls.txt"
: >"$CONF_URL_LIST"
: >"$APT_URL_LIST"

# 既有 conf 中的 URL（保留，重跑不丢失人工/历史条目）
if [ -f "$CONF_FILE" ]; then
	bash -c '
set +u
source "$1" >/dev/null 2>&1 || true
if [ -n "${MISSING_DEPS_URLS+x}" ]; then
  for u in "${MISSING_DEPS_URLS[@]}"; do
    [ -n "$u" ] && printf "%s\n" "$u"
  done
fi
' _ "$CONF_FILE" >"$CONF_URL_LIST" || true
fi

# 本次新增 depends 包对应的 apt 下载 URL
if [ "${HAS_NEW_PKGS:-0}" -ne 0 ] && [ -f "${TEMP_DIR}/new_pkgs_for_url.txt" ]; then
	log_info "获取新包的下载 URL..."
	while IFS= read -r pkg; do
		[ -z "$pkg" ] && continue
		url=$(apt-get download --print-uris "$pkg" 2>/dev/null | awk -F"'" '{print $2}' || true)
		[ -n "$url" ] && echo "$url" >>"$APT_URL_LIST" || log_warn "无法获取 $pkg 的下载 URL"
	done <"${TEMP_DIR}/new_pkgs_for_url.txt"
fi

# 最终 URL = 既有 conf ∪ apt 新包 URL ∪ 显式 --deb-url，按字符串去重排序
cat "$CONF_URL_LIST" "$APT_URL_LIST" "$EXPLICIT_URL_LIST" | sed '/^$/d' | sort -u >"$URL_FILE"
URL_COUNT=$(grep -c . "$URL_FILE" 2>/dev/null || true)
new_url_count=$(cat "$APT_URL_LIST" "$EXPLICIT_URL_LIST" | sed '/^$/d' | sort -u | grep -c . || true)

# ==== 生成/重写 missing_deps_urls.conf（到 project_dir 根目录）====
if [ "$URL_COUNT" -gt 0 ]; then
	log_info "生成 missing_deps_urls.conf..."
	{
		echo "# 由 bin2linyaps.external-missing-deps-fetch 自动生成"
		echo "# 位于 $(basename "$PROJECT_DIR")/，与 pak_linyaps.sh 同级"
		echo "# 可人工编辑：增删改 URL 行后重新运行 download_missing_deps.sh 即可"
		echo "MISSING_DEPS_URLS=("
		awk '{print "  \"" $0 "\""}' "$URL_FILE"
		echo ")"
	} >"$CONF_FILE"
	log_info "生成: $CONF_FILE"
fi

# download_missing_deps.sh 已改为静态脚本，不再由 fetch_missing_deps.sh 生成
# 静态版本位于 scripts/download_missing_deps.sh，由项目初始化时 cp 到项目 scripts/ 目录

# ==== 输出摘要 ====
echo ""
echo "========================================"
echo "外部缺失依赖获取报告"
echo "========================================"
echo "项目目录:        $PROJECT_DIR"
echo "缺失依赖来源:    ${MISSING_DEPS_FILE:-无}"
echo "缺失 so 数量:    $SO_COUNT"
echo "搜索到包名数:    $PKG_COUNT"
echo "新增到 depends:  ${HAS_NEW_PKGS:-0}"
echo "获取/补充 URL 数: $new_url_count"
echo "conf URL 总数:   $URL_COUNT"
echo ""
echo "生成/更新文件（均在项目目录内）:"
[ "$HAS_NEW_PKGS" -ne 0 ] && echo "  更新: $YAML_FILE              <- 保留 envsubst 变量的源模板（仅包名，无 URL）"
[ -f "$CONF_FILE" ] && echo "  生成: $CONF_FILE              <- 全部 deb URL 的唯一落盘位置"
echo "注意: 下载解压脚本由静态 scripts/download_missing_deps.sh 提供（项目初始化时已复制）"
echo "注意: 只修改了 templates/linglong.yaml（源模板），未修改 build_tmp_dir 中的任何文件"
echo "========================================"
