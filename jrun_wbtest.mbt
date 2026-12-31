///|
test "IDEA options retain Windows paths, quoted spaces and empty parameters" {
  let value = "-Dfile=\"E:\\My Project\\bootstrap.yaml\" --env dev '' \"a\\\"b\""
  assert_eq(
    tokenize(value),
    Some(["-Dfile=E:\\My Project\\bootstrap.yaml", "--env", "dev", "", "a\"b"]),
  )
  assert_eq(tokenize("\"unfinished"), None)
}

///|
test "VM options precede main, arguments follow it, debug binds only to loopback" {
  let s : Service = {
    name: "demo",
    dir: ".",
    main: "demo.Main",
    source: "",
    cwd: ".",
    vm: ["-Xmx256m"],
    program: ["--foo"],
    env: [],
    error: "",
  }
  assert_eq(s.java_args(Normal, "a;b"), [
    "-Xmx256m", "-cp", "a;b", "demo.Main", "--foo",
  ])
  assert_true(
    s.java_args(Debug, "cp")[1].has_suffix("suspend=n,address=127.0.0.1:0"),
  )
  assert_true(
    s.java_args(Suspend, "cp")[1].has_suffix("suspend=y,address=127.0.0.1:0"),
  )
  assert_eq(
    debug_port("Listening for transport dt_socket at address: 47812"),
    "47812",
  )
  assert_eq(debug_port("log from port 1234"), "")
}

///|
test "logs stay bounded and preserve scroll position on incoming lines" {
  let s : Service = {
    name: "demo",
    dir: ".",
    main: "demo.Main",
    source: "",
    cwd: ".",
    vm: [],
    program: [],
    env: [],
    error: "",
  }
  let job : Job = {
    service: s,
    phase: Running,
    mode: Normal,
    pid: 1,
    port: "",
    logs: [],
    scroll: 0,
    offset: 0,
  }
  for i in 0..<2000 {
    job.log(i.to_string())
  }
  job.scroll = 3
  job.log("new")
  assert_eq(job.logs.length(), 2000)
  assert_eq(job.logs[0], "1")
  assert_eq(job.scroll, 4)
}
