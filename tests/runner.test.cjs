'use strict'
const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const os = require('node:os')
const { spawn, spawnSync } = require('node:child_process')
const { stripVTControlCharacters } = require('node:util')
const { once } = require('node:events')
const { setTimeout: delay } = require('node:timers/promises')
const cli = path.resolve(__dirname, '../bin.cjs')
const tty = path.resolve(__dirname, 'tty.cjs')

test('warm start checks reactor sources, descriptors and library files', t => {
  const {cwd,write} = fixture(t)
  const host = require('../host.cjs')
  const dep = path.join(cwd,'lib/target/classes')
  const cp = path.join(cwd,'app/target/jrun.classpath')
  const main = path.join(cwd,'app/target/classes/demo/Main.class')
  const poms = ['','lib','app'].map(dir => path.join(cwd,dir,'pom.xml'))
  write('lib/target/classes/demo/Lib.class','')
  write('app/target/classes/demo/Main.class','')
  write('app/target/jrun.classpath',dep)
  const valid = () => host.usable(cp,main,poms)
  assert.equal(valid(),true)
  const changed = path.join(cwd,'lib/src/main/java/demo/Lib.java')
  const future = new Date(Date.now()+60000)
  for (const file of [changed,poms[0]]) {
    const stamp = fs.statSync(file)
    fs.utimesSync(file,future,future)
    assert.equal(valid(),false)
    fs.utimesSync(file,stamp.atime,new Date(stamp.mtimeMs-1000))
    assert.equal(valid(),true)
  }
  fs.appendFileSync(cp,path.delimiter + path.join(cwd,'missing.jar'))
  assert.equal(valid(),false)
})

function fixture(t, autoCleanup = true) {
  const cwd = fs.mkdtempSync(path.join(os.tmpdir(), 'jrun smoke '))
  const cleanup = () => fs.rmSync(cwd, { recursive: true, force: true, maxRetries: 3 })
  if (autoCleanup) t.after(cleanup)
  function write(name, data) {
    const file = path.join(cwd, name)
    fs.mkdirSync(path.dirname(file), { recursive: true })
    fs.writeFileSync(file, data)
  }
  const parent = '<groupId>local.jrun</groupId><artifactId>sample</artifactId><version>1</version>'
  write('pom.xml', '<project><modelVersion>4.0.0</modelVersion>' + parent +
    '<packaging>pom</packaging><modules><module>lib</module><module>app</module></modules>' +
    '<properties><maven.compiler.release>21</maven.compiler.release></properties>' +
    '<build><plugins><plugin><artifactId>maven-compiler-plugin</artifactId><version>3.14.1</version></plugin></plugins></build></project>')
  for (const name of ['lib','app']) {
    write(name + '/pom.xml','<project><modelVersion>4.0.0</modelVersion><parent>' + parent +
      '</parent><artifactId>' + name + '</artifactId>' + (name === 'app' ?
      '<dependencies><dependency><groupId>local.jrun</groupId><artifactId>lib</artifactId><version>1</version></dependency></dependencies>' : '') + '</project>')
  }
  write('lib/src/main/java/demo/Lib.java','package demo; public class Lib { public static String msg() {return "READY";} }')
  write('app/src/main/java/demo/Main.java',[
    'package demo;',
    'public class Main {',
    '  public static void main(String[] args) throws Exception {',
    '    System.out.println(Lib.msg() + " " + args[0] + " " + System.getProperty("test") + " " + System.getenv("DEMO") + " " + System.getProperty("spring.profiles.active"));',
    '    System.err.println("STDERR " + args[0]);',
    '    Thread.sleep(120000);',
    '  }',
    '}'].join('\n'))
  for (const [name, file, component] of [
    ['one', '.idea/workspace.xml','RunManager'],
    ['two', '.run/second.run.xml','ProjectRunConfigurationManager']]) {
    write(file,'<component name="' + component + '"><configuration type="SpringBootApplicationConfigurationType" name="' + name + '">' +
      '<option name="SPRING_BOOT_MAIN_CLASS" value="demo.Main"/>' +
      '<option name="VM_PARAMETERS" value="-Dtest=&quot;quoted value&quot;"/>' +
      '<option name="PROGRAM_PARAMETERS" value="&quot;' + name + ' app&quot;"/>' +
      '<option name="WORKING_DIRECTORY" value="$MODULE_DIR$"/>' +
      '<option name="ACTIVE_PROFILES" value="dev"/><envs><env name="DEMO" value="A&amp;B"/></envs></configuration></component>')
  }
  return {cwd,write,cleanup}
}

