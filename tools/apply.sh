#!/bin/bash
# 把 dsh 皮肤注入到 WorkBuddy 的各个窗口。
# 用法：./apply.sh            （按 localStorage 里的选择应用）
#      ./apply.sh dsh        （强制 dsh 风格）
#      ./apply.sh native     （强制原生）
#
# 注意：绝不能按 target 序号选窗口 —— 关掉设置窗口再打开，新窗口会排到列表
# 最前面，序号全变。一律按 data-window-app-id 判定（CDP_APP）。
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOLS="$ROOT/tools"
SKIN="$ROOT/skin"
cd "$TOOLS" || exit 1

MODE="${1:-}"
PORT="${CDP_PORT:-9222}"

if ! curl -s -m 2 "http://127.0.0.1:$PORT/json/version" >/dev/null 2>&1; then
  echo "✘ CDP 未开启（WorkBuddy 没带调试端口）。退出重开一次 WorkBuddy，或双击「修复皮肤.command」。"
  exit 1
fi

# 只算渲染进程页面（排除 service worker / iframe 等临时目标）
count_pages() {
  curl -s -m 2 "http://127.0.0.1:$PORT/json/list" | python3 -c '
import json, sys
try:
    ts = json.load(sys.stdin)
    print(len([t for t in ts if t.get("type") == "page" and "app.asar/renderer" in (t.get("url") or "")]))
except Exception:
    print(0)
'
}

if [ "$(count_pages)" -eq 0 ]; then
  echo "✘ 没有可注入的窗口"
  exit 1
fi

# 主窗口的脚本按固定顺序注入（mode-sync / launch 先挂皮肤属性，其余随后）。
# 每个脚本自己负责「先 destroy 旧实例再注册新实例」，重复调用安全。
run_main() { CDP_APP=main node cdp.mjs run "$1" >/dev/null 2>&1; }

echo "→ 主窗口"
CDP_APP=main node cdp.mjs css "$SKIN/main.css" || exit 1
if [ -n "$MODE" ]; then
  CDP_APP=main node cdp.mjs eval \
    "(() => { localStorage.setItem('wbds.skin.mode', '$MODE'); return 1 })()" >/dev/null 2>&1
fi
run_main "$SKIN/mode-sync.js"
run_main "$SKIN/launch.js"
run_main "$SKIN/hide.js"
run_main "$SKIN/resize.js"
run_main "$SKIN/archive.js"
run_main "$SKIN/status.js"
run_main "$SKIN/avatar.js"
# 本地头像（不进货）：用户自己的照片放这里，仓库默认保持占位图
[ -f "$SKIN/avatar.local.js" ] && run_main "$SKIN/avatar.local.js"
run_main "$SKIN/credits.js"
run_main "$SKIN/settings2.js"
run_main "$SKIN/tasks.js"
echo "   完成"

# 设置窗口（⌘,）：保持原生外观，只装一个自包含的「界面风格」开关。
# 它是切成原生后切回来的兜底入口（外观 → 全部主题里的一张 dsh 主题卡）。
echo "→ 设置窗口（原生外观 + 界面风格开关）"
if CDP_APP=settings node cdp.mjs eval "1" >/dev/null 2>&1; then
  CDP_APP=settings node cdp.mjs run "$SKIN/switch.js" >/dev/null 2>&1
  echo "   完成"
else
  echo "   未打开，跳过"
fi

echo "✔ 全部完成"
