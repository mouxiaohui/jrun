///|
#external
type Xml

///|
extern "js" fn xml(file : String) -> Xml =
  #| p => globalThis.jrun.xml(p)

///|
extern "js" fn Xml::attr(self : Xml, name : String) -> String =
  #| (x,n) => x.attributes[n] || ""

///|
extern "js" fn Xml::children(self : Xml, name : String) -> FixedArray[Xml] =
  #| (x,n) => x.children.filter(v => v.name === n)

///|
extern "js" fn Xml::text(self : Xml) -> String =
  #| x => x.text.trim()

///|
extern "js" fn Xml::tag(self : Xml) -> String =
  #| x => x.name

///|
extern "js" fn files(dir : String, suffix : String) -> FixedArray[String] =
  #| (d,s) => globalThis.jrun.files(d,s)

///|
extern "js" fn exists(file : String) -> Bool =
  #| p => globalThis.jrun.exists(p)

///|
extern "js" fn read(file : String) -> String =
  #| p => globalThis.jrun.read(p)

///|
extern "js" fn absolute(dir : String, path : String) -> String =
  #| (d,p) => globalThis.jrun.absolute(d,p)

///|
extern "js" fn relative(dir : String) -> String =
  #| d => globalThis.jrun.relative(d)

///|
extern "js" fn java_mains(dir : String, all : Bool) -> FixedArray[String] =
  #| (d,a) => globalThis.jrun.javaMains(d,a)

///|
extern "js" fn java_home(version : String) -> String =
  #| v => globalThis.jrun.javaHome(v)

///|
extern "js" fn args() -> FixedArray[String] =
  #| () => process.argv.slice(2)

///|
extern "js" fn quit(code : Int32) -> Unit =
  #| code => process.exit(code)

///|
extern "js" fn clip(text : String, width : Int32, pad : Bool) -> String =
  #| (s,w,p) => globalThis.jrun.clip(s,w,p)

///|
extern "js" fn valid_main(name : String) -> Bool =
  #| s => /^[\p{L}_$][\p{L}\p{N}_$]*(\.[\p{L}_$][\p{L}\p{N}_$]*)*$/u.test(s)

///|
extern "js" fn clean(text : String) -> String =
  #| s => globalThis.jrun.clean(s)
