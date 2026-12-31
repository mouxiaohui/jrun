#!/usr/bin/env node
'use strict'
globalThis.jrun = require('./host.cjs')
try {
  require('./_build/js/release/build/jrun.js')
} catch (e) {
  console.error('jrun · ' + e.message)
  process.exitCode = 1
}