test('IDEA variants, safe listing, source fallback and missing module', t => {
  const {cwd,write} = fixture(t)
  write('lib/src/main/java/demo/LibApplication.java', 'package demo;\n@SpringBootApplication public class LibApplication { public static void main(String[] args) {} }')
  const result = spawnSync(process.execPath,[cli,'--list'],{cwd,encoding:'utf8'})
  assert.equal(result.status,0,result.stderr)
  assert.match(result.stdout,/3 个服务/)
  assert.match(result.stdout,/Maven \/ Java/)
  assert.match(result.stdout,/\.run/)
  assert.match(result.stdout,/workspace.xml/)
  assert.doesNotMatch(result.stdout,/quoted value|A&B/)
  assert.equal(spawnSync(process.execPath,[cli,'--prepare','unknown'],{cwd}).status,1)
})

async function until(predicate, diagnostic, timeout = 15000) {
  const end = Date.now()+timeout
  while (!predicate()) {
    if (Date.now()>end) assert.fail(diagnostic())
    await delay(80)
  }
}

test('Maven reactor, warm start, two JVMs, JDWP breakpoint, stop and quit', {timeout:160000}, async t => {
  const {cwd,cleanup} = fixture(t,false)
  const ui = spawn(process.execPath,[tty],{cwd})
  let jdb
  let output = '', errors = ''
  ui.stdout.setEncoding('utf8').on('data', s => { output = (output+s).slice(-80000) })
  ui.stderr.setEncoding('utf8').on('data', s => { errors += s })
  const send = key => { output = ''; ui.stdin.write(key) }
  const frame = () => stripVTControlCharacters(output.split('\x1b[H').at(-1))
  const diagnostic = () => errors + '\n' + frame()
  t.after(async () => {
    // Windows holds the fixture directory open until the debugger exits.
    if (jdb && jdb.exitCode === null && jdb.signalCode === null) {
      const closed = once(jdb,'close')
      jdb.kill()
      await closed
    }
    if (ui.exitCode === null) {
      ui.stdin.write('\x03')
      await Promise.race([once(ui,'exit'),delay(3000, null, {ref:false})])
    }
    cleanup()
  })
  await until(()=>frame().includes('JRUN'),diagnostic)
  send('\r')
  await until(()=>frame().includes('READY one app quoted value A&B dev') && frame().includes('STDERR one app'),diagnostic,90000)
  assert.match(frame(),/STDERR one app/)
  const firstPid = Number(frame().match(/PID (\d+)/)[1])
  assert.match(fs.readFileSync(path.join(cwd,'app/target/jrun.classpath'),'utf8'),/lib[\\/]target[\\/]classes/)
  send('\x1b[B')
  await until(()=>frame().includes('2 · two'),diagnostic)
  send('D')
  await until(()=>/127\.0\.0\.1:\d+/.test(frame()),diagnostic)
  assert.match(frame(),/复用 target/)
  assert.doesNotMatch(frame(),/READY two/)
  const secondPid = Number(frame().match(/PID (\d+)/)[1])
  const address = frame().match(/127\.0\.0\.1:\d+/)[0]
  jdb = spawn(path.join(process.env.JAVA_HOME,'bin','jdb'),['-J-Duser.language=en','-connect',
    'com.sun.jdi.SocketAttach:hostname=127.0.0.1,port=' + address.split(':')[1]],{cwd})
  let trace = ''
  for (const pipe of [jdb.stdout,jdb.stderr]) pipe.on('data',s=>{trace+=s})
  const debugInfo = ()=> trace + diagnostic()
  await until(()=>trace.includes('Initializing jdb'),debugInfo)
  jdb.stdin.write('stop at demo.Main:4\n')
  await until(()=>/breakpoint demo.Main:4/i.test(trace),debugInfo)
  jdb.stdin.write('cont\n')
  await until(()=>/Breakpoint hit.*demo.Main.main.*line=4/.test(trace),debugInfo)
  jdb.stdin.write('cont\n')
  await until(()=>frame().includes('READY two app'),debugInfo)
  assert.match(frame(),/2\/2 运行中/)
  send('\x1b[C')
  await until(()=>frame().includes('横移 +24'),diagnostic)
  send('\x1b[F')
  await until(()=>frame().includes('横移 +0') && frame().includes('READY two app'),diagnostic)
  send('s')
  await until(()=>frame().includes('已停止'),diagnostic)
  assert.throws(()=>process.kill(secondPid,0))
  assert.doesNotThrow(()=>process.kill(firstPid,0))
  send('q')
  await until(()=>frame().includes('确认'),diagnostic)
  const exit = once(ui,'exit')
  send('q')
  assert.equal((await exit)[0],0)
  assert.throws(()=>process.kill(firstPid,0))
})
