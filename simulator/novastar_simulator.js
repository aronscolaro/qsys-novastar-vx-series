#!/usr/bin/env node
'use strict'

const assert = require('node:assert/strict')
const fs = require('node:fs')
const net = require('node:net')

const PROFILES = Object.freeze({
  vx400: {
    name: 'VX400', modeId: Buffer.from([0x11, 0x62]), inputs: 4, layers: 2,
    sourceCodes: [0x11, 0x12, 0x00, 0x30],
    mosaicCard: null,
  },
  vx600: {
    name: 'VX600', modeId: Buffer.from([0x0e, 0x62]), inputs: 7, layers: 3,
    sourceCodes: [0x11, 0x12, 0x00, 0x30, 0xe9, 0xea, 0xe0],
    mosaicCard: 0x06,
  },
  vx1000: {
    name: 'VX1000', modeId: Buffer.from([0x0c, 0x62]), inputs: 8, layers: 3,
    sourceCodes: [0x61, 0x62, 0x69, 0x6a, 0x30, 0xe9, 0xea, 0xe0],
    mosaicCard: 0x07,
  },
  unknown: { name: 'Unknown', modeId: Buffer.from([0xff, 0xff]), inputs: 0, layers: 0 },
})

const HEADER_REQUEST = Buffer.from([0x55, 0xaa])
const HEADER_RESPONSE = Buffer.from([0xaa, 0x55])
const BASE_FRAME_BYTES = 20
const MAX_PAYLOAD_BYTES = 4096
const ADDRESS_MODEL = 0x00000002
const ADDRESS_INPUTS = 0x13010001
const ADDRESS_BRIGHTNESS = 0x02000001
const ADDRESS_DISPLAY = 0x13000004
const ADDRESS_PRESET_RECALL = 0x13510100
const ADDRESS_PRESET_SAVE = 0x13510102
const LAYER_PAYLOAD_BYTES = 48

function layerAddress(layerIndex, narrow = false) {
  return 0x13020010 + ((layerIndex - 1) * 0x30) + (narrow ? 2 : 0)
}

function createLayerBlock(profile, layerIndex) {
  const block = Buffer.alloc(LAYER_PAYLOAD_BYTES)
  block[0] = layerIndex === 1 ? 1 : 0
  block[1] = layerIndex - 1
  block[2] = 0
  block[3] = layerIndex - 1
  block[4] = profile.sourceCodes?.[0] ?? 0
  block.writeUInt32LE(0, 5)
  block.writeUInt32LE(0, 9)
  block.writeUInt32LE(1920, 13)
  block.writeUInt32LE(1080, 17)
  block[47] = 100
  return block
}

function createDeviceState(profile, layerReadSupported = true) {
  return {
    profile,
    layerReadSupported,
    layers: Array.from({ length: profile.layers || 0 }, (_, index) => createLayerBlock(profile, index + 1)),
    presets: Array(10).fill(null),
    brightness: 255,
    displayPayload: Buffer.from([0x03, 0x00]),
  }
}

function checksum(bufferWithoutChecksum) {
  let sum = 0x5555
  for (let index = 2; index < bufferWithoutChecksum.length; index += 1) {
    sum = (sum + bufferWithoutChecksum[index]) & 0xffff
  }
  return sum
}

function frameChecksumIsValid(frame) {
  if (frame.length < BASE_FRAME_BYTES) return false
  return frame.readUInt16LE(frame.length - 2) === checksum(frame.subarray(0, -2))
}

function findLayerByAddress(profile, address, narrow = false) {
  for (let layerIndex = 1; layerIndex <= (profile.layers || 0); layerIndex += 1) {
    if (address === layerAddress(layerIndex, narrow)) return layerIndex
  }
  return 0
}

