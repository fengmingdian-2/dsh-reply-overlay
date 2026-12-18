# dsh-reply-overlay

DSH 插件：把某个会话里**最新一条助手回复的文字**，显示在 Windows 桌面上的
**无边框、半透明、置顶、不抢焦点**的便签窗口里。

- 不经过浏览器：纯桌面窗口，Web UI 里不会多出任何元素
- 不抢焦点：窗口带 `WS_EX_NOACTIVATE`，点它不会切走当前应用
- 自动跟随最新会话，每约 1.5 秒刷新
- **保留历史回复**：新回复会追加到便签里，向上滚动可回看之前的回复；上滚时暂停自动跟随，右键「继续跟随最新」恢复；历史保存在 `$DSH_HOME/reply-overlay/history.json`（默认保留 50 条）
- 老板键 `Ctrl+Alt+R`：一键隐藏/显示；右键「老板键」可在 Ctrl+Alt+Q/W/E/R/A/S/D/F/Z/X/C/V 之间切换
- 穿透键 `Ctrl+Alt+F`：一键切换点击穿透；右键「穿透键」可换键
- 右键菜单含「显示便签 / 隐藏便签」（托盘右键同一菜单）
- 透明度可低至 5%（菜单里 5%/10%/15%/20%/30%/45%/60%/75%）
- 拖动**右下角缩放柄**可自由改变便签大小
- 右下角托盘图标：双击 = 显示便签并关闭「点击穿透」；**右键 = 与便签右键相同的完整菜单**（选择会话/刷新/点击穿透/透明度/字号/配置/退出）
- 插件随 DSH 启动便签，禁用插件时自动关闭

## 安装

```
dsh plugin --profile web add "git+https://gitee.com/fengmingdian/dsh-reply-overlay.git#<commit>"
```

或本地安装：

或直接从 npm 安装（已发布到 npm registry）：

```
dsh plugin --profile web add dsh-reply-overlay@0.2.5
```

> 桌面版把 `--profile web` 换成 `--profile desktop`；桌面版还需在设置里开启「浏览器访问」。

```
dsh plugin --profile web add "link:E:\DSharnsee\dsh-reply-overlay"
```

## 配置

`$DSH_HOME/reply-overlay/config.json`（首次运行自动生成）：

| 字段 | 说明 |
| --- | --- |
| `sessionId` | 跟随的会话；留空 = 最新会话 |
| `pollMs` | 轮询间隔，默认 1500 毫秒 |
| `opacity` | 窗口透明度 0~1 |
| `width` / `height` | 窗口尺寸 |
| `x` / `y` | 位置（-1 = 自动右上角） |
| `fontSize` | 字号 |
| `bossKey` | 隐藏/显示热键，默认 `Ctrl+Alt+R` |
| `showTaskbar` | 是否显示任务栏按钮（默认 false） |
| `clickThrough` | 点击穿透（用托盘图标恢复） |
| `bgColor` / `fgColor` | 背景/文字颜色 |

## 说明

- 仅 Windows；依赖系统自带的 Windows PowerShell 5.1
- DSH 宿主进程退出后，便签会自动退出
- 诊断接口：`GET /plugins/dsh-reply-overlay/status`

## 许可

MIT


> **DSH 桌面版**：profile 是 `desktop`（Web/CLI 版是 `web`），安装时把 `--profile web` 换成 `--profile desktop`；
> 桌面版默认关闭「浏览器访问」，需在 **设置 → 浏览器访问** 打开，否则插件无法通过本机 HTTP 接口工作（403）。

## 斜杠命令

在 DSH 输入框输入 **`/overlay`** 回车 = **调出回复便签**（重新显示/重新拉起窗口，不会截任何东西）。
便签被老板键隐藏、或你想重新摆位置时，用这个最快。

## 没有安装 Git 的机器怎么装

用 Gitee Release 里的 tgz 文件安装（不需要 git）：

```powershell
Invoke-WebRequest -Uri "https://gitee.com/fengmingdian/dsh-screen-answer/releases/download/v0.4.4/dsh-screen-answer-0.4.4.tgz" -OutFile "$env:TEMP\sa.tgz"
dsh plugin --profile web add "file:$env:TEMP\sa.tgz"
```

更新时先 `dsh plugin --profile web remove dsh-screen-answer` 再按上面装一次，重启 DSH。

## 开发注意：.ps1 必须 UTF-8 with BOM

Windows PowerShell 5.1 读「无 BOM 的 UTF-8」会按系统 ANSI 解码，中文注释/字符串乱码，直接解析失败（如 `Unexpected token 'DSH'`）。
所以 `scripts/*.ps1` 必须是 **UTF-8 BOM**。

- 写文件：`[IO.File]::WriteAllText($p, $text, (New-Object Text.UTF8Encoding($true)))` 或 PS5.1 的 `Set-Content -Encoding UTF8`
- 校验：`node ensure-bom.mjs --check`（返回非 0 表示有文件缺 BOM）
- 修复：`node ensure-bom.mjs`
- `npm pack` 前会自动跑 `prepack` 检查并补 BOM；复制/编辑脚本时不要用会丢 BOM 的工具
- 右键「颜色」可改**背景色 / 文字色**（预设 + 自定义取色），自动保存

## 收录 / Listing

本项目授权 [DSH Plugin](https://dsh-plugin.org/) 收录本仓库，并在该站展示插件信息。

- npm 一键安装：dsh plugin --profile web add dsh-reply-overlay（桌面版把 --profile web 换成 --profile desktop）
- 仓库需托管在 GitHub 并添加 `dsh-plugin` topic 才会被市场扫描；本仓库同时在 Gitee 维护。
- 兼容与权限：DSH 0.2.2+；仅 Windows 10/11（Windows PowerShell 5.1）；只访问 DSH 本机 HTTP 接口，不访问外部网络。
- 提交 awesome 目录用的条目资料单独维护（不随仓库分发）。

> **Windows PowerShell 5.1 与 PSModulePath**：DSH 0.3+ 启动的子进程环境里可能带有 PowerShell 7 的 `PSModulePath`，会让 5.1 加载到不兼容模块（`Set-ExecutionPolicy` 等直接失败）。插件 spawn helper 时已清除 `PSModulePath`，两个 `.ps1` 开头也做了兜底；改动启动逻辑时请保留。

> **DSH 0.3+ 路由认证**：`webServer.register` 的路由默认 `auth: required`，本机 helper 调用会被 401；插件的本地路由已标 `auth: 'anonymous'`（仍保留插件自己的 token 校验 / 只读诊断）。以后新增路由需同样处理。
