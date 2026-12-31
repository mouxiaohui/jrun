///|
struct Project {
  home : String
  poms : Array[String]
  services : Array[Service]
}

///|
struct Service {
  name : String
  dir : String
  main : String
  source : String
  cwd : String
  vm : Array[String]
  program : Array[String]
  env : Array[String]
  error : String
}

///|
fn Xml::field(self : Xml, name : String) -> String {
  for child in self.children(name) {
    return child.text()
  }
  ""
}

///|
fn Xml::option(self : Xml, name : String) -> String {
  for opt in self.children("option") {
    if opt.attr("name") == name {
      return opt.attr("value")
    }
  }
  ""
}

///|
fn idea_configs() -> Map[String, Array[(Xml, String)]] {
  let configs : Map[String, Array[(Xml, String)]] = Map([])
  let paths = files(".run", ".run.xml").iter().to_array()
  paths.append(files(".idea/runConfigurations", ".xml").iter().to_array())
  if exists(".idea/workspace.xml") {
    paths.push(".idea/workspace.xml")
  }
  for file in paths {
    let root = xml(file)
    let nodes = if root.tag() == "component" {
      [root]
    } else {
      root.children("component").iter().to_array()
    }
    for node in nodes {
      if node.attr("name") != "RunManager" &&
        node.attr("name") != "ProjectRunConfigurationManager" {
        continue
      }
      for config in node.children("configuration") {
        let main = match config.attr("type") {
          "SpringBootApplicationConfigurationType" =>
            config.option("SPRING_BOOT_MAIN_CLASS")
          "Application" => config.option("MAIN_CLASS_NAME")
          _ => ""
        }
        if valid_main(main) {
          let variants = configs.get_or_init(main, fn() { [] })
          if !variants.any(fn(pair) {
              pair.0.attr("name") == config.attr("name")
            }) {
            variants.push((config, file))
          }
        }
      }
    }
  }
  configs
}

// Keep ordinary backslashes in Windows paths. A quoted empty string is an argument.

///|
fn tokenize(s : String) -> Array[String]? {
  let tokens = []
  let word = StringBuilder()
  let mut quote = '\u0000'
  let mut active = false
  let mut slash = false
  for ch in s {
    if slash {
      slash = false
      if ch == '"' {
        word.write_char(ch)
        continue
      }
      word.write_char('\\')
    }
    if ch == '\\' {
      slash = true
      active = true
    } else if quote != '\u0000' {
      if ch == quote {
        quote = '\u0000'
      } else {
        word.write_char(ch)
      }
    } else if ch == '"' || ch == '\'' {
      quote = ch
      active = true
    } else if ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r' {
      if active {
        tokens.push(word.to_string())
        word.reset()
        active = false
      }
    } else {
      word.write_char(ch)
      active = true
    }
  }
  if slash {
    word.write_char('\\')
  }
  if quote != '\u0000' {
    return None
  }
  if active {
    tokens.push(word.to_string())
  }
  Some(tokens)
}

///|
fn expand(value : String, dir : String) -> String {
  value
  .replace_all(old="$PROJECT_DIR$", new=absolute(".", "."))
  .replace_all(old="$MODULE_WORKING_DIR$", new=absolute(dir, "."))
  .replace_all(old="$MODULE_DIR$", new=absolute(dir, "."))
}

///|
fn service(
  dir : String,
  main : String,
  config : Xml,
  source : String,
) -> Service {
  let vm = tokenize(config.option("VM_PARAMETERS"))
  let program = tokenize(config.option("PROGRAM_PARAMETERS"))
  let error = if vm is None || program is None {
    "IDEA 启动参数引号未闭合"
  } else {
    ""
  }
  let vm = vm.unwrap_or([]).map(fn(arg) { expand(arg, dir) })
  let program = program.unwrap_or([]).map(fn(arg) { expand(arg, dir) })
  let profiles = config.option("ACTIVE_PROFILES")
  if profiles != "" &&
    !vm.any(fn(s) { s.has_prefix("-Dspring.profiles.active=") }) {
    vm.push("-Dspring.profiles.active=" + profiles)
  }
  let env = []
  for group in config.children("envs") {
    for item in group.children("env") {
      env.push(item.attr("name"))
      env.push(expand(item.attr("value"), dir))
    }
  }
  let cwd = absolute(".", expand(config.option("WORKING_DIRECTORY"), dir))
  {
    name: config.attr("name"),
    dir,
    main,
    source,
    cwd,
    vm,
    program,
    env,
    error,
  }
}

///|
fn discover() -> Project {
  let configs = idea_configs()
  let services = []
  let poms = []
  let mut version = ""
  let pending = ["."]
  while pending.length() > 0 {
    let dir = pending.pop().unwrap()
    let pom = absolute(dir, "pom.xml")
    if poms.contains(pom) || !exists(pom) {
      continue
    }
    poms.push(pom)
    let project = xml(pom)
    if dir == "." {
      for props in project.children("properties") {
        for
          key in [
            "java.version", "maven.compiler.release", "maven.compiler.target",
          ] {
          if version == "" {
            version = props.field(key)
          }
        }
      }
    }
    for group in project.children("modules") {
      for m in group.children("module") {
        let path = relative(absolute(dir, m.text()))
        if path != ".." && !path.has_prefix("../") {
          pending.push(path)
        }
      }
    }
    let src = absolute(dir, "src/main/java")
    if !exists(src) {
      continue
    }
    let mains = []
    let mut spring = false
    for build in project.children("build") {
      for group in build.children("plugins") {
        for plugin in group.children("plugin") {
          if plugin.field("artifactId") != "spring-boot-maven-plugin" {
            continue
          }
          spring = true
          for conf in plugin.children("configuration") {
            let main = conf.field("mainClass")
            if valid_main(main) {
              mains.push(main)
            }
          }
        }
      }
    }
    for main in configs.keys() {
      if !mains.contains(main) &&
        exists(absolute(src, main.replace_all(old=".", new="/") + ".java")) {
        mains.push(main)
      }
    }
    if mains.is_empty() {
      mains.append(java_mains(src, spring).iter().to_array())
    }
    for main in mains {
      match configs.get(main) {
        Some(items) =>
          for pair in items {
            services.push(service(dir, main, pair.0, pair.1))
          }
        None =>
          services.push({
            name: project.field("artifactId"),
            dir,
            main,
            source: "Maven / Java",
            cwd: absolute(".", "."),
            vm: [],
            program: [],
            env: [],
            error: "",
          })
      }
    }
  }
  services.sort_by(fn(a, b) { a.name.compare_ignore_ascii_case(b.name) })
  { home: java_home(version), poms, services, }
}

///|
fn Service::options(self : Service) -> String {
  let n = self.env.length() / 2
  let options = if self.vm.is_empty() && self.program.is_empty() && n == 0 {
    "未配置启动参数"
  } else {
    "VM \{self.vm.length()}  参数 \{self.program.length()}  环境变量 \{n}"
  }
  "\{self.source}  \{options} \{self.error}"
}
