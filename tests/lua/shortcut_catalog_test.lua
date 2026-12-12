local T = dofile("tests/lua/_testlib.lua")
local Stub = dofile("tests/lua/qsys_stub.lua")
print = function() end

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
  return string.char(value % 256, math.floor(value / 0x100) % 256,
    math.floor(value / 0x10000) % 256, math.floor(value / 0x1000000) % 256)
end

local function response(counter, address, payload)
  payload = payload or ""
  local code = #payload == 0 and 1 or 0
  local body = string.char(0xaa, 0x55, 0x00, counter, 0x00, 0xfe, 0, 0, 0, 0, code, 0,
    address[1], address[2], address[3], address[4]) .. le16(#payload) .. payload
  return body .. le16(NovaProtocol.Checksum(body))
end

local function layerPayload(layerIndex, enabled)
  return string.char(enabled and 1 or 0, layerIndex - 1, 0, layerIndex - 1, 0x61) ..
    le32(0) .. le32(0) .. le32(1920) .. le32(1080) .. string.rep("\0", 26) .. string.char(100)
end

local inputPayload = string.char(0x61, 0, 1, 0x80, 0x07, 0x38, 0x04, 0x1b, 0x41) .. string.rep("\0", 247)

local socket = Stub.LastSocket()
Controls.IPAddress.String = "192.0.2.123"
Controls.Connect.Boolean = true
NovaRuntime.Connect()
socket:EmitConnected()
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.Addresses.Model, string.char(0x0c, 0x62)))
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.Addresses.Inputs, inputPayload))
for layerIndex = 1, 3 do
  socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.LayerAddress(layerIndex),
    layerPayload(layerIndex, layerIndex == 1)))
end
NovaRuntime.pollTimer:Stop()

local function configure(action, options)
  options = options or {}
  Controls.ShortcutConfigAction[1].String = action
  Controls.ShortcutConfigLayer[1].String = options.layer or "Main"
  Controls.ShortcutConfigInput[1].String = options.input or "HDMI 1"
  Controls.ShortcutConfigPreset[1].Value = options.preset or 1
  Controls.ShortcutConfigPattern[1].String = options.pattern or "Black"
  Controls.ShortcutConfigBrightness[1].Value = options.brightness or 100
  Controls.ShortcutConfigLabel[1].String = ""
  NovaRuntime.UpdateShortcutTiles()
  T.falsy(Controls.Shortcut[1].IsDisabled, action .. " tile should be enabled")
end

local function press()
  Controls.Shortcut[1]:Trigger(true)
  Controls.Shortcut[1]:Trigger(false)
end

local function completeLayerReads(count)
  for _ = 1, count do
    local layerIndex
    for candidate = 1, 3 do
      if NovaRuntime.state.inflight.expectedAddress == NovaProtocol.BytesToHex(NovaProtocol.LayerAddress(candidate), "") then
        layerIndex = candidate
        break
      end
    end
    T.truthy(layerIndex, "expected a layer read")
    socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.LayerAddress(layerIndex),
      layerPayload(layerIndex, layerIndex == 1)))
  end
end

local function simpleWrite(action, address, options, payloadByte)
  configure(action, options)
  local before = #socket.writes
  press()
  T.eq(#socket.writes, before + 1, action .. " emits one request")
  T.eq(string.byte(socket.writes[#socket.writes], 11), 1, action .. " is a write")
  T.eq(NovaProtocol.BytesToHex(socket.writes[#socket.writes]:sub(13, 16), ""),
    NovaProtocol.BytesToHex(address, ""), action .. " address")
  if payloadByte ~= nil then T.eq(string.byte(socket.writes[#socket.writes], 19), payloadByte, action .. " payload") end
  socket:Feed(response(NovaRuntime.state.inflight.counter, address))
  T.contains(Controls.LastCommand.String, "confirmed", action .. " is ACK-confirmed")
end

simpleWrite("Normal", NovaProtocol.Addresses.Display, nil, 0x03)
simpleWrite("Freeze", NovaProtocol.Addresses.Display, nil, 0x04)
simpleWrite("Blackout", NovaProtocol.Addresses.Display, nil, 0x05)
simpleWrite("Test Pattern", NovaProtocol.Addresses.Display, { pattern = "Grid" }, 0x06)
simpleWrite("Set Brightness", NovaProtocol.Addresses.Brightness, { brightness = 25 }, 64)

configure("Load Preset", { preset = 3 })
local beforeLoad = #socket.writes
press()
T.eq(#socket.writes, beforeLoad + 1)
T.eq(string.byte(socket.writes[#socket.writes], 19), 2)
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.Addresses.Preset))
completeLayerReads(3)
T.eq(Controls.LastCommand.String, "Recall preset 3 (confirmed)")

configure("Refresh Status")
local beforeRefresh = #socket.writes
press()
T.eq(string.byte(socket.writes[#socket.writes], 11), 0)
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.Addresses.Inputs, inputPayload))
completeLayerReads(3)
T.eq(#socket.writes, beforeRefresh + 4, "Refresh performs one input read and three layer probes")

configure("Layer Off", { layer = "Main" })
local beforeOff = #socket.writes
press()
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.LayerAddress(1), layerPayload(1, true)))
T.eq(string.byte(socket.writes[#socket.writes], 11), 1)
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.LayerAddress(1)))
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.LayerAddress(1), layerPayload(1, false)))
T.eq(#socket.writes, beforeOff + 3, "Layer Off sends read, write and verification read")

local beforeNoOp = #socket.writes
press()
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.LayerAddress(1), layerPayload(1, false)))
T.eq(#socket.writes, beforeNoOp + 1, "already-Off action performs the safety read only")
T.contains(Controls.LastCommand.String, "already Off")

local persistedAction = Controls.ShortcutConfigAction[1].String
local beforeReload = #socket.writes
NovaRuntime.InitializeShortcutConfiguration()
T.eq(Controls.ShortcutConfigAction[1].String, persistedAction, "runtime reinitialization keeps backing controls")
T.eq(#socket.writes, beforeReload, "configuration reinitialization is write-free")

Controls.ShortcutConfigAction[2].String = "Save Preset"
Controls.ShortcutConfigPreset[2].Value = 5
NovaRuntime.UpdateShortcutTiles()
Controls.Shortcut[2]:Trigger(true)
Controls.Shortcut[2]:Trigger(false)
T.eq(NovaRuntime.state.saveArmShortcut, 2)
local beforeDisconnect = #socket.writes
NovaRuntime.Disconnect()
T.falsy(NovaRuntime.state.saveArmShortcut, "disconnect cancels Save arm")
T.eq(#socket.writes, beforeDisconnect, "disconnect does not execute armed Save")

T.finish("complete shortcut action catalog")
