///|
extern "js" fn terminal(
  key : (String) -> Unit,
  render : (Int32, Int32) -> String,
) -> () -> Unit =
  #| (key,render) => globalThis.jrun.terminal(key,render)

///|
extern "js" fn log_window(
  text : String,
  width : Int32,
  offset : Int32,
) -> String =
  #| (text,width,offset) => globalThis.jrun.clip(text,width,false,offset)

///|
fn Job::status(self : Job) -> (String, String) {
  match self.phase {
    Idle => ("90", "空闲")
    Queued => ("33", "排队")
    Building => ("33", "编译")
    Running => if self.port == "" { ("32", "运行") } else { ("36", "调试") }
    Stopping => ("33", "停止")
    Ended(0) => ("90", "退出")
    Ended(_) => ("31", "失败")
  }
}

///|
fn App::key(self : App, key : String) -> Unit {
  let job = self.jobs[self.selected]
  let count = self.jobs.length()
  if key == "ctrl-c" {
    quit(0)
    return
  }
  if self.confirm {
    self.confirm = false
    if key == "q" || key == "y" {
      quit(0)
    }
    return
  }
  match key {
    "q" =>
      if self.jobs.any(fn(j) { j.pid != 0 }) {
        self.confirm = true
      } else {
        quit(0)
      }
    "up" | "k" => self.selected = (self.selected + count - 1) % count
    "down" | "j" => self.selected = (self.selected + 1) % count
    "return" | "enter" => self.start(Normal, false)
    "d" => self.start(Debug, false)
    "D" => self.start(Suspend, false)
    "b" => self.start(Normal, true)
    "s" => self.cancel()
    "tab" => self.wide = !self.wide
    "pageup" =>
      job.scroll = (job.scroll + 8).min((job.logs.length() - 1).max(0))
    "pagedown" => job.scroll = (job.scroll - 8).max(0)
    "left" => job.offset = (job.offset - 24).max(0)
    "right" => job.offset += 24
    "end" => {
      job.scroll = 0
      job.offset = 0
    }
    _ => ()
  }
}

///|
fn color(code : String, s : String) -> String {
  "\u001b[" + code + "m" + s + "\u001b[0m"
}

///|
fn App::render(self : App, columns : Int32, rows : Int32) -> String {
  let width = columns - 1
  if width < 46 || rows < 10 {
    return "jrun · 请放大终端（至少 47 × 10）"
  }
  let job = self.jobs[self.selected]
  let service = job.service
  let count = self.jobs.length()
  let active = self.jobs.filter(fn(j) { j.phase == Running }).length()
  let height = rows - 6
  let left = if self.wide || width < 76 { 0 } else { (width / 3).min(42) }
  let top = (self.selected - height / 2).min(count - height).max(0)
  let lines = []
  let title = "  JRUN   \{active}/\{count} 运行中    \{self.selected+1} · \{service.name}    \{self.project.home}"
  lines.push(color("1;30;46", clip(title, width, true)))
  let (tone, state) = job.status()
  let pid = if job.pid == 0 { "" } else { "  PID \{job.pid}" }
  let debug = if job.port != "" {
    "  IDEA → 127.0.0.1:\{job.port}"
  } else {
    ""
  }
  lines.push(
    color(
      tone,
      clip(
        "  " +
        state +
        pid +
        debug +
        "  " +
        service.dir +
        "  ·  " +
        service.main,
        width,
        false,
      ),
    ),
  )
  let params = service.options()
  lines.push(color("90", clip("  " + params, width, false)))
  let first = job.logs.length() - job.scroll - height
  for row in 0..<height {
    let mut line = ""
    if left > 0 {
      let index = top + row
      if index < count {
        let item = self.jobs[index]
        let (c, status) = item.status()
        let name = match item.service.name.strip_suffix("Application") {
          Some(short) if !short.is_empty() => short.to_owned()
          _ => item.service.name
        }
        line = if index == self.selected {
          color("1;30;46", clip(" " + status + "  " + name, left, true))
        } else {
          color(c, " " + status + "  ") + clip(name, left - 7, true)
        }
      } else {
        line = clip("", left, true)
      }
      line = line + color("90", " │ ")
    }
    let log_width = if left == 0 { width } else { width - left - 3 }
    let pos = first + row
    if job.logs.is_empty() && row == 1 {
      line = line +
        color(
          "36",
          clip("  Enter 启动    d 调试    D 等待断点", log_width, false),
        )
    } else if pos >= 0 {
      let text = log_window(job.logs[pos], log_width, job.offset)
      let text = if text.contains("ERROR") || text.contains("Exception") {
        color("31", text)
      } else {
        text
      }
      line = line + text
    }
    lines.push(line)
  }
  let scroll = if job.scroll == 0 {
    "实时"
  } else {
    "回看 · 距最新 \{job.scroll} 行"
  }
  lines.push(
    color(
      "90",
      clip(
        "  " +
        scroll +
        "  ←→ 横移 +\{job.offset}   PgUp/PgDn 翻页   End 跟随   Tab 全宽日志",
        width,
        false,
      ),
    ),
  )
  lines.push(
    clip(
      "  ↑↓ 选择   Enter 启动   b 编译启动   s 停止", width, false,
    ),
  )
  let footer = if self.confirm {
    "  将停止本次所有进程 · q 确认，其他键取消"
  } else {
    "  d 调试   D 等待 IDEA 附加   q 退出"
  }
  lines.push(color("1;36", clip(footer, width, false)))
  lines.join("\u001b[K\r\n")
}

///|
fn tui(project : Project) -> Unit {
  let jobs : Array[Job] = project.services.map(fn(service) {
    {
      service,
      phase: Idle,
      mode: Normal,
      pid: 0,
      port: "",
      logs: [],
      scroll: 0,
      offset: 0,
    }
  })
  let app : App = {
    project,
    jobs,
    queue: [],
    selected: 0,
    building: false,
    wide: false,
    confirm: false,
    refresh: fn() { () },
  }
  app.refresh = terminal(fn(k) { app.key(k) }, fn(w, h) { app.render(w, h) })
}
