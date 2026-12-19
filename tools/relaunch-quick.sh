#!/bin/bash
# 轻量重启：只做「退出 → 用已设好的环境变量拉起」，不等待、不轮询。
# 与 cdp-relaunch.sh 的区别：那个要等 CDP 就绪（最长 60s+40s），跑在 launchd
# 的短命 job 里会把 job 拖成几十秒，容易把 agent 卡在 xpcproxy 状态
# （2026-11-30 就是这么挂的）。这里最多 8 秒。
set -u
PORT="${PORT:-9222}"
APP="${WORKBUDDY_APP:-/Applications/WorkBuddy.app}"
LOG="$HOME/.dsh-skin/logs/relaunch.log"
mkdir -p "$(dirname "$LOG")"

run_to() { local secs="$1"; shift; perl -e 'alarm shift; exec @ARGV' "$secs" "$@"; }

echo "===== $(date '+%F %T') 快速重启 =====" >>"$LOG"

# 环境变量在位，open 启动的应用会继承
run_to 5 launchctl setenv WORKBUDDY_REMOTE_DEBUGGING_PORT "$PORT" 2>/dev/null

# 每一步都写日志 + 套超时：应用在运行中退出会弹确认框，osascript 的 quit
# 会卡到有人点掉为止（12-06 就卡在这里，日志停在标题就没了下文）
echo "→ 请求退出" >>"$LOG"
run_to 6 osascript -e 'tell application "WorkBuddy" to quit' >/dev/null 2>&1 \
  || echo "  osascript 超时/失败，改用 pkill" >>"$LOG"
# 拿主进程 PID：同 daemon.sh，不用 pgrep -f（5.13 起 argv[0] 只有 "Electron"）
wb_pid() {
  lsappinfo list 2>/dev/null \
    | grep -A4 'bundleID="com.tencent.workbuddy.mac"' \
    | grep -oE 'pid = [0-9]+' | head -1 | grep -oE '[0-9]+'
}
for _ in $(seq 1 16); do
  P=$(wb_pid); [ -z "$P" ] && break
  kill -0 "$P" 2>/dev/null || break
  sleep 0.5
done
P=$(wb_pid)
[ -n "$P" ] && run_to 5 kill "$P" 2>/dev/null
sleep 1
echo "→ 已发送退出信号" >>"$LOG"

run_to 8 open -a "$APP" >/dev/null 2>&1
echo "→ 已重新拉起（env=$(launchctl getenv WORKBUDDY_REMOTE_DEBUGGING_PORT)）" >>"$LOG"
exit 0
