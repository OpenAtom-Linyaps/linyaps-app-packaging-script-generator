#!/bin/bash

#=============================================================================
# pak_linyaps.sh - Binary Package (deb / tar / AppImage) to Linglong Converter
#=============================================================================
# 由 --src_type 選擇解壓與目錄佈局策略：
#   deb      : dpkg -x            → handle_special_paths.sh --phase=paths
#   tar      : tar -xf            → handle_special_paths.sh --phase=paths
#   appimage : extract_appimage.sh → 保留 squashfs-root 到 lib/${app_prefix}/
# 未指定時按 src_path 後綴推斷：*.deb → deb；*.appimage/*.AppImage → appimage；其餘 → tar
#=============================================================================

srcType=""
templateVer="2026.12.17.2"

set -x

# 默認 base/runtime 配置（可通過命令行參數覆蓋）
DEFAULT_BASE_ID="org.deepin.base"
DEFAULT_BASE_VERSION="25.2.2"
DEFAULT_RUNTIME_ID="org.deepin.runtime.dtk"
DEFAULT_RUNTIME_VERSION="25.2.2"

base_id="${DEFAULT_BASE_ID}"
base_version="${DEFAULT_BASE_VERSION}"
runtime_id="${DEFAULT_RUNTIME_ID}"
runtime_version="${DEFAULT_RUNTIME_VERSION}"

# 白名單配置文件路徑（可通過 --whitelist 參數或環境變量覆蓋）
whitelist_file=""

# 嵌套腳本文件名（僅填文件名，路徑自動拼接為 ${project_root}/<文件名>）
# 空值表示關閉嵌套腳本功能，command/desktop Exec 指向原 wrapper
nested_script=""

# Options
## Auto cleaning, default blank value means "true/TRUE"
auto_clean="false"
## 额外构建参数，原样追加到 ll-builder build（默认含 --skip-output-check）
build_extra_args="--skip-output-check"

# 为 true 时跳过特殊路径文件名标准化（保留原始文件名，disable fallback）
skip_special_paths="false"

# 导出类型：uab（默认）| layer
export_type="uab"

# 入口解析結果（由 resolve_rel_binary / resolve_appimage_entry 寫入）
exec_rel=""
exec_target=""
rel_binary=""
wrapper_target=""
has_risk="false"
## binary_name 是否來自原始配置（true 時啟用 desktop Exec 優先級2 強制替換）
binary_name_is_original="false"

# 对字符串做双引号内的 shell 转义，保证即使路径包含中文/特殊字符
# （如 \、"、`、$）也能被 bash 安全加载
shell_escape() {
	local str="$1"
	str=${str//\\/\\\\}
	str=${str//\"/\\\"}
	str=${str//\`/\\\`}
	str=${str//\$/\\\$}
	printf '%s' "${str}"
}

init_global_data() {
	ARCH=$(uname -m)

	origin_version=""
	ll_version=""
	ll_id=""
	binary_arch=""
	linyaps_arch=""
	src_path=""
	src_type=""
	output_dir=""
	build_tmp_dir=""
	# app_name / description 由 --app_name / --description 提供，空值时回落 ll_id
	app_name=""
	description=""
	# binary_name 唯一聲明點（此處在 CLI 解析之前重置，確保 --binary_name 參數優先）
	binary_name=""

	project_root="$(dirname "$(readlink -f "$0")")"
	default_output_dir="${project_root}/bins"

	for COMMAND in "$@"; do
		key=$(echo $COMMAND | awk -F"=" '{print $1}')
		val=$(echo $COMMAND | awk -F"=" '{print $2}')

		case $key in
		--linyaps_arch)
			linyaps_arch="$val"
			;;
		--origin_version)
			origin_version="$val"
			;;
		--ll_version)
			ll_version="$val"
			;;
		--src_path)
			src_path="$val"
			;;
		--package_id)
			package_id="$val"
			;;
		--ll_id)
			ll_id="$val"
			;;
		--binary_name)
			binary_name="$val"
			;;
		--output_dir)
			output_dir="$val"
			;;
		--build_tmp_dir)
			build_tmp_dir="$val"
			;;
		--base_id)
			base_id="$val"
			;;
		--base_version)
			base_version="$val"
			;;
		--runtime_id)
			runtime_id="$val"
			;;
		--runtime_version)
			runtime_version="$val"
			;;
		--whitelist)
			whitelist_file="$val"
			;;
		--build_extra_args)
			build_extra_args="$val"
			;;
		--nested_script)
			nested_script="$val"
			;;
		--skip_special_paths)
			skip_special_paths="$val"
			;;
		--src_type)
			src_type="$val"
			;;
		--app_name)
			app_name="$val"
			;;
		--description)
			description="$val"
			;;
		--export_type)
			export_type="$val"
			;;
		esac
	done

	# 類型判定：顯式 --src_type 優先，否則按後綴推斷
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

	# 導出類型校驗
	case "${export_type}" in
	uab | layer) ;;
	*)
		echo "錯誤: 不支援的 --export_type: ${export_type}（可用: uab|layer）" >&2
		exit 1
		;;
	esac

	# 支持禁用 runtime：--runtime_id= 為空 或 值為 "-" 時禁用 runtime
	# 禁用後會同步刪除 linglong.yaml 中的 runtime 字段
	if [ -z "${runtime_id}" ] || [ "${runtime_id}" = "-" ]; then
		runtime_id=""
		runtime_version=""
		runtime_disabled=1
	else
		runtime_disabled=0
	fi

	# 統一管理 ll_id：由 --package_id / --ll_id 指定
	# --package_id 為主要入口（與模板 yaml 的 ${package_id} 對應），--ll_id 可覆蓋
	if [ -z "${ll_id}" ]; then
		ll_id="${package_id}"
	fi

	# 初始化構建緩存目錄
	if [ -n "${build_tmp_dir}" ]; then
		# 用戶指定了目錄，轉換為絕對路徑
		build_tmp_dir=$(readlink -f "${build_tmp_dir}")
	else
		# 未指定時使用臨時目錄
		build_tmp_dir=$(mktemp -d)
	fi

	# 確保目錄存在
	mkdir -p "${build_tmp_dir}" || {
		echo "錯誤: 無法創建構建緩存目錄: ${build_tmp_dir}" >&2
		exit 1
	}

	case "${linyaps_arch}" in
	"x86_64")
		binary_arch="amd64"
		;;
	"arm64")
		binary_arch="arm64"
		;;
	"aarch64")
		binary_arch="arm64"
		;;
	*)
		echo "Unsupported architecture: ${linyaps_arch}"
		exit 1
		;;
	esac

	# 驗證 base/runtime 配置
	validate_base_runtime
}

