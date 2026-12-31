# jrun

jrun 是一个用 MoonBit 编写的终端工具，可以在 Maven 项目中发现、编译和运行多个 Java 服务，复用 IntelliJ IDEA 启动参数，查看日志并附加调试器。

## 安装

准备好 MoonBit 工具链、Node.js 20 或更高版本、npm 和 JDK。项目没有 Maven Wrapper 时还需要安装 Maven。克隆仓库后，在 jrun 源码根目录执行以下命令。

```powershell
npm ci
npm run build
npm link
```

`npm link` 会在 npm 全局命令目录创建指向当前源码的 `jrun` 命令。请保留源码目录，并确保 npm 全局命令目录在 PATH 中。

## 快速开始

进入要运行的 Maven 项目根目录，执行以下命令。

```powershell
jrun
```

从左侧选一个服务，按 Enter。继续选择其他服务并启动，已有进程会继续运行。界面顶部显示完整配置名、模块、主类、进程号及参数来源。运行表示 JVM 存活，接口是否就绪请看服务日志。

- `jrun --list` 列出模块、配置名和参数数量，不编译、不运行。
- `jrun --prepare api` 只编译指定模块和依赖，生成类路径。嵌套模块使用相对路径，例如 `jrun --prepare services/catalog`。
- 只在可信项目中启动。Maven 插件、Wrapper、IDEA 配置和服务本身均可能执行代码或访问外部环境。列表中显示「未配置启动参数」表示未从 IDEA 读到显式选项，应用仍会读取自身配置和当前环境。启动前请确认本地配置适合该服务。

## 操作

| 按键 | 行为 |
| --- | --- |
| ↑ / ↓ 或 k / j | 选择服务并切换到对应日志 |
| Enter | 使用已有编译结果，缓存失效时先编译 |
| b | 强制执行 Maven compile 后启动，适合切换分支或依赖后使用 |
| d | 启用调试，立即运行 |
| Shift+D | 等待调试器连接后再执行 main |
| s | 停止当前进程或取消排队。运行期间要换启动方式，先按 s 等待停止 |
| Tab | 切换全宽日志。终端小于 77 列时默认隐藏左侧列表 |
| PgUp / PgDn、← / →、End | 翻页、横向滚动、回到最新行首。每个服务保留最近 2,000 行 |
| q | 退出。存在活动进程时再按 q 确认停止全部，其他键取消 |
| Ctrl+C | 立即停止本次会话并退出 |

Windows 下通过 taskkill 结束本次启动的进程树，属于强制停止。需要优雅关闭的任务请先让应用自己完成收尾。不要强杀 jrun 或直接关闭终端，否则可能留下子进程或临时参数文件。服务日志来自标准输出和错误输出，敏感内容请在应用侧脱敏。

## 用 IDEA 打断点

1. 在 jrun 选中服务，按 d。需要调试启动阶段时用 Shift+D。记下顶部的 `127.0.0.1:端口`。
2. 用 IDEA 打开同一份源码。在 Run → Edit Configurations 中添加 Remote JVM Debug，使用 Attach to remote JVM 和 Socket，Host 填 `127.0.0.1`，Port 填界面上的端口，模块选对应应用。
3. 在源码需要暂停的位置打断点，点击刚创建配置的 Debug。等待模式下按需 Resume。端口由 JVM 动态分配，每次重启后核对一次。正常模式启动的服务要先停止再按 d。

调试端口只监听本机。若源码与当前字节码不一致，停止服务，用 b 编译启动，停止后再次用 d 或 Shift+D 启动。

## 识别与构建

- 支持标准 Maven 单模块及根 POM 的多层 modules，源码目录为 `src/main/java`，输出目录为 `target/classes`。识别 Spring Boot Maven 插件 mainClass、IDEA 配置中有对应源码的入口，以及带 @SpringBootApplication 和 main 的 *Application.java。声明 Spring Boot 插件但未配置入口的模块还会检查其他 Java 文件。
- 按 `.run/*.run.xml`、`.idea/runConfigurations/*.xml`、`.idea/workspace.xml` 的顺序读取 Spring Boot 和 Application。主类与配置名都相同只取首个，同一主类的不同配置可以分别启动。支持 VM 参数、程序参数、环境变量、Active Profiles、工作目录及 $PROJECT_DIR$、$MODULE_DIR$、$MODULE_WORKING_DIR$。默认工作目录为项目根，默认继承终端环境。更改配置或模块后重开 jrun。
- 不推测缺失的配置文件或业务参数。暂不支持 Gradle、Maven profile 动态模块、IDEA Before Launch、IDEA 专有 JDK 设置或复杂宏。Maven 采用终端的 settings.xml 和仓库，优先使用项目 Wrapper。依赖解析失败时检查终端 Maven 的私服配置和网络。
- 优先使用 `JRUN_JAVA_HOME`，否则从根 POM 的 java.version、maven.compiler.release 或 maven.compiler.target 查找 JAVA_HOME 同级的 jdk版本号目录，例如 jdk21，找不到时沿用 JAVA_HOME 或 PATH。仅影响子进程。
- 首次启动执行 Maven 的 `-pl 模块 -am compile` 和 maven-dependency-plugin 3.8.1 的 build-classpath 目标，生成 `target/jrun.classpath`。没有 install 步骤。编译串行排队，服务可同时运行。首次使用可能需要下载插件及依赖。
- 再次启动检查主类、依赖路径、项目 POM 及应用与本地依赖的 src/main 修改时间。通过则跳过 Maven。缓存不追踪外部 Maven 设置变化、生成目录和所有删除情况。需要时用 b 或 --prepare。JVM 参数通过用户临时目录中的 @argfile 传入，首次输出或退出时清理。
- 服务输出仅保留在内存中。应用自己配置的日志文件不受影响。

## 开发

MoonBit 实现项目发现、参数解析、调度、状态与界面，编译为 JavaScript。Node.js 提供文件系统、子进程及终端接口，saxes 负责 XML 解析。已在 Windows 11、Node.js 24、JDK 21、Maven 3.8.8 和 MoonBit 1.0.0-rc3 上验证。

```powershell
npm test
```

在源码根目录运行测试前，请将 `JAVA_HOME` 指向 JDK 21，并确认 `mvn` 可用。测试会在临时目录构建两模块 Maven 示例，用两个独立 JVM 验证日志、启动参数、缓存及停止操作，并用 JDK 的 jdb 通过 SocketAttach 命中断点。
