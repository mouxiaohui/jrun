///|
extern "js" fn usable(
  cp : String,
  main_file : String,
  poms : FixedArray[String],
) -> Bool =
  #| (cp,f,poms) => globalThis.jrun.usable(cp,f,poms)

///|
extern "js" fn separator() -> String =
  #| () => globalThis.jrun.delimiter

///|
extern "js" fn spawn(
  id : Int32,
  home : String,
  cwd : String,
  maven : Bool,
  argv : FixedArray[String],
  env : FixedArray[String],
  line : (String) -> Unit,
  done : (Int32) -> Unit,
) -> Int32 =
  #| (...a) => globalThis.jrun.run(...a)

///|
extern "js" fn stop(id : Int32) -> Unit =
  #| id => globalThis.jrun.stop(id)

///|
extern "js" fn debug_port(line : String) -> String =
  #| s => s.match(/^Listening for transport dt_socket at address: (\d+)\s*$/)?.[1] || ""

///|
fn Service::cp(self : Service) -> String {
  absolute(self.dir, "target/jrun.classpath")
}

///|
fn Service::main_file(self : Service) -> String {
  absolute(
    self.dir,
    "target/classes/" + self.main.replace_all(old=".", new="/") + ".class",
  )
}

///|
fn Project::cached(self : Project, service : Service) -> Bool {
  usable(service.cp(), service.main_file(), FixedArray::from_array(self.poms))
}

///|
fn Project::compile(
  self : Project,
  id : Int32,
  service : Service,
  log : (String) -> Unit,
  done : (Int32) -> Unit,
) -> Int32 {
  let argv = ["-B", "-ntp"]
  if service.dir != "." {
    argv.append(["-pl", service.dir, "-am"])
  }
  argv.append([
    "compile", "org.apache.maven.plugins:maven-dependency-plugin:3.8.1:build-classpath",
    "-Dmdep.outputFile=target/jrun.classpath", "-DincludeScope=runtime", "-Dmdep.regenerateFile=true",
  ])
  spawn(
    id,
    self.home,
    absolute(".", "."),
    true,
    FixedArray::from_array(argv),
    [],
    log,
    fn(code) {
      if code == 0 && (!exists(service.main_file()) || !exists(service.cp())) {
        log(
          "编译后找不到主类或类路径，请检查模块和 target/classes",
        )
        done(1)
      } else {
        done(code)
      }
    },
  )
}

///|
#derive(Eq)
enum Mode {
  Normal
  Debug
  Suspend
}

///|
fn Service::java_args(
  self : Service,
  mode : Mode,
  cp : String,
) -> Array[String] {
  let result = self.vm.copy()
  if mode != Normal {
    let wait = if mode == Suspend { "y" } else { "n" }
    result.push(
      "-agentlib:jdwp=transport=dt_socket,server=y,suspend=\{wait},address=127.0.0.1:0",
    )
  }
  result.append(["-cp", cp, self.main])
  result.append(self.program)
  result
}

///|
#derive(Eq)
enum Phase {
  Idle
  Queued
  Building
  Running
  Stopping
  Ended(Int32)
}

///|
struct Job {
  service : Service
  mut phase : Phase
  mut mode : Mode
  mut pid : Int32
  mut port : String
  logs : Array[String]
  mut scroll : Int32
  mut offset : Int32
}

///|
struct App {
  project : Project
  jobs : Array[Job]
  queue : Array[Int32]
  mut building : Bool
  mut selected : Int32
  mut wide : Bool
  mut confirm : Bool
  mut refresh : () -> Unit
}

///|
fn Job::log(self : Job, message : String) -> Unit {
  if self.logs.length() >= 2000 {
    ignore(self.logs.remove(0))
  }
  self.logs.push(message)
  if self.scroll > 0 {
    self.scroll = (self.scroll + 1).min(self.logs.length() - 1)
  }
}

///|
fn App::finish(self : App, id : Int32, code : Int32) -> Unit {
  let job = self.jobs[id]
  if job.phase == Stopping {
    job.phase = Idle
    job.log("已停止")
  } else {
    job.phase = Ended(code)
    job.log("进程已退出 · \{code}")
  }
  job.port = ""
  job.pid = 0
  (self.refresh)()
}

///|
fn App::launch(self : App, id : Int32) -> Unit {
  let job = self.jobs[id]
  let s = job.service
  let deps = read(s.cp())
  let cp = absolute(s.dir, "target/classes") +
    (if deps == "" { "" } else { separator() + deps })
  let argv = s.java_args(job.mode, cp)
  job.phase = Running
  job.log("启动 " + s.main)
  job.pid = spawn(
    id,
    self.project.home,
    s.cwd,
    false,
    FixedArray::from_array(argv),
    FixedArray::from_array(s.env),
    fn(line) {
      let port = debug_port(line)
      if port != "" {
        job.port = port
      }
      job.log(line)
      (self.refresh)()
    },
    fn(code) { self.finish(id, code) },
  )
  (self.refresh)()
}

// Maven builds write shared target directories. Run one reactor at a time.

///|
fn App::pump(self : App) -> Unit {
  if self.building || self.queue.is_empty() {
    return
  }
  let id = self.queue.remove(0)
  let job = self.jobs[id]
  self.building = true
  job.phase = Building
  job.log("Maven · 编译服务和依赖，生成运行时类路径")
  job.pid = self.project.compile(
    id,
    job.service,
    fn(line) {
      job.log(line)
      (self.refresh)()
    },
    fn(code) {
      self.building = false
      if code == 0 && job.phase != Stopping {
        self.launch(id)
      } else {
        self.finish(id, code)
      }
      self.pump()
    },
  )
  (self.refresh)()
}

///|
fn App::start(self : App, mode : Mode, force : Bool) -> Unit {
  let id = self.selected
  let job = self.jobs[id]
  let s = job.service
  match job.phase {
    Idle | Ended(_) => ()
    _ => return
  }
  job.mode = mode
  job.logs.clear()
  job.scroll = 0
  job.offset = 0
  if s.error != "" {
    job.log(s.error)
    return
  }
  if !exists(s.cwd) {
    job.log("IDEA 工作目录不存在 · " + s.cwd)
    return
  }
  if s.vm.any(fn(v) {
      v.has_prefix("-agentlib:jdwp") || v.has_prefix("-Xrunjdwp")
    }) {
    job.log(
      "请先移除 IDEA 中已有的 JDWP 参数，再按 d 或 D 调试",
    )
    return
  }
  if !force && self.project.cached(s) {
    job.log("复用 target/classes · 按 b 可重新编译启动")
    self.launch(id)
  } else {
    job.phase = Queued
    self.queue.push(id)
    job.log("等待编译")
    self.pump()
  }
}

///|
fn App::cancel(self : App) -> Unit {
  let job = self.jobs[self.selected]
  match job.phase {
    Queued => {
      for index, id in self.queue {
        if id == self.selected {
          ignore(self.queue.remove(index))
          break
        }
      }
      job.phase = Idle
      job.log("已取消排队")
    }
    Running | Building => {
      job.phase = Stopping
      stop(self.selected)
    }
    _ => ()
  }
}
