#!/bin/bash
set -u
DIAGNOSTIC_ROOT="$(cd "$(dirname "$0")" && pwd)"
DIAGNOSTIC_TOOL="$DIAGNOSTIC_ROOT/诊断工具/NiInputSourceDiagnostics"
printf '%s\n' '正在采集 Ni 输入法诊断日志。右上角没有 Ni 也可以使用。' \
    '此操作不会安装、启用或切换输入法，不采集输入内容或 API Key。'
if [[ -x "$DIAGNOSTIC_TOOL" ]]; then
    "$DIAGNOSTIC_TOOL" 0
    diagnostic_status=$?
else
    printf '%s\n' '找不到诊断工具；请保留本文件与“诊断工具”文件夹在同一目录。' >&2
    diagnostic_status=1
fi
if [[ "$diagnostic_status" == 0 ]]; then
    printf '%s\n' '采集完成。请将上方显示的日志目录提供给开发者。'
else
    printf '%s\n' '采集未完成。请保留此窗口中的错误信息。' >&2
fi
if [[ -t 0 ]]; then
    read -r -p '按回车关闭窗口。' unused_reply
fi
exit "$diagnostic_status"
