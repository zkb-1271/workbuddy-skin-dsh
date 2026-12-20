#!/bin/bash
# WorkBuddy 皮肤脚本共用的小工具。由 daemon.sh / relaunch-quick.sh / cdp-relaunch.sh source。

BUNDLE_ID="com.tencent.workbuddy.mac"

# macOS 没有 timeout(1)；用 perl 的 alarm 给外部命令套硬超时。
# （daemon 由 launchd 拉起，任何命令卡住都会把整个 job 拖成 "never exited"。）
run_to() {
  local secs="$1"; shift
  perl -e 'alarm shift; exec @ARGV' "$secs" "$@"
}

# WorkBuddy 主进程 PID。统一走 lsappinfo —— 不能用 pgrep -f 匹配可执行路径：
# 5.13 起主进程 argv[0] 只是 "Electron"，不含 /Applications/... 前缀，pgrep 永远空。
wb_pid() {
  lsappinfo list 2>/dev/null \
    | grep -A4 "bundleID=\"$BUNDLE_ID\"" \
    | grep -oE 'pid = [0-9]+' \
    | head -1 \
    | grep -oE '[0-9]+'
}

# 开机时间戳（epoch 秒）。注意 sysctl 输出里 "usec = ..." 也含 "sec = "，
# 必须整词匹配 "sec = " 再取第一个，否则会取到 usec 算成天文数字。
wb_boot() {
  sysctl -n kern.boottime 2>/dev/null | grep -o 'sec = [0-9]*' | head -1 | grep -o '[0-9]*'
}
