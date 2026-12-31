'use strict'
const fs = require('node:fs')
const path = require('node:path')
const os = require('node:os')
const { spawn, spawnSync } = require('node:child_process')
const readline = require('node:readline')
const { stripVTControlCharacters } = require('node:util')
const { SaxesParser } = require('saxes')
const win = process.platform === 'win32'
const root = process.cwd()
const exists = fs.existsSync
const absolute = (...parts) => path.resolve(root, ...parts)
const read = file => fs.readFileSync(file, 'utf8').trim()
const clean = s => stripVTControlCharacters(s).replace(/[\x00-\x1f\x7f-\x9f]/g, ' ')
const files = (dir, suffix) => !exists(dir) ? [] : fs.readdirSync(dir)
  .filter(f => f.endsWith(suffix)).sort().map(f => path.join(dir, f))

// SAX avoids resolving external entities or interpreting XML as executable code.
function xml(file) {
  const stack = [{ children: [] }]
  const parser = new SaxesParser()
  parser.on('opentag', ({ name, attributes }) => {
    const node = { name, attributes, children: [], text: '' }
    stack.at(-1).children.push(node)
    stack.push(node)
  })
  for (const type of ['text', 'cdata']) parser.on(type, text => { stack.at(-1).text += text })
  parser.on('closetag', () => stack.pop())
  try { parser.write(read(file)).close() }
  catch (e) { throw new Error(file + ' 读取 XML 失败 · ' + e.message.split('\n')[0]) }
  return stack[0].children[0]
}

function javaMains(dir, all) {
  const result = []
  if (!exists(dir)) return result
  for (const file of sourceFiles(dir)) {
    if (!file.endsWith(all ? '.java' : 'Application.java')) continue
    const source = read(file)
    if (/\bstatic\s+void\s+main\s*\(/.test(source) && /@SpringBootApplication\b/.test(source)) {
      const pkg = source.match(/^\s*package\s+([\w.]+)\s*;/m)
      result.push((pkg ? pkg[1] + '.' : '') + path.basename(file, '.java'))
    }
  }
  return result
}

function *sourceFiles(dir) {
  for (const item of fs.readdirSync(dir, { withFileTypes: true })) {
    if (item.isSymbolicLink()) continue
    const file = path.join(dir, item.name)
    if (item.isFile() || item.isDirectory()) yield file
    if (item.isDirectory()) yield *sourceFiles(file)
  }
}

function javaHome(version) {
  const home = process.env.JRUN_JAVA_HOME || process.env.JAVA_HOME || ''
  if (!process.env.JRUN_JAVA_HOME && home && /^\d+$/.test(version)) {
    const sibling = path.resolve(home, '..', 'jdk' + version)
    if (exists(path.join(sibling, 'bin', win ? 'java.exe' : 'java'))) return sibling
  }
  return home
}

function usable(cp, mainFile, poms) {
  if (!exists(cp) || !exists(mainFile)) return false
  const stamp = fs.statSync(cp).mtimeMs
  const newer = file => (fs.statSync(file, { throwIfNoEntry: false })?.mtimeMs ?? Infinity) > stamp
  if (poms.some(newer)) return false
  const sourceDirs = [path.resolve(path.dirname(cp), '../src/main')]
  for (const item of read(cp).split(path.delimiter)) {
    if (!item) continue
    if (!exists(item)) return false
    if (path.normalize(item).endsWith(path.join('target', 'classes'))) {
      const module = path.resolve(item, '../..')
      if (!poms.some(pom => path.relative(module,pom) === 'pom.xml')) return false
      sourceDirs.push(path.join(module,'src/main'))
    }
  }
  for (const dir of sourceDirs) {
    if (!exists(dir)) continue
    if (newer(dir)) return false
    for (const file of sourceFiles(dir)) if (newer(file)) return false
  }
  return true
}

const jobs = new Map()
function stop(id) {
  const child = jobs.get(id)
  if (!child?.pid || child.exitCode !== null || child.signalCode !== null) return
  if (win) {
    const result = spawnSync('taskkill.exe', ['/pid', String(child.pid), '/T', '/F'], { windowsHide: true })
    if (result.status !== 0) child.kill()
  } else {
    try { process.kill(-child.pid, 'SIGTERM') } catch { child.kill() }
  }
}

function run(id, home, cwd, isMaven, args, envs, line, done) {
  const env = { ...process.env }
  if (home) {
    env.JAVA_HOME = home
    const key = Object.keys(env).find(k => k.toUpperCase() === 'PATH') || 'PATH'
    env[key] = path.join(home, 'bin') + path.delimiter + process.env.PATH
  }
  for (let i = 0; i < envs.length; i += 2) env[envs[i]] = envs[i+1]
  let cmd, tmp
  function dispose() {
    if (!tmp) return
    try {
      fs.rmSync(path.join(tmp, 'java.args'), { force: true })
      fs.rmdirSync(tmp)
      tmp = undefined
    } catch (e) {
      if (e.code !== 'EBUSY' && e.code !== 'EPERM') line('无法清理临时参数文件 · ' + e.code)
    }
  }
  try {
    if (isMaven) {
      cmd = exists(win ? 'mvnw.cmd' : 'mvnw') ? (win ? 'mvnw.cmd' : './mvnw') : (win ? 'mvn.cmd' : 'mvn')
      if (win) {
        // cmd.exe is needed only for .cmd. Never interpolate IDEA values here.
        if (!args.every(a => /^[\p{L}\p{N}_ .:/=,+-]+$/u.test(a))) throw Error('Maven 参数含不支持的字符')
        args = ['/d', '/s', '/c', '"' + [cmd, ...args.map(a => '"' + a + '"')].join(' ') + '"']
        cmd = process.env.ComSpec || 'cmd.exe'
      }
    } else {
      cmd = home ? path.join(home, 'bin', win ? 'java.exe' : 'java') : 'java'
      // JDK 9+ argument file keeps long classpaths and private values out of argv.
      tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'jrun-'))
      const argfile = path.join(tmp, 'java.args')
      fs.writeFileSync(argfile, args.map(a => JSON.stringify(a)).join('\n'), { mode: 0o600 })
      args = ['@' + argfile]
    }
    const child = spawn(cmd, args, {
      cwd, env, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true,
      windowsVerbatimArguments: win && isMaven, detached: !win
    })
    jobs.set(id, child)
    child.dispose = dispose
    for (const input of [child.stdout, child.stderr]) {
      readline.createInterface({ input, crlfDelay: Infinity }).on('line', s => {
        if (tmp) dispose()
        line(clean(s))
      })
    }
    child.on('error', e => line(clean(e.message)))
    child.once('close', code => {
      jobs.delete(id)
      dispose()
      done(code ?? -1)
    })
    return child.pid || 0
  } catch (e) {
    dispose()
    line(clean(e.message))
    setImmediate(() => done(-1))
    return 0
  }
}

