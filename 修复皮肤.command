#!/bin/bash
# 双击即可：重装守护进程（LaunchAgent）+ 带调试端口重启 WorkBuddy。
# 用于「开机后皮肤不生效」「守护进程被卸载」这类情况。
cd "$(dirname "$0")" || exit 1
clear
echo "== dsh 皮肤 · 修复 =="
echo
bash ./install.sh --relaunch
echo
echo "----------------------------------------"
echo "完成。可以关掉这个窗口了（关掉不影响皮肤）。"
read -r -n 1 -s -p "按任意键关闭…"
echo