# 驗證 base/runtime 配置值
# 檢查項：
# 1. 值不為空
# 2. 值不是變量引用（如 ${var} 或 $var）
# 3. ID 格式符合反向域名規範（如 org.deepin.base）
# 4. Version 格式為 X.Y.Z 或 X.Y.Z.W
# 5. base/runtime 組合必須在白名單中（阻止不合規組合）
validate_base_runtime() {
	local has_error=0
	local has_warning=0

	# 定義需要驗證的字段：名稱、值、ID正則、描述
	# runtime 禁用時（runtime_disabled=1）僅驗證 base，不驗證 runtime
	local fields=(
		"base_id:${base_id}:org[0-9a-z]*\\.[0-9a-z][0-9a-z.]*:基礎運行時ID"
		"base_version:${base_version}:版本號:基礎運行時版本"
	)
	if [ "${runtime_disabled}" -eq 0 ]; then
		fields+=(
			"runtime_id:${runtime_id}:org[0-9a-z]*\\.[0-9a-z][0-9a-z.]*:應用運行時ID"
			"runtime_version:${runtime_version}:版本號:應用運行時版本"
		)
	fi

	for field_def in "${fields[@]}"; do
		IFS=':' read -r field_name field_value _ field_desc <<<"${field_def}"

		# 檢查1：值不為空
		if [ -z "${field_value}" ]; then
			echo "錯誤: ${field_desc} (${field_name}) 為空！" >&2
			echo "  修復建議: 使用 --${field_name} 參數指定，或檢查腳本頂部默認值定義" >&2
			has_error=1
			continue
		fi

		# 檢查2：值不是變量引用（LLM 常見錯誤模式）
		# 檢測 ${var} 或 $var 形式的值
		if [[ "${field_value}" =~ ^\$\{?[a-zA-Z_][a-zA-Z0-9_]*\}?$ ]]; then
			echo "錯誤: ${field_desc} (${field_name}) 的值為變量引用 '${field_value}'，而非實際值！" >&2
			echo "  這通常是 LLM 生成時的錯誤，變量自引用會導致值為空。" >&2
			echo "  修復建議: 將 ${field_name} 設置為實際值，例如：" >&2
			case "${field_name}" in
			base_id)
				echo "    ${field_name}=\"org.deepin.base\"" >&2
				;;
			base_version)
				echo "    ${field_name}=\"25.2.2\"" >&2
				;;
			runtime_id)
				echo "    ${field_name}=\"org.deepin.runtime.dtk\"" >&2
				;;
			runtime_version)
				echo "    ${field_name}=\"25.2.2\"" >&2
				;;
			esac
			has_error=1
			continue
		fi

		# 檢查3：ID 格式驗證（僅對 *_id 字段）
		if [[ "${field_name}" == *_id ]]; then
			if [[ ! "${field_value}" =~ ^org[0-9a-z]*\.[0-9a-z][0-9a-z.]*$ ]]; then
				echo "警告: ${field_desc} (${field_name}='${field_value}') 格式可能不正確" >&2
				echo "  期望格式: org.xxx.xxx（反向域名格式）" >&2
				# 格式警告不阻止構建，僅提示
			fi
		fi

		# 檢查4：Version 格式驗證（僅對 *_version 字段）
		if [[ "${field_name}" == *_version ]]; then
			if [[ ! "${field_value}" =~ ^[0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then
				echo "錯誤: ${field_desc} (${field_name}='${field_value}') 版本格式不正確" >&2
				echo "  期望格式: X.Y.Z 或 X.Y.Z.W（如 25.2.2 或 23.1.0.1）" >&2
				has_error=1
				continue
			fi
		fi

		echo "驗證通過: ${field_desc} (${field_name}='${field_value}')"
	done

	# 檢查5：白名單驗證（base/runtime 組合必須為已知合規組合，否則阻止構建）
	# 僅在前面檢查全部通過時執行，避免對空值或變量引用做白名單匹配
	if [ "${has_error}" -eq 0 ]; then
		validate_base_runtime_whitelist
		case $? in
		0) ;;             # 白名單驗證通過
		1) has_error=1 ;; # 不在白名單中，阻止構建
		2) has_error=1 ;; # 白名單文件錯誤，阻止構建
		esac
	fi

	if [ "${has_error}" -eq 1 ]; then
		echo "" >&2
		echo "========================================" >&2
		echo "base/runtime 配置驗證失敗！" >&2
		echo "請使用以下參數指定正確的值：" >&2
		echo "  --base_id=<值>        基礎運行時ID（如 org.deepin.base）" >&2
		echo "  --base_version=<值>   基礎運行時版本（如 25.2.2）" >&2
		echo "  --runtime_id=<值>     應用運行時ID（如 org.deepin.runtime.dtk）" >&2
		echo "  --runtime_version=<值> 應用運行時版本（如 25.2.2）" >&2
		echo "  --whitelist=<路徑>    白名單配置文件路徑" >&2
		echo "========================================" >&2
		exit 1
	fi

	echo "base/runtime 配置驗證通過"
	echo "  base: ${base_id}/${base_version}"
	if [ "${runtime_disabled}" -eq 0 ]; then
		echo "  runtime: ${runtime_id}/${runtime_version}"
	else
		echo "  runtime: 已禁用（linglong.yaml 中的 runtime 字段將被刪除）"
	fi
}