function makeInputPayload(profile, requestedLength, sequence, inputHex) {
  if (inputHex) {
    const supplied = Buffer.from(inputHex.replace(/[^0-9a-f]/gi, ''), 'hex')
    const payload = Buffer.alloc(requestedLength)
    supplied.copy(payload, 0, 0, Math.min(supplied.length, payload.length))
    return payload
  }
  const payload = Buffer.alloc(requestedLength)
  const slots = Math.min(profile.inputs, Math.floor(payload.length / 32))
  for (let slot = 0; slot < slots; slot += 1) {
    const offset = slot * 32
    payload[offset] = profile.sourceCodes?.[slot] ?? slot
    payload[offset + 1] = 0x00
    payload[offset + 2] = 0x01
    payload.writeUInt16LE(1920, offset + 3)
    payload.writeUInt16LE(1080, offset + 5)
    payload.writeUInt16LE(16667, offset + 7)
    payload[offset + 9] = sequence & 0xff
  }
  return payload
}

function applyWrite(request, deviceState) {
  const { profile } = deviceState
  const address = request.readUInt32LE(12)
  const payloadLength = request.readUInt16LE(16)
  const payload = request.subarray(18, 18 + payloadLength)
  if (payload.length !== payloadLength) throw new Error('truncated write payload')

  if (address === ADDRESS_BRIGHTNESS) {
    if (payload.length !== 1) throw new Error('brightness payload must be one byte')
    deviceState.brightness = payload[0]
    return
  }
  if (address === ADDRESS_DISPLAY) {
    if (payload.length !== 2) throw new Error('display payload must be two bytes')
    const displayMode = payload[0]
    const patterns = new Set([
      0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07,
      0x10, 0x11, 0x12, 0x13, 0x14, 0x15,
      0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27,
    ])
    const validMode = (displayMode >= 0x03 && displayMode <= 0x05 && payload[1] === 0) ||
      (displayMode === 0x06 && patterns.has(payload[1]))
    if (!validMode) throw new Error('invalid display mode/pattern payload')
    deviceState.displayPayload = Buffer.from(payload)
    return
  }
  if (address === ADDRESS_PRESET_SAVE) {
    if (payload.length !== 1 || payload[0] > 9) throw new Error('invalid preset save payload')
    deviceState.presets[payload[0]] = deviceState.layers.map((layer) => Buffer.from(layer))
    return
  }
  if (address === ADDRESS_PRESET_RECALL) {
    if (payload.length !== 1 || payload[0] > 9) throw new Error('invalid preset recall payload')
    const preset = deviceState.presets[payload[0]]
    if (preset) deviceState.layers = preset.map((layer) => Buffer.from(layer))
    return
  }

  const fullLayer = findLayerByAddress(profile, address, false)
  if (fullLayer) {
    if (payload.length !== LAYER_PAYLOAD_BYTES) throw new Error('layer payload must be 48 bytes')
    if (payload[1] !== fullLayer - 1) throw new Error('layer WindowNo does not match address')
    const current = deviceState.layers[fullLayer - 1]
    if (!payload.subarray(1).equals(current.subarray(1))) {
      throw new Error('layer write changed fields other than Switch')
    }
    if (payload[0] !== 0 && payload[0] !== 1) throw new Error('invalid layer Switch')
    if (payload[0] === 1 && fullLayer > 1 && profile.mosaicCard !== null &&
        deviceState.layers[0][2] === profile.mosaicCard) {
      throw new Error('cannot enable PIP while Main uses Mosaic')
    }
    if (payload[0] === 1 && fullLayer === 1 && profile.mosaicCard !== null &&
        payload[2] === profile.mosaicCard && deviceState.layers.slice(1).some((layer) => layer[0] === 1)) {
      throw new Error('cannot enable Mosaic Main while a PIP is on')
    }
    deviceState.layers[fullLayer - 1] = Buffer.from(payload)
    return
  }

  const narrowLayer = findLayerByAddress(profile, address, true)
  if (narrowLayer) {
    if (payload.length !== 3 || payload[1] !== 0 || payload[2] !== 0) {
      throw new Error('invalid narrow layer input payload')
    }
    if (payload[0] >= profile.inputs) throw new Error('input CardNo is unavailable for profile')
    if (narrowLayer > 1 && profile.mosaicCard !== null && payload[0] === profile.mosaicCard) {
      throw new Error('Mosaic is only available on Main')
    }
    if (narrowLayer === 1 && profile.mosaicCard !== null && payload[0] === profile.mosaicCard &&
        deviceState.layers.slice(1).some((layer) => layer[0] === 1)) {
      throw new Error('cannot route Main to Mosaic while a PIP is on')
    }
    const layer = deviceState.layers[narrowLayer - 1]
    layer[2] = payload[0]
    layer[4] = profile.sourceCodes?.[payload[0]] ?? payload[0]
    return
  }

  throw new Error(`unsupported write address 0x${address.toString(16)}`)
}

