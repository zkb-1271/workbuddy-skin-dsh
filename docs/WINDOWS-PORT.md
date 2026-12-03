# 移植到 Windows —— 给 Windows 上的 WorkBuddy 的执行说明

> 这份文件既是文档，也是可以直接丢给 Windows 那边 WorkBuddy 的任务说明。
> 仓库：https://github.com/zkb-1271/workbuddy-skin-dsh （公开，可直接 clone）

## 这个项目是什么

给 WorkBuddy 桌面端（Electron）套一层外部皮肤：**不改应用本体**，通过调试端口
（CDP）把 CSS/JS 注入渲染进程。macOS 上已经跑通，包含：

- 视觉：`skin/main.css`（全局样式，挂在 `:root[data-wbskin="dsh"]` 下）
- 行为：`skin/*.js`（隐藏冗余入口、归档按钮、积分条、运行状态齿轮、自建设置页…）
- 平台层：`tools/*.sh` + LaunchAgent（注入、开机守护、重启应用）

**Windows 要做的**：复用 `skin/`，重写 `tools/` 里依赖 macOS 的那部分。

## 第一步：先探明环境，不要急着写代码

1. 找 WorkBuddy 安装路径与主程序名（常见 `%LOCALAPPDATA%\Programs\WorkBuddy\WorkBuddy.exe`）。
2. 验证调试端口可用：带 `--remote-debugging-port=9222` 启动后
   `curl http://127.0.0.1:9222/json/version` 应返回 JSON。
3. 查 node：`node -v`；没有的话看 `%USERPROFILE%\.workbuddy\binaries\node\`。
4. `git clone` 仓库，读 `README.md` 与 `.internal/AGENTS.md`（踩坑记录全在里面：
   DOM 结构、hash 类名、注入顺序、什么能改什么不能改）。

## 第二步：最小可用（先证明 UI 能跑）

- `tools/win/apply.ps1`：等价于 `tools/apply.sh`，注入顺序必须一致：
  `main.css` → `mode-sync.js` → `launch.js` → `hide.js` → `resize.js` →
  `archive.js` → `status.js` → `avatar.js` → `credits.js` → `settings2.js` → `tasks.js`；
  若存在设置窗口（`windowAppId === 'settings'`）再注入 `switch.js`。
- 启动方式：`WorkBuddy.exe --remote-debugging-port=9222`
  （macOS 用的是 `launchctl setenv WORKBUDDY_REMOTE_DEBUGGING_PORT`，Windows 直接用参数）。
- 验收：`document.documentElement.dataset.wbskin === 'dsh'`，侧栏 / 输入框 / 消息区样式生效。

## 第三步：守护（开机、重启后自动生效）

- `tools/win/daemon.ps1`：循环探活（每 5 秒）
  - 端口不通 → 带 `--remote-debugging-port=9222` 杀掉并重启 WorkBuddy；
  - 端口通但 `data-wbskin` 缺失或 `#wb-dsh-skin` 不存在 → 重新注入。
- `tools/win/install.ps1`：注册计划任务（登录触发 + 常驻/周期），并把脚本路径写进任务参数。
- `tools/win/uninstall.ps1`：删除任务、恢复原生。
- 参考 macOS 侧的行为约定：**不要打断正在运行的任务**（mac 版只在"开机 15 分钟内"
  或"进程刚起来 60 秒内"才自动重启）。

## 第四步：已知的 Windows 差异（必须处理）

| 项 | macOS | Windows 需要改成 |
|---|---|---|
| 传调试端口 | `launchctl setenv` | 命令行参数 `--remote-debugging-port=9222` |
| 开机自启 | LaunchAgent | 计划任务 / HKCU Run + PowerShell |
| 退出应用 | `osascript tell app quit` | `Stop-Process` / `taskkill` |
| 查运行中会话 | `/usr/bin/sqlite3` 读 `workbuddy.db` | Windows 无预装 sqlite3 → 用 `node:sqlite`（Node 22+）或换数据源 |
| 字体 | `PingFang SC` | 补 `"Microsoft YaHei UI", "Segoe UI"` |
| 路径 | `~/Library/…`、`/Applications/…` | `%APPDATA%\WorkBuddy`、`%USERPROFILE%\.workbuddy` |
| 滚动条 | overlay 自动隐藏 | 经典条常显，`scrollbar-width:none` 已在侧栏用上，需复核其它容器 |

## 第五步：验证清单（逐条实测，贴输出）

- [ ] 冷启动 WorkBuddy → 皮肤自动出现，无需手动注入
- [ ] 退出重开 → 仍然生效
- [ ] 注销 / 重启电脑 → 仍然生效
- [ ] 侧栏头像 → 外观：自建设置页能开，切「原生 / dsh」立即生效
- [ ] 侧栏六个入口的开关可用
- [ ] 归档按钮、积分条、运行齿轮（至少当前会话）
- [ ] 控制台无皮肤相关报错

## 约束

1. **不要为了适配 Windows 改 `skin/main.css` 的结构性规则**；需要差异就用
   `@supports` 或平台标记（如 `html[data-wbds-os="win"]`）做分支。
2. **不要破坏 macOS 版本**：Windows 脚本全部放 `tools/win/`，原脚本原样保留。
3. 每完成一步就 commit，message 用中文，跟随仓库现有风格（`feat(...)` / `fix(...)`）。
4. 遇到 DOM 不确定的地方**先 dump 结构再改**，不要猜选择器。

## 交付物

1. 环境探测结果（安装路径、WorkBuddy 版本、node 版本、端口是否可用）
2. 改动文件清单
3. 验证清单逐条结果（成功的贴命令输出，失败的说清卡在哪）
4. 仍需人工确认的点
