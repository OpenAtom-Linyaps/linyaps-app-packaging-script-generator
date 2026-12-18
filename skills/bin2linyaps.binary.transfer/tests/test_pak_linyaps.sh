#!/bin/bash
#==============================================================================
# 测试脚本: pak_linyaps.sh 功能测试（deb / tar / appimage 三类型）
# 功能: 验证 pak_linyaps.sh 模板中的核心函数与 --src_type 分派
#==============================================================================

# 不使用 set -e，因为测试用例的失败不应该立即退出整个脚本

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

TESTS_RUN=0
TESTS_PASSED=0
TESTS_FAILED=0

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
TEMPLATE_FILE="${PROJECT_ROOT}/templates/pak_linyaps.sh"

TEST_TMP_DIR=""
TEST_DESKTOP_DIR=""

log_info() { echo -e "${YELLOW}[INFO]${NC} $1"; }
log_success() { echo -e "${GREEN}[PASS]${NC} $1"; }
log_error() { echo -e "${RED}[FAIL]${NC} $1"; }

pass() {
	log_success "$1"
	TESTS_PASSED=$((TESTS_PASSED + 1))
	TESTS_RUN=$((TESTS_RUN + 1))
}

fail() {
	log_error "$1"
	[ -n "${2:-}" ] && echo "  Expected: $2"
	[ -n "${3:-}" ] && echo "  Actual:   $3"
	TESTS_FAILED=$((TESTS_FAILED + 1))
	TESTS_RUN=$((TESTS_RUN + 1))
}

# 在干净子 shell 中加载模板（BASH_SOURCE 守卫保证不执行 main），关闭 xtrace
load_template() {
	# shellcheck disable=SC1090
	source "${TEMPLATE_FILE}"
	set +x
}

setup() {
	log_info "创建测试环境..."
	TEST_TMP_DIR=$(mktemp -d)
	TEST_DESKTOP_DIR="${TEST_TMP_DIR}/share/applications"
	mkdir -p "${TEST_DESKTOP_DIR}"
}

teardown() {
	log_info "清理测试环境..."
	rm -rf "${TEST_TMP_DIR}"
}

#------------------------------------------------------------------------------
# validate_version_format
#------------------------------------------------------------------------------
test_validate_version_format() {
	log_info "测试 validate_version_format 函数..."

	local test_cases=(
		"1.2.3.4:0"
		"10.20.30.40:0"
		"1.2.3:1"
		"1.2.3.4.5:1"
		"abc:1"
		"1.2.3.a:1"
		":1"
	)

	local case version expected actual
	for case in "${test_cases[@]}"; do
		version="${case%:*}"
		expected="${case##*:}"
		actual=$(bash -c 'source "'"${TEMPLATE_FILE}"'" 2>/dev/null; set +x; validate_version_format "'"${version}"'"; echo $?')
		if [[ "$expected" == "$actual" ]]; then
			pass "validate_version_format '${version}' -> $actual"
		else
			fail "validate_version_format '${version}'" "$expected" "$actual"
		fi
	done
}

#------------------------------------------------------------------------------
# extract_binary_name_from_desktop（多目录变参）
#------------------------------------------------------------------------------
test_extract_binary_name_from_desktop() {
	log_info "测试 extract_binary_name_from_desktop 函数..."

	cat >"${TEST_DESKTOP_DIR}/test1.desktop" <<'EOF'
[Desktop Entry]
Name=TestApp
Exec=/usr/lib/testapp/testapp --args
Icon=/usr/share/icons/testapp.png
EOF

	cat >"${TEST_DESKTOP_DIR}/test2.desktop" <<'EOF'
[Desktop Entry]
Name=TestApp2
Exec=/usr/bin/testapp2
Icon=/usr/share/icons/testapp2.png
EOF

	local result
	result=$(bash -c 'source "'"${TEMPLATE_FILE}"'" 2>/dev/null; set +x; extract_binary_name_from_desktop "'"${TEST_DESKTOP_DIR}"'"')

	if [[ "$result" == "testapp" ]] || [[ "$result" == "testapp2" ]]; then
		pass "extract_binary_name_from_desktop 提取到: $result"
	else
		fail "extract_binary_name_from_desktop" "testapp 或 testapp2" "$result"
	fi
}