function makeResponse(request, profile, sequence = 0, inputHex, suppliedState) {
  const deviceState = suppliedState || createDeviceState(profile)
  const address = request.readUInt32LE(12)
  const requestedLength = request.readUInt16LE(16)
  let payload

  if (request[10] === 1) {
    applyWrite(request, deviceState)
    payload = Buffer.alloc(0)
  } else if (request[10] !== 0) {
    throw new Error(`unsupported command code ${request[10]}`)
  } else if (address === ADDRESS_MODEL) {
    payload = Buffer.from(profile.modeId)
  } else if (address === ADDRESS_INPUTS) {
    payload = makeInputPayload(profile, requestedLength, sequence, inputHex)
  } else {
    const layerIndex = findLayerByAddress(profile, address, false)
    if (!layerIndex) throw new Error(`unsupported read address 0x${address.toString(16)}`)
    if (!deviceState.layerReadSupported) return null
    if (requestedLength !== LAYER_PAYLOAD_BYTES) throw new Error('layer read must request 48 bytes')
    payload = Buffer.from(deviceState.layers[layerIndex - 1])
  }

  const response = Buffer.alloc(18 + payload.length + 2)
  HEADER_RESPONSE.copy(response, 0)
  // Captured VX1000 replies begin AA 55 00 <counter> 00 FE 00 00 00 00.
  response[2] = 0x00
  response[3] = request[3]
  response[4] = 0x00
  response[5] = 0xfe
  response.fill(0x00, 6, 10)
  response[10] = request[10]
  response[11] = 0x00
  request.copy(response, 12, 12, 16)
  response.writeUInt16LE(payload.length, 16)
  payload.copy(response, 18)
  response.writeUInt16LE(checksum(response.subarray(0, -2)), response.length - 2)
  return response
}

class RequestParser {
  constructor(maxPayload = MAX_PAYLOAD_BYTES) {
    this.buffer = Buffer.alloc(0)
    this.maxPayload = maxPayload
  }

  feed(chunk) {
    this.buffer = Buffer.concat([this.buffer, Buffer.from(chunk)])
    const frames = []
    const errors = []

    while (this.buffer.length >= 2) {
      const header = this.buffer.indexOf(HEADER_REQUEST)
      if (header < 0) {
        if (this.buffer[this.buffer.length - 1] === HEADER_REQUEST[0]) {
          this.buffer = this.buffer.subarray(-1)
        } else {
          this.buffer = Buffer.alloc(0)
        }
        break
      }
      if (header > 0) {
        errors.push({ type: 'noise', bytes: header })
        this.buffer = this.buffer.subarray(header)
      }
      if (this.buffer.length < BASE_FRAME_BYTES) break

      const payloadLength = this.buffer.readUInt16LE(16)
      if (payloadLength > this.maxPayload) {
        errors.push({ type: 'length', length: payloadLength })
        this.buffer = this.buffer.subarray(1)
        continue
      }

      // In a read/query, length is the number of requested response bytes;
      // unlike a write, those bytes are not appended to the request.
      const totalLength = BASE_FRAME_BYTES + (this.buffer[10] === 0 ? 0 : payloadLength)
      if (this.buffer.length < totalLength) break

      const frame = this.buffer.subarray(0, totalLength)
      this.buffer = this.buffer.subarray(totalLength)
      if (!frameChecksumIsValid(frame)) {
        errors.push({ type: 'checksum', counter: frame[3] })
        continue
      }
      frames.push(Buffer.from(frame))
    }

    return { frames, errors }
  }
}

