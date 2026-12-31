///|
fn main {
  let cli = args()
  if cli.length() == 1 && (cli[0] == "--help" || cli[0] == "-h") {
    println("jrun                 在 Maven 项目根目录打开 TUI")
    println("jrun --list          查看服务和参数来源")
    println("jrun --prepare 模块  仅编译并生成类路径")
    return
  }
  if !exists("pom.xml") {
    println("请在 Maven 项目根目录运行 jrun（未找到 pom.xml）")
    quit(1)
    return
  }
  let project = discover()
  if project.services.is_empty() {
    println(
      "未找到服务，请检查 Maven 模块、Java 入口和 IDEA 运行配置",
    )
    quit(1)
    return
  }
  if cli.is_empty() {
    tui(project)
  } else if cli.length() == 1 && cli[0] == "--list" {
    println(
      clean("jrun · \{project.services.length()} 个服务 · \{project.home}"),
    )
    for s in project.services {
      println(clean("\{s.dir}  \{s.name}  \{s.options()}"))
    }
  } else if cli.length() == 2 && cli[0] == "--prepare" {
    for s in project.services {
      if s.dir == cli[1] {
        ignore(
          project.compile(0, s, fn(line) { println(line) }, fn(code) {
            quit(if code == 0 { 0 } else { 1 })
          }),
        )
        return
      }
    }
    println("未找到模块，请用 jrun --list 确认相对路径")
    quit(1)
  } else {
    println("参数错误，请用 jrun --help 查看用法")
    quit(1)
  }
}
