#!/usr/bin/env node
// 确保仓库里所有 .ps1 都是 UTF-8 with BOM。
//
// 原因：Windows PowerShell 5.1 读取「无 BOM 的 UTF-8」时会按系统 ANSI 代码页解码，
// 中文注释/字符串全部乱码，直接出现 "Unexpected token 'DSH'" 之类的解析错误。
// 本插件的 helper 用 PS 5.1 运行，所以 BOM 是硬性要求。
//
// 用法：
//   node ensure-bom.mjs            # 缺失则自动补上 BOM
//   node ensure-bom.mjs --check    # 只检查，缺失时退出码 1（适合 CI / 发布前）
//
// package.json 的 prepack 已挂上它：npm pack 之前会自动检查并修复。

import { readFileSync, writeFileSync, readdirSync, existsSync } from 'node:fs'
import { dirname, extname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = dirname(fileURLToPath(import.meta.url))
const checkOnly = process.argv.includes('--check')
const BOM = Buffer.from([0xef, 0xbb, 0xbf])

const targets = []
function walk(dir) {
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    if (entry.name === 'node_modules' || entry.name === '.git') continue
    const path = join(dir, entry.name)
    if (entry.isDirectory()) walk(path)
    else if (extname(entry.name) === '.ps1') targets.push(path)
  }
}
if (existsSync(root)) walk(root)

let missing = 0
let fixed = 0
for (const path of targets) {
  const buf = readFileSync(path)
  const hasBom = buf.length >= 3 && buf[0] === 0xef && buf[1] === 0xbb && buf[2] === 0xbf
  if (hasBom) continue
  missing += 1
  if (checkOnly) {
    console.error(`[NO-BOM] ${path}`)
  } else {
    writeFileSync(path, Buffer.concat([BOM, buf]))
    fixed += 1
    console.error(`[FIXED] ${path}`)
  }
}

if (checkOnly) {
  console.log(`checked ${targets.length} .ps1 file(s), missing BOM: ${missing}`)
  process.exit(missing > 0 ? 1 : 0)
}
console.log(`checked ${targets.length} .ps1 file(s), fixed: ${fixed}`)
