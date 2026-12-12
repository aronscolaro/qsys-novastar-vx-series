#!/usr/bin/env node
"use strict";

// Read-only hardware validation: ModelID followed by the documented 256-byte
// input-status query. This script contains no write command builders.
const net = require("net");

const hostIndex = process.argv.indexOf("--host");
const host = hostIndex >= 0 ? process.argv[hostIndex + 1] : undefined;
const portIndex = process.argv.indexOf("--port");
const port = portIndex >= 0 ? Number(process.argv[portIndex + 1]) : 5200;

const profiles = {
  "1162": { model: "VX400", names: { 0x11: "HDMI 1", 0x12: "HDMI 2", 0x00: "DVI", 0x30: "SDI" } },
  "0E62": { model: "VX600", names: { 0x11: "HDMI 1", 0x12: "HDMI 2", 0x00: "DVI", 0x30: "SDI", 0xe9: "OPT 1", 0xea: "OPT 2", 0xe0: "Mosaic" } },
  "0C62": { model: "VX1000", names: { 0x61: "HDMI 1", 0x62: "HDMI 2", 0x69: "DVI 1", 0x6a: "DVI 2", 0x30: "SDI", 0xe9: "OPT 1", 0xea: "OPT 2", 0xe0: "Mosaic" } },
};

function checksum(buffer, end = buffer.length) {
  let value = 0x5555;
  for (let index = 2; index < end; index += 1) value = (value + buffer[index]) & 0xffff;
  return value;
}

function readRequest(counter, address, responseLength) {
  const frame = Buffer.from([
    0x55, 0xaa, 0x00, counter, 0xfe, 0, 0, 0, 0, 0, 0, 0,
    ...address,
    responseLength & 0xff, (responseLength >>> 8) & 0xff,
    0, 0,
  ]);
  frame.writeUInt16LE(checksum(frame, 18), 18);
  return frame;
}

function decode(frame) {
  if (frame.length < 20 || frame[0] !== 0xaa || frame[1] !== 0x55) throw new Error("invalid response header");
  const length = frame.readUInt16LE(16);
  if (frame.length !== 20 + length) throw new Error("invalid response length");
  if (frame.readUInt16LE(frame.length - 2) !== checksum(frame, frame.length - 2)) throw new Error("invalid response checksum");
  return { counter: frame[3], address: frame.subarray(12, 16), payload: frame.subarray(18, -2) };
}

function clientFor(targetHost, targetPort) {
  const socket = net.createConnection({ host: targetHost, port: targetPort });
  let buffer = Buffer.alloc(0);
  let pending;
  socket.setTimeout(3000);
  socket.on("data", (chunk) => {
    buffer = Buffer.concat([buffer, chunk]);
    while (buffer.length >= 18) {
      const start = buffer.indexOf(Buffer.from([0xaa, 0x55]));
      if (start < 0) { buffer = Buffer.alloc(0); return; }
      if (start > 0) buffer = buffer.subarray(start);
      if (buffer.length < 18) return;
      const total = 20 + buffer.readUInt16LE(16);
      if (buffer.length < total) return;
      const frame = buffer.subarray(0, total);
      buffer = buffer.subarray(total);
      if (pending) {
        const current = pending;
        pending = undefined;
        clearTimeout(current.timer);
        try { current.resolve(decode(frame)); } catch (error) { current.reject(error); }
      }
    }
  });
  socket.on("error", (error) => { if (pending) pending.reject(error); });
  socket.on("timeout", () => socket.destroy(new Error("socket timeout")));
  return {
    socket,
    ready: new Promise((resolve, reject) => { socket.once("connect", resolve); socket.once("error", reject); }),
    query(frame) {
      if (pending) return Promise.reject(new Error("a request is already in flight"));
      return new Promise((resolve, reject) => {
        const timer = setTimeout(() => { pending = undefined; reject(new Error("response timeout")); }, 2500);
        pending = { resolve, reject, timer };
        socket.write(frame);
      });
    },
  };
}

async function main() {
  if (!host || host.startsWith("--") || !Number.isInteger(port) || port < 1 || port > 65535) throw new Error("invalid --host or --port");
  const client = clientFor(host, port);
  try {
    await client.ready;
    const modelReply = await client.query(readRequest(0x37, [0x02, 0, 0, 0], 2));
    if (modelReply.counter !== 0x37) throw new Error("ModelID counter was not echoed");
    const modeId = modelReply.payload.toString("hex").toUpperCase();
    const profile = profiles[modeId];
    if (!profile) throw new Error(`unsupported ModeID ${modeId}`);
    const inputReply = await client.query(readRequest(0x38, [0x01, 0, 0x01, 0x13], 256));
    if (inputReply.counter !== 0x38 || inputReply.payload.length !== 256) throw new Error("invalid input-status response");
    const inputs = [];
    for (let slot = 0; slot < 8; slot += 1) {
      const data = inputReply.payload.subarray(slot * 32, slot * 32 + 32);
      const sourceCode = data[0];
      const frameCount = data.readUInt16LE(7);
      inputs.push({
        slot: slot + 1,
        name: profile.names[sourceCode] || `Source 0x${sourceCode.toString(16).padStart(2, "0").toUpperCase()}`,
        sourceCode: `0x${sourceCode.toString(16).padStart(2, "0").toUpperCase()}`,
        present: data[2] === 1,
        interlaced: data[1] === 1,
        width: data.readUInt16LE(3),
        height: data.readUInt16LE(5),
        frameRate: frameCount ? Number((1_000_000 / frameCount).toFixed(2)) : 0,
      });
    }
    console.log(JSON.stringify({ host, port, model: profile.model, modeId, inputs }, null, 2));
  } finally {
    client.socket.end();
  }
}

main().catch((error) => { console.error(`Hardware read-only test failed: ${error.message}`); process.exitCode = 1; });