# 白名單驗證：檢查 base/runtime 組合是否為已知合規組合
# 返回碼：
#   0 - 白名單驗證通過（組合在白名單中）
#   1 - 不在白名單中（阻止構建）
#   2 - 白名單文件讀取錯誤（阻止構建）
validate_base_runtime_whitelist() {
	local wl_file=""

	# 按優先級查找白名單配置文件（skill 本地自包含優先）：
	# 1. CLI 參數 --whitelist 指定的路徑
	# 2. 環境變量 LINGLONG_WHITELIST_FILE 指定的路徑
	# 3. 工程目錄下的 config/base_runtime_whitelist.conf
	# 4. 腳本所在目錄的 config/base_runtime_whitelist.conf（skill 自包含副本）
	# 5. 向上查找全局 skills/config/base_runtime_whitelist.conf（參考副本）
	if [ -n "${whitelist_file:-}" ] && [ -f "${whitelist_file}" ]; then
		wl_file="${whitelist_file}"
	elif [ -n "${LINGLONG_WHITELIST_FILE:-}" ] && [ -f "${LINGLONG_WHITELIST_FILE}" ]; then
		wl_file="${LINGLONG_WHITELIST_FILE}"
	elif [ -f "${project_root:-}/config/base_runtime_whitelist.conf" ]; then
		wl_file="${project_root}/config/base_runtime_whitelist.conf"
	else
		# 嘗試相對於腳本目錄查找（skill 自包含副本 → 全局參考）
		local script_dir
		script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
		if [ -f "${script_dir}/config/base_runtime_whitelist.conf" ]; then
			wl_file="${script_dir}/config/base_runtime_whitelist.conf"
		# 全局參考副本：腳本位於 skills/<skill>/templates/，向上查找 skills/config/
		elif [ -f "${script_dir}/../config/base_runtime_whitelist.conf" ]; then
			wl_file="${script_dir}/../config/base_runtime_whitelist.conf"
		# 兼容：腳本位於更深層目錄時，向上查找 skills/config/
		else
			local search_dir="${script_dir}"
			while [ "${search_dir}" != "/" ]; do
				if [ -f "${search_dir}/config/base_runtime_whitelist.conf" ]; then
					wl_file="${search_dir}/config/base_runtime_whitelist.conf"
					break
				fi
				# 檢測是否到達 skills 根目錄（包含 skill 子目錄的特徵）
				if [ -d "${search_dir}/bin2linyaps.binary.transfer" ] && [ -d "${search_dir}/config" ]; then
					if [ -f "${search_dir}/config/base_runtime_whitelist.conf" ]; then
						wl_file="${search_dir}/config/base_runtime_whitelist.conf"
						break
					fi
				fi
				search_dir="$(dirname "${search_dir}")"
			done
		fi
	fi

	# 白名單文件不存在時跳過驗證（不阻止構建，但輸出提示）
	if [ -z "${wl_file}" ]; then
		echo "提示: 未找到白名單配置文件，跳過白名單驗證" >&2
		echo "  可通過以下方式指定白名單路徑：" >&2
		echo "    1. --whitelist=<路徑> 命令行參數" >&2
		echo "    2. LINGLONG_WHITELIST_FILE 環境變量" >&2
		echo "    3. 工程目錄下 config/base_runtime_whitelist.conf" >&2
		echo "    4. skills 全局目錄 config/base_runtime_whitelist.conf" >&2
		return 0
	fi

	if [ ! -r "${wl_file}" ]; then
		echo "錯誤: 白名單配置文件不可讀: ${wl_file}" >&2
		return 2
	fi

	echo "白名單驗證: 使用配置文件 ${wl_file}"

	# 構建查找鍵：base_id/base_version runtime_id/runtime_version
	local search_key="${base_id}/${base_version}	${runtime_id}/${runtime_version}"
	# 也構建無 runtime 的查找鍵
	local search_key_no_runtime="${base_id}/${base_version}	-"

	# 在白名單中查找（跳過注釋和空行）
	local found=0
	while IFS= read -r line || [ -n "${line}" ]; do
		# 跳過注釋和空行
		[[ "${line}" =~ ^[[:space:]]*# ]] && continue
		[[ "${line}" =~ ^[[:space:]]*$ ]] && continue

		# 提取前兩個字段（base runtime），忽略描述部分
		local wl_base wl_runtime
		read -r wl_base wl_runtime _ <<<"${line}"

		# 精確匹配 base 和 runtime 組合
		if [ "${wl_base}" = "${base_id}/${base_version}" ]; then
			if [ "${wl_runtime}" = "${runtime_id}/${runtime_version}" ]; then
				found=1
				break
			fi
			# 也匹配無 runtime 的情況
			if [ "${wl_runtime}" = "-" ] && [ -z "${runtime_id}" ]; then
				found=1
				break
			fi
		fi
	done <"${wl_file}"

	if [ "${found}" -eq 1 ]; then
		if [ "${runtime_disabled}" -eq 0 ]; then
			echo "白名單驗證通過: ${base_id}/${base_version} + ${runtime_id}/${runtime_version}"
		else
			echo "白名單驗證通過: ${base_id}/${base_version} + 無 runtime（-）"
		fi
		return 0
	else
		echo "錯誤: base/runtime 組合不在白名單中，構建被阻止！" >&2
		if [ "${runtime_disabled}" -eq 0 ]; then
			echo "  當前組合: ${base_id}/${base_version} + ${runtime_id}/${runtime_version}" >&2
		else
			echo "  當前組合: ${base_id}/${base_version} + 無 runtime（-）" >&2
		fi
		echo "  白名單中可用的組合：" >&2
		# 列出白名單中所有有效條目
		while IFS= read -r line || [ -n "${line}" ]; do
			[[ "${line}" =~ ^[[:space:]]*# ]] && continue
			[[ "${line}" =~ ^[[:space:]]*$ ]] && continue
			local wl_base wl_runtime wl_desc
			read -r wl_base wl_runtime wl_desc <<<"${line}"
			echo "    ${wl_base} + ${wl_runtime}  # ${wl_desc}" >&2
		done <"${wl_file}"
		echo "" >&2
		echo "  如需使用此組合，請先在白名單配置文件中添加：" >&2
		echo "    ${wl_file}" >&2
		return 1
	fi
}

validate_version_format() {
	local version="$1"
	if [[ -n "${version}" &&
		"${version}" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
		return 0
	else
		return 1
	fi
}

# 从 desktop 文件中自动提取 binary_name
# 核心思路：从所有 .desktop 文件的 Exec= 字段中提取二进制名称，
# 统计每个名称出现次数，返回出现次数最多的作为全局 binary_name
extract_binary_name_from_desktop() {
	local search_dirs=("$@")

	if [ ${#search_dirs[@]} -eq 0 ]; then
		echo ""
		return 1
	fi

	# 臨時文件存儲所有提取的二進制名稱
	local names_file
	names_file=$(mktemp)

	# 遍歷所有 .desktop 文件，提取 Exec= 中的二進制名稱
	while IFS= read -r file; do
		while IFS= read -r line; do
			# 移除 "Exec=" 前綴
			cmd="${line#*=}"

			# 移除引號包裹的參數，保留第一個參數
			#   Exec="/usr/lib/foo" --args  -> /usr/lib/foo
			#   Exec=/usr/lib/foo --args    -> /usr/lib/foo
			cmd=$(echo "$cmd" | sed 's/"[^"]*"/""/g' | awk '{print $1}')

			if [ -n "$cmd" ]; then
				basename "$cmd" 2>/dev/null
			fi
		done < <(grep "^Exec=" "$file" 2>/dev/null)
	done < <(find "${search_dirs[@]}" -name "*.desktop" -type f 2>/dev/null) >"$names_file"

	# 統計出現次數，返回最多的
	local result
	result=$(sort "$names_file" | uniq -c | sort -rn | head -1 | awk '{print $2}')

	rm -f "$names_file"
	echo "$result"
}

generate_version_from_origin() {
	local origin_ver="$1"

	if [[ -z "${origin_ver}" ]]; then
		echo "错误: origin_version 为空" >&2
		return 1
	fi

	local version_parts=()
	local temp_version="${origin_ver}"

	while [[ "${temp_version}" =~ ([0-9]+)(.*) ]]; do
		version_parts+=("${BASH_REMATCH[1]}")
		temp_version="${BASH_REMATCH[2]#*[!0-9]}"
	done

	if [[ ${#version_parts[@]} -lt 1 ]]; then
		echo "错误: origin_version 格式不正确，无法提取足够的数字部分" >&2
		return 1
	fi

	local major="${version_parts[0]:-0}"
	local minor="${version_parts[1]:-0}"
	local patch="${version_parts[2]:-0}"
	local build="${version_parts[3]:-0}"

	local generated_version="${major}.${minor}.${patch}.${build}"

	if validate_version_format "${generated_version}"; then
		echo "${generated_version}"
		return 0
	else
		echo "错误: 生成的版本号格式不正确: ${generated_version}" >&2
		return 1
	fi
}

version_check_regroup() {
	if validate_version_format "${ll_version}"; then
		echo "Using existing valid ll_version=${ll_version}"
	else
		echo "ll_version 格式不正确或为空，尝试使用 origin_version 生成"

		local generated_version
		if generated_version=$(generate_version_from_origin "${origin_version}"); then
			ll_version="${generated_version}"
			echo "Using origin_version=${origin_version} to generate ll_version=${ll_version}"
		else
			echo "无法从 origin_version 生成有效的版本号"
			exit 1
		fi
	fi

	echo "Final ll_version=${ll_version}"
}

validate_required_fields() {
	if [ -z "${src_path}" ]; then
		echo "请指定源包完整路径 src_path" >&2
		exit 1
	elif [ ! -f "${src_path}" ]; then
		echo "指定的源包文件不存在: ${src_path}" >&2
		exit 1
	fi

	if [ ! -d "${output_dir}" ]; then
		echo "输出目录不存在，尝试创建: ${output_dir}"
		if mkdir -p "${output_dir}"; then
			echo "成功创建输出目录: ${output_dir}"
		else
			echo "错误: 无法创建输出目录: ${output_dir}" >&2
			exit 1
		fi
	fi

	if [ -z "${ll_version}" ]; then
		echo "请单独指定 ll_version 或 提供正确的 origin_version" >&2
		exit 1
	fi

	if [ -z "${ll_id}" ]; then
		echo "请指定 ll_id（可通过 --package_id 或 --ll_id 指定）" >&2
		exit 1
	fi

	if [ -z "${linyaps_arch}" ]; then
		linyaps_arch=$(uname -m)
	fi
}

data_regroup_check() {
	src_path=$(readlink -f "${src_path}")
	output_dir=$(readlink -f "${output_dir}")

	version_check_regroup
	validate_required_fields
}

build_dir_init() {
	# 检测错误的环境变量设置
	# command 应该由 build_pak() 中的 wrapper 机制通过 sed 替换，不是 envsubst
	if [ -n "${command:-}" ]; then
		echo "警告: 检测到 'command' 环境变量已设置: '${command}'" >&2
		echo "  command 应该由 build_pak() 中的 wrapper 机制通过 sed 替换" >&2
		echo "  如果您在 build_dir_init() 中使用了 'export command=...'，请删除该行" >&2
		echo "  此警告不会阻止构建，因为 sed 会覆盖错误的值" >&2
	fi

	## Generate linyaps building dir
	mkdir -p "${build_tmp_dir}/binary"
	cd "${build_tmp_dir}"

	# 注意：模板文件位于 templates/ 目录下
	cp -rf "${project_root}/templates/files_res" \
		"${build_tmp_dir}"

	## 复制脚本到构建目录，供 linglong.yaml build 阶段使用
	mkdir -p "${build_tmp_dir}/scripts"
	cp -f "${project_root}/scripts/"*.sh "${build_tmp_dir}/scripts/"

	## Generate linyaps res
	## Envs for linglong.yaml
	## 注意：不要 export command，command 由 build_pak() 中的 wrapper 机制通过 sed 替换
	## base/runtime 由 build_pak() 透過 sed 延遲注入
	export prefix="\$PREFIX"
	export ll_id="${ll_id}"
	export ll_version="${ll_version}"
	export ll_architecture="${linyaps_arch}"
	export package_id="${package_id}"
	export app_name="${app_name:-${ll_id}}"
	export description="${description:-Linyaps packaging for ${ll_id}}"

	# 注意：模板文件位于 templates/ 目录下
	cat "${project_root}/templates/linglong.yaml" |
		envsubst >"${build_tmp_dir}/linglong.yaml"

	# 检测模板中的 version 字段是否仍为变量（防止 LLM 错误替换为绝对值）
	# 正常模板中 version 应为 ${ll_version}，envsubst 后会替换为真实版本号
	# 若 LLM 已将 version 写死（如 version: "1.0"），则 envsubst 无法正确替换
	if ! grep -q '\${ll_version}' "${project_root}/templates/linglong.yaml" 2>/dev/null; then
		echo "错误: linglong.yaml 模板中未找到 \${ll_version} 变量！" >&2
		echo "  version 字段已被 LLM 错误替换为绝对值，envsubst 将无法正确替换" >&2
		echo "  请检查: ${project_root}/templates/linglong.yaml" >&2
		echo "  两个 version 字段（顶层 version 和 package.version）都必须保持为 \${ll_version}" >&2
		exit 1
	fi

	# 检测模板中的 id 字段是否仍为变量（不允许为实值）
	# 正常模板中 id 应为 ${ll_id}，envsubst 后会替换为真实 package id
	# 若已被硬编码成绝对值（如 com.example.app），envsubst 将无法正确替换
	if ! grep -q '\${ll_id}' "${project_root}/templates/linglong.yaml" 2>/dev/null; then
		echo "错误: linglong.yaml 模板中未找到 \${ll_id} 变量！" >&2
		echo "  package.id 字段已被错误替换为绝对值，envsubst 将无法正确替换" >&2
		echo "  请检查: ${project_root}/templates/linglong.yaml" >&2
		echo "  package.id 必须保持为 \${ll_id}" >&2
		exit 1
	fi
}

# 檢查 ELF 二進制的架構兼容性
# 參數：文件路徑
# 返回值：
#   0 - 兼容（非 ELF 或架構匹配）
#   1 - 不兼容（架構不匹配、未知架構、或文件無效）
# 使用 file 命令檢測 ELF 類型並提取架構，與 uname -m 比較
check_elf_compatibility() {
	local file_path="$1"

	if [ ! -f "${file_path}" ]; then
		echo "  跳過: 文件不存在或無效: ${file_path}" >&2
		return 1
	fi

	local file_output
	file_output=$(file "${file_path}") || return 1

	# 非 ELF 文件（如 shell 腳本），視為有效，跳過架構檢查
	case "${file_output}" in
	*"ELF "*"executable"* | *"ELF "*"shared object"*) ;;
	*)
		return 0
		;;
	esac

	# ELF 文件：提取架構字段並映射為 uname -m 標準格式
	local elf_arch=""
	case "${file_output}" in
	*"x86-64"*) elf_arch="x86_64" ;;
	*"aarch64"*) elf_arch="aarch64" ;;
	*"ARM"*) elf_arch="arm" ;;
	*"80386"*) elf_arch="i686" ;;
	*)
		echo "  跳過: 無法識別 ELF 架構: ${file_path}" >&2
		echo "    file 輸出: ${file_output}" >&2
		return 1
		;;
	esac

	# 與當前系統架構比較
	local host_arch
	host_arch=$(uname -m)
	if [ "${elf_arch}" != "${host_arch}" ]; then
		echo "  跳過: 架構不匹配 ${elf_arch} != ${host_arch}: ${file_path}" >&2
		return 1
	fi

	return 0
}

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

# AppImage：保持 squashfs-root 原始結構安裝到 lib/${app_prefix}/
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

# 僅 deb / tar 使用：路徑轉換（/usr 平鋪、非標準目錄、軟鏈修復）
run_handle_special_paths() {
	local sp_args=()
	if [ "${skip_special_paths}" = "true" ]; then
		sp_args+=(--skip_normalize)
	fi
	"${project_root}/scripts/handle_special_paths.sh" --phase=paths "${binary_tmp_dir}" "${binary_dir}" "${sp_args[@]}"
}

build_pak() {
	## 解壓源包（按 --src_type 分派）
	binary_tmp_dir="${build_tmp_dir}/tmp"
	binary_dir="${build_tmp_dir}/binary/"
	app_prefix="${package_id:-${binary_name:-${app_name:-app}}}"

	mkdir -p "${binary_dir}"

	case "${src_type}" in
	deb) extract_deb ;;
	tar) extract_tar ;;
	appimage) extract_appimage_payload ;;
	esac

	# === Linyaps App ID Detection ===
	# 检测 handle_special_paths.sh 是否发现了 linyaps 格式的 /opt/apps/<id>/ 结构
	if [ -f "${binary_dir}/.detected_app_id" ]; then
		detected_package_id=$(cat "${binary_dir}/.detected_app_id")

		echo "========================================="
		echo "检测到 linyaps 应用 ID: ${detected_package_id}"
		echo "当前 ll_id: ${ll_id}"
		echo "========================================="

		if [ "${ll_id}" != "${detected_package_id}" ]; then
			echo "ID 不一致，执行对齐操作..."

			# 1. 更新 linglong.yaml 的 id 字段
			if [ -f "${build_tmp_dir}/linglong.yaml" ]; then
				sed -i "s/^\s*id:\s*.*$/  id: ${detected_package_id}/" "${build_tmp_dir}/linglong.yaml"
				echo "已更新 linglong.yaml id: ${detected_package_id}"
			fi

			# 2. 更新 binary/ 下 desktop 文件中的路径引用
			while IFS= read -r desktop_file; do
				if grep -q "/opt/apps/${ll_id}/" "${desktop_file}" 2>/dev/null; then
					sed -i "s|/opt/apps/${ll_id}/|/opt/apps/${detected_package_id}/|g" "${desktop_file}"
					echo "已更新 desktop 路径: $(basename "${desktop_file}")"
				fi
			done < <(find "${binary_dir}" -name "*.desktop" -type f 2>/dev/null)

			# 3. 更新 files_res/ 下 desktop 文件中的路径引用
			local files_res_dir="${build_tmp_dir}/files_res"
			if [ -d "${files_res_dir}" ]; then
				while IFS= read -r desktop_file; do
					if grep -q "/opt/apps/${ll_id}/" "${desktop_file}" 2>/dev/null; then
						sed -i "s|/opt/apps/${ll_id}/|/opt/apps/${detected_package_id}/|g" "${desktop_file}"
						echo "已更新 files_res desktop 路径: $(basename "${desktop_file}")"
					fi
				done < <(find "${files_res_dir}" -name "*.desktop" -type f 2>/dev/null)
			fi

			# 4. 提示用户重命名工程目录
			echo ""
			echo "⚠ 检测到的 app_id (${detected_package_id}) 与当前 ll_id (${ll_id}) 不一致！"
			echo "   工程目录名仍需修复为 CI_ll_${detected_package_id}"
			echo "   请构建完成后执行以下命令："
			echo "   fix_package_id.sh \"${project_root}\" --new-id \"${detected_package_id}\" --rename-dir"
			echo ""
		else
			echo "ID 一致，无需对齐"
		fi

		# 清理标记文件
		rm -f "${binary_dir}/.detected_app_id"
	fi
	# === End ID Detection ===

	# 入口解析（按 src_type 分派）
	case "${src_type}" in
	appimage)
		resolve_appimage_entry
		;;
	*)
		auto_detect_binary_name
		resolve_rel_binary
		;;
	esac

	# 入口不存在時直接结束（避免生成无效 wrapper）
	if [ -z "${exec_rel}" ]; then
		echo "错误: 未找到可执行入口: ${binary_name}" >&2
		exit 1
	fi

	if ! create_wrapper; then
		echo "错误: wrapper 创建失败，终止构建: ${binary_dir}/bin" >&2
		exit 1
	fi

	local target_path="${binary_dir}/bin/${exec_target}"
	if [ -z "${exec_target}" ] || [ ! -f "${target_path}" ] || [ ! -x "${target_path}" ]; then
		echo "错误: 启动目标不存在或不可执行: ${target_path}" >&2
		exit 1
	fi

	update_command
	update_desktop_exec
	inject_base_runtime
	run_postprocess
	build_and_export
}

