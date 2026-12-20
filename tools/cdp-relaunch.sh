#!/bin/bash
# 退出 WorkBuddy → 带调试端口重新拉起 → 轮询确认 CDP 就绪。
# 手动场景用（install.sh --relaunch / 修复皮肤.command）；daemon 用的是轻量版 relaunch-quick.sh。
#
# 两种启动方式依次尝试：
#   1) 内联环境变量直接执行二进制 —— 进程级继承，不经过 LaunchServices/launchd，最可靠
#   2) launchctl setenv + open -a
set -u
PORT="${PORT:-9222}"
APP="${WORKBUDDY_APP:-/Applications/WorkBuddy.app}"
BIN="$APP/Contents/MacOS/Electron"
LOG="$HOME/.dsh-skin/logs/relaunch.log"
mkdir -p "$(dirname "$LOG")"

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

# 直接追加写文件，不走 tee 管道——进程被杀也不会丢已打印的行
exec >>"$LOG" 2>&1

echo "===== $(date '+%F %T') cdp-relaunch 启动 (pid $$) ====="

# ---------- 1. 退出当前 WorkBuddy ----------
echo "→ 退出 WorkBuddy（本会话会中断，重启后在历史里恢复）"
run_to 8 osascript -e 'tell application "WorkBuddy" to quit' >/dev/null 2>&1 || true
for _ in $(seq 1 30); do
  [ -z "$(wb_pid)" ] && break
  sleep 0.5
done
if [ -n "$(wb_pid)" ]; then
  echo "  osascript 未生效，改用 kill"
  P=$(wb_pid)
  run_to 5 kill "$P" >/dev/null 2>&1 || true
  sleep 3
fi
if [ -n "$(wb_pid)" ]; then
  echo "✘ 无法退出 WorkBuddy，中止。请手动 Cmd+Q 后重跑。"
  exit 1
fi
echo "✔ 已退出"

# ---------- 2. 工具函数 ----------
wait_cdp() {
  local n=${1:-60}
  for _ in $(seq 1 "$n"); do
    if curl -s -m 1 "http://127.0.0.1:$PORT/json/version" 2>/dev/null | grep -q webSocketDebuggerUrl; then
      return 0
    fi
    sleep 0.5
  done
  return 1
}

report_ok() {
  echo "✔ CDP 就绪: http://127.0.0.1:$PORT"
  curl -s "http://127.0.0.1:$PORT/json/version"; echo
  echo "  可注入页面数: $(curl -s "http://127.0.0.1:$PORT/json" | grep -c '"type": "page"')"
  echo "  结束时间: $(date '+%F %T')"
  exit 0
}

# ---------- 3. 方式一：内联环境变量 + 直接执行二进制 ----------
echo "→ 方式一：内联环境变量 + 直接执行二进制"
nohup env WORKBUDDY_REMOTE_DEBUGGING_PORT="$PORT" "$BIN" >/tmp/wb-cdp-stdout.log 2>&1 &
disown 2>/dev/null || true
if wait_cdp 60; then
  report_ok
fi
echo "  方式一未起端口（WorkBuddy 可能已在运行或启动失败），查看 /tmp/wb-cdp-stdout.log"

# ---------- 4. 方式二：launchctl setenv + open ----------
echo "→ 方式二：launchctl setenv + open"
run_to 5 launchctl setenv WORKBUDDY_REMOTE_DEBUGGING_PORT "$PORT" 2>/dev/null
echo "  setenv 后 getenv = $(launchctl getenv WORKBUDDY_REMOTE_DEBUGGING_PORT)"
P=$(wb_pid)
[ -n "$P" ] && run_to 5 kill "$P" >/dev/null 2>&1
sleep 2
run_to 8 open -a "$APP" >/dev/null 2>&1
if wait_cdp 40; then
  report_ok
fi

echo "✘ 两种方式都失败。诊断信息："
echo "  launchctl getenv = $(launchctl getenv WORKBUDDY_REMOTE_DEBUGGING_PORT)"
echo "  进程 PID: $(wb_pid)"
echo "  标准输出尾部: $(tail -5 /tmp/wb-cdp-stdout.log 2>/dev/null)"
exit 1