function clip(text, width, pad, offset = 0) {
  let value = ''
  for (const c of clean(text)) {
    const size = /[\u1100-\u115f\u2e80-\ua4cf\uac00-\ud7a3\uf900-\ufaff\ufe10-\ufe6f\uff01-\uff60]|\p{Extended_Pictographic}/u.test(c) ? 2 : 1
    if (offset > 0) { offset -= size; continue }
    if (width < size) break
    value += c
    width -= size
  }
  return pad ? value + ' '.repeat(Math.max(0, width)) : value
}

function terminal(key, draw) {
  const {stdin, stdout} = process
  if (!stdin.isTTY || !stdout.isTTY) throw Error('请在交互式终端运行，或使用 jrun --list')
  readline.emitKeypressEvents(stdin)
  stdin.setRawMode(true)
  stdout.write('\x1b[?1049h\x1b[?25l')
  let dirty = true
  const refresh = () => { dirty = true }
  const redraw = () => {
    if (dirty && !stdout.writableNeedDrain) {
      dirty = false
      stdout.write('\x1b[H' + draw(stdout.columns || 90, stdout.rows || 24) + '\x1b[J')
    }
  }
  stdin.on('keypress', (s, k) => {
    if (!k) return
    key(k.ctrl && k.name === 'c' ? 'ctrl-c' : k.shift && k.name === 'd' ? 'D' : k.name || s || '')
    refresh()
  })
  stdout.on('resize', refresh)
  process.on('SIGINT', () => key('ctrl-c'))
  process.on('SIGTERM', () => key('ctrl-c'))
  process.on('exit', () => {
    for (const [id, child] of jobs) { stop(id); child.dispose() }
    stdin.setRawMode(false)
    stdout.write('\x1b[?25h\x1b[?1049l')
  })
  stdin.on('end', () => key('ctrl-c'))
  setInterval(redraw, 60)
  redraw()
  return refresh
}

module.exports = { xml, files, exists, read, absolute, javaMains, javaHome, usable, run, stop, clip, terminal, clean,
  relative: dir => path.relative(root, dir).replaceAll('\\', '/') || '.',
  delimiter: path.delimiter }
