#!/usr/bin/env bash
# 资源导入，失败即失败。
#
# 为什么需要它：截图工作流里原本是
#
#     godot --headless --path . --import > log 2>&1 || true
#     godot --headless --editor --path . --quit > log 2>&1 || true
#     grep -E "SCRIPT ERROR|Parse Error" log | head -n 20 || true
#
# 三步全部 `|| true`。于是资源导入失败——纹理没了、场景解析不了、脚本编译不过——
# 整个 job 仍然是绿的，截出来的是空房间或者旧图标，而报告说成功。
# 截图是渲染工作的唯一证据，证据生产环节不许静默失败。
#
# 用法（在已经安装 Godot 并在仓库根目录的 job 里）：
#
#     bash tools/ci_import_assets.sh "${RUNNER_TEMP}"
#
# 退出码非零 = 导入失败，调用方不要加 `|| true`。

set -uo pipefail

log_dir="${1:-${RUNNER_TEMP:-/tmp}}"
mkdir -p "${log_dir}"
import_log="${log_dir}/import-1.log"
editor_log="${log_dir}/import-2.log"
failed=0

# 第一步：无编辑器的资源导入。它自己非零就说明有资源没导进来。
if ! godot --headless --path . --import > "${import_log}" 2>&1; then
	echo "::error title=import::godot --headless --import exited non-zero"
	failed=1
fi

# 第二步：编辑器级导入。有些资源只有编辑器路径会处理（自定义 importer、
# 生成的 sidecar）；这一步失败同样不可接受。
if ! godot --headless --editor --path . --quit > "${editor_log}" 2>&1; then
	echo "::error title=import::godot --headless --editor --quit exited non-zero"
	failed=1
fi

# 退出码不可靠的情况：引擎对某些资源只往日志里打错误然后返回 0。
# 这三类错误任何一种都意味着「后面拍到的画面不可信」。
if grep -qE "SCRIPT ERROR|Parse Error|Failed to load resource" "${editor_log}"; then
	grep -E "SCRIPT ERROR|Parse Error|Failed to load resource" "${editor_log}" \
		| head -n 20 | cut -c1-500 \
		| while IFS= read -r line; do echo "::error title=import error::${line}"; done
	failed=1
fi

if [ "${failed}" -ne 0 ]; then
	echo "--- import log tail ---"
	tail -n 40 "${editor_log}" | cut -c1-400 || true
	echo "--- first import log tail ---"
	tail -n 20 "${import_log}" | cut -c1-400 || true
	exit 1
fi

echo "import OK (${import_log}: $(grep -c . "${import_log}" || true) line(s))"
