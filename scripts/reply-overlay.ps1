# DSH 回复悬浮便签（桌面版，不经过浏览器）
#
# 轮询本地 DSH 会话，把「最新一条助手回复文字」显示在一个无边框、半透明、
# 置顶、且不抢焦点的便签窗口里。截图/做题时它只是桌面上的一个小贴士，
# 不进入浏览器页面，也不会切屏。
#
# 运行：powershell -NoProfile -STA -ExecutionPolicy Bypass -File .\reply-overlay.ps1
param(
  [string]$ConfigPath = '',
  [switch]$Probe
)
$ErrorActionPreference = 'Stop'
# DSH 0.3+ 的启动环境可能带 PowerShell 7 的模块路径，Windows PowerShell 5.1 会因此加载错模块
# （Set-ExecutionPolicy 等 cmdlet 解析失败）。这里固定回 5.1 默认模块路径，并给执行策略设置兜底。
try { $env:PSModulePath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\Modules' } catch { }
try { Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force -ErrorAction Stop } catch { }
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

if (-not $ConfigPath) { $ConfigPath = Join-Path $PSScriptRoot 'config.json' }



# ── DSH 本地 API 客户端（从 ~/.dsh/.credentials.yaml 铸造浏览器 cookie） ─────
$script:DshHome = if ($env:DSH_HOME) { $env:DSH_HOME } else { Join-Path $env:USERPROFILE '.dsh' }
$script:DshCookie = $null
$script:DshBase = if ($env:DSH_WEB_URL) { $env:DSH_WEB_URL.TrimEnd('/') } else { 'http://127.0.0.1:3080' }

function Get-DshBrowserCookie {
  param([string]$Authority = '127.0.0.1:3080')
  $credPath = Join-Path $script:DshHome '.credentials.yaml'
  $raw = [System.IO.File]::ReadAllText($credPath, [System.Text.Encoding]::UTF8)
  $idx = $raw.IndexOf('client-connection/browser-session')
  if ($idx -lt 0) { throw 'browser-session credential record not found' }
  $tail = $raw.Substring($idx)
  $m = [regex]::Match($tail, 'secret:\s*([A-Za-z0-9_-]+)')
  if (-not $m.Success) { throw 'browser-session secret not found' }
  $secret = $m.Groups[1].Value

  function Decode-B64Url([string]$s) {
    $p = $s.Replace('-', '+').Replace('_', '/')
    $pad = (4 - ($p.Length % 4)) % 4
    return [Convert]::FromBase64String($p + ('=' * $pad))
  }
  function Encode-B64Url([byte[]]$b) {
    return [Convert]::ToBase64String($b).Replace('+', '-').Replace('/', '_').TrimEnd('=')
  }
  $secretBytes = Decode-B64Url $secret
  $sha = [System.Security.Cryptography.SHA256]::Create()
  $authHash = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Authority))
  $cookieName = 'dsh-auth-' + (Encode-B64Url $authHash)
  $now = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
  $payload = [ordered]@{ version = 1; authority = $Authority; issuedAt = $now; expiresAt = $now + (30L * 24 * 60 * 60 * 1000) }
  $body = Encode-B64Url ([System.Text.Encoding]::UTF8.GetBytes(($payload | ConvertTo-Json -Compress)))
  $hmac = New-Object System.Security.Cryptography.HMACSHA256(, $secretBytes)
  $sig = Encode-B64Url ($hmac.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($body)))
  return [pscustomobject]@{ Name = $cookieName; Value = "v1.$body.$sig"; Header = "$cookieName=v1.$body.$sig" }
}

function Invoke-DshApi {
  param([string]$Method, [hashtable]$ApiArgs, [int]$TimeoutSec = 20)
  if (-not $script:DshCookie) { $script:DshCookie = (Get-DshBrowserCookie).Header }
  $uri = "$script:DshBase/api/$Method"
  $bodyJson = ConvertTo-Json -Compress -Depth 30 @{
    type = 'client-request'; rpcId = [guid]::NewGuid().ToString(); method = $Method; payload = @{ args = $ApiArgs }
  }
  $req = [System.Net.HttpWebRequest]::Create($uri)
  $req.Method = 'POST'
  $req.ContentType = 'application/json; charset=utf-8'
  $req.Accept = 'application/json'
  $req.Headers.Add('Origin', $script:DshBase)
  $req.Headers.Add('Cookie', $script:DshCookie)
  $req.Timeout = $TimeoutSec * 1000
  $req.ReadWriteTimeout = $TimeoutSec * 1000
  $bytes = [System.Text.Encoding]::UTF8.GetBytes($bodyJson)
  $req.ContentLength = $bytes.Length
  $stream = $req.GetRequestStream()
  $stream.Write($bytes, 0, $bytes.Length)
  $stream.Dispose()
  try {
    $res = $req.GetResponse()
  } catch [System.Net.WebException] {
    $errRes = $_.Exception.Response
    if ($errRes) {
      $reader = New-Object System.IO.StreamReader($errRes.GetResponseStream())
      $text = $reader.ReadToEnd(); $reader.Dispose()
      throw "DSH API $Method -> HTTP $([int]$errRes.StatusCode): $text"
    }
    throw
  }
  $reader = New-Object System.IO.StreamReader($res.GetResponseStream(), [System.Text.Encoding]::UTF8)
  $text = $reader.ReadToEnd(); $reader.Dispose(); $res.Dispose()
  return $text
}

