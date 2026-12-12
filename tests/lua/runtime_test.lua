local T = dofile("tests/lua/_testlib.lua")
local Stub = dofile("tests/lua/qsys_stub.lua")
print = function() end -- keep expected protocol diagnostics out of test output

Stub.Reset()
dofile("src/info.lua")
dofile("src/profiles.lua")
dofile("src/design.lua")
dofile("src/protocol.lua")
Stub.InstallControls(GetControls({}))
dofile("src/runtime.lua")

local function le16(value)
  return string.char(value % 256, math.floor(value / 256) % 256)
end

local function le32(value)
  return string.char(
    value % 256,
    math.floor(value / 0x100) % 256,
    math.floor(value / 0x10000) % 256,
    math.floor(value / 0x1000000) % 256
  )
end

local function response(counter, address, payload)
  payload = payload or ""
  local code = #payload == 0 and 1 or 0
  local body = string.char(
    0xaa, 0x55, 0x00, counter,
    0x00, 0xfe, 0x00, 0x00, 0x00, 0x00, code, 0x00,
    address[1], address[2], address[3], address[4]
  ) .. le16(#payload) .. payload
  return body .. le16(NovaProtocol.Checksum(body))
end

local function layerPayload(layerIndex, enabled)
  return string.char(enabled and 1 or 0, layerIndex - 1, 0, layerIndex - 1, 0x61) ..
    le32(0) .. le32(0) .. le32(1920) .. le32(1080) .. string.rep("\0", 26) .. string.char(100)
end

local function completeLayerProbes(socket, count)
  for layerIndex = 1, count do
    T.truthy(NovaRuntime.state.inflight, "layer probe must be in flight")
    T.contains(NovaRuntime.state.inflight.name, "Probe")
    socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.LayerAddress(layerIndex),
      layerPayload(layerIndex, layerIndex == 1)))
  end
end

