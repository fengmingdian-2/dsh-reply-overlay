/**
 * dsh-reply-overlay — Host half.
 *
 * Spawns the Windows sticky-note helper that displays the latest assistant
 * reply of a DSH Session in a transparent, always-on-top, focus-free window.
 * The helper polls the local DSH RPC itself; this plugin owns its lifecycle:
 * start on activation, stop on dispose.
 */

import { spawn } from 'node:child_process'
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { homedir } from 'node:os'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

/** Cordis plugin name. */
export const name = 'reply-overlay'

/** No hard service dependency until the injection below. */
export const inject = []

const PACKAGE_DIR = dirname(fileURLToPath(import.meta.url))
const OVERLAY_SCRIPT = join(PACKAGE_DIR, 'scripts', 'reply-overlay.ps1')
const PACKAGE_VERSION = (() => { try { return JSON.parse(readFileSync(join(PACKAGE_DIR, 'package.json'), 'utf8')).version } catch { return 'unknown' } })()

/** Read-only diagnostics route. */
export const STATUS_ROUTE = '/plugins/dsh-reply-overlay/status'

const DEFAULTS = {
  sessionId: '',
  pollMs: 1500,
  opacity: 0.45,
  width: 430,
  height: 280,
  x: -1,
  y: -1,
  fontSize: 10,
  topMost: true,
  clickThrough: false,
  bgColor: '#141414',
  fgColor: '#ffffff',
  bossKey: 'Ctrl+Alt+R',
  showTaskbar: false,
}

function resolveDataDir() {
  const home = process.env.DSH_HOME && process.env.DSH_HOME.trim() ? process.env.DSH_HOME : join(homedir(), '.dsh')
  return join(home, 'reply-overlay')
}

/** First run only: write default config so the helper has a stable file to read. */
function ensureConfig(configPath, rowConfig) {
  if (existsSync(configPath)) return
  const cfg = { ...DEFAULTS, ...(rowConfig || {}) }
  writeFileSync(configPath, JSON.stringify(cfg, null, 2))
}

/**
 * Plugin entry.
 * @param {object} ctx Cordis context.
 * @param {object} [rowConfig] Configuration from the profile row.
 */
export function apply(ctx, rowConfig) {
  const logger = (() => {
    try {
      return typeof ctx.logger === 'function' ? ctx.logger(name) : null
    } catch {
      return null
    }
  })()
  const log = (message) => {
    try {
      if (logger && typeof logger.info === 'function') logger.info(message)
      else if (logger && typeof logger.debug === 'function') logger.debug(message)
    } catch {
      /* logging must never break the plugin */
    }
  }

  const dataDir = resolveDataDir()
  mkdirSync(dataDir, { recursive: true })
  const configPath = join(dataDir, 'config.json')
  ensureConfig(configPath, rowConfig)
  log(`data directory: ${dataDir}`)

  ctx.inject(['webServer', 'commands'], (child) => {
    let helper = null
    const disposers = []

    const stopHelper = (proc) => {
      try {
        if (proc && !proc.killed) proc.kill()
      } catch {
        /* best effort */
      }
    }

    const startHelper = () => {
      const origin = child.webServer.getOrigin()
      // DSH 0.3+ 的启动环境带有 PowerShell 7 的 PSModulePath，Windows PowerShell 5.1
      // 会因此加载到不兼容模块；清掉让 5.1 重建默认模块路径。
      const helperEnv = { ...process.env, DSH_WEB_URL: origin }
      delete helperEnv.PSModulePath
      const proc = spawn('powershell.exe', [
        '-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass',
        '-File', OVERLAY_SCRIPT,
        '-ConfigPath', configPath,
        '-ParentPid', String(process.pid),
      ], {
        windowsHide: true,
        stdio: 'ignore',
        env: helperEnv,
      })
      proc.on('error', (error) => log(`overlay spawn failed: ${String((error && error.message) || error)}`))
      proc.on('exit', (code) => {
        log(`overlay exited with ${code}`)
        if (helper === proc) helper = null
      })
      log(`overlay started (pid ${proc.pid}) -> ${origin}`)
      return proc
    }

    if (process.platform === 'win32') {
      try {
        helper = startHelper()
      } catch (error) {
        log(`overlay unavailable: ${String((error && error.message) || error)}`)
      }
    } else {
      log('overlay is Windows-only; no sticky note is shown')
    }

    const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms))

    // /overlay：调出（或重新拉起）便签窗口
    disposers.push(child.commands.register({
      name: 'overlay',
      description: '调出回复便签：显示/重新拉起桌面悬浮便签',
      handler: async () => {
        try {
          if (process.platform !== 'win32') return { kind: 'error', text: '回复便签仅支持 Windows' }
          if (helper) {
            stopHelper(helper)
            helper = null
            await sleep(250)
          }
          helper = startHelper()
          return { kind: 'success', text: '已调出回复便签' }
        } catch (error) {
          return { kind: 'error', text: String((error && error.message) || error) }
        }
      },
    }))

    disposers.push(child.webServer.register({
      kind: 'exact',
      path: STATUS_ROUTE,
      // DSH 0.3+ 默认要求浏览器认证；只读诊断路由按匿名放行（仅本机）。
      auth: 'anonymous',
      handler: (_req, res) => {
        res.writeHead(200, { 'content-type': 'application/json; charset=utf-8' })
        res.end(JSON.stringify({
          ok: true,
          helperPid: helper ? helper.pid : null,
          version: PACKAGE_VERSION,
          configPath,
          enabled: !!helper,
        }))
      },
    }))

    return () => {
      stopHelper(helper)
      helper = null
      for (const dispose of disposers.reverse()) {
        try {
          dispose()
        } catch {
          /* dispose must not throw */
        }
      }
      log('overlay stopped')
    }
  })
}