function Get-SessionList {
  $raw = Invoke-DshApi -Method 'session/list' -ApiArgs @{ _request = @{} }
  $items = ($raw | ConvertFrom-Json).result.value.items
  return @($items | Where-Object {
      $_.origin -ne 'subagent' -and -not $_.parentSessionId
    } | Sort-Object updatedAt -Descending)
}

function Resolve-SessionId {
  param([string]$Wanted)
  if ($Wanted) { return $Wanted }
  $items = Get-SessionList
  if (-not $items -or $items.Count -eq 0) { throw '没有找到 DSH 会话' }
  return [string]$items[0].sessionId
}

# 从 session/page 的返回里取最后一条有文字的助手消息
function Get-LatestReplyText {
  param([string]$SessionId)
  $raw = Invoke-DshApi -Method 'session/page' -ApiArgs @{ request = @{ address = @{ kind = 'session'; sessionId = $SessionId }; budget = 50 } }
  $j = $raw | ConvertFrom-Json
  $records = $j.result.value.records
  for ($i = $records.Count - 1; $i -ge 0; $i--) {
    $item = $records[$i]
    if ($item.type -ne 'event') { continue }
    $e = $item.event
    if ($e.type -ne 'assistant/message') { continue }
    $content = $e.data.message.content
    if ($content -is [string]) { $text = $content }
    else {
      $text = (($content | Where-Object { $_.type -eq 'text' }) | ForEach-Object { $_.text }) -join ''
    }
    if ($text -and $text.Trim().Length -gt 0) { return $text.Trim() }
  }
  return $null
}