# deb / tar：自動偵測 binary_name（tar 額外用 scan_executables.sh 兜底）
auto_detect_binary_name() {
	if [ -n "${binary_name}" ]; then
		return 0
	fi

	echo "binary_name not specified, auto-detecting from desktop files..."
	if [ "${src_type}" = "tar" ]; then
		binary_name=$(extract_binary_name_from_desktop "${binary_dir}" "${build_tmp_dir}/files_res")
		binary_name_is_original=false
		if [ -z "${binary_name}" ] && [ -f "${project_root}/scripts/scan_executables.sh" ]; then
			echo "未從 desktop 偵測到 binary_name，嘗試 scan_executables.sh 掃描..."
			binary_name=$("${project_root}/scripts/scan_executables.sh" "${binary_dir}" 2>/dev/null | head -1)
		fi
	else
		binary_name=$(extract_binary_name_from_desktop "${binary_dir}")
	fi

	if [ -n "${binary_name}" ]; then
		echo "Auto-detected binary_name: ${binary_name}"
	else
		echo "Warning: Could not auto-detect binary_name"
	fi
}

# deb / tar：在 binary/ 中定位 binary_name 對應的可執行文件
# 結果寫入全局 rel_binary（相對 binary_dir 的路徑）與 exec_rel
resolve_rel_binary() {
	local candidates
	candidates=$(find "${binary_dir}" -type f -name "${binary_name}" -executable 2>/dev/null | sort)
	if [ -z "${candidates}" ]; then
		# Fallback: 僅按名稱查找（含符號連結，支持損壞軟鏈的冗餘機制）
		candidates=$(find "${binary_dir}" \( -type f -o -type l \) -name "${binary_name}" 2>/dev/null | sort)
		if [ -n "${candidates}" ]; then
			echo "[Warning] Binary '${binary_name}' found but is not executable:" >&2
			echo "[Warning]   $(echo "${candidates}" | tr '\n' ' ')" >&2
			echo "[Warning] Desktop Exec entry points to a non-executable file. Please add execute permission or verify the path." >&2
		fi
	fi
	if [ -z "${candidates}" ]; then
		# 兜底: 模糊名稱搜索，應對 binary_name 與解壓路徑文件名不完全一致
		candidates=$(find "${binary_dir}" -type f -name "*${binary_name}*" 2>/dev/null | sort)
		if [ -n "${candidates}" ]; then
			echo "[Warning] Binary '${binary_name}' not found by exact name, using fuzzy match:" >&2
			echo "[Warning]   $(echo "${candidates}" | tr '\n' ' ')" >&2
		fi
	fi

	# 兜底: 精確+模糊查找均未找到，嘗試從 desktop 文件提取
	if [ -z "${candidates}" ]; then
		local detected_name
		detected_name=$(extract_binary_name_from_desktop "${binary_dir}" 2>/dev/null)
		if [ -n "${detected_name}" ] && [ "${detected_name}" != "${binary_name}" ]; then
			echo "[Info] binary_name '${binary_name}' not found in binary_dir, trying detected '${detected_name}' from desktop files"
			binary_name="${detected_name}"
			binary_name_is_original=false
			candidates=$(find "${binary_dir}" -type f -name "${binary_name}" -executable 2>/dev/null | sort)
			if [ -z "${candidates}" ]; then
				candidates=$(find "${binary_dir}" \( -type f -o -type l \) -name "${binary_name}" 2>/dev/null | sort)
			fi
			if [ -z "${candidates}" ]; then
				candidates=$(find "${binary_dir}" -type f -name "*${binary_name}*" 2>/dev/null | sort)
			fi
		fi
	fi

	local candidate resolved link_target target_basename
	while IFS= read -r candidate; do
		[ -z "${candidate}" ] && continue
		# 解析真實路徑，跳過損壞的符號連結
		resolved=$(readlink -f "${candidate}" 2>/dev/null)
		if [ -z "${resolved}" ]; then
			if [ -L "${candidate}" ]; then
				link_target=$(readlink "${candidate}")
				target_basename=$(basename "${link_target}")
				resolved=$(find "${binary_dir}" -type f -name "${target_basename}" 2>/dev/null | head -n 1)
				if [ -z "${resolved}" ]; then
					echo "  跳過損壞軟鏈: ${candidate}" >&2
					continue
				fi
				echo "  通過軟鏈目標找到 binary: ${candidate} -> ${resolved}" >&2
			else
				echo "  跳過無法解析的路徑: ${candidate}" >&2
				continue
			fi
		fi
		# 檢查 ELF 架構兼容性
		if check_elf_compatibility "${resolved}"; then
			rel_binary="${resolved#${binary_dir}}"
			echo "  選中有效的 binary: ${candidate} -> ${resolved}" >&2
			break
		fi
	done < <(echo "${candidates}")

	if [ -z "${rel_binary}" ]; then
		echo "Warning: No valid binary found for '${binary_name}' in ${binary_dir} (all candidates failed ELF compatibility check or not found)"
		return 0
	fi

	exec_rel="${rel_binary}"
	detect_script_risk "${binary_dir}${rel_binary}"
}

