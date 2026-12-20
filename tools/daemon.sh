#!/bin/bash
# WorkBuddy dsh 皮肤守护进程
#
# 由 LaunchAgent 周期拉起（plist 里 StartInterval=2s，launchd 可能再节流到 ~8s），
# 每次只做一轮判断就退出，不常驻。职责：
#   1. 保活 WORKBUDDY_REMOTE_DEBUGGING_PORT —— 从 Dock 双击启动也带调试端口
#   2. WorkBuddy 重启 / 开关窗口后，自动把皮肤补注入回去
#   3. 端口不通时自动带端口重启一次（只在安全窗口内，且有会话在跑时绝不重启）
#
# 踩过的坑都写在 .internal/AGENTS.md（进程识别、看门狗、重启闸门、健康检查误判…）。
# 这里保持流程线性、每段一个函数；新增能力请放到对应函数里，不要复制粘贴整段。
set -uo pipefail

# 整脚本硬超时：任何一个系统调用（launchctl / lsappinfo / osascript …）卡住，
# launchd 会一直认为 job "never exited"、不再拉起。到点让 perl 直接把脚本杀掉。
if [ -z "${DSH_ALARMED:-}" ]; then
  export DSH_ALARMED=1
  exec perl -e 'alarm 120; exec @ARGV' /bin/bash "$0" "$@"
fi

PORT=9222
PROJ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STATE="$HOME/.dsh-skin/state"          # 运行时状态放仓库外，仓库保持干净
LOG="$HOME/.dsh-skin/logs/daemon.log"
DB="$HOME/.workbuddy/workbuddy.db"
mkdir -p "$STATE" "$(dirname "$LOG")"

# shellcheck source=tools/lib.sh
. "$PROJ/tools/lib.sh"

log() { echo "$(date '+%F %T') $*" >>"$LOG"; }

state_get() { cat "$STATE/$1" 2>/dev/null; }
state_set() { printf '%s' "$2" >"$STATE/$1"; }

notify() {
  # $1=正文 $2=标题
  run_to 5 osascript -e "display notification \"$1\" with title \"$2\"" >/dev/null 2>&1 || true
}

# 后台重启入口。必须前台跑完：daemon 是 launchd 拉起的短命 job，`nohup ... &`
# 的子进程会随父进程一起被回收（实测脚本根本没执行）。用轻量版，
# cdp-relaunch.sh 会轮询 CDP 最长 100s，容易把 agent 卡在 xpcproxy。
submit_relaunch() {
  /bin/bash "$PROJ/tools/relaunch-quick.sh" >/dev/null 2>&1
}

# 有会话在跑时绝不重启：会打断用户的活；而且运行中退出会弹「确定退出？」确认框，
# AppleScript 的 quit 会卡到有人点掉为止，重启永远不成功。
busy_with_work() {
  [ -f "$DB" ] || return 1
  local n
  n=$(run_to 5 /usr/bin/sqlite3 -readonly "$DB" \
    "select count(*) from sessions where status='working' and deleted_at is null;" 2>/dev/null | tr -d ' \n')
  [ -n "${n:-}" ] && [ "$n" -gt 0 ] 2>/dev/null
}

# ---------- 1. 保活全局环境变量（Dock 启动也能带端口） ----------
# 没有权限就静默跳过 —— 后果只是「这次启动没带端口」。实际值记到 state/env-value，
# 因为沙箱里的自检读不到用户域的 launchctl getenv。
ensure_env() {
  local cur err
  cur=$(run_to 5 launchctl getenv WORKBUDDY_REMOTE_DEBUGGING_PORT 2>/dev/null)
  [ "${cur:-}" != "$(state_get env-value)" ] && state_set env-value "${cur:-}"
  [ "${cur:-}" = "$PORT" ] && return 0

  err=$(run_to 5 launchctl setenv WORKBUDDY_REMOTE_DEBUGGING_PORT "$PORT" 2>&1)
  if [ -z "${err:-}" ]; then
    log "setenv -> $PORT"
  elif [ "$(state_get setenv-err)" != "$err" ]; then   # 错误只记一次，避免刷日志
    log "setenv 失败：$err"
    state_set setenv-err "$err"
  fi
}