function parsePositiveInteger(value, option, allowZero = false) {
  const number = Number(value)
  if (!Number.isInteger(number) || number < (allowZero ? 0 : 1)) {
    throw new Error(`${option} must be ${allowZero ? 'a non-negative' : 'a positive'} integer`)
  }
  return number
}

function parseArgs(argv) {
  const options = {
    host: '127.0.0.1',
    port: 5200,
    profile: 'vx1000',
    delay: 0,
    fragment: 0,
    fragmentGap: 5,
    corruptEvery: 0,
    closeAfter: 0,
    coalesceMs: 0,
    strictSerial: false,
    once: false,
    quiet: false,
    log: '',
    inputHex: '',
    layerReadSupported: true,
  }

  for (let index = 0; index < argv.length; index += 1) {
    let token = argv[index]
    let inline
    const equals = token.indexOf('=')
    if (equals > 0) {
      inline = token.slice(equals + 1)
      token = token.slice(0, equals)
    }
    const value = () => inline !== undefined ? inline : argv[++index]

    if (token === '--host') options.host = value()
    else if (token === '--port') options.port = parsePositiveInteger(value(), token)
    else if (token === '--profile') options.profile = String(value()).toLowerCase()
    else if (token === '--delay') options.delay = parsePositiveInteger(value(), token, true)
    else if (token === '--fragment') {
      const candidate = inline !== undefined ? inline :
        (argv[index + 1] && !argv[index + 1].startsWith('--') ? argv[++index] : '3')
      options.fragment = parsePositiveInteger(candidate, token)
    } else if (token === '--fragment-gap') options.fragmentGap = parsePositiveInteger(value(), token, true)
    else if (token === '--corrupt') {
      const candidate = inline !== undefined ? inline :
        (argv[index + 1] && !argv[index + 1].startsWith('--') ? argv[++index] : '1')
      options.corruptEvery = parsePositiveInteger(candidate, token)
    } else if (token === '--close-after') options.closeAfter = parsePositiveInteger(value(), token)
    else if (token === '--coalesce') {
      const candidate = inline !== undefined ? inline :
        (argv[index + 1] && !argv[index + 1].startsWith('--') ? argv[++index] : '10')
      options.coalesceMs = parsePositiveInteger(candidate, token)
    } else if (token === '--strict-serial') options.strictSerial = true
    else if (token === '--once') options.once = true
    else if (token === '--quiet') options.quiet = true
    else if (token === '--log') options.log = value()
    else if (token === '--input-hex') options.inputHex = value()
    else if (token === '--no-layer-read') options.layerReadSupported = false
    else if (token === '--help' || token === '-h') options.help = true
    else throw new Error(`Unknown option: ${token}`)
  }

  if (!PROFILES[options.profile]) {
    throw new Error(`Unknown profile '${options.profile}'. Use: ${Object.keys(PROFILES).join(', ')}`)
  }
  if (options.inputHex && !/^(?:[0-9a-f]{2}[\s:]*)+$/i.test(options.inputHex)) {
    throw new Error('--input-hex must contain complete hexadecimal bytes')
  }
  return options
}

