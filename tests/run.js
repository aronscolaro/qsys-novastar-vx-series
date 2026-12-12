#!/usr/bin/env node
'use strict'

const fs = require('node:fs')
const path = require('node:path')
const { lua, lauxlib, lualib, to_luastring, to_jsstring } = require('fengari')

const root = path.resolve(__dirname, '..')
const luaDir = path.join(__dirname, 'lua')

function runLuaTests() {
  const files = fs.readdirSync(luaDir)
    .filter((name) => name.endsWith('_test.lua'))
    .sort()

  if (files.length === 0) throw new Error('No Lua tests were found')

  for (const name of files) {
    process.stdout.write(`\n${name}\n`)
    const state = lauxlib.luaL_newstate()
    lualib.luaL_openlibs(state)
    const file = path.join(luaDir, name)
    let status = lauxlib.luaL_loadfile(state, to_luastring(file))
    if (status === lua.LUA_OK) {
      status = lua.lua_pcall(state, 0, lua.LUA_MULTRET, 0)
    }
    if (status !== lua.LUA_OK) {
      const message = to_jsstring(lua.lua_tostring(state, -1))
      throw new Error(`${name}: ${message}`)
    }
  }
}

async function runSimulatorTests() {
  const simulator = require('../simulator/novastar_simulator')
  simulator.selfTest()
  process.stdout.write('\nok - simulator framing and profiles\n')

  const runE2E = require('./simulator_e2e')
  await runE2E()
  process.stdout.write('ok - simulator TCP fragmentation and strict serial\n')
}

async function main() {
  try {
    await runSimulatorTests()
    runLuaTests()
    process.stdout.write('\nAll tests passed.\n')
  } catch (error) {
    process.stderr.write(`\nTest runner failed: ${error.stack || error.message}\n`)
    process.exitCode = 1
  }
}

main()