local socket = Stub.LastSocket()
T.truthy(socket, "runtime creates one TcpSocket")
T.eq(#socket.writes, 0, "loading runtime must not write")
T.falsy(Controls.Connected.Boolean)
T.truthy(Controls.Brightness.IsDisabled, "writes start locked")
T.truthy(Controls.PresetRecall[1].IsDisabled)

T.falsy(NovaRuntime.Connect(), "blank IP must not connect")
T.eq(#socket.connectCalls, 0)
T.contains(Controls.LastError.String, "IP")

Controls.IPAddress.String = " 192.0.2.123 "
Controls.Connect.Boolean = true
T.truthy(NovaRuntime.Connect())
T.eq(#socket.connectCalls, 1)
T.eq(socket.connectCalls[1].host, "192.0.2.123")
T.eq(socket.connectCalls[1].port, 5200)
T.eq(#socket.writes, 0, "TCP connect attempt itself must not write")

socket:EmitConnected()
T.eq(#socket.writes, 1, "connected event sends only read-only identification")
T.eq(NovaProtocol.BytesToHex(socket.writes[1], ""), "55AA0000FE000000000000000200000002005756")
T.eq(NovaRuntime.state.inflight.name, "Read model ID")

local modelCounter = NovaRuntime.state.inflight.counter
socket:Feed(response(modelCounter, NovaProtocol.Addresses.Model, string.char(0x0c, 0x62)))
T.eq(NovaRuntime.state.profile.model, "VX1000")
T.eq(Controls.DetectedModel.String, "VX1000")
T.eq(Controls.ModeID.String, "0C62")
T.truthy(Controls.Connected.Boolean, "connected requires valid known model handshake")
T.falsy(Controls.Brightness.IsDisabled)
T.eq(#Controls.Layer.Choices, 3)
T.eq(#Controls.Input.Choices, 7, "Mosaic stays hidden until PIP states are known")
T.eq(#socket.writes, 2, "model ACK serially dispatches input poll")
T.eq(NovaRuntime.state.inflight.name, "Read input status")

local inputBlock = string.char(0x69, 0x00, 0x01, 0x80, 0x07, 0x38, 0x04, 0x1b, 0x41) .. string.rep("\0", 23)
local inputPayload = inputBlock .. string.rep("\0", 224)
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.Addresses.Inputs, inputPayload))
completeLayerProbes(socket, 3)
T.falsy(NovaRuntime.state.inflight)
T.eq(Controls.InputName[1].String, "DVI 1")
T.truthy(Controls.InputSignalPresent[1].Boolean)
T.eq(Controls.InputResolution[1].String, "1920x1080")
T.eq(Controls.InputScanType[1].String, "Progressive")
T.eq(NovaRuntime.state.rxCount, 5)
T.truthy(NovaRuntime.state.layerCapabilities[1])
T.falsy(NovaRuntime.state.layerStates[2].enabled)
T.eq(#Controls.Input.Choices, 8, "Mosaic becomes available after all PIPs are confirmed off")

-- Momentary controls fire only on the press edge, never on release.
local writesBefore = #socket.writes
Controls.Freeze:Trigger(true)
T.eq(#socket.writes, writesBefore + 1)
Controls.Freeze:Trigger(false)
T.eq(#socket.writes, writesBefore + 1, "button release must not duplicate command")
local freezeCounter = NovaRuntime.state.inflight.counter
Stub.Advance(0.125)
socket:Feed(response(freezeCounter, NovaProtocol.Addresses.Display))
T.eq(Controls.LastCommand.String, "Freeze (confirmed)")
T.eq(Controls.AckLatencyMs.Value, 125, "ACK latency uses monotonic timer")

-- Brightness events within 250 ms collapse to the last value.
writesBefore = #socket.writes
Controls.Brightness:Trigger(10)
Controls.Brightness:Trigger(20)
Controls.Brightness:Trigger(30)
Stub.Advance(0.249)
T.eq(#socket.writes, writesBefore)
Stub.Advance(0.001)
T.eq(#socket.writes, writesBefore + 1, "debounce emits one brightness write")
T.eq(string.byte(socket.writes[#socket.writes], 19), 77, "30 percent rounds to 77/255")

-- A bad ACK is discarded and counted; it neither confirms nor retries a write.
local brightnessCounter = NovaRuntime.state.inflight.counter
local brightnessAck = response(brightnessCounter, NovaProtocol.Addresses.Brightness)
local corrupt = brightnessAck:sub(1, -2) .. string.char((brightnessAck:byte(-1) + 1) % 256)
socket:Feed(corrupt)
T.eq(NovaRuntime.state.checksumErrorCount, 1)
T.truthy(NovaRuntime.state.inflight, "invalid ACK leaves command awaiting a valid ACK or timeout")
T.eq(#socket.writes, writesBefore + 1, "bad ACK does not retry write")
socket:Feed(brightnessAck)
T.falsy(NovaRuntime.state.inflight)
T.eq(Controls.LastCommand.String, "Brightness 30% (confirmed)")

-- Debounced brightness also coalesces while another request occupies the wire.
writesBefore = #socket.writes
Controls.Normal:Trigger(true)
Controls.Brightness:Trigger(10)
Stub.Advance(NovaRuntime.BrightnessDebounce)
T.eq(#NovaRuntime.state.queue, 1)
Controls.Brightness:Trigger(20)
Stub.Advance(NovaRuntime.BrightnessDebounce)
T.eq(#NovaRuntime.state.queue, 1, "new brightness replaces queued brightness")
T.eq(#socket.writes, writesBefore + 1, "queued brightness cannot pipeline")
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.Addresses.Display))
T.eq(#socket.writes, writesBefore + 2)
T.eq(string.byte(socket.writes[#socket.writes], 19), 51, "coalesced brightness keeps latest value")
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.Addresses.Brightness))

-- Queue is strictly serial: second write waits for the first ACK.
writesBefore = #socket.writes
Controls.Normal:Trigger(true)
Controls.Blackout:Trigger(true)
T.eq(#socket.writes, writesBefore + 1)
T.eq(#NovaRuntime.state.queue, 1)
local normalCounter = NovaRuntime.state.inflight.counter
local wrongCounter = (normalCounter + 1) % 256
socket:Feed(response(wrongCounter, NovaProtocol.Addresses.Display))
T.eq(#socket.writes, writesBefore + 1, "unmatched ACK cannot release serial queue")
T.eq(NovaRuntime.state.inflight.counter, normalCounter)
socket:Feed(response(normalCounter, NovaProtocol.Addresses.Display))
T.eq(#socket.writes, writesBefore + 2, "next request dispatches only after ACK")
T.eq(NovaRuntime.state.inflight.name, "Blackout")
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.Addresses.Display))
T.falsy(NovaRuntime.state.inflight)

-- Timeout disconnects and schedules reconnect, without retrying the write.
Controls.Normal:Trigger(true)
writesBefore = #socket.writes
T.truthy(NovaRuntime.state.inflight)
for index = 1, NovaRuntime.MaxQueueDepth do
  local accepted = NovaRuntime.QueueCommand({
    name = "Queued read " .. index,
    write = false,
    build = function(counter) return NovaProtocol.BuildModelQuery(counter) end
  })
  T.truthy(accepted)
end
local overflowAccepted, overflowReason = NovaRuntime.QueueCommand({
  name = "Overflow read",
  write = false,
  build = function(counter) return NovaProtocol.BuildModelQuery(counter) end
})
T.falsy(overflowAccepted)
T.contains(overflowReason, "full")
T.eq(Controls.QueueDepth.Value, NovaRuntime.MaxQueueDepth + 1, "depth includes in-flight command")
Stub.Advance(NovaRuntime.CommandTimeout)
T.eq(NovaRuntime.state.timeoutCount, 1)
T.falsy(NovaRuntime.state.inflight)
T.eq(#NovaRuntime.state.queue, 0)
T.eq(#socket.writes, writesBefore, "timed out write is never retried")
T.eq(socket.disconnectCalls, 1)
T.falsy(Controls.Connected.Boolean)
T.truthy(Controls.Brightness.IsDisabled)

Stub.Advance(NovaRuntime.ReconnectDelay)
T.eq(#socket.connectCalls, 2, "reconnect occurs after five seconds")
T.eq(#socket.writes, writesBefore)

-- Unknown ModeID completes TCP exchange but never unlocks operational writes.
socket:EmitConnected()
T.eq(#socket.writes, writesBefore + 1)
local unknownCounter = NovaRuntime.state.inflight.counter
socket:Feed(response(unknownCounter, NovaProtocol.Addresses.Model, string.char(0xff, 0xff)))
T.falsy(NovaRuntime.state.profile)
T.falsy(Controls.Connected.Boolean)
T.eq(Controls.DetectedModel.String, "Unknown")
T.truthy(Controls.ApplyInput.IsDisabled)
T.contains(Controls.LastError.String, "Unsupported ModeID")
local writesAtUnknown = #socket.writes
Controls.Normal:Trigger(true)
Controls.Normal:Trigger(false)
T.eq(#socket.writes, writesAtUnknown, "unsupported model cannot send operational writes")

-- A late Connected event cannot revive a connection after the toggle was disabled.
local disconnectsBeforeLateEvent = socket.disconnectCalls
Controls.Connect.Boolean = false
socket:EmitConnected()
T.eq(#socket.writes, writesAtUnknown, "late Connected event must not start a handshake")
T.eq(socket.disconnectCalls, disconnectsBeforeLateEvent + 1)
T.falsy(NovaRuntime.state.socketConnected)
T.falsy(Controls.Connected.Boolean)

-- A synchronous socket write error compromises the transport and never retries the command.
Controls.Connect.Boolean = true
T.truthy(NovaRuntime.Connect())
socket:EmitConnected()
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.Addresses.Model, string.char(0x0c, 0x62)))
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.Addresses.Inputs, inputPayload))
completeLayerProbes(socket, 3)
T.truthy(Controls.Connected.Boolean)
local writesBeforeFailure = #socket.writes
local disconnectsBeforeFailure = socket.disconnectCalls
local originalWrite = socket.Write
function socket:Write() error("injected write failure") end
Controls.Normal:Trigger(true)
T.eq(#socket.writes, writesBeforeFailure, "failed write is not recorded or retried")
T.eq(socket.disconnectCalls, disconnectsBeforeFailure + 1)
T.falsy(NovaRuntime.state.inflight)
T.eq(#NovaRuntime.state.queue, 0)
T.falsy(NovaRuntime.state.socketConnected)
T.falsy(Controls.Connected.Boolean)
T.truthy(Controls.Brightness.IsDisabled)
T.contains(Controls.LastError.String, "injected write failure")
socket.Write = originalWrite

T.finish("runtime queue and connection state")