function help() {
  return `NovaStar VX TCP simulator

Usage: node simulator/novastar_simulator.js [options]

  --profile vx400|vx600|vx1000|unknown  Device profile (default: vx1000)
  --host ADDRESS                         Bind address (default: 127.0.0.1)
  --port NUMBER                          TCP port (default: 5200)
  --delay MS                             Delay every response
  --fragment[=BYTES]                     Split responses into small TCP writes
  --fragment-gap MS                      Delay between response fragments
  --corrupt[=N]                          Corrupt every Nth response checksum
  --close-after N                        Close each client after N responses
  --coalesce[=MS]                        Batch responses during a short window
  --strict-serial                        Close clients that pipeline requests
  --input-hex HEX                        Override generic input-query payload
  --no-layer-read                        Ignore experimental 48-byte layer reads
  --log FILE                             Append JSON-lines traffic log
  --once                                 Exit after the first client disconnects
  --quiet                                Suppress per-event console output
  --help                                 Show this help
`
}

function createLogger(options) {
  return (event, details = {}) => {
    const record = { time: new Date().toISOString(), event, ...details }
    const line = JSON.stringify(record)
    if (!options.quiet) process.stdout.write(`${line}\n`)
    if (options.log) fs.appendFileSync(options.log, `${line}\n`)
  }
}

function writeFragmented(socket, data, size, gap, done) {
  if (!size || size >= data.length) {
    socket.write(data, done)
    return
  }

  let offset = 0
  const writeNext = () => {
    if (socket.destroyed) return
    const end = Math.min(offset + size, data.length)
    if (end === data.length) {
      // Delay only between fragments. A client can submit its next request
      // as soon as it receives the last bytes of this frame.
      socket.write(data.subarray(offset, end), done)
      return
    }
    socket.write(data.subarray(offset, end))
    offset = end
    setTimeout(writeNext, gap)
  }
  writeNext()
}

function startServer(options) {
  const profile = PROFILES[options.profile]
  const log = createLogger(options)
  const deviceState = createDeviceState(profile, options.layerReadSupported !== false)
  const state = {
    clients: 0,
    requests: 0,
    responses: 0,
    checksumErrors: 0,
    concurrencyViolations: 0,
    maxInFlight: 0,
  }

  const server = net.createServer((socket) => {
    state.clients += 1
    const clientId = state.clients
    const parser = new RequestParser()
    let inFlight = 0
    let sent = 0
    let responseOrdinal = 0
    let batch = []
    let batchTimer = null

    log('client-connected', { clientId, remote: `${socket.remoteAddress}:${socket.remotePort}` })

    const completeResponse = (counter) => {
      inFlight = Math.max(0, inFlight - 1)
      state.responses += 1
      sent += 1
      log('response', { clientId, counter, inFlight, sent })
      if (options.closeAfter && sent >= options.closeAfter && !socket.destroyed) {
        log('forced-close', { clientId, after: sent })
        socket.end()
      }
    }

    const transmit = (data, counters) => {
      const send = () => writeFragmented(socket, data, options.fragment,
        options.fragmentGap, () => counters.forEach(completeResponse))
      if (options.delay) setTimeout(send, options.delay)
      else send()
    }

    const queueTransmission = (response, counter) => {
      if (!options.coalesceMs) {
        transmit(response, [counter])
        return
      }
      batch.push({ response, counter })
      if (!batchTimer) {
        batchTimer = setTimeout(() => {
          const current = batch
          batch = []
          batchTimer = null
          transmit(Buffer.concat(current.map((item) => item.response)),
            current.map((item) => item.counter))
        }, options.coalesceMs)
      }
    }

    socket.on('data', (chunk) => {
      log('rx', { clientId, bytes: chunk.toString('hex') })
      const parsed = parser.feed(chunk)
      for (const error of parsed.errors) {
        if (error.type === 'checksum') state.checksumErrors += 1
        log('parse-error', { clientId, ...error })
      }

      for (const request of parsed.frames) {
        if (inFlight > 0) {
          state.concurrencyViolations += 1
          log('concurrency-violation', { clientId, inFlight, counter: request[3] })
          if (options.strictSerial) {
            socket.destroy(new Error('pipelined request received'))
            return
          }
        }
        inFlight += 1
        state.maxInFlight = Math.max(state.maxInFlight, inFlight)
        state.requests += 1
        responseOrdinal += 1

        const address = request.readUInt32LE(12)
        log('request', {
          clientId,
          counter: request[3],
          code: request[10],
          address: `0x${address.toString(16).padStart(8, '0')}`,
          requestedLength: request.readUInt16LE(16),
          inFlight,
        })

        let response
        try {
          response = makeResponse(request, profile, responseOrdinal, options.inputHex, deviceState)
        } catch (error) {
          inFlight = Math.max(0, inFlight - 1)
          log('request-rejected', { clientId, counter: request[3], message: error.message })
          if (options.strictSerial) socket.destroy(error)
          continue
        }
        if (!response) {
          inFlight = Math.max(0, inFlight - 1)
          log('response-ignored', { clientId, counter: request[3], address: `0x${address.toString(16)}` })
          continue
        }
        if (options.corruptEvery && responseOrdinal % options.corruptEvery === 0) {
          response[response.length - 1] ^= 0xff
          log('response-corrupted', { clientId, counter: request[3] })
        }
        queueTransmission(response, request[3])
      }
    })

    socket.on('error', (error) => log('client-error', { clientId, message: error.message }))
    socket.on('close', () => {
      if (batchTimer) clearTimeout(batchTimer)
      log('client-closed', { clientId, inFlight })
      if (options.once) server.close()
    })
  })

  server.on('error', (error) => log('server-error', { message: error.message }))
  server.on('close', () => log('server-closed', state))
  server.listen(options.port, options.host, () => {
    const address = server.address()
    log('listening', { profile: profile.name, host: address.address, port: address.port })
  })

  return { server, state, deviceState }
}

