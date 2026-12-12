'use strict'

const assert = require('node:assert/strict')
const net = require('node:net')
const {
  LAYER_PAYLOAD_BYTES,
  frameChecksumIsValid,
  layerAddress,
  makeInputQuery,
  makeModelQuery,
  makeReadRequest,
  makeWriteRequest,
  startServer,
} = require('../simulator/novastar_simulator')

const TEST_TIMEOUT_MS = 2000

function withTimeout(promise, label) {
  let timer
  const timeout = new Promise((_, reject) => {
    timer = setTimeout(() => reject(new Error(`${label} timed out`)), TEST_TIMEOUT_MS)
  })
  return Promise.race([promise, timeout]).finally(() => clearTimeout(timer))
}

function waitForEvent(emitter, event, label) {
  return withTimeout(new Promise((resolve, reject) => {
    const cleanup = () => {
      emitter.off(event, onEvent)
      emitter.off('error', onError)
    }
    const onEvent = (...args) => { cleanup(); resolve(args) }
    const onError = (error) => { cleanup(); reject(error) }
    emitter.once(event, onEvent)
    emitter.once('error', onError)
  }), label)
}

function waitForCondition(predicate, label) {
  return withTimeout(new Promise((resolve) => {
    const check = () => {
      if (predicate()) resolve()
      else setImmediate(check)
    }
    check()
  }), label)
}

function createFrameReader(socket) {
  let buffer = Buffer.alloc(0)
  const frames = []
  const waiters = []

  const deliver = () => {
    while (frames.length && waiters.length) waiters.shift().resolve(frames.shift())
  }

  socket.on('data', (chunk) => {
    buffer = Buffer.concat([buffer, chunk])
    while (buffer.length >= 18) {
      const header = buffer.indexOf(Buffer.from([0xaa, 0x55]))
      if (header < 0) {
        buffer = buffer.subarray(-1)
        return
      }
      if (header > 0) buffer = buffer.subarray(header)
      if (buffer.length < 18) return
      const total = 20 + buffer.readUInt16LE(16)
      if (buffer.length < total) return
      frames.push(Buffer.from(buffer.subarray(0, total)))
      buffer = buffer.subarray(total)
    }
    deliver()
  })

  socket.on('close', () => {
    while (waiters.length) waiters.shift().reject(new Error('simulator closed before a complete response'))
  })

  return () => withTimeout(new Promise((resolve, reject) => {
    waiters.push({ resolve, reject })
    deliver()
  }), 'simulator response')
}