function ConvertTo-HotkeyMods {
  param([string]$Text, [ref]$Vk)
  $mods = [uint32]0x4000  # MOD_NOREPEAT
  $Vk.Value = [uint32]0
  foreach ($raw in ([string]$Text -split '\+')) {
    $part = $raw.Trim().ToUpperInvariant()
    if ($part -eq '') { continue }
    switch ($part) {
      'CTRL' { $mods = $mods -bor 0x2 }
      'CONTROL' { $mods = $mods -bor 0x2 }
      'ALT' { $mods = $mods -bor 0x1 }
      'SHIFT' { $mods = $mods -bor 0x4 }
      default {
        if ($part.Length -eq 1 -and $part -match '^[A-Z0-9]$') { $Vk.Value = [uint32][char]$part }
        elseif ($part -match '^F([1-9]|1[0-9]|2[0-4])$') { $Vk.Value = [uint32](0x70 + [int]$part.Substring(1) - 1) }
      }
    }
  }
  return [uint32]$mods
}
# ── config ──────────────────────────────────────────────────────────────────
$script:DefaultConfig = [ordered]@{
  sessionId  = ''
  pollMs     = 1500
  opacity    = 0.6
  width      = 430
  height     = 280
  x          = -1
  y          = -1
  fontSize   = 11
  topMost    = $true
  clickThrough = $false
  bgColor    = '#141414'
  fgColor    = '#ffffff'
  bossKey    = 'Ctrl+Alt+R'
  throughKey = 'Ctrl+Alt+F'
  showTaskbar = $false
  historyLimit = 50
}
$script:ConfigPath = $ConfigPath
function Load-Config {
  if (Test-Path $script:ConfigPath) {
    try {
      $loaded = [System.IO.File]::ReadAllText($script:ConfigPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
      $cfg = [ordered]@{}
      foreach ($k in $script:DefaultConfig.Keys) {
        $v = $loaded.$k
        if ($null -eq $v) { $v = $script:DefaultConfig[$k] }
        $cfg[$k] = $v
      }
      return $cfg
    } catch { }
  }
  return $script:DefaultConfig
}
function Save-Config {
  try {
    $json = $script:Config | ConvertTo-Json -Depth 6
    [System.IO.File]::WriteAllText($script:ConfigPath, $json, (New-Object System.Text.UTF8Encoding($false)))
  } catch { }
}
$script:Config = Load-Config
Save-Config


# -Probe：无界面自检，打印当前最新回复后退出（用于排障）
if ($Probe) {
  try {
    $sid = Resolve-SessionId ([string]$script:Config.sessionId)
    "sessionId=$sid"
    $txt = Get-LatestReplyText $sid
    if ($txt) { '--- latest reply ---'; $txt } else { 'no reply text yet' }
  } catch {
    "PROBE ERROR: $($_.Exception.Message)"; $_.ScriptStackTrace
  }
  return
}

# ── form ────────────────────────────────────────────────────────────────────
if (-not ('ReplyOverlay.NoActivateForm' -as [type])) {
Add-Type -TypeDefinition @"
using System;
using System.Windows.Forms;
using System.Runtime.InteropServices;

namespace ReplyOverlay {
  public class NoActivateForm : Form {
    [DllImport("user32.dll")] static extern uint GetWindowLong(IntPtr h, int index);
    [DllImport("user32.dll")] static extern uint SetWindowLong(IntPtr h, int index, uint value);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] static extern bool RegisterHotKey(IntPtr hWnd, int id, uint mods, uint vk);
    [DllImport("user32.dll")] static extern bool UnregisterHotKey(IntPtr hWnd, int id);

    const int WM_HOTKEY = 0x0312;
    const int BOSS_HOTKEY_ID = 0x6A01;
    const int THROUGH_HOTKEY_ID = 0x6A02;
    bool bossRegistered;
    bool throughRegistered;

    public event EventHandler BossPressed;
    public event EventHandler ThroughPressed;

    public static void EnableDpiAware() { try { SetProcessDPIAware(); } catch { } }

    protected override bool ShowWithoutActivation { get { return true; } }

    protected override CreateParams CreateParams {
      get {
        CreateParams cp = base.CreateParams;
        cp.ExStyle |= 0x08000000; // WS_EX_NOACTIVATE：点它不抢焦点
        return cp;
      }
    }

    public bool RegisterBossHotkey(uint mods, uint vk) {
      if (bossRegistered) { UnregisterHotKey(Handle, BOSS_HOTKEY_ID); bossRegistered = false; }
      if (vk == 0) return false;
      bossRegistered = RegisterHotKey(Handle, BOSS_HOTKEY_ID, mods, vk);
      return bossRegistered;
    }

    public bool RegisterThroughHotkey(uint mods, uint vk) {
      if (throughRegistered) { UnregisterHotKey(Handle, THROUGH_HOTKEY_ID); throughRegistered = false; }
      if (vk == 0) return false;
      throughRegistered = RegisterHotKey(Handle, THROUGH_HOTKEY_ID, mods, vk);
      return throughRegistered;
    }

    protected override void OnHandleDestroyed(EventArgs e) {
      if (bossRegistered) { UnregisterHotKey(Handle, BOSS_HOTKEY_ID); bossRegistered = false; }
      if (throughRegistered) { UnregisterHotKey(Handle, THROUGH_HOTKEY_ID); throughRegistered = false; }
      base.OnHandleDestroyed(e);
    }

    protected override void WndProc(ref Message m) {
      if (m.Msg == WM_HOTKEY && m.WParam.ToInt32() == BOSS_HOTKEY_ID) {
        EventHandler h = BossPressed;
        if (h != null) h(this, EventArgs.Empty);
      }
      if (m.Msg == WM_HOTKEY && m.WParam.ToInt32() == THROUGH_HOTKEY_ID) {
        EventHandler h = ThroughPressed;
        if (h != null) h(this, EventArgs.Empty);
      }
      base.WndProc(ref m);
    }

    public void SetClickThrough(bool on) {
      try {
        uint ex = GetWindowLong(Handle, -20);
        if (on) ex |= 0x20; else ex &= ~0x20u; // WS_EX_TRANSPARENT
        SetWindowLong(Handle, -20, ex);
        SetWindowPos(Handle, IntPtr.Zero, 0, 0, 0, 0, 0x27); // NOMOVE|NOSIZE|NOZORDER|NOACTIVATE
      } catch { }
    }
  }
}
"@ -ReferencedAssemblies System.Windows.Forms, System.Drawing
}
[ReplyOverlay.NoActivateForm]::EnableDpiAware()

$form = New-Object ReplyOverlay.NoActivateForm
$form.Text = 'DSH 回复'
$form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
$form.ShowInTaskbar = [bool]$script:Config.showTaskbar
$form.StartPosition = 'Manual'
$form.TopMost = [bool]$script:Config.topMost
$form.Opacity = [double]$script:Config.opacity
$form.BackColor = [System.Drawing.ColorTranslator]::FromHtml([string]$script:Config.bgColor)

