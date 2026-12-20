#!/bin/bash
# 还原：移除所有注入，回到 WorkBuddy 原生界面。
# 用法：./restore.sh
#
# 原理：皮肤样式全部挂在 :root[data-wbskin="dsh"] 下，摘掉这个属性即完全失效；
# 再对每个模块调 destroy（清定时器 / rAF / 观察器 / 自建 DOM）并删掉样式标签。
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT/tools" || exit 1

PORT="${CDP_PORT:-9222}"

if ! curl -s -m 2 "http://127.0.0.1:$PORT/json/version" >/dev/null 2>&1; then
  echo "✘ CDP 未开启；WorkBuddy 未注入时本就不受影响。"
  exit 0
fi

CLEAN="(() => {
  const mods = ['__wbdsResize','__wbdsHide','__wbdsArchive','__wbdsStatus','__wbdsCredits',
                '__wbdsModeSync','__wbdsTasks','__wbdsSettings2','__wbdsSwitch'];
  for (const k of mods) { try { window[k]?.destroy?.(); } catch {} window[k] = null; }

  // 样式标签（含历史遗留 id）
  ['wb-dsh-skin', 'wbds-hide-style', 'wbds-control-style', 'wbds-style-row']
    .forEach((id) => document.getElementById(id)?.remove());

  // 自建节点（destroy 之后仍可能残留的）
  ['#wbds-settings2', '#wbds-credits-widget', '#wbds-resize-handle', '.wbds-mode-root',
   '.wbds-tasks-more', '.wbds-row-state', '.wbds-arc', '#wbds-toast']
    .forEach((sel) => document.querySelectorAll(sel).forEach((el) => el.remove()));

  // 标记属性
  ['data-wbds-archived', 'data-wbds-status', 'data-wbds-hide', 'data-wbds-over', 'data-wbds-empty']
    .forEach((a) => document.querySelectorAll('[' + a + ']').forEach((el) => el.removeAttribute(a)));

  const root = document.documentElement;
  root.style.removeProperty('--wbds-content-w');
  root.style.removeProperty('--wbds-sidebar-w');
  document.body.classList.remove('wbds-resizing');
  root.removeAttribute('data-wbskin');

  window.__wbdsHideObserver = null;
  window.__wbdsArchiveObserver = null;
  window.__wbdsCreditsData = undefined;
  window.__wbdsLaunch = null;
  try { localStorage.removeItem('wbds.credits.cache'); } catch {}
  return 'restored';
})()"

echo "→ 主窗口"
CDP_APP=main node cdp.mjs eval "$CLEAN" >/dev/null 2>&1 && echo "   已还原"

if CDP_APP=settings node cdp.mjs eval "1" >/dev/null 2>&1; then
  echo "→ 设置窗口"
  CDP_APP=settings node cdp.mjs eval "$CLEAN" >/dev/null 2>&1 && echo "   已还原"
fi

# 选择也复位，避免下次 apply 又自动挂回来
CDP_APP=main node cdp.mjs eval \
  "(() => { localStorage.removeItem('wbds.skin.mode'); return 1 })()" >/dev/null 2>&1

echo "✔ 已还原为原生界面（无残留样式、无残留 DOM）"
