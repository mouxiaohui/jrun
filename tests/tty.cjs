// Drive the real readline handlers through pipes with a fixed terminal size.
process.stdin.isTTY = process.stdout.isTTY = true
process.stdin.setRawMode = () => {}
process.stdout.columns = 132
process.stdout.rows = 25
require('../bin.cjs')