test_extract_binary_name_from_desktop_not_exist() {
	log_info "测试 extract_binary_name_from_desktop 目录不存在情况..."

	local result
	result=$(bash -c 'source "'"${TEMPLATE_FILE}"'" 2>/dev/null; set +x; extract_binary_name_from_desktop "/nonexistent/path"')
	if [[ "$result" == "" ]]; then
		pass "不存在的目录返回空字符串"
	else
		fail "不存在的目录应返回空" "" "$result"
	fi
}

test_extract_binary_name_from_desktop_multi_dir() {
	log_info "测试 extract_binary_name_from_desktop 多目录变参..."

	local second_dir="${TEST_TMP_DIR}/files_res/share/applications"
	mkdir -p "${second_dir}"
	cat >"${second_dir}/only.desktop" <<'EOF'
[Desktop Entry]
Exec=only-binary --flag
EOF

	local result
	result=$(bash -c 'source "'"${TEMPLATE_FILE}"'" 2>/dev/null; set +x; extract_binary_name_from_desktop "/nonexistent" "'"${second_dir}"'"')
	if [[ "$result" == "only-binary" ]]; then
		pass "多目录搜索命中第二目录: $result"
	else
		fail "多目录搜索" "only-binary" "$result"
	fi
}

#------------------------------------------------------------------------------
# generate_version_from_origin
#------------------------------------------------------------------------------
test_generate_version_from_origin() {
	log_info "测试 generate_version_from_origin 函数..."

	local test_cases=(
		"1.2.3.4:1.2.3.4"
		"1.2.3~rc1:1.2.3.1"
		"1.2.3:1.2.3.0"
	)

	local case input expected result
	for case in "${test_cases[@]}"; do
		input="${case%:*}"
		expected="${case##*:}"
		result=$(bash -c 'source "'"${TEMPLATE_FILE}"'" 2>/dev/null; set +x; generate_version_from_origin "'"${input}"'"')
		if [[ "$expected" == "$result" ]]; then
			pass "generate_version_from_origin '${input}' -> $result"
		else
			fail "generate_version_from_origin '${input}'" "$expected" "$result"
		fi
	done
}

