# dsh-reply-overlay

**简体中文** ｜ [English](#english)

> **DSH 回复便签**：把 DSH 会话里最新一条助手回复显示在 Windows 桌面上的无边框、半透明、置顶、不抢焦点的便签里；保留历史可回看，可改颜色/字体/透明度，支持穿透热键。仅 Windows。

## 功能

- **不抢焦点**：窗口带 `WS_EX_NOACTIVATE`，点它不会切走当前应用
- **最新回复**：自动跟随最新会话，约每 1.5 秒刷新；也可右键选择跟随的会话
- **历史回复**：新回复追加显示（带时间），向上滚动可回看；上滚暂停自动跟随，右键「继续跟随最新」恢复；「清空历史」；历史保存在 `history.json`（默认保留 50 条）
- **老板键**：默认 `Ctrl+Alt+R`，一键隐藏/显示；可在右键「老板键」里换成 Q/W/E/R/A/S/D/F/Z/X/C/V
- **穿透键**：默认 `Ctrl+Alt+F`，一键切换点击穿透；可在右键「穿透键」里换键
- **点击穿透**：开启后鼠标穿过便签；双击右下角托盘图标可恢复
- **透明度**：5% / 10% / 15% / 20% / 30% / 45% / 60% / 75%
- **颜色**：右键「颜色」可改背景色、文字色（各 6 个预设 + 自定义取色）
- **字号 / 拖动 / 缩放**：字号 10~16；拖顶部移动；拖右下角小方块改大小；位置尺寸自动保存
- **显示 / 隐藏便签**：右键菜单有「显示便签 / 隐藏便签」
- **托盘图标**：双击 = 显示便签并关闭穿透；右键 = 与便签右键相同的完整菜单
- **斜杠命令**：输入 `/overlay` 调出/重新拉起便签
- **从 0.2.6 起不再随 DSH 自动启动**：DSH 启动后桌面上不会自动出现便签，需要时输入 `/overlay` 手动调出

## 环境要求

- Windows 10 / 11（使用系统自带的 Windows PowerShell 5.1）
- DSH 0.2.2 或更新（已验证兼容 DSH 0.3.x）
- **DSH 桌面版**：需在 **设置 → 浏览器访问** 中打开（便签通过本机 HTTP 接口读取会话）

## 安装

从 npm（推荐）：

```powershell
dsh plugin --profile web add dsh-reply-overlay@0.2.6
```

> 桌面版把 `--profile web` 换成 `--profile desktop`。

从 Gitee 源码：

```powershell
dsh plugin --profile web add "git+https://gitee.com/fengmingdian/dsh-reply-overlay.git"
```

本地目录：

```powershell
dsh plugin --profile web add "link:E:\path\to\dsh-reply-overlay"
```

装完重启 DSH。

## 使用

1. 在 DSH 输入框输入 **`/overlay`** 回车 → 桌面出现便签
2. 正常对话，最新回复会自动显示在便签里；向上滚可回看历史
3. 便签被隐藏/关掉后，再次输入 `/overlay` 重新调出

右键菜单：选择会话… / 刷新 / 显示便签 / 隐藏便签 / 继续跟随最新 / 清空历史 / 老板键 / 穿透键 / 点击穿透 / 透明度 / 字号 / 颜色 / 打开配置文件 / 退出。

## 配置

`%USERPROFILE%\.dsh\reply-overlay\config.json`（首次运行自动生成）：

| 字段 | 说明 |
| --- | --- |
| `sessionId` | 跟随的会话；留空 = 最新会话 |
| `pollMs` | 轮询间隔，默认 1500 毫秒 |
| `opacity` | 窗口透明度 0~1 |
| `width` / `height` | 窗口尺寸 |
| `x` / `y` | 位置（-1 = 自动右上角） |
| `fontSize` | 字号 |
| `bossKey` | 老板键，默认 `Ctrl+Alt+R` |
| `throughKey` | 穿透键，默认 `Ctrl+Alt+F` |
| `showTaskbar` | 是否显示任务栏按钮（默认 false） |
| `clickThrough` | 点击穿透（双击托盘图标恢复） |
| `bgColor` / `fgColor` | 背景 / 文字颜色 |
| `historyLimit` | 历史保留条数（默认 50） |

## 数据位置

`%USERPROFILE%\.dsh\reply-overlay\`

- `config.json`：显示设置
- `history.json`：回复历史

## 兼容与权限

- 仅 Windows 10/11；Windows PowerShell 5.1
- 只访问 DSH 本机 HTTP 接口，**不访问外部网络**（不读账号凭证文件，通过本机会话接口取内容）
- 只读 status 路由在 DSH 0.3+ 标注为匿名路由
- DSH 0.3 兼容修复：子进程 `PSModulePath` 清理、路由 `auth: 'anonymous'`

## 收录 / Listing

本项目授权 [DSH Plugin](https://dsh-plugin.org/) 收录本仓库，并在该站展示插件信息。

- awesome-dsh-plugin：已收录（`fengmingdian-2/dsh-reply-overlay`）
- npm：`dsh-reply-overlay@0.2.6`

## License

MIT

---

## English

**dsh-reply-overlay** — a Windows sticky note for DSH that shows the latest assistant reply of a Session, always-on-top, borderless and semi-transparent, without stealing focus. History is kept and scrollable; colors, opacity, font size, drag and resize can be configured; it has a boss key (`Ctrl+Alt+R`), a click-through hotkey (`Ctrl+Alt+F`) and a tray menu identical to the note's right-click menu.

- Windows 10/11 only, uses the built-in Windows PowerShell 5.1
- DSH 0.2.2+ (works with DSH 0.3.x); desktop app needs **Settings → Browser access** enabled
- **Since v0.2.6 the note does not start with DSH automatically**: type `/overlay` in the composer to summon it
- Config: `%USERPROFILE%\.dsh\reply-overlay\config.json`; history in `history.json` beside it
- No external network access; the read-only status route is marked anonymous for DSH 0.3+

### Install

```powershell
dsh plugin --profile web add dsh-reply-overlay@0.2.6
```

### Listing

This project authorizes [DSH Plugin](https://dsh-plugin.org/) to list this repository and show its plugin information on that site.

### License

MIT