module.exports = async function runSimulatorE2E() {
  const instance = startServer({
    host: '127.0.0.1',
    port: 0,
    profile: 'vx1000',
    delay: 0,
    fragment: 7,
    fragmentGap: 1,
    corruptEvery: 0,
    closeAfter: 0,
    coalesceMs: 0,
    strictSerial: true,
    once: false,
    quiet: true,
    log: '',
    inputHex: '',
  })

  const socket = new net.Socket()
  try {
    if (!instance.server.listening) await waitForEvent(instance.server, 'listening', 'simulator listen')
    const address = instance.server.address()
    const connected = waitForEvent(socket, 'connect', 'simulator connect')
    socket.connect(address.port, address.address)
    await connected

    const readFrame = createFrameReader(socket)
    socket.write(makeModelQuery(0x31))
    const model = await readFrame()
    assert.equal(model[3], 0x31)
    assert.equal(model.readUInt16LE(16), 2)
    assert.equal(model.subarray(18, 20).toString('hex'), '0c62')
    assert.equal(frameChecksumIsValid(model), true)

    // Receiving the final fragment can precede the server-side write callback
    // by one event-loop turn. Wait for that callback before the next request.
    await waitForCondition(() => instance.state.responses === 1, 'first response completion')
    socket.write(makeInputQuery(0x32))
    const inputs = await readFrame()
    assert.equal(inputs[3], 0x32)
    assert.equal(inputs.readUInt16LE(16), 256)
    assert.equal(inputs[18], 0x61)
    assert.equal(inputs[18 + (7 * 32)], 0xe0)
    assert.equal(frameChecksumIsValid(inputs), true)

    await waitForCondition(() => instance.state.responses === 2, 'second response completion')
    socket.write(makeReadRequest(0x33, layerAddress(2), LAYER_PAYLOAD_BYTES))
    const pipBefore = await readFrame()
    assert.equal(pipBefore.readUInt16LE(16), LAYER_PAYLOAD_BYTES)
    assert.equal(pipBefore[18], 0)
    assert.equal(pipBefore[19], 1)

    await waitForCondition(() => instance.state.responses === 3, 'layer response completion')
    socket.write(makeWriteRequest(0x34, 0x13510102, Buffer.from([0])))
    const saveAck = await readFrame()
    assert.equal(saveAck.readUInt16LE(16), 0)

    await waitForCondition(() => instance.state.responses === 4, 'save response completion')
    const enabledPip = Buffer.from(pipBefore.subarray(18, 18 + LAYER_PAYLOAD_BYTES))
    enabledPip[0] = 1
    socket.write(makeWriteRequest(0x35, layerAddress(2), enabledPip))
    const layerWriteAck = await readFrame()
    assert.equal(layerWriteAck.readUInt16LE(16), 0)

    await waitForCondition(() => instance.state.responses === 5, 'layer write completion')
    socket.write(makeReadRequest(0x36, layerAddress(2), LAYER_PAYLOAD_BYTES))
    const pipEnabled = await readFrame()
    assert.equal(pipEnabled[18], 1)

    await waitForCondition(() => instance.state.responses === 6, 'enabled layer response completion')
    socket.write(makeWriteRequest(0x37, 0x13510100, Buffer.from([0])))
    await readFrame()

    await waitForCondition(() => instance.state.responses === 7, 'recall response completion')
    socket.write(makeReadRequest(0x38, layerAddress(2), LAYER_PAYLOAD_BYTES))
    const pipRecalled = await readFrame()
    assert.equal(pipRecalled[18], 0, 'preset recall restores the saved layer state')

    await waitForCondition(() => instance.state.responses === 8, 'recalled layer response completion')
    assert.equal(instance.state.requests, 8)
    assert.equal(instance.state.responses, 8)
    assert.equal(instance.state.maxInFlight, 1)
    assert.equal(instance.state.concurrencyViolations, 0)
  } finally {
    socket.destroy()
    if (instance.server.listening) {
      await withTimeout(new Promise((resolve) => instance.server.close(resolve)), 'simulator close')
    }
  }

  const unsupported = startServer({
    host: '127.0.0.1', port: 0, profile: 'vx600', delay: 0, fragment: 0, fragmentGap: 0,
    corruptEvery: 0, closeAfter: 0, coalesceMs: 0, strictSerial: true, once: false,
    quiet: true, log: '', inputHex: '', layerReadSupported: false,
  })
  const unsupportedSocket = new net.Socket()
  try {
    if (!unsupported.server.listening) await waitForEvent(unsupported.server, 'listening', 'no-layer simulator listen')
    const unsupportedAddress = unsupported.server.address()
    const unsupportedConnected = waitForEvent(unsupportedSocket, 'connect', 'no-layer simulator connect')
    unsupportedSocket.connect(unsupportedAddress.port, unsupportedAddress.address)
    await unsupportedConnected
    const readUnsupportedFrame = createFrameReader(unsupportedSocket)

    unsupportedSocket.write(makeReadRequest(0x41, layerAddress(1), LAYER_PAYLOAD_BYTES))
    await waitForCondition(() => unsupported.state.requests === 1, 'ignored layer request received')
    await new Promise((resolve) => setTimeout(resolve, 25))
    assert.equal(unsupported.state.responses, 0)
    assert.equal(unsupportedSocket.destroyed, false, 'unsupported layer read keeps TCP usable')

    unsupportedSocket.write(makeModelQuery(0x42))
    const modelAfterIgnoredProbe = await readUnsupportedFrame()
    assert.equal(modelAfterIgnoredProbe.subarray(18, 20).toString('hex'), '0e62')
    await waitForCondition(() => unsupported.state.responses === 1, 'model response after ignored probe')
    assert.equal(unsupported.state.concurrencyViolations, 0)
  } finally {
    unsupportedSocket.destroy()
    if (unsupported.server.listening) {
      await withTimeout(new Promise((resolve) => unsupported.server.close(resolve)), 'no-layer simulator close')
    }
  }
}