function makeModelQuery(counter = 7) {
  const frame = Buffer.from([
    0x55, 0xaa, 0x00, counter, 0xfe, 0x00, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x02, 0x00, 0x00, 0x00, 0x02, 0x00, 0x00, 0x00,
  ])
  frame.writeUInt16LE(checksum(frame.subarray(0, -2)), frame.length - 2)
  return frame
}

function makeInputQuery(counter = 8) {
  const frame = makeModelQuery(counter)
  frame.writeUInt32LE(0x13010001, 12)
  frame.writeUInt16LE(256, 16)
  frame.writeUInt16LE(checksum(frame.subarray(0, -2)), frame.length - 2)
  return frame
}

function makeReadRequest(counter, address, length) {
  const frame = makeModelQuery(counter)
  frame.writeUInt32LE(address, 12)
  frame.writeUInt16LE(length, 16)
  frame.writeUInt16LE(checksum(frame.subarray(0, -2)), frame.length - 2)
  return frame
}

function makeWriteRequest(counter, address, payload) {
  payload = Buffer.from(payload)
  const frame = Buffer.alloc(BASE_FRAME_BYTES + payload.length)
  frame.set(makeModelQuery(counter).subarray(0, 18), 0)
  frame[10] = 1
  frame.writeUInt32LE(address, 12)
  frame.writeUInt16LE(payload.length, 16)
  payload.copy(frame, 18)
  frame.writeUInt16LE(checksum(frame.subarray(0, -2)), frame.length - 2)
  return frame
}

