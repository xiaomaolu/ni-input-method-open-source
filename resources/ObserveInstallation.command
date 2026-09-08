#!/bin/bash
set -u
DIAGNOSTIC_ROOT="$(cd "$(dirname "$0")" && pwd)"
DIAGNOSTIC_TOOL="$DIAGNOSTIC_ROOT/诊断工具/NiInputSourceDiagnostics"
printf '%s\n' 'Ni 安装过程记录（5 分钟，只读）' \
    '先等待“监听已就绪”，再手动打开本磁盘映像中的安装包。' \
    '不会自动安装、启用、切换或修复输入法，不记录输入内容或密钥。' \
    '安装后请查看菜单并截图；不要立即删除重加、重启或点击修复。'
if [[ -x "$DIAGNOSTIC_TOOL" ]]; then
    "$DIAGNOSTIC_TOOL" --installation
    diagnostic_status=$?
else
    printf '%s\n' '找不到诊断工具；请保留本文件与“诊断工具”文件夹在同一目录。' >&2
    diagnostic_status=1
fi
if [[ "$diagnostic_status" == 0 ]]; then
    printf '%s\n' '记录结束。请保留上方日志目录，与安装后的菜单截图一起提供给开发者。' \
        '如果安装还未完成，请完成后再运行“采集诊断日志.command”，并说明超出了记录窗口。'
else
    printf '%s\n' '记录未完成。请保留错误信息和已有日志，不要反复安装。' >&2
fi
if [[ -t 0 ]]; then
    read -r -p '按回车关闭窗口。' unused_reply
fi
exit "$diagnostic_status"