#------------------------------------------------------------------------------
# init_global_data 参数解析与架构映射
#------------------------------------------------------------------------------
test_init_global_data_args_parsing() {
	log_info "测试 init_global_data 命令行参数解析（deb）..."

	local output
	output=$(bash -c '
        source "'"${TEMPLATE_FILE}"'" 2>/dev/null; set +x
        init_global_data --linyaps_arch=x86_64 --origin_version=1.2.3 \
          --ll_version=1.2.3.4 --src_path=/tmp/test.deb --output_dir=/tmp/out \
          --src_type=deb
        echo "linyaps_arch=${linyaps_arch}"
        echo "binary_arch=${binary_arch}"
        echo "srcType=${srcType}"
        rm -rf "${build_tmp_dir}"
    ' 2>&1)

	if echo "$output" | grep -q "linyaps_arch=x86_64"; then
		pass "init_global_data 解析 --linyaps_arch=x86_64"
	else
		fail "init_global_data 解析 --linyaps_arch"
	fi
	if echo "$output" | grep -q "binary_arch=amd64"; then
		pass "x86_64 转换为 amd64"
	else
		fail "x86_64 -> amd64 转换"
	fi
	if echo "$output" | grep -q "srcType=deb"; then
		pass "srcType 反映 --src_type=deb"
	else
		fail "srcType 应为 deb"
	fi
}

test_init_global_data_arm64() {
	log_info "测试 init_global_data ARM64 架构转换..."

	local output
	output=$(bash -c '
        source "'"${TEMPLATE_FILE}"'" 2>/dev/null; set +x
        init_global_data --linyaps_arch=arm64 --src_path=/tmp/x.tar.gz
        echo "binary_arch=${binary_arch}"
        rm -rf "${build_tmp_dir}"
    ' 2>&1)
	if echo "$output" | grep -q "binary_arch=arm64"; then
		pass "arm64 架构转换正确"
	else
		fail "arm64 架构转换"
	fi
}

test_init_global_data_aarch64() {
	log_info "测试 init_global_data aarch64 架构转换..."

	local output
	output=$(bash -c '
        source "'"${TEMPLATE_FILE}"'" 2>/dev/null; set +x
        init_global_data --linyaps_arch=aarch64 --src_path=/tmp/x.tar.gz
        echo "binary_arch=${binary_arch}"
        rm -rf "${build_tmp_dir}"
    ' 2>&1)
	if echo "$output" | grep -q "binary_arch=arm64"; then
		pass "aarch64 架构转换正确"
	else
		fail "aarch64 架构转换"
	fi
}

test_init_global_data_unsupported_arch() {
	log_info "测试 init_global_data 不支持架构..."

	if bash -c '
        source "'"${TEMPLATE_FILE}"'" 2>/dev/null; set +x
        init_global_data --linyaps_arch=s390x --src_path=/tmp/x.tar.gz
    ' 2>&1 | grep -q "Unsupported architecture"; then
		pass "不支持的架构应报错"
	else
		fail "不支持的架构未报错"
	fi
}

#------------------------------------------------------------------------------
# src_type 推断与校验
#------------------------------------------------------------------------------
test_src_type_dispatch() {
	log_info "测试 src_type 后缀推断..."

	local case path expected actual
	local test_cases=(
		"/tmp/x.deb:deb"
		"/tmp/x.AppImage:appimage"
		"/tmp/x.appimage:appimage"
		"/tmp/x.tar.zst:tar"
		"/tmp/x.tgz:tar"
	)
	for case in "${test_cases[@]}"; do
		path="${case%:*}"
		expected="${case##*:}"
		actual=$(bash -c '
            source "'"${TEMPLATE_FILE}"'" 2>/dev/null; set +x
            init_global_data --src_path="'"${path}"'" --output_dir=/tmp/out --linyaps_arch=x86_64 >/dev/null 2>&1
            echo "${srcType}"
            rm -rf "${build_tmp_dir}"
        ' 2>/dev/null)
		if [[ "$actual" == "$expected" ]]; then
			pass "后缀推断 ${path} -> ${actual}"
		else
			fail "后缀推断 ${path}" "$expected" "$actual"
		fi
	done

	# 非法显式值
	local out
	out=$(bash -c '
        source "'"${TEMPLATE_FILE}"'" 2>/dev/null; set +x
        init_global_data --src_type=rpm --src_path=/tmp/x.tar.gz --output_dir=/tmp/out
    ' 2>&1)
	if echo "$out" | grep -q "不支援的 --src_type"; then
		pass "非法 --src_type 报错"
	else
		fail "非法 --src_type 未报错"
	fi
}

test_wrapper_name() {
	log_info "测试 wrapper_name 命名规则..."

	local appimage_name deb_name
	appimage_name=$(bash -c '
        source "'"${TEMPLATE_FILE}"'" 2>/dev/null; set +x
        src_type=appimage; app_prefix=com.a.b; binary_name=demo
        wrapper_name
    ')
	deb_name=$(bash -c '
        source "'"${TEMPLATE_FILE}"'" 2>/dev/null; set +x
        src_type=deb; app_prefix=com.a.b; binary_name=demo
        wrapper_name
    ')

	if [[ "${appimage_name}" == "com.a.b.wrapper" ]]; then
		pass "appimage wrapper 名 = ${appimage_name}"
	else
		fail "appimage wrapper 名" "com.a.b.wrapper" "${appimage_name}"
	fi
	if [[ "${deb_name}" == "demo.wrapper" ]]; then
		pass "deb wrapper 名 = ${deb_name}"
	else
		fail "deb wrapper 名" "demo.wrapper" "${deb_name}"
	fi
}

test_create_wrapper_creates_missing_bin() {
	log_info "测试 create_wrapper 在缺少 bin/ 时自动创建目录..."

	local bdir="${TEST_TMP_DIR}/no-bin-binary"
	mkdir -p "${bdir}/app"
	printf '#!/bin/sh\necho demo\n' >"${bdir}/app/demo"
	chmod +x "${bdir}/app/demo"

	local output rc wrapper_path
	output=$(bash -c '
        source "'"${TEMPLATE_FILE}"'" 2>/dev/null; set +x
        src_type=deb; binary_name=demo; exec_rel=app/demo; nested_script=""
        binary_dir="'"${bdir}"'"
        create_wrapper
        rc=$?
        echo "rc=${rc}"
        echo "exec_target=${exec_target}"
    ' 2>&1)
	wrapper_path="${bdir}/bin/demo.wrapper"

	if echo "$output" | grep -q '^rc=0$' && echo "$output" | grep -q '^exec_target=demo.wrapper$'; then
		pass "create_wrapper 缺少 bin/ 时成功: rc=0, exec_target=demo.wrapper"
	else
		fail "create_wrapper 缺少 bin/ 时成功" "rc=0, exec_target=demo.wrapper" "$output"
	fi
	if [ -f "${wrapper_path}" ] && [ -x "${wrapper_path}" ] && grep -q '\.\./app/demo' "${wrapper_path}"; then
		pass "wrapper 存在且可执行，exec 指向 ../app/demo"
	else
		fail "wrapper 存在且可执行" "${wrapper_path} 可执行且含 ../app/demo" "$([ -f "${wrapper_path}" ] && cat "${wrapper_path}" || echo missing)"
	fi
}

test_create_wrapper_fails_when_bin_unavailable() {
	log_info "测试 create_wrapper 在无法创建 bin/ 时失败且不设置 exec_target..."

	local bdir="${TEST_TMP_DIR}/bad-bin-binary"
	mkdir -p "${bdir}"
	: >"${bdir}/bin"

	local output
	output=$(bash -c '
        source "'"${TEMPLATE_FILE}"'" 2>/dev/null; set +x
        src_type=deb; binary_name=demo; exec_rel=app/demo; nested_script=""
        binary_dir="'"${bdir}"'"
        create_wrapper
        rc=$?
        echo "rc=${rc}"
        echo "exec_target=${exec_target}"
    ' 2>&1)

	if ! echo "$output" | grep -q '^rc=0$' && echo "$output" | grep -q '^exec_target=$'; then
		pass "bin 被占用时 create_wrapper 返回非 0 且不设置 exec_target"
	else
		fail "bin 被占用时 create_wrapper 失败" "rc 非 0 且 exec_target 为空" "$output"
	fi
	if echo "$output" | grep -q '无法创建 wrapper 目录'; then
		pass "stderr 含 无法创建 wrapper 目录"
	else
		fail "stderr 含 无法创建 wrapper 目录" "无法创建 wrapper 目录" "$output"
	fi
}

#------------------------------------------------------------------------------
# resolve_appimage_entry 入口优先级
#------------------------------------------------------------------------------
prepare_squashfs() {
	local root="$1"
	mkdir -p "${root}/usr/bin"
	printf '#!/bin/sh\necho hi\n' >"${root}/usr/bin/demo"
	chmod +x "${root}/usr/bin/demo"
	printf '[Desktop Entry]\nType=Application\nName=Demo\nExec=demo\n' >"${root}/demo.desktop"
}

test_resolve_entry_target_appimage() {
	log_info "测试 resolve_appimage_entry 入口优先级（binary_name 唯一命中）..."

	local sq="${TEST_TMP_DIR}/sq"
	prepare_squashfs "${sq}/squashfs-root"

	local output
	output=$(bash -c '
        source "'"${TEMPLATE_FILE}"'" 2>/dev/null; set +x
        src_type=appimage; package_id=com.example.app; binary_name=demo
        app_prefix=com.example.app
        binary_tmp_dir="'"${sq}"'"; binary_dir="'"${sq}"'/squashfs-root"
        project_root="'"${PROJECT_ROOT}"'"
        resolve_appimage_entry >/dev/null 2>&1
        echo "wrapper_target=${wrapper_target}"
        echo "exec_rel=${exec_rel}"
        echo "wrapper=$(wrapper_name)"
    ')
	if echo "$output" | grep -q "wrapper_target=usr/bin/demo"; then
		pass "binary_name 唯一命中 -> usr/bin/demo"
	else
		fail "binary_name 定位" "wrapper_target=usr/bin/demo" "$output"
	fi
	if echo "$output" | grep -q "exec_rel=lib/com.example.app/usr/bin/demo"; then
		pass "exec_rel 拼接 lib/\${app_prefix}/"
	else
		fail "exec_rel 拼接" "lib/com.example.app/usr/bin/demo" "$output"
	fi
}

test_resolve_entry_target_appimage_apprun() {
	log_info "测试 resolve_appimage_entry AppRun 回退..."

	local sq="${TEST_TMP_DIR}/sq2"
	mkdir -p "${sq}/squashfs-root"
	printf '#!/bin/sh\necho apprun\n' >"${sq}/squashfs-root/AppRun"
	chmod +x "${sq}/squashfs-root/AppRun"

	# 模拟已安装到 binary/lib/<prefix>/
	local bdir="${TEST_TMP_DIR}/binary"
	mkdir -p "${bdir}/lib/com.example.app"
	cp -f "${sq}/squashfs-root/AppRun" "${bdir}/lib/com.example.app/AppRun"

	local output
	output=$(bash -c '
        source "'"${TEMPLATE_FILE}"'" 2>/dev/null; set +x
        src_type=appimage; package_id=com.example.app; binary_name=""
        app_prefix=com.example.app
        binary_tmp_dir="'"${sq}"'"; binary_dir="'"${bdir}"'"
        project_root="'"${PROJECT_ROOT}"'"
        resolve_appimage_entry >/dev/null 2>&1
        echo "wrapper_target=${wrapper_target}"
    ')
	if echo "$output" | grep -q "wrapper_target=AppRun"; then
		pass "AppRun 回退命中"
	else
		fail "AppRun 回退" "wrapper_target=AppRun" "$output"
	fi
}

#------------------------------------------------------------------------------
# export_type 解析与 build_and_export 导出（uab 默認 | layer）
#------------------------------------------------------------------------------
test_export_type_default_and_parse() {
	log_info "测试 export_type 默认值与参数解析..."

	local def layer_out zip_out zip_rc
	def=$(bash -c '
        source "'"${TEMPLATE_FILE}"'" 2>/dev/null; set +x
        init_global_data --src_path=/tmp/x.deb --output_dir=/tmp/out --linyaps_arch=x86_64
        echo "RESULT:${export_type}"
        rm -rf "${build_tmp_dir}"
    ' 2>/dev/null)
	if echo "$def" | grep -q "^RESULT:uab$"; then
		pass "export_type 默认 uab"
	else
		fail "export_type 默认值" "uab" "$def"
	fi

	layer_out=$(bash -c '
        source "'"${TEMPLATE_FILE}"'" 2>/dev/null; set +x
        init_global_data --src_path=/tmp/x.deb --output_dir=/tmp/out --linyaps_arch=x86_64 --export_type=layer
        echo "RESULT:${export_type}"
        rm -rf "${build_tmp_dir}"
    ' 2>/dev/null)
	if echo "$layer_out" | grep -q "^RESULT:layer$"; then
		pass "--export_type=layer 解析正确"
	else
		fail "--export_type=layer 解析" "layer" "$layer_out"
	fi
	zip_out=$(bash -c '
        source "'"${TEMPLATE_FILE}"'" 2>/dev/null; set +x
        init_global_data --src_path=/tmp/x.deb --output_dir=/tmp/out --linyaps_arch=x86_64 --export_type=zip
    ' 2>&1)
	zip_rc=$?
	if [[ $zip_rc -ne 0 ]] && echo "$zip_out" | grep -q "不支援的 --export_type"; then
		pass "非法 --export_type 报错"
	else
		fail "非法 --export_type 未报错" "exit!=0 且含 不支援的 --export_type" "rc=${zip_rc} out=${zip_out}"
	fi
}

test_build_and_export_uab() {
	log_info "测试 build_and_export 默认 UAB 导出..."

	local out
	out=$(bash -c '
        source "'"${TEMPLATE_FILE}"'" 2>/dev/null; set +x
        tmp=$(mktemp -d)
        build_tmp_dir="$tmp/build"; output_dir="$tmp/out"
        mkdir -p "$build_tmp_dir" "$output_dir"
        ll_id=com.example.app; ll_version=1.0.0.0; linyaps_arch=x86_64
        export_type=uab; build_extra_args="--skip-output-check --offline"
        log="$tmp/calls.log"
        ll-builder() {
            echo "$*" >> "$log"
            if [[ "$1" == "export" ]]; then
                : > "$build_tmp_dir/com.example.app_1.0.0.0_x86_64_main.uab"
                : > "$build_tmp_dir/other.app_1.0.0.0_x86_64_main.uab"
                : > "$build_tmp_dir/com.example.app_9.9.9.9_x86_64_main.uab"
                : > "$build_tmp_dir/com.example.app_1.0.0.0_arm64_main.uab"
            fi
        }
        build_and_export
        echo "CALLS:"; cat "$log"
        echo "OUT:$(ls "$output_dir")"
        echo "REMAIN:$(ls "$build_tmp_dir" | tr "\n" ",")"
        rm -rf "$tmp"
    ' 2>&1)

	if echo "$out" | grep -q "^build --skip-output-check --offline$"; then
		pass "UAB 构建保留 --skip-output-check 与其他参数"
	else
		fail "UAB 构建参数不正确" "build --skip-output-check --offline" "$out"
	fi
	if echo "$out" | grep -q "^export$"; then
		pass "UAB 导出命令为 ll-builder export（无 --layer/--no-develop）"
	else
		fail "UAB 导出参数不正确" "export" "$out"
	fi
	if echo "$out" | grep -q "OUT:com.example.app_1.0.0.0_x86_64_main.uab"; then
		pass "UAB 精确匹配产物移动到 output_dir"
	else
		fail "UAB 产物未移动到 output_dir" "com.example.app_1.0.0.0_x86_64_main.uab" "$out"
	fi
	if echo "$out" | grep -q "REMAIN:.*other.app_1.0.0.0_x86_64_main.uab" &&
		echo "$out" | grep -q "REMAIN:.*com.example.app_9.9.9.9_x86_64_main.uab" &&
		echo "$out" | grep -q "REMAIN:.*com.example.app_1.0.0.0_arm64_main.uab"; then
		pass "非匹配诱饵产物保留在 build_tmp_dir"
	else
		fail "诱饵产物被误移" "三个诱饵留在 build_tmp_dir" "$out"
	fi
}

test_build_and_export_uab_requires_full_match() {
	log_info "测试 UAB 产物缺少完整匹配段时报错..."

	local out rc
	out=$(bash -c '
        source "'"${TEMPLATE_FILE}"'" 2>/dev/null; set +x
        tmp=$(mktemp -d)
        build_tmp_dir="$tmp/build"; output_dir="$tmp/out"
        mkdir -p "$build_tmp_dir" "$output_dir"
        ll_id=com.example.app; ll_version=1.0.0.0; linyaps_arch=x86_64
        export_type=uab; build_extra_args=""
        ll-builder() {
            if [[ "$1" == "export" ]]; then
                : > "$build_tmp_dir/com.example.app_1.0.0.0_x86_64_binary.layer"
                : > "$build_tmp_dir/com.example.app_1.0.0.0_arm64_main.uab"
                : > "$build_tmp_dir/other.app_1.0.0.0_x86_64_main.uab"
            fi
        }
        build_and_export
        rc=$?
        rm -rf "$tmp"
        exit $rc
    ' 2>&1)
	rc=$?
	if [[ $rc -ne 0 ]] && echo "$out" | grep -q "Failed to build paks"; then
		pass "缺少完整匹配段的 UAB 产物被拒绝"
	else
		fail "缺少完整匹配段未拒绝" "exit!=0 且含 Failed to build paks" "rc=${rc} out=${out}"
	fi
}

test_build_and_export_layer() {
	log_info "测试 build_and_export layer 导出..."

	local out
	out=$(bash -c '
        source "'"${TEMPLATE_FILE}"'" 2>/dev/null; set +x
        tmp=$(mktemp -d)
        build_tmp_dir="$tmp/build"; output_dir="$tmp/out"
        mkdir -p "$build_tmp_dir" "$output_dir"
        ll_id=com.example.app; ll_version=1.0.0.0; linyaps_arch=x86_64
        export_type=layer; build_extra_args="--skip-output-check"
        log="$tmp/calls.log"
        ll-builder() {
            echo "$*" >> "$log"
            if [[ "$2" == "--layer" || "$1" == "export" ]]; then
                : > "$build_tmp_dir/com.example.app_1.0.0.0_x86_64_binary.layer"
                : > "$build_tmp_dir/other.app_1.0.0.0_x86_64_binary.layer"
                : > "$build_tmp_dir/com.example.app_1.0.0.0_arm64_binary.layer"
            fi
        }
        build_and_export
        echo "CALLS:"; cat "$log"
        echo "OUT:$(ls "$output_dir")"
        echo "REMAIN:$(ls "$build_tmp_dir" | tr "\n" ",")"
        rm -rf "$tmp"
    ' 2>&1)

	if echo "$out" | grep -q "^build --skip-output-check$"; then
		pass "layer 构建参数保持 --skip-output-check"
	else
		fail "layer 构建参数不正确" "build --skip-output-check" "$out"
	fi
	if echo "$out" | grep -q "^export --no-develop --layer$"; then
		pass "layer 导出命令为 ll-builder export --no-develop --layer"
	else
		fail "layer 导出参数不正确" "export --no-develop --layer" "$out"
	fi
	if echo "$out" | grep -q "OUT:com.example.app_1.0.0.0_x86_64_binary.layer" &&
		echo "$out" | grep -q "REMAIN:.*other.app_1.0.0.0_x86_64_binary.layer" &&
		echo "$out" | grep -q "REMAIN:.*com.example.app_1.0.0.0_arm64_binary.layer"; then
		pass "layer 仅精确匹配 id+version+arch 的产物被移动"
	else
		fail "layer 产物匹配不正确" "精确匹配产物移出，诱饵保留" "$out"
	fi
}

#------------------------------------------------------------------------------
# 主函数
#------------------------------------------------------------------------------
main() {
	echo "========================================"
	echo "  pak_linyaps.sh 功能测试"
	echo "========================================"
	echo ""

	setup

	test_validate_version_format
	test_extract_binary_name_from_desktop
	test_extract_binary_name_from_desktop_not_exist
	test_extract_binary_name_from_desktop_multi_dir
	test_generate_version_from_origin
	test_init_global_data_args_parsing
	test_init_global_data_arm64
	test_init_global_data_aarch64
	test_init_global_data_unsupported_arch
	test_src_type_dispatch
	test_export_type_default_and_parse
	test_build_and_export_uab
	test_build_and_export_uab_requires_full_match
	test_build_and_export_layer
	test_wrapper_name
	test_resolve_entry_target_appimage
	test_resolve_entry_target_appimage_apprun
	test_create_wrapper_creates_missing_bin
	test_create_wrapper_fails_when_bin_unavailable

	teardown

	echo ""
	echo "========================================"
	echo "  测试结果汇总"
	echo "========================================"
	echo "  总计: ${TESTS_RUN}"
	echo -e "  通过: ${GREEN}${TESTS_PASSED}${NC}"
	echo -e "  失败: ${RED}${TESTS_FAILED}${NC}"
	echo "========================================"

	[[ ${TESTS_FAILED} -gt 0 ]] && exit 1
	exit 0
}

main "$@"