# ---------- 2. 端口不通：在安全窗口内自动带端口重启 ----------
# 两道窗口：① 进程刚起来 60 秒内；② 开机 15 分钟内（覆盖开机自启没继承到
# launchctl 环境变量的情况，每个开机周期只重启一次）。
# 构造「离上次重启超过 120 秒」「有预约时间 state/relaunch-at」等逻辑都收在这里。
handle_no_port() {
  local now pid_seen seen_pid seen_ts up boot up_sys boot_done last
  local fresh_app=0 fresh_boot=0 pending nudge now_i last_warn

  now=$(date +%s)

  # 进程存活时长：自己记「第一次看到这个 PID 的时间」（ps -p -o etimes= 在本机不合法）
  pid_seen=$(state_get pid-seen)
  seen_pid=${pid_seen%% *}
  seen_ts=${pid_seen##* }
  if [ "$seen_pid" != "$PID" ] || [ -z "${seen_ts:-}" ]; then
    state_set pid-seen "$PID $now"
    seen_ts=$now
  fi
  up=$((now - seen_ts))
  boot=$(wb_boot)
  up_sys=""
  [ -n "${boot:-}" ] && up_sys=$((now - boot))
  boot_done=$(state_get last-boot-relaunch)
  last=$(state_get last-relaunch)
  last=${last:-0}

  [ "$up" -lt 60 ] && fresh_app=1
  if [ -n "${up_sys:-}" ] && [ "$up_sys" -lt 900 ] && [ "$boot_done" != "$boot" ]; then
    fresh_boot=1
  fi

  # 2a. 刚启动就没端口 → 自动重启一次
  if { [ "$fresh_app" = 1 ] || [ "$fresh_boot" = 1 ]; } && [ $((now - last)) -gt 120 ]; then
    if busy_with_work; then
      log "有会话正在运行，暂不自动重启（等它跑完）"
      exit 0
    fi
    if [ "$fresh_boot" = 1 ]; then
      log "开机 ${up_sys}s 内检测到 WorkBuddy 无调试端口，自动带端口重启一次（本开机周期仅一次）"
      state_set last-boot-relaunch "$boot"
    else
      log "检测到启动未带端口（已运行 ${up}s），自动带端口重启一次"
    fi
    state_set last-relaunch "$now"
    notify "正在重启 WorkBuddy 以启用 dsh 皮肤，历史记录不会丢" "dsh 皮肤"
    submit_relaunch
    exit 0
  fi

  # 2b. 预约式重启：state/relaunch-at 存一个 epoch 时刻，到点带端口重启
  pending=$(state_get relaunch-at)
  if [ -n "${pending:-}" ] && [ "$pending" != "0" ] && [ "$now" -ge "$pending" ]; then
    if busy_with_work; then
      state_set relaunch-at "$((now + 60))"   # 推后一分钟再看
      exit 0
    fi
    rm -f "$STATE/relaunch-at"
    log "按预约时间带端口重启 WorkBuddy"
    state_set last-relaunch "$now"
    notify "正在重启 WorkBuddy 以启用 dsh 皮肤，历史记录不会丢" "dsh 皮肤"
    submit_relaunch
    exit 0
  fi

  # 2c. 已经错过自动窗口（开机很久 / 本周期已重启过）→ 只提醒一次，绝不擅自杀进程
  if [ "$boot_done" != "${boot:-}" ] && [ "$up" -gt 60 ]; then
    nudge="$STATE/nudge-$boot"
    if [ ! -f "$nudge" ]; then
      : >"$nudge"
      log "皮肤需要重启才能生效：本次启动没带调试端口，请 Cmd+Q 后重开一次 WorkBuddy"
      notify "本次启动没带调试端口，Cmd+Q 退出后重新打开 WorkBuddy 即可" "dsh 皮肤未生效"
    fi
  fi

  # 2d. 通用提示限流：每 30 分钟最多一次
  now_i=$(date +%s)
  last_warn=$(state_get warn-ts)
  last_warn=${last_warn:-0}
  if [ $((now_i - last_warn)) -gt 1800 ]; then
    log "WorkBuddy (PID=$PID) 正在无调试端口运行 —— 皮肤暂不可用。下次重启 WorkBuddy 时会自动带上端口。"
    state_set warn-ts "$now_i"
  fi
  exit 0
}

# ---------- 3. 端口通：按需注入 / 定期自愈 ----------
# 只数渲染进程页面：/json 里还会冒出 service worker、iframe、预览页等临时目标，
# 按全部目标计数会抖（1→2→5），以前因此整轮重注入 17 次、把旧 rAF 循环叠成 2fps。
count_windows() {
  curl -s -m 1 "http://127.0.0.1:$PORT/json" 2>/dev/null | python3 -c '
import json, sys
try:
    ts = json.load(sys.stdin)
    print(len([t for t in ts if t.get("type") == "page" and "app.asar/renderer" in (t.get("url") or "")]))
except Exception:
    print(0)
' 2>/dev/null || echo 0
}

# 每 60 秒刷新一次积分数据 + 自建设置页用的本地数据
refresh_credits() {
  local now last
  now=$(date +%s)
  last=$(state_get credits-ts); last=${last:-0}
  [ $((now - last)) -ge 60 ] || return 0
  state_set credits-ts "$now"
  run_to 20 node "$PROJ/tools/credits.mjs" >>"$LOG" 2>&1 || log "credits 刷新失败，60s 后重试"
  run_to 15 node "$PROJ/tools/localdata.mjs" >>"$LOG" 2>&1 || log "localdata 采集失败"
}

# 每 4 秒问一次页面：皮肤是否完整？设置窗口里的「界面风格」开关是否挂上？
health_check() {
  local now last health hskin hmode hcss hovl set_state
  now=$(date +%s)
  last=$(state_get health-ts); last=${last:-0}
  [ $((now - last)) -ge 4 ] || return 0
  state_set health-ts "$now"

  health=$(cd "$PROJ/tools" && run_to 8 env CDP_APP=main node cdp.mjs eval \
    "(() => { const m = localStorage.getItem('wbds.skin.mode') || ''; const s = document.documentElement.getAttribute('data-wbskin') || 'none'; const c = document.getElementById('wb-dsh-skin') ? 1 : 0; const o = document.getElementById('wbds-settings2') ? 1 : 0; return [s, m, c, o].join('|'); })()" \
    2>/dev/null | tr -d '"' | tr -d ' \n' || true)
  hskin=$(echo "$health" | cut -d'|' -f1)
  hmode=$(echo "$health" | cut -d'|' -f2)
  hcss=$(echo "$health" | cut -d'|' -f3)
  hovl=$(echo "$health" | cut -d'|' -f4)

  # 用户主动选原生时（native）绝不抢回来；只有选了 dsh 却缺块才重注入
  if [ "$hmode" != "native" ]; then
    if [ "$hskin" = "none" ] || [ "$hcss" = "0" ] || [ "$hovl" = "0" ]; then
      log "健康检查：皮肤不完整（skin=$hskin css=$hcss settings=$hovl mode=${hmode:-默认}），重新注入"
      rm -f "$STATE/signature"
    fi
  fi

  # 设置窗口（⌘,）的「界面风格」开关：窗口刚开时 React 还没渲染出主题网格，
  # apply.sh 那一次经常落空，这里补注入 switch.js。
  set_state=$(cd "$PROJ/tools" && run_to 8 env CDP_APP=settings node cdp.mjs eval \
    "typeof window.__wbdsSwitch" 2>/dev/null | tr -d '"' | tr -d ' \n' || true)
  if [ "$set_state" = "undefined" ]; then
    ( cd "$PROJ/tools" && run_to 12 env CDP_APP=settings node cdp.mjs run ../skin/switch.js >/dev/null 2>&1 ) \
      && log "健康检查：设置窗口缺「界面风格」开关，已补注入"
  fi
}

handle_open_port() {
  local win_count signature

  win_count=$(count_windows)
  signature="$PID-$win_count"

  # 前端命令队列（记忆编辑等）：页面写 localStorage['wbds.cmd']，这里执行并回写结果
  run_to 10 node "$PROJ/tools/cmd.mjs" >>"$LOG" 2>&1 || true

  refresh_credits
  health_check

  # 已注入且渲染窗口数没变 → 绝大多数情况走这里，开销只有两次 curl
  [ "$(state_get signature)" = "$signature" ] && exit 0

  cd "$PROJ" || exit 0
  if run_to 45 ./tools/apply.sh >/dev/null 2>&1; then
    state_set signature "$signature"
    rm -f "$STATE/warn-ts"
    log "已注入 PID=$PID windows=$win_count"
  else
    log "注入失败 PID=$PID windows=$win_count（下轮重试）"
  fi
}

# ---------- 主流程 ----------
ensure_env

PID=$(wb_pid)
if [ -z "${PID:-}" ]; then
  rm -f "$STATE/last-pid" "$STATE/last-count" 2>/dev/null
  exit 0
fi

if ! curl -s -m 1 "http://127.0.0.1:$PORT/json/version" >/dev/null 2>&1; then
  handle_no_port
fi

handle_open_port