# AppImage：入口優先級 binary_name 定位 > AppRun > AppRun.wrapped > desktop Exec > 默認 AppRun
# 結果寫入全局 wrapper_target（相對 lib/${app_prefix}/）與 exec_rel
resolve_appimage_entry() {
	# 1. 顯式 binary_name（最高優先級）：解壓目錄中唯一命中可執行文件才採用
	if [ -n "${binary_name}" ]; then
		wrapper_target=$("${project_root}/scripts/resolve_binary_path.sh" "${binary_tmp_dir}/squashfs-root" "${binary_name}" 2>/dev/null || echo "")
		if [ -n "${wrapper_target}" ]; then
			echo "✓ 使用 binary_name 定位入口: ${wrapper_target}"
		else
			echo "[警告] binary_name 未唯一命中可執行文件，回退 AppRun 檢測" >&2
		fi
	fi

	# 2. AppRun
	if [ -z "${wrapper_target}" ] && [ -f "${binary_dir}/lib/${app_prefix}/AppRun" ]; then
		wrapper_target="AppRun"
		echo "✓ 檢測到 AppRun，使用 ll-pica wrapper 方案"
	# 3. AppRun.wrapped
	elif [ -z "${wrapper_target}" ] && [ -f "${binary_dir}/lib/${app_prefix}/AppRun.wrapped" ]; then
		wrapper_target="AppRun.wrapped"
		echo "✓ 檢測到 AppRun.wrapped，使用 wrapped 入口"
	# 4. desktop Exec 解析（失敗回落 AppRun）
	elif [ -z "${wrapper_target}" ]; then
		echo "未檢測到 AppRun，嘗試從 desktop 文件解析..."
		wrapper_target=$("${project_root}/scripts/resolve_exec_command.sh" "${binary_tmp_dir}/squashfs-root" 2>/dev/null || echo "")
		if [ -n "${wrapper_target}" ]; then
			echo "從 desktop 文件提取到 binary_name: ${wrapper_target}"
		else
			echo "警告: 無法從 desktop 文件提取 binary_name，將使用 AppRun 作為 fallback" >&2
			wrapper_target="AppRun"
		fi
	fi

	local target_path="${binary_dir}/lib/${app_prefix}/${wrapper_target}"
	if [ -f "${target_path}" ] && [ ! -x "${target_path}" ]; then
		echo "[Warning] Binary '${wrapper_target}' found but is not executable: ${target_path}" >&2
		echo "[Warning] Desktop Exec entry points to a non-executable file. Please add execute permission or verify the path." >&2
	fi

	exec_rel="lib/${app_prefix}/${wrapper_target}"
	detect_script_risk "${target_path}"
}

