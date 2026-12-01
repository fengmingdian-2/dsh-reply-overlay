# dsh-reply-overlay

A DSH plugin that shows the **latest assistant reply** of a Session in a
**borderless, semi-transparent, always-on-top desktop sticky note** on Windows.

- No browser involved — it is a plain desktop window, nothing extra appears in the Web UI
- Never steals focus (`WS_EX_NOACTIVATE`), so your current app keeps focus
- Auto-follows the latest Session; refreshes every ~1.5 s
- Boss key `Ctrl+Alt+R` hides/shows the note
- Tray icon: double-click to show and disable click-through
- The plugin starts the note with DSH and stops it when the plugin is disabled

## Install

```
dsh plugin --profile web add "git+https://gitee.com/fengmingdian/dsh-reply-overlay.git#<commit>"
```

or from a local checkout:

```
dsh plugin --profile web add "link:E:\DSharnsee\dsh-reply-overlay"
```

Then restart/enable the `reply-overlay` row if needed.

## Settings

`$DSH_HOME/reply-overlay/config.json` (defaults are written on first run):

| key | meaning |
| --- | --- |
| `sessionId` | Session to follow; empty = latest Session |
| `pollMs` | poll interval, default 1500 |
| `opacity` | window opacity 0~1 |
| `width` / `height` | window size |
| `x` / `y` | position (-1 = auto, top-right) |
| `fontSize` | font size |
| `bossKey` | hide/show hotkey, default `Ctrl+Alt+R` |
| `showTaskbar` | show a taskbar button (default false) |
| `clickThrough` | mouse click-through (recover via tray icon) |
| `bgColor` / `fgColor` | colors |

## Notes

- Windows only; needs `powershell.exe` (Windows PowerShell 5.1, built in)
- The helper exits automatically when the DSH host process stops
- Diagnostics: `GET /plugins/dsh-reply-overlay/status`

## License

MIT


## Slash command

Type **`/overlay`** in the DSH composer and press Enter to **summon the sticky note** (show / restart the window; nothing is captured).