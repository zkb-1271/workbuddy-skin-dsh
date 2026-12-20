/**
 * WorkBuddy · dsh 皮肤 · 正文宽度可拖拽
 *
 * 背景：`.cr-message-list__content` 的宽度是 React 写死的内联
 * `max-width: 800.8px`（跟随窗口算出来的），CSS 改不动，只能 !important 压。
 * 这里把它改成读 CSS 变量 --wbds-content-w，再用一个手柄去改这个变量。
 *
 * 手柄放在正文右边缘；因为正文是居中的，向右拖 dx 等于宽度 +2dx。
 * 双击手柄回到默认值。宽度存 localStorage。
 */

window.__wbdsResize = (() => {
  const KEY = 'wbds.content.width';
  const HANDLE_ID = 'wbds-resize-handle';
  const DEFAULT = 1000;
  const MIN = 520;

  const root = document.documentElement;

  /* 单实例护栏：重注入时旧实例的 rAF 循环必须立刻失效。
     2026-12-20：daemon 每次窗口数变化都会重跑 apply.sh，而 resize.js 既没有
     destroy、rAF 又永远续帧 —— 每次重注入就多一个 60fps 的布局读取循环，
     十几次之后主窗口掉到 ~2fps（用户报「操作很卡」）。 */
  window.__wbdsResizeGen = (window.__wbdsResizeGen || 0) + 1;
  const GEN = window.__wbdsResizeGen;
  const alive = () => window.__wbdsResizeGen === GEN;

  const readWidth = () => {
    const v = parseInt(localStorage.getItem(KEY) || '', 10);
    return Number.isFinite(v) ? v : DEFAULT;
  };

  /* 只用 max-width 约束，**不要**按可用宽度去 clamp 变量本身：
     右侧面板一开，可用宽度会临时变小，clamp 出来的小值会被存进 localStorage，
     关掉面板后正文就永远回不去了（这个 bug 就是这么来的）。
     max-width 本身只会「封顶」，容器变窄时元素自然跟着窄，不需要我们算。 */
  const apply = (w, persist = true) => {
    const clamped = Math.max(MIN, Math.round(w));
    root.style.setProperty('--wbds-content-w', clamped + 'px');
    if (persist) {
      try { localStorage.setItem(KEY, String(clamped)); } catch {}
    }
    const h = document.getElementById(HANDLE_ID);
    if (h) h.dataset.width = String(clamped);
    return clamped;
  };

  const ensureHandle = () => {
    let h = document.getElementById(HANDLE_ID);
    if (h) return h;

    h = document.createElement('div');
    h.id = HANDLE_ID;
    h.innerHTML = '<span class="wbds-grip"></span>';
    document.body.appendChild(h);

    let dragging = false;
    let startX = 0;
    let startW = 0;

    h.addEventListener('pointerdown', (e) => {
      dragging = true;
      startX = e.clientX;
      startW = readWidth();
      h.setPointerCapture(e.pointerId);
      document.body.classList.add('wbds-resizing');
      e.preventDefault();
    });

    h.addEventListener('pointermove', (e) => {
      if (!dragging) return;
      // 正文居中：右边界右移 dx，左右各扩 dx，总宽 +2dx
      apply(startW + (e.clientX - startX) * 2);
    });

    const end = (e) => {
      if (!dragging) return;
      dragging = false;
      document.body.classList.remove('wbds-resizing');
      try { h.releasePointerCapture(e.pointerId); } catch {}
    };
    h.addEventListener('pointerup', end);
    h.addEventListener('pointercancel', end);

    h.addEventListener('dblclick', () => apply(DEFAULT));

    return h;
  };

  /* 侧栏展开宽度同步到 --wbds-sidebar-w：
     原生悬停预览面板是写死 264px 的，比展开态窄，行内容会被挤断；
     CSS 里用这个变量让预览面板按展开态同宽渲染。用户拖过侧栏宽度也能跟上。 */
  let lastSbW = 0;
  const syncSidebarW = () => {
    const sb = document.querySelector('.conversation-sidebar');
    if (!sb) return;
    const w = Math.round(sb.getBoundingClientRect().width);
    if (w > 120 && w !== lastSbW) {
      lastSbW = w;
      root.style.setProperty('--wbds-sidebar-w', w + 'px');
    }
  };

  /* 跟随正文右边界。每帧读一次 rect，位置没变就不写 style。 */
  let lastKey = '';
  let rafId = 0;
  const schedule = () => {
    if (rafId || !alive()) return;
    rafId = requestAnimationFrame(() => { rafId = 0; follow(); });
  };
  const follow = () => {
    if (!alive()) return;
    const content = document.querySelector('.cr-message-list__content');
    const h = ensureHandle();
    syncSidebarW();

    /* 切原生时手柄必须收起：它自身的样式全在 data-wbskin 作用域里，
       样式一撤就变成一条 9px 宽、几千像素高的隐形条，会挡住正文的点击。 */
    if (document.documentElement.getAttribute('data-wbskin') !== 'dsh') {
      if (h.style.display !== 'none') h.style.display = 'none';
      schedule();
      return;
    }

    /* 右侧面板打开时，正文会变得很窄，而且面板自带一条拖拽 sash（x≈正文右缘），
       我的手柄正好压在它上面会把 sash 挡住 —— 这时直接隐藏手柄。 */
    /* 面板开了就要收起手柄：它是 9px 宽、z-40、贴着正文右缘，正好压在原生
       「面板边界」拖拽条（layout-resize-handle--left，4px、z-10）上，
       用户拖面板宽度时抓到的其实是我们的手柄 → 变成改正文宽度（被窗口卡住
       动不了）=「面板侧栏无法动」（2026-12-19）。
       5.13 起外层类名从 .detail-panel 换成 .detail-panel-container，
       旧判断拿不到 → 手柄一直留在上面。这里多认几个 + 用原生左边界条兜底。 */
    let panelOpen = false;
    for (const sel of ['.detail-panel', '.detail-panel-container', '.artifacts-workbench-panel', '.browser-workbench']) {
      const el = document.querySelector(sel);
      if (el && el.getBoundingClientRect().width > 0) { panelOpen = true; break; }
    }
    if (!panelOpen) {
      const sash = document.querySelector('.layout-resize-handle--left');
      panelOpen = !!sash && sash.getBoundingClientRect().width > 0;
    }
    if (panelOpen) {
      if (h.style.display !== 'none') h.style.display = 'none';
      schedule();
      return;
    }

    if (content) {
      const r = content.getBoundingClientRect();
      const key = `${Math.round(r.right)}-${Math.round(r.top)}-${Math.round(r.height)}`;
      if (r.width > 0 && key !== lastKey) {
        lastKey = key;
        h.style.display = '';
        h.style.left = Math.round(r.right) - 4 + 'px';
        h.style.top = Math.round(r.top) + 'px';
        h.style.height = Math.round(r.height) + 'px';
      }
    } else if (h.style.display !== 'none') {
      h.style.display = 'none';
    }
    schedule();
  };

  const initial = apply(readWidth(), false);
  schedule();
  /* 窗口在后台（visibilityState=hidden）时 rAF 会被浏览器完全暂停，
     面板开关后上面的判断就一直不跑、手柄留在原地挡住面板边。定时器即使被
     节流也还会触发，兜底跑一遍。（2026-12-19 验证时就是 hidden 状态） */
  const timer = setInterval(() => {
    if (alive() && document.visibilityState !== 'visible') follow();
  }, 800);

  return {
    width: initial,
    destroy() {
      window.__wbdsResizeGen += 1;       // 旧回调全部失效
      cancelAnimationFrame(rafId);
      rafId = 0;
      clearInterval(timer);
      document.getElementById(HANDLE_ID)?.remove();
    },
  };
})();