# 檢測入口是否為使用位置參數（$1/$2...）的腳本，結果寫入全局 has_risk
detect_script_risk() {
	local real_binary="$1"
	has_risk=false
	local analyzer_script="${project_root}/scripts/analyze_entry_script.sh"
	[ -f "${real_binary}" ] || return 0
	[ -f "${analyzer_script}" ] || return 0

	local analyze_result
	analyze_result=$("${analyzer_script}" "${real_binary}" 2>/dev/null || echo '{"is_script":false,"has_positional_params":false,"risk_level":"low"}')
	has_risk=$(echo "${analyze_result}" | python3 -c "import sys,json; d=json.load(sys.stdin); print('true' if d.get('is_script') and d.get('has_positional_params') else 'false')" 2>/dev/null || echo "false")
	if [ "${has_risk}" = "true" ]; then
		echo "⚠ 檢測到 ${binary_name} (${real_binary}) 使用位置參數 (\$1/\$2...)，將在 desktop Exec 中過濾非 freedesktop 參數"
	fi
}

# wrapper 文件名：appimage 用 package_id 前綴，deb/tar 用 binary_name
wrapper_name() {
	case "${src_type}" in
	appimage) echo "${app_prefix}.wrapper" ;;
	*) echo "${binary_name}.wrapper" ;;
	esac
}