$width = [int]$script:Config.width
$height = [int]$script:Config.height
$form.ClientSize = New-Object System.Drawing.Size($width, $height)

if ($script:Config.x -ge 0 -and $script:Config.y -ge 0) {
  $form.Location = New-Object System.Drawing.Point([int]$script:Config.x, [int]$script:Config.y)
} else {
  $s = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
  $form.Location = New-Object System.Drawing.Point(($s.Right - $width - 40), [int]($s.Top + 80))
}

# header (invisible drag strip)
$header = New-Object System.Windows.Forms.Panel
$header.Bounds = New-Object System.Drawing.Rectangle(0, 0, $width, 16)
$header.BackColor = [System.Drawing.Color]::FromArgb(8, 8, 8)
$header.Cursor = [System.Windows.Forms.Cursors]::SizeAll
$form.Controls.Add($header)

$box = New-Object System.Windows.Forms.RichTextBox
$box.Bounds = New-Object System.Drawing.Rectangle(8, 20, ($width - 16), ($height - 26))
$box.ReadOnly = $true
$box.BorderStyle = [System.Windows.Forms.BorderStyle]::None
$box.BackColor = [System.Drawing.ColorTranslator]::FromHtml([string]$script:Config.bgColor)
$box.ForeColor = [System.Drawing.ColorTranslator]::FromHtml([string]$script:Config.fgColor)
$box.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', [float]$script:Config.fontSize)
$box.ScrollBars = [System.Windows.Forms.RichTextBoxScrollBars]::Vertical
$box.DetectUrls = $false
$box.WordWrap = $true
$box.Add_MouseWheel({ param($s, $e) if ($e.Delta -gt 0) { $state.followLatest = $false } })
$form.Controls.Add($box)

# 右下角缩放柄：拖动改变便签大小
$grip = New-Object System.Windows.Forms.Panel
$grip.Size = New-Object System.Drawing.Size(12, 12)
$grip.BackColor = [System.Drawing.Color]::FromArgb(70, 70, 70)
$grip.Cursor = [System.Windows.Forms.Cursors]::SizeNWSE
$form.Controls.Add($grip)

function Update-Layout([int]$w, [int]$h) {
  $form.ClientSize = New-Object System.Drawing.Size($w, $h)
  $header.Width = $w
  $box.Bounds = New-Object System.Drawing.Rectangle(8, 20, ($w - 16), ($h - 26))
  $grip.Location = New-Object System.Drawing.Point(($w - 14), ($h - 14))
}
Update-Layout $width $height

$script:GripDragging = $false
$script:GripStart = $null
$script:GripSize = $null
$grip.Add_MouseDown({
  param($s, $e)
  if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
    $script:GripDragging = $true
    $script:GripStart = [System.Windows.Forms.Cursor]::Position
    $script:GripSize = $form.ClientSize
  }
})
$grip.Add_MouseMove({
  param($s, $e)
  if (-not $script:GripDragging) { return }
  $cur = [System.Windows.Forms.Cursor]::Position
  $dx = $cur.X - $script:GripStart.X
  $dy = $cur.Y - $script:GripStart.Y
  $max = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
  $w = [Math]::Min([int]$max.Width, [Math]::Max(180, [int]$script:GripSize.Width + $dx))
  $h = [Math]::Min([int]$max.Height, [Math]::Max(120, [int]$script:GripSize.Height + $dy))
  Update-Layout $w $h
})
$grip.Add_MouseUp({
  $script:GripDragging = $false
  $script:Config.width = $form.ClientSize.Width
  $script:Config.height = $form.ClientSize.Height
  Save-Config
})


function Apply-NoteColors {
  $bg = [System.Drawing.ColorTranslator]::FromHtml([string]$script:Config.bgColor)
  $fg = [System.Drawing.ColorTranslator]::FromHtml([string]$script:Config.fgColor)
  $form.BackColor = $bg
  $box.BackColor = $bg
  $box.ForeColor = $fg
  try {
    $header.BackColor = [System.Drawing.Color]::FromArgb(255, [Math]::Max(0, $bg.R - 20), [Math]::Max(0, $bg.G - 20), [Math]::Max(0, $bg.B - 20))
    $grip.BackColor = [System.Drawing.Color]::FromArgb(255, [Math]::Min(255, $bg.R + 45), [Math]::Min(255, $bg.G + 45), [Math]::Min(255, $bg.B + 45))
  } catch { }
}

