#!/bin/bash
# 轻量重启：退出 WorkBuddy → 用已设好的环境变量重新拉起，不等待、不轮询。
# 供 daemon 在「无调试端口」的安全窗口里调用（最多 ~8 秒，不会把 launchd job 拖长）。
# cdp-relaunch.sh 会轮询 CDP 最长 100s，只用于 install.sh --relaunch 的手动场景。
set -u
PORT="${PORT:-9222}"
APP="${WORKBUDDY_APP:-/Applications/WorkBuddy.app}"
LOG="$HOME/.dsh-skin/logs/relaunch.log"
mkdir -p "$(dirname "$LOG")"

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

echo "===== $(date '+%F %T') 快速重启 =====" >>"$LOG"

# 环境变量在位，open 启动的应用会继承
run_to 5 launchctl setenv WORKBUDDY_REMOTE_DEBUGGING_PORT "$PORT" 2>/dev/null

# 每一步都写日志 + 套超时：应用在运行中退出会弹确认框，osascript 的 quit
# 会卡到有人点掉为止（12-06 日志停在标题就没下文，就是卡在这）。
echo "→ 请求退出" >>"$LOG"
run_to 6 osascript -e 'tell application "WorkBuddy" to quit' >/dev/null 2>&1 \
  || echo "  osascript 超时/失败，改用 kill" >>"$LOG"

for _ in $(seq 1 16); do
  P=$(wb_pid)
  [ -z "$P" ] && break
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