# 創建 wrapper 腳本（相對路徑 exec，不使用 cd 切換工作目錄）
create_wrapper() {
	local escaped_rel
	escaped_rel=$(shell_escape "${exec_rel}")
	local wrapper_file
	wrapper_file=$(wrapper_name)
	local wrapper_dir="${binary_dir}/bin"
	local wrapper_path="${wrapper_dir}/${wrapper_file}"

	if ! mkdir -p "${wrapper_dir}"; then
		echo "错误: 无法创建 wrapper 目录: ${wrapper_dir}" >&2
		return 1
	fi

	if ! cat >"${wrapper_path}" <<WRAPPER_EOF
#!/bin/bash
# Wrapper script generated by pak_linyaps.sh (src_type=${src_type})
# 使用 cd+pwd 解析 wrapper 自身的絕對路徑，確保 \$PATH 執行時也能正確工作
script_dir="\$(cd "\$(dirname "\$0")" && pwd)"
exec "\${script_dir}/../${escaped_rel}" "\$@"
WRAPPER_EOF
	then
		echo "错误: 写入 wrapper 失败: ${wrapper_path}" >&2
		return 1
	fi

	if ! chmod +x "${wrapper_path}"; then
		echo "错误: 设置 wrapper 可执行权限失败: ${wrapper_path}" >&2
		return 1
	fi

	if [ ! -f "${wrapper_path}" ] || [ ! -x "${wrapper_path}" ]; then
		echo "错误: wrapper 未生成或不可执行: ${wrapper_path}" >&2
		return 1
	fi

	echo "Created wrapper script: bin/${wrapper_file} -> ../${exec_rel}"
	echo "  (wrapper resolves absolute path first, then uses relative path)"

	# 默認 exec 目標：原 wrapper
	exec_target="${wrapper_file}"

	# === 嵌套腳本支持 ===
	# 開啟條件：--nested_script=<文件名>，腳本位於工程根目錄 ${project_root}/<文件名>
	# 啟用後：command 與 desktop Exec 均指向嵌套腳本（bin/ 相對路徑），
	#         腳本內約定變量 ${wrapper} 替換為同目錄 wrapper 文件名
	if [ -n "${nested_script}" ]; then
		local nested_src="${project_root}/${nested_script}"
		if [ ! -f "${nested_src}" ]; then
			echo "[警告] 嵌套腳本不存在: ${nested_src}，回退到原 wrapper: ${exec_target}" >&2
		else
			cp -f "${nested_src}" "${binary_dir}/bin/${nested_script}"
			if grep -q '\${wrapper}' "${binary_dir}/bin/${nested_script}"; then
				sed -i "s|\${wrapper}|${wrapper_file}|g" "${binary_dir}/bin/${nested_script}"
				chmod +x "${binary_dir}/bin/${nested_script}"
				exec_target="${nested_script}"
				echo "嵌套腳本已啟用，exec 目標改為 bin/${nested_script}"
			else
				echo "[警告] 嵌套腳本中未找到 \${wrapper} 變量，回退到原 wrapper: ${exec_target}" >&2
			fi
		fi
	fi
}

# 更新 linglong.yaml 的 command 字段（數組格式，ll-builder 要求）
update_command() {
	[ -f "${build_tmp_dir}/linglong.yaml" ] || return 0

	# 1. 删除 command 后可能存在的旧列表项
	sed -i '/^\s*command:/{n;/^\s*-\s*/d}' "${build_tmp_dir}/linglong.yaml"
	# 2. 替换 command 行
	sed -i "s|^\s*command:.*|command:|" "${build_tmp_dir}/linglong.yaml"
	# 3. 在 command 行后追加列表项（YAML 数组格式）
	sed -i "/^\s*command:/a\  - ${exec_target}" "${build_tmp_dir}/linglong.yaml"
	echo "Updated linglong.yaml command to array format: [${exec_target}]"
}