function Set-NoteColor([string]$kind, [string]$hex) {
  if (-not $hex) {
    $dlg = New-Object System.Windows.Forms.ColorDialog
    $dlg.FullOpen = $true
    $current = if ($kind -eq 'bg') { $script:Config.bgColor } else { $script:Config.fgColor }
    try { $dlg.Color = [System.Drawing.ColorTranslator]::FromHtml([string]$current) } catch { }
    if ($dlg.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
    $hex = '#{0:x2}{1:x2}{2:x2}' -f $dlg.Color.R, $dlg.Color.G, $dlg.Color.B
  }
  if ($kind -eq 'bg') { $script:Config.bgColor = $hex } else { $script:Config.fgColor = $hex }
  Apply-NoteColors
  Save-Config
}

Apply-NoteColors

$state = @{ lastText = ''; sessionId = ''; timer = $null; history = @(); followLatest = $true; historyFile = (Join-Path (Split-Path -Parent $script:ConfigPath) 'history.json') }

function Set-Status([string]$text) {
  $box.Text = $text
}

function Save-History {
  try {
    $limit = [int]$script:Config.historyLimit
    if ($limit -lt 1) { $limit = 50 }
    $items = @($state.history | Select-Object -Last $limit)
    # -InputObject 保证即使只有 1 条也写成 JSON 数组（管道写法会退化成对象）
    $json = ConvertTo-Json -InputObject @($items) -Depth 10
    [System.IO.File]::WriteAllText($state.historyFile, $json, (New-Object System.Text.UTF8Encoding($false)))
  } catch { }
}

# 把历史 JSON 节点展开成 [{time,text}]：兼容旧版本 @() 包裹造成的一层层数组/{"value":[...]} 外壳
function Expand-HistoryNode($node) {
  $out = New-Object System.Collections.ArrayList
  $stack = New-Object System.Collections.Stack
  $stack.Push($node)
  while ($stack.Count -gt 0) {
    $cur = $stack.Pop()
    if ($null -eq $cur) { continue }
    if ($cur -is [System.Array]) {
      for ($i = $cur.Count - 1; $i -ge 0; $i--) { $stack.Push($cur[$i]) }
      continue
    }
    $names = @($cur.PSObject.Properties.Name)
    if (($names -contains 'time') -and ($names -contains 'text')) {
      $time = [string]$cur.time
      $text = [string]$cur.text
      if ($text.Trim().Length -gt 0 -and $text -notmatch '^@\{value=' -and $text -notmatch 'System\.Object\[\]') {
        [void]$out.Add([pscustomobject]@{ time = $time; text = $text })
      }
    } elseif ($names -contains 'value') {
      $stack.Push($cur.value)
    }
  }
  return @($out)
}

function Load-History {
  try {
    if (-not (Test-Path $state.historyFile)) { return }
    $raw = [System.IO.File]::ReadAllText($state.historyFile, [System.Text.Encoding]::UTF8)
    if ([string]::IsNullOrWhiteSpace($raw)) { return }
    # PS 5.1 用 -InputObject 才是数组；管道写法会把整个数组包成 1 个元素
    $data = ConvertFrom-Json -InputObject $raw
    if ($null -eq $data) { return }
    $items = @(Expand-HistoryNode $data)
    # 去重（相邻重复）
    $clean = New-Object System.Collections.ArrayList
    $prev = $null
    foreach ($it in $items) {
      if ($prev -ne $null -and $it.text -eq $prev) { continue }
      [void]$clean.Add($it)
      $prev = $it.text
    }
    if ($clean.Count -gt 0) { $state.history = @($clean) }
  } catch { }
}

function Render-History {
  $limit = [int]$script:Config.historyLimit
  if ($limit -lt 1) { $limit = 50 }
  $items = @($state.history | Select-Object -Last $limit)
  if ($items.Count -eq 0) { return }
  $oldIndex = 0
  if ($box.TextLength -gt 0) {
    try { $oldIndex = $box.GetCharIndexFromPosition((New-Object System.Drawing.Point(1, 1))) } catch { $oldIndex = 0 }
  }
  $parts = @()
  foreach ($it in $items) { $parts += ("[{0}]`n{1}" -f $it.time, $it.text) }
  $box.Text = ($parts -join "`n`n──────────`n`n")
  if ($state.followLatest) {
    $box.SelectionStart = $box.TextLength
    $box.ScrollToCaret()
  } elseif ($oldIndex -gt 0 -and $oldIndex -lt $box.TextLength) {
    $box.Select($oldIndex, 0)
    $box.ScrollToCaret()
  }
}

function Add-Reply([string]$text) {
  if (-not $text) { return }
  if ($text -eq $state.lastText) { return }
  $state.lastText = $text
  $state.history += [pscustomobject]@{ time = (Get-Date -Format 'HH:mm'); text = $text }
  $limit = [int]$script:Config.historyLimit
  if ($limit -lt 1) { $limit = 50 }
  if ($state.history.Count -gt $limit) { $state.history = @($state.history | Select-Object -Last $limit) }
  Save-History
  Render-History
}

Load-History
if ($state.history.Count -gt 0) {
  $state.lastText = [string]$state.history[$state.history.Count - 1].text
  Render-History
}

function Poll-Once {
  try {
    if (-not $state.sessionId) {
      $state.sessionId = Resolve-SessionId ([string]$script:Config.sessionId)
      $form.Text = "DSH 回复 · $($state.sessionId.Substring(0,[Math]::Min(18,$state.sessionId.Length)))"
    }
    $text = Get-LatestReplyText $state.sessionId
    if ($text) { Add-Reply $text }
  } catch {
    Set-Status ("等待 DSH…`n" + [string]$_.Exception.Message)
  }
}

# right-click menu
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$itemSession = New-Object System.Windows.Forms.ToolStripMenuItem '选择会话…'
$itemSession.Add_Click({
  try { $items = Get-SessionList } catch { return }
  $dlg = New-Object System.Windows.Forms.Form
  $dlg.Text = '选择要跟随的 DSH 会话'
  $dlg.TopMost = $true
  $dlg.StartPosition = 'CenterScreen'
  $dlg.ClientSize = New-Object System.Drawing.Size(560, 380)
  $lst = New-Object System.Windows.Forms.ListBox
  $lst.Bounds = New-Object System.Drawing.Rectangle(10, 10, 530, 320)
  $script:PickSessions = @($items)
  foreach ($it in $items) {
    $title = if ($it.projections -and $it.projections.values -and $it.projections.values.title) { $it.projections.values.title } else { $it.sessionId }
    [void]$lst.Items.Add(("{0}   [{1}]" -f $title, $it.sessionId))
  }
  $ok = New-Object System.Windows.Forms.Button
  $ok.Text = '确定'; $ok.Bounds = New-Object System.Drawing.Rectangle(380, 340, 80, 28)
  $cancel = New-Object System.Windows.Forms.Button
  $cancel.Text = '取消'; $cancel.Bounds = New-Object System.Drawing.Rectangle(470, 340, 80, 28)
  $dlg.Controls.AddRange(@($lst, $ok, $cancel))
  $dlg.AcceptButton = $ok
  $dlg.Tag = 'cancel'
  $ok.Add_Click({ $dlg.Tag = 'ok'; $dlg.Close() })
  $cancel.Add_Click({ $dlg.Close() })
  $lst.Add_DoubleClick({ $dlg.Tag = 'ok'; $dlg.Close() })
  [void]$dlg.ShowDialog()
  if ($dlg.Tag -eq 'ok' -and $lst.SelectedIndex -ge 0) {
    $chosen = $script:PickSessions[$lst.SelectedIndex]
    $script:Config.sessionId = [string]$chosen.sessionId
    $state.sessionId = $script:Config.sessionId
    $state.lastText = ''
    $state.history = @()
    Save-History
    Save-Config
    Set-Status "已切换会话：$($chosen.sessionId)"
  }
})
$itemRefresh = New-Object System.Windows.Forms.ToolStripMenuItem '刷新'
$itemRefresh.Add_Click({ $state.lastText = ''; Poll-Once })
$itemShowNote = New-Object System.Windows.Forms.ToolStripMenuItem '显示便签'
$itemShowNote.Add_Click({ $form.Visible = $true })
$itemHideNote = New-Object System.Windows.Forms.ToolStripMenuItem '隐藏便签（老板键/托盘恢复）'
$itemHideNote.Add_Click({ $form.Visible = $false })
$itemFollow = New-Object System.Windows.Forms.ToolStripMenuItem '继续跟随最新（滚到底部）'
$itemFollow.Add_Click({ $state.followLatest = $true; Render-History })
$itemClearHistory = New-Object System.Windows.Forms.ToolStripMenuItem '清空历史'
$itemClearHistory.Add_Click({ $state.history = @(); $state.lastText = ''; Save-History; $box.Text = '等待 DSH 回复…' })
$bossMenu = New-Object System.Windows.Forms.ToolStripMenuItem '老板键'
foreach ($k in @('Q','W','E','R','A','S','D','F','Z','X','C','V')) {
  $it = New-Object System.Windows.Forms.ToolStripMenuItem ("Ctrl+Alt+$k")
  $it.Tag = $k
  $it.Add_Click({ param($s, $e) Set-BossKey ('Ctrl+Alt+' + [string]$s.Tag) })
  [void]$bossMenu.DropDownItems.Add($it)
}
$throughKeyMenu = New-Object System.Windows.Forms.ToolStripMenuItem '穿透键'
foreach ($k in @('Q','W','E','R','A','S','D','F','Z','X','C','V')) {
  $it = New-Object System.Windows.Forms.ToolStripMenuItem ("Ctrl+Alt+$k")
  $it.Tag = $k
  $it.Add_Click({ param($s, $e) Set-ThroughKey ('Ctrl+Alt+' + [string]$s.Tag) })
  [void]$throughKeyMenu.DropDownItems.Add($it)
}
$itemThrough = New-Object System.Windows.Forms.ToolStripMenuItem '点击穿透（不挡鼠标）'
$itemThrough.CheckOnClick = $true
$itemThrough.Checked = [bool]$script:Config.clickThrough
$itemThrough.Add_Click({ Set-ClickThroughState $itemThrough.Checked })
$opacityMenu = New-Object System.Windows.Forms.ToolStripMenuItem '透明度'
foreach ($o in @(0.05, 0.10, 0.15, 0.20, 0.30, 0.45, 0.60, 0.75)) {
  $it = New-Object System.Windows.Forms.ToolStripMenuItem ("{0}%" -f [int]($o * 100))
  $it.Tag = $o
  $it.Add_Click({ param($s, $e) $v = [double]$s.Tag; $form.Opacity = $v; $script:Config.opacity = $v; Save-Config })
  [void]$opacityMenu.DropDownItems.Add($it)
}
$fontMenu = New-Object System.Windows.Forms.ToolStripMenuItem '字号'
foreach ($fs in @(10, 11, 12, 14, 16)) {
  $it = New-Object System.Windows.Forms.ToolStripMenuItem ("$fs pt")
  $it.Tag = $fs
  $it.Add_Click({ param($s, $e) $v = [int]$s.Tag; $box.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', [float]$v); $script:Config.fontSize = $v; Save-Config })
  [void]$fontMenu.DropDownItems.Add($it)
}
$colorMenu = New-Object System.Windows.Forms.ToolStripMenuItem '颜色'
$bgMenu = New-Object System.Windows.Forms.ToolStripMenuItem '背景色'
foreach ($c in @(@{ n='深黑'; h='#000000' }, @{ n='深灰'; h='#141414' }, @{ n='墨蓝'; h='#0b1f33' }, @{ n='深紫'; h='#1e1b2e' }, @{ n='暖白'; h='#f5f1e8' }, @{ n='米黄'; h='#fdf6e3' })) {
  $it = New-Object System.Windows.Forms.ToolStripMenuItem $c.n
  $it.Tag = $c.h
  $it.Add_Click({ param($s, $e) Set-NoteColor 'bg' ([string]$s.Tag) })
  [void]$bgMenu.DropDownItems.Add($it)
}
$bgCustom = New-Object System.Windows.Forms.ToolStripMenuItem '自定义…'
$bgCustom.Add_Click({ Set-NoteColor 'bg' $null })
[void]$bgMenu.DropDownItems.Add($bgCustom)
$fgMenu = New-Object System.Windows.Forms.ToolStripMenuItem '文字色'
foreach ($c in @(@{ n='白'; h='#ffffff' }, @{ n='浅灰'; h='#d8d8d8' }, @{ n='黄'; h='#ffd75e' }, @{ n='绿'; h='#7ee787' }, @{ n='蓝'; h='#79c0ff' }, @{ n='黑'; h='#111111' })) {
  $it = New-Object System.Windows.Forms.ToolStripMenuItem $c.n
  $it.Tag = $c.h
  $it.Add_Click({ param($s, $e) Set-NoteColor 'fg' ([string]$s.Tag) })
  [void]$fgMenu.DropDownItems.Add($it)
}
$fgCustom = New-Object System.Windows.Forms.ToolStripMenuItem '自定义…'
$fgCustom.Add_Click({ Set-NoteColor 'fg' $null })
[void]$fgMenu.DropDownItems.Add($fgCustom)
[void]$colorMenu.DropDownItems.Add($bgMenu)
[void]$colorMenu.DropDownItems.Add($fgMenu)
$itemConfig = New-Object System.Windows.Forms.ToolStripMenuItem '打开配置文件'
$itemConfig.Add_Click({ Start-Process notepad.exe $script:ConfigPath })
$itemQuit = New-Object System.Windows.Forms.ToolStripMenuItem '退出'
$itemQuit.Add_Click({ $form.Close() })
foreach ($i in @($itemSession, $itemRefresh, $itemShowNote, $itemHideNote, $itemFollow, $itemClearHistory, $bossMenu, $throughKeyMenu, $itemThrough, $opacityMenu, $fontMenu, $colorMenu, $itemConfig)) { [void]$menu.Items.Add($i) }
[void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
[void]$menu.Items.Add($itemQuit)
$form.ContextMenuStrip = $menu
$header.ContextMenuStrip = $menu

function Set-BossKey([string]$text) {
  $script:Config.bossKey = $text
  Save-Config
  $mods = [uint32]0
  $vk = [uint32]0
  $mods = ConvertTo-HotkeyMods $text ([ref]$vk)
  $ok = $form.RegisterBossHotkey($mods, $vk)
  if ($ok) { Set-Status "老板键：$text" } else { Set-Status "老板键注册失败（可能被占用）：$text" }
}

function Set-ThroughKey([string]$text) {
  $script:Config.throughKey = $text
  Save-Config
  $mods = [uint32]0
  $vk = [uint32]0
  $mods = ConvertTo-HotkeyMods $text ([ref]$vk)
  $ok = $form.RegisterThroughHotkey($mods, $vk)
  if (-not $ok) { Set-Status "穿透键注册失败（可能被占用）：$text" }
}

function Set-ClickThroughState([bool]$on) {
  $form.SetClickThrough($on)
  $script:Config.clickThrough = $on
  try { $itemThrough.Checked = $on } catch { }
  try { $trayThrough.Checked = $on } catch { }
  Save-Config
}

# 系统托盘图标：开启「点击穿透」后窗口点不动，靠它恢复
$script:Tray = New-Object System.Windows.Forms.NotifyIcon
$script:Tray.Icon = [System.Drawing.SystemIcons]::Application
$script:Tray.Text = 'DSH 回复便签（双击显示 / 右键菜单）'
# 托盘右键使用与便签右键完全相同的菜单（同一份菜单对象）
$script:Tray.ContextMenuStrip = $menu
$script:Tray.Add_DoubleClick({
  $form.Visible = $true
  if ($script:Config.clickThrough) { Set-ClickThroughState $false }
})
$script:Tray.Visible = $true

# drag by header
$script:DragStart = $null
$script:DragOrigin = $null
$header.Add_MouseDown({
  param($s, $e)
  if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
    $script:DragStart = [System.Windows.Forms.Cursor]::Position
    $script:DragOrigin = $form.Location
  }
})
$header.Add_MouseMove({
  param($s, $e)
  if ($script:DragStart -and $e.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
    $cur = [System.Windows.Forms.Cursor]::Position
    $form.Location = New-Object System.Drawing.Point(($script:DragOrigin.X + $cur.X - $script:DragStart.X), ($script:DragOrigin.Y + $cur.Y - $script:DragStart.Y))
  }
})
$header.Add_MouseUp({
  $script:DragStart = $null
  $script:Config.x = $form.Location.X
  $script:Config.y = $form.Location.Y
  Save-Config
})

$form.Add_Shown({
  if ($script:Config.clickThrough) { $form.SetClickThrough($true) }
  $bossMods = [uint32]0
  $bossVk = [uint32]0
  $bossMods = ConvertTo-HotkeyMods ([string]$script:Config.bossKey) ([ref]$bossVk)
  $okBoss = $form.RegisterBossHotkey($bossMods, $bossVk)
  if (-not $okBoss) { $form.Text = 'DSH 回复（老板键注册失败）' }
  $throughMods = [uint32]0
  $throughVk = [uint32]0
  $throughMods = ConvertTo-HotkeyMods ([string]$script:Config.throughKey) ([ref]$throughVk)
  $okThrough = $form.RegisterThroughHotkey($throughMods, $throughVk)
  if (-not $okThrough) { $form.Text = 'DSH 回复（穿透键注册失败）' }
  Poll-Once
  $state.timer = New-Object System.Windows.Forms.Timer
  $state.timer.Interval = [int]$script:Config.pollMs
  $state.timer.Add_Tick({ Poll-Once })
  $state.timer.Start()
})
$form.add_BossPressed({ $form.Visible = -not $form.Visible })
$form.add_ThroughPressed({ Set-ClickThroughState (-not [bool]$script:Config.clickThrough) })
$form.Add_FormClosed({
  try { if ($state.timer) { $state.timer.Stop() } } catch { }
  try { $script:Tray.Visible = $false; $script:Tray.Dispose() } catch { }
  try { $script:Tray.Visible = $false; $script:Tray.Dispose() } catch { }
  $script:Config.x = $form.Location.X
  $script:Config.y = $form.Location.Y
  Save-Config
})

Set-Status '等待 DSH 回复…'
[System.Windows.Forms.Application]::Run($form)
