/**
 * WorkBuddy · dsh 皮肤 · 精简界面（隐藏指定入口）
 *
 * 做法：用 JS 按文本/选择器给目标元素打 data-wbds-hide 标记，
 * 再由一条 CSS 统一 display:none。这样 React 重渲染换了节点也能自动补上。
 *
 * 安全性要点：
 *  · 只加属性，不删 DOM、不重建节点 —— 避免触发 MutationObserver 死循环
 *  · 全部规则挂在 :root[data-wbskin="dsh"] 下，切回原生立即恢复
 *  · 用户区可以整块隐藏：设置仍可用 ⌘, 打开（已实测），另可用 restore.sh 兜底
 */

try { window.__wbdsHide?.destroy?.(); } catch (e) { console.warn('[wbds] teardown failed', e); }  // 重注入先断旧实例，避免观察器绑在旧闭包上

window.__wbdsHide = (() => {
  const STYLE_ID = 'wbds-hide-style';
  const ATTR = 'data-wbds-hide';

  const CSS = `
  :root[data-wbskin="dsh"] [${ATTR}] { display: none; }
  /* 品牌区隐藏后，头部多余的下方留白收掉 */
  :root[data-wbskin="dsh"] .conversation-list-header:has(.conversation-list-logo-row[${ATTR}]) {
    padding-bottom: 0;
  }
  `;

  /* 设置页：按导航项文本隐藏 */
  const NAV_HIDE = [
    '个性化', '个人主页', '快捷键',
    '智能体', '模型', '助理', '设备连接', '对话流',
    '应用管理', '安全中心', '关于', '获取帮助',
  ];

  /* 主窗口侧栏的六个入口：各自可以在自建设置页里开关（外观 → 侧栏栏目）。
     默认值 = 皮肤一直以来的取舍：只留「新建任务 / 定时任务」，
     其余四个（助理、专家·技能·连接器、资料库、更多）默认收起。 */
  const LS_TABS = 'wbds.sidebar.tabs';
  /* WorkBuddy 5.11 把第六项「更多」换成了「发现」，两套都留着：
     旧版匹配不到 发现、新版匹配不到 更多，互不影响。 */
  const TAB_DEFS = [
    { key: 'new', label: '新建任务', match: '新建任务', def: 1 },
    { key: 'assistant', label: '助理', match: '助理', def: 0 },
    { key: 'experts', label: '专家·技能·连接器', match: '专家', def: 0 },
    { key: 'cron', label: '定时任务', match: '定时任务', def: 1 },
    { key: 'library', label: '资料库', match: '资料库', def: 0 },
    { key: 'discover', label: '发现', match: '发现', def: 1 },
    { key: 'more', label: '更多', match: '更多', def: 0 },
  ];
  const defaultTabs = () => Object.fromEntries(TAB_DEFS.map((d) => [d.key, d.def]));
  const readTabs = () => {
    let raw = null;
    try { raw = JSON.parse(localStorage.getItem(LS_TABS) || 'null'); } catch { raw = null; }
    return { ...defaultTabs(), ...(raw && typeof raw === 'object' ? raw : {}) };
  };

  /* 主窗口：按选择器隐藏 */
  const SEL_HIDE = [
    '.conversation-list-logo-row',          // WorkBuddy / V5.9.3 / 发现应用
    '.conversation-list-footer',            // 底部整块用户区（头像 + 手机号 + 铃铛 + 设备图标）
    '.conversation-input-area__disclaimer', // 内容由 AI 生成，请核实重要信息
    '.conversation-list-topbar button[aria-label="筛选"]', // 侧栏顶部漏斗（筛选）
    '.workbuddy-topbar button[aria-label="分享"]',         // 右上角分享箭头
  ];

  const isSettings = document.documentElement.dataset.windowAppId === 'settings';

  const mark = (el) => {
    if (el && el.getAttribute(ATTR) !== '1') el.setAttribute(ATTR, '1');
  };

  const ensureStyle = () => {
    let st = document.getElementById(STYLE_ID);
    if (!st) {
      st = document.createElement('style');
      st.id = STYLE_ID;
      document.head.appendChild(st);
    }
    if (st.textContent !== CSS) st.textContent = CSS;
  };

  const apply = () => {
    ensureStyle();

    if (isSettings) {
      for (const el of document.querySelectorAll('.settings-navigation__item')) {
        const t = (el.innerText || '').trim();
        if (NAV_HIDE.includes(t)) mark(el);
      }
      // 整组都被隐藏时（如"关于/获取帮助"），把分组标题和分割线一起去掉，
      // 否则导航底部会留一条孤立的分割线
      for (const g of document.querySelectorAll('.settings-navigation__group')) {
        const items = [...g.querySelectorAll('.settings-navigation__item')];
        const alive = items.filter((el) => el.getAttribute(ATTR) !== '1');
        if (items.length && !alive.length) mark(g);
        else if (g.getAttribute(ATTR) === '1') g.removeAttribute(ATTR);
      }
    } else {
      /* 侧栏入口：按用户开关逐个决定显隐（要能反向"显示回来"，
         所以这里是 add/remove 成对处理，不是只 mark） */
      const tabs = readTabs();
      for (const el of document.querySelectorAll('.conversation-list-tab-button')) {
        const t = (el.innerText || '').trim();
        const def = TAB_DEFS.find((d) => t.startsWith(d.match));
        if (!def) continue;
        if (tabs[def.key] ? true : false) {
          if (el.getAttribute(ATTR) === '1') el.removeAttribute(ATTR);
        } else {
          mark(el);
        }
      }
      /* 回复末尾那三行「下一步建议」气泡（带 ↗ 的整宽圆角按钮）：
         用户 11-30 明确不要。它只在最后一条回复后短暂出现，类名是 CSS Module
         的 hash、文案又是模型生成的，没法按选择器或文本命中 —— 按形状认：
         容器里 2~5 个直接子元素，每个都是指针手势的按钮/链接，
         都带一个 svg 箭头、文字 1~90 字、圆角 ≥ 16。
         （原先要求 ≥6 字，结果出现「好了 ↗」这种短建议时整组判定失败、
         三个气泡全露出来 — 用户 12-26 截图。空文本的图标按钮仍会被排除。）
         只扫最后一条消息、只下一层，开销可控。 */
      const list = document.querySelector('.cr-message-list');
      const lastMsg = list && list.lastElementChild;
      if (lastMsg) {
        for (const box of lastMsg.querySelectorAll('div')) {
          if (box.children.length < 2 || box.children.length > 5) continue;
          const kids = [...box.children];
          const ok = kids.every((k) => {
            const t = (k.textContent || '').trim();
            if (t.length < 1 || t.length > 90) return false;
            if (!k.querySelector('svg')) return false;
            if (!k.matches('button, a, [role="button"]') && getComputedStyle(k).cursor !== 'pointer') return false;
            return parseFloat(getComputedStyle(k).borderRadius) >= 16;
          });
          if (!ok) continue;
          /* 再收一道：整块文字不能太长、不能含代码块/图片/表格，
             免得误伤正文里的卡片组 */
          if ((box.textContent || '').trim().length > 400) continue;
          if (box.querySelector('pre, table, img, [class*="artifact"]')) continue;
          mark(box);
        }
      }

      for (const sel of SEL_HIDE) {
        for (const el of document.querySelectorAll(sel)) mark(el);
      }

      /* 消息页脚的免责声明：「已消耗 ◇ 10.33 │ AI 生成内容辅决策，关键结论仍建议
         人工复核」。文案由服务端下发、类名不稳定（用户 11-30 要求关掉），
         所以在页脚容器里按文本命中打标记，连同它旁边那个分隔符一起隐藏。
         限制长度，避免把整块容器误判。 */
      for (const foot of document.querySelectorAll('[class*="finished-footer"], [class*="_feedback_"]')) {
        let hit = false;
        for (const el of foot.children) {
          const t = (el.textContent || '').trim();
          if (!t || t.length > 120) continue;
          if (/AI\s*生成内容|人工复核|辅决策/.test(t)
            || /^仅显示最近\s*\d+\s*条[（(]共\s*\d+\s*条[)）]$/.test(t)) {
            mark(el);
            hit = true;
          }
        }
        if (hit) {
          for (const el of foot.children) {
            if (!el.hasAttribute(ATTR) && (el.textContent || '').trim() === '|') mark(el);
          }
        }
      }
    }
  };

  /* 防抖：React 重渲染时 MutationObserver 可能高频触发 */
  let timer = null;
  const schedule = () => {
    if (timer) return;
    timer = setTimeout(() => { timer = null; apply(); }, 120);
  };

  apply();

  const obs = new MutationObserver(schedule);
  obs.observe(document.body, { childList: true, subtree: true });
  window.__wbdsHideObserver = obs;

  // 兜底轮询：有些重渲染不会触发 childList（只改属性/文本），
  // 或者观察器在页面重挂载时漏掉一拍，2 秒补一次标记（mark 是幂等的）
  const interval = setInterval(apply, 2000);

  /* 自建设置页在另一个窗口写 localStorage 改侧栏栏目开关，
     主窗口靠 storage 事件立刻跟上（不用等轮询）。 */
  const onStorage = (e) => {
    if (e.key === null || e.key === LS_TABS) schedule();
  };
  window.addEventListener('storage', onStorage);

  const count = () => document.querySelectorAll(`[${ATTR}]`).length;

  const destroy = () => {
    obs.disconnect();
    clearInterval(interval);
    clearTimeout(timer);
    window.removeEventListener('storage', onStorage);
    if (window.__wbdsHideObserver === obs) window.__wbdsHideObserver = null;
  };

  return {
    window: isSettings ? 'settings' : 'main',
    hidden: count(),
    tabs: isSettings ? null : readTabs(),
    apply,
    destroy,
  };
})();