# 更新 desktop 文件的 Exec= 字段（兩優先級匹配 + 風險參數過濾）
#   優先級1: Exec 行包含 binary_name（appimage 亦匹配 wrapper_target）→ 替換為 wrapper
#   優先級2: binary_name 來自原始配置且 exec_bin_name 存在於 binary_dir → 強制替換
#   未匹配: 不替換
update_desktop_exec() {
	local desktop_updated=0
	local desktop_file tmp_file file_updated
	local exec_value exec_bin_path exec_bin_name exec_args do_replace new_exec filtered_args arg

	for desktop_file in $(find "${build_tmp_dir}" -name "*.desktop" -type f 2>/dev/null); do
		tmp_file="${desktop_file}.tmp"
		>"${tmp_file}"
		file_updated=false
		while IFS= read -r line; do
			if [[ "${line}" == Exec=* ]]; then
				exec_value="${line#Exec=}"
				# 移除 env VAR=val 前綴
				exec_value=$(echo "${exec_value}" | sed 's/^env \(\S*=\S*\s\)*//')
				exec_bin_path=$(echo "${exec_value}" | awk '{print $1}')
				exec_bin_name=$(basename "${exec_bin_path}")
				exec_args=$(echo "${exec_value}" | awk '{$1=""; print $0}' | sed 's/^ //')

				do_replace=false
				# 優先級1（空字串守衛：binary_name/wrapper_target 均為空時 grep -qF "" 會匹配所有行）
				if [ -n "${binary_name}" ] && echo "${exec_value}" | grep -qF "${binary_name}"; then
					do_replace=true
				elif [ -n "${wrapper_target}" ] && echo "${exec_value}" | grep -qF "${wrapper_target}"; then
					do_replace=true
				fi
				# 優先級2
				if [ "${do_replace}" = false ] && [ "${binary_name_is_original}" = true ]; then
					if find "${binary_dir}" -type f -name "${exec_bin_name}" 2>/dev/null | grep -q .; then
						do_replace=true
					fi
				fi

				if [ "${do_replace}" = true ]; then
					# 檢測到有風險的腳本時，過濾掉非 freedesktop 佔位符參數
					if [ "${has_risk}" = "true" ] && [ -n "${exec_args}" ]; then
						filtered_args=""
						for arg in ${exec_args}; do
							case "${arg}" in
							%[UuFfickDdNn])
								filtered_args="${filtered_args} ${arg}"
								;;
							*)
								echo "  过滤掉风险参数: ${arg}"
								;;
							esac
						done
						exec_args="${filtered_args# }"
					fi
					new_exec="Exec=${exec_target}"
					if [ -n "${exec_args}" ]; then
						new_exec="${new_exec} ${exec_args}"
					fi
					echo "${new_exec}" >>"${tmp_file}"
					file_updated=true
				else
					echo "${line}" >>"${tmp_file}"
				fi
			else
				echo "${line}" >>"${tmp_file}"
			fi
		done <"${desktop_file}"
		if [ "${file_updated}" = true ]; then
			mv "${tmp_file}" "${desktop_file}"
			echo "Updated Exec= in: ${desktop_file}"
			desktop_updated=$((desktop_updated + 1))
		else
			rm -f "${tmp_file}"
		fi
	done
	if [ "${desktop_updated}" -eq 0 ]; then
		echo "[Warning] No desktop files were updated with wrapper Exec. Verify binary_name/wrapper_target and desktop file Exec entries."
	fi
}

# 注入 base/runtime 到 linglong.yaml（延遲注入，支援 CLI 參數動態覆蓋）
inject_base_runtime() {
	[ -f "${build_tmp_dir}/linglong.yaml" ] || return 0

	sed -i "s|^\s*base:.*|base: ${base_id}/${base_version}|" "${build_tmp_dir}/linglong.yaml"
	echo "Updated linglong.yaml base: ${base_id}/${base_version}"
	if [ "${runtime_disabled}" -eq 0 ]; then
		sed -i "s|^\s*runtime:.*|runtime: ${runtime_id}/${runtime_version}|" "${build_tmp_dir}/linglong.yaml"
		echo "Updated linglong.yaml runtime: ${runtime_id}/${runtime_version}"
	else
		# runtime 禁用：刪除 linglong.yaml 中的 runtime 字段
		sed -i "/^\s*runtime:/d" "${build_tmp_dir}/linglong.yaml"
		echo "runtime 已禁用，已刪除 linglong.yaml 中的 runtime 字段"
	fi
}

# 打包前處理：desktop 去重、嵌套 bin/ 修復、缺失依賴解壓、.so 軟鏈、標識文件、Path 鍵註釋
run_postprocess() {
	# 第一步去重：刪除 binary/ 中與 files_res/ 內容重複的 desktop 文件
	"${project_root}/scripts/dedup_desktop_files.sh" "${build_tmp_dir}/binary" --reference-dir "${build_tmp_dir}/files_res"

	# 第二步去重：對 files_res/ 內部的 desktop 文件去重（保底檢測）
	"${project_root}/scripts/dedup_desktop_files.sh" "${build_tmp_dir}/files_res"

	# 驗證並修復嵌套 bin/ 路徑問題
	"${project_root}/scripts/validate_bin_nesting.sh" "${binary_dir}" --fix

	# 外部缺失依賴下載與解壓（非阻塞設計：失敗也繼續構建）
	if [ -f "${project_root}/missing_deps_urls.conf" ]; then
		echo "檢測到缺失依賴配置 (missing_deps_urls.conf)，執行下載解壓..."
		if "${project_root}/scripts/download_missing_deps.sh" "${binary_dir}"; then
			echo "外部缺失依賴下載解壓完成"
		else
			echo "警告: 外部缺失依賴下載解壓失敗，繼續構建流程" >&2
		fi
	else
		echo "未檢測到缺失依賴配置 (missing_deps_urls.conf)，跳過"
	fi

	# 修復非標準目錄的 .so 軟鏈接（必須最後執行，確保覆蓋下載解壓進來的庫）
	"${project_root}/scripts/handle_special_paths.sh" --phase=libfix "${binary_dir}"

	# 創建玲瓏構建標識文件
	touch "${binary_dir}/.linyaps_genius"
	echo "Created identity file: ${binary_dir}/.linyaps_genius"

	# 註釋掉所有 .desktop 文件中的 Path= 鍵（宿主絕對路徑在沙箱內無效）
	"${project_root}/scripts/disable_desktop_path_key.sh" "${build_tmp_dir}"
}

# 構建並導出（export_type: uab 默認 | layer）
build_and_export() {
	ll-builder build ${build_extra_args}
	local building_status=$?
	if [ "${building_status}" = "0" ]; then
		echo "Building success ! "
	else
		echo "Building failed ! "
		exit 1
	fi

	if [ "${export_type}" = "uab" ]; then
		ll-builder export
		local export_status=$?
		if [ "${export_status}" != "0" ]; then
			echo "Failed to export uab !"
			exit 1
		fi
		local binary_uab
		binary_uab=$(find "${build_tmp_dir}" -maxdepth 1 -type f -name "${ll_id}_${ll_version}_${linyaps_arch}_main.uab" | head -1)
		if [ -z "${binary_uab}" ]; then
			echo "Failed to build paks !"
			exit 1
		fi
		mv "${binary_uab}" "${output_dir}"
	else
		ll-builder export --no-develop --layer
		## Check layers
		local binary_layer
		binary_layer=$(find "${build_tmp_dir}" -type f -name "${ll_id}_${ll_version}_${linyaps_arch}_binary.layer" | head -1)
		if [ -z "${binary_layer}" ]; then
			echo "Failed to build paks !"
			exit 1
		else
			mv "${binary_layer}" "${output_dir}"
		fi
	fi
}

main() {
	init_global_data "$@"
	data_regroup_check
	build_dir_init
	build_pak

	## Clean up
	if [ -z "${auto_clean}" ] || [ "${auto_clean}" = "TRUE" ] || [ "${auto_clean}" = "true" ]; then
		rm -rf "${build_tmp_dir}"
	fi
}

# 被 source 時只載入函數（供測試使用），不執行 main
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
	main "$@"
	exit 0
fi