function selfTest() {
  const query = makeModelQuery(7)
  assert.equal(query.toString('hex'), '55aa0007fe000000000000000200000002005e56')
  assert.equal(frameChecksumIsValid(query), true)

  const parser = new RequestParser()
  let result = parser.feed(Buffer.concat([Buffer.from([0x99]), query.subarray(0, 9)]))
  assert.equal(result.frames.length, 0)
  result = parser.feed(query.subarray(9))
  assert.equal(result.frames.length, 1)
  assert.equal(result.frames[0][3], 7)

  for (const [key, profile] of Object.entries(PROFILES)) {
    const response = makeResponse(query, profile)
    assert.equal(response.subarray(0, 2).equals(HEADER_RESPONSE), true)
    assert.equal(response.subarray(0, 12).toString('hex'),
      'aa55000700fe000000000000')
    assert.equal(response[3], 7)
    assert.equal(response.subarray(18, 20).equals(profile.modeId), true, key)
    assert.equal(frameChecksumIsValid(response), true)
  }

  const inputResponse = makeResponse(makeInputQuery(), PROFILES.vx1000)
  assert.equal(inputResponse.length, 276)
  assert.equal(inputResponse[18], 0x61)
  assert.equal(inputResponse[20], 1)
  assert.equal(inputResponse.readUInt16LE(21), 1920)
  assert.equal(inputResponse.readUInt16LE(23), 1080)
  assert.equal(inputResponse.readUInt16LE(25), 16667)
  assert.equal(inputResponse[18 + (7 * 32)], 0xe0)
  assert.equal(frameChecksumIsValid(inputResponse), true)

  const deviceState = createDeviceState(PROFILES.vx1000)
  const layerQuery = makeReadRequest(9, layerAddress(2), LAYER_PAYLOAD_BYTES)
  const layerResponse = makeResponse(layerQuery, PROFILES.vx1000, 0, '', deviceState)
  assert.equal(layerResponse.readUInt16LE(16), LAYER_PAYLOAD_BYTES)
  assert.equal(layerResponse[18], 0)
  assert.equal(layerResponse[19], 1)
  const noLayerReadState = createDeviceState(PROFILES.vx600, false)
  assert.equal(makeResponse(makeReadRequest(9, layerAddress(1), LAYER_PAYLOAD_BYTES),
    PROFILES.vx600, 0, '', noLayerReadState), null)

  for (const [profileName, matrixProfile] of Object.entries(PROFILES)) {
    if (!matrixProfile.layers) continue
    const matrixState = createDeviceState(matrixProfile)
    for (let layerIndex = 1; layerIndex <= matrixProfile.layers; layerIndex += 1) {
      const stateReply = makeResponse(makeReadRequest(0x20 + layerIndex, layerAddress(layerIndex),
        LAYER_PAYLOAD_BYTES), matrixProfile, 0, '', matrixState)
      assert.equal(stateReply.readUInt16LE(16), LAYER_PAYLOAD_BYTES, `${profileName} layer ${layerIndex}`)
      assert.equal(stateReply[19], layerIndex - 1, `${profileName} WindowNo ${layerIndex}`)
    }
    makeResponse(makeWriteRequest(0x28, ADDRESS_PRESET_SAVE, Buffer.from([1])),
      matrixProfile, 0, '', matrixState)
    const matrixPip = Buffer.from(matrixState.layers[1])
    matrixPip[0] = 1
    makeResponse(makeWriteRequest(0x29, layerAddress(2), matrixPip), matrixProfile, 0, '', matrixState)
    assert.equal(matrixState.layers[1][0], 1, `${profileName} stateful layer write`)
    makeResponse(makeWriteRequest(0x2a, ADDRESS_PRESET_RECALL, Buffer.from([1])),
      matrixProfile, 0, '', matrixState)
    assert.equal(matrixState.layers[1][0], 0, `${profileName} stateful preset recall`)
  }

  const save = makeWriteRequest(10, ADDRESS_PRESET_SAVE, Buffer.from([0]))
  makeResponse(save, PROFILES.vx1000, 0, '', deviceState)
  const switched = Buffer.from(deviceState.layers[1])
  switched[0] = 1
  const layerWrite = makeWriteRequest(11, layerAddress(2), switched)
  makeResponse(layerWrite, PROFILES.vx1000, 0, '', deviceState)
  assert.equal(deviceState.layers[1][0], 1)
  const recall = makeWriteRequest(12, ADDRESS_PRESET_RECALL, Buffer.from([0]))
  makeResponse(recall, PROFILES.vx1000, 0, '', deviceState)
  assert.equal(deviceState.layers[1][0], 0)
  const invalidLayer = Buffer.from(deviceState.layers[1])
  invalidLayer[47] = 50
  assert.throws(() => makeResponse(makeWriteRequest(13, layerAddress(2), invalidLayer),
    PROFILES.vx1000, 0, '', deviceState), /other than Switch/)

  const mosaicState = createDeviceState(PROFILES.vx1000)
  assert.throws(() => makeResponse(makeWriteRequest(14, layerAddress(2, true), Buffer.from([0x07, 0, 0])),
    PROFILES.vx1000, 0, '', mosaicState), /only available on Main/)
  const activePip = Buffer.from(mosaicState.layers[1])
  activePip[0] = 1
  makeResponse(makeWriteRequest(15, layerAddress(2), activePip), PROFILES.vx1000, 0, '', mosaicState)
  assert.throws(() => makeResponse(makeWriteRequest(16, layerAddress(1, true), Buffer.from([0x07, 0, 0])),
    PROFILES.vx1000, 0, '', mosaicState), /while a PIP is on/)
  const mainMosaicState = createDeviceState(PROFILES.vx1000)
  makeResponse(makeWriteRequest(17, layerAddress(1, true), Buffer.from([0x07, 0, 0])),
    PROFILES.vx1000, 0, '', mainMosaicState)
  const pipWhileMosaic = Buffer.from(mainMosaicState.layers[1])
  pipWhileMosaic[0] = 1
  assert.throws(() => makeResponse(makeWriteRequest(18, layerAddress(2), pipWhileMosaic),
    PROFILES.vx1000, 0, '', mainMosaicState), /Main uses Mosaic/)
  assert.throws(() => makeResponse(makeWriteRequest(19, ADDRESS_DISPLAY, Buffer.from([0xff, 0xff])),
    PROFILES.vx1000, 0, '', mainMosaicState), /invalid display/)
  const invalidCode = makeReadRequest(20, ADDRESS_MODEL, 2)
  invalidCode[10] = 2
  invalidCode.writeUInt16LE(checksum(invalidCode.subarray(0, -2)), invalidCode.length - 2)
  assert.throws(() => makeResponse(invalidCode, PROFILES.vx1000, 0, '', mainMosaicState), /command code/)

  const write = Buffer.from([
    0x55, 0xaa, 0x00, 0x08, 0xfe, 0xff, 0x01, 0xff, 0xff, 0xff,
    0x01, 0x00, 0x01, 0x00, 0x00, 0x02, 0x01, 0x00, 0x80, 0x00, 0x00,
  ])
  write.writeUInt16LE(checksum(write.subarray(0, -2)), write.length - 2)
  result = parser.feed(Buffer.concat([write.subarray(0, 10), write.subarray(10)]))
  assert.equal(result.frames.length, 1)
  assert.equal(result.frames[0].length, 21)

  const corrupt = Buffer.from(query)
  corrupt[corrupt.length - 1] ^= 0xff
  result = parser.feed(Buffer.concat([corrupt, query]))
  assert.equal(result.errors.some((error) => error.type === 'checksum'), true)
  assert.equal(result.frames.length, 1)
}

module.exports = {
  BASE_FRAME_BYTES,
  LAYER_PAYLOAD_BYTES,
  PROFILES,
  RequestParser,
  createDeviceState,
  checksum,
  frameChecksumIsValid,
  layerAddress,
  makeInputQuery,
  makeModelQuery,
  makeReadRequest,
  makeResponse,
  makeWriteRequest,
  parseArgs,
  selfTest,
  startServer,
}

if (require.main === module) {
  try {
    const options = parseArgs(process.argv.slice(2))
    if (options.help) {
      process.stdout.write(help())
    } else {
      const instance = startServer(options)
      const stop = () => instance.server.close()
      process.once('SIGINT', stop)
      process.once('SIGTERM', stop)
    }
  } catch (error) {
    process.stderr.write(`${error.message}\n\n${help()}`)
    process.exitCode = 1
  }
}
