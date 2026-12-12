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

local function layerPayload(layerIndex, enabled, cardNumber, sourceCode, marker)
  local reserved = {}
  for index = 1, 26 do reserved[index] = string.char((marker or 0) + index - 1) end
  return string.char(
    enabled and 1 or 0,
    layerIndex - 1,
    cardNumber or 0,
    layerIndex - 1,
    sourceCode or 0x61
  ) .. le32(111 * layerIndex) .. le32(222 * layerIndex) .. le32(1920) .. le32(1080) ..
    table.concat(reserved) .. string.char(75)
end

local function inputPayload()
  local block = string.char(0x61, 0x00, 0x01, 0x80, 0x07, 0x38, 0x04, 0x1b, 0x41) .. string.rep("\0", 23)
  return block .. string.rep("\0", 224)
end

local function completeHandshake(socket)
  Controls.IPAddress.String = "192.0.2.123"
  Controls.Connect.Boolean = true
  T.truthy(NovaRuntime.Connect())
  socket:EmitConnected()
  socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.Addresses.Model, string.char(0x0c, 0x62)))
  socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.Addresses.Inputs, inputPayload()))
  for layerIndex = 1, 3 do
    socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.LayerAddress(layerIndex),
      layerPayload(layerIndex, layerIndex == 1, 0, 0x61, layerIndex * 8)))
  end
  NovaRuntime.pollTimer:Stop()
  T.falsy(NovaRuntime.state.inflight)
  T.truthy(Controls.Connected.Boolean)
end

local function editShortcut(index, action, layer, input, preset, pattern, brightness, label)
  if not Controls.ShortcutEditMode.Boolean then Controls.ShortcutEditMode:Trigger(true) end
  Controls.Shortcut[index]:Trigger(true)
  Controls.Shortcut[index]:Trigger(false)
  Controls.ShortcutAction:Trigger(action)
  if layer then Controls.ShortcutLayer:Trigger(layer) end
  if input then Controls.ShortcutInput.String = input end
  if preset then Controls.ShortcutPreset.Value = preset end
  if pattern then Controls.ShortcutPattern.String = pattern end
  if brightness then Controls.ShortcutBrightness.Value = brightness end
  Controls.ShortcutLabel.String = label or ""
  Controls.ShortcutApply:Trigger(true)
  Controls.ShortcutApply:Trigger(false)
end

local socket = Stub.LastSocket()
T.eq(#socket.writes, 0, "shortcut initialization is write-free")
T.eq(Controls.ShortcutConfigVersion.String, "1")
T.eq(Controls.ShortcutConfigAction[1].String, "Empty")

completeHandshake(socket)
local handshakeWrites = #socket.writes

-- Edit Mode selects and persists a slot without touching the processor.
editShortcut(1, "Route Input", "PIP 1", "DVI 2", nil, nil, nil, "PIP CAM 2 LABEL THAT IS TOO LONG")
T.eq(#socket.writes, handshakeWrites, "editing a shortcut must never send a command")
T.eq(Controls.ShortcutConfigAction[1].String, "Route Input")
T.eq(Controls.ShortcutConfigLayer[1].String, "PIP 1")
T.eq(Controls.ShortcutConfigInput[1].String, "DVI 2")
T.eq(#Controls.ShortcutConfigLabel[1].String, 24, "custom label is capped at 24 characters")
T.contains(Controls.ShortcutEditorStatus.String, "30 seconds")
local beforeEditModeLegacy = #socket.writes
Controls.Normal:Trigger(true)
Controls.Normal:Trigger(false)
T.eq(#socket.writes, beforeEditModeLegacy, "Edit Mode globally locks legacy writes")
T.contains(Controls.LastError.String, "Edit Mode")

Controls.ShortcutEditMode:Trigger(false)
T.falsy(Controls.Shortcut[1].IsDisabled)
local beforeRoute = #socket.writes
Controls.Shortcut[1]:Trigger(true)
Controls.Shortcut[1]:Trigger(false)
T.eq(#socket.writes, beforeRoute + 1, "route shortcut writes once on press only")
T.eq(string.byte(socket.writes[#socket.writes], 11), 1)
T.eq(NovaProtocol.BytesToHex(socket.writes[#socket.writes]:sub(13, 16), ""), "42000213")
socket:Feed(response(NovaRuntime.state.inflight.counter, { 0x42, 0x00, 0x02, 0x13 }))
T.contains(NovaRuntime.state.inflight.name, "after route")
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.LayerAddress(2),
  layerPayload(2, false, 3, 0x6a, 16)))
T.falsy(NovaRuntime.state.inflight)

-- Save Preset is armed by the first touch and written only by the second.
editShortcut(2, "Save Preset", nil, nil, 4)
Controls.ShortcutEditMode:Trigger(false)
local beforeSave = #socket.writes
Controls.Shortcut[2]:Trigger(true)
Controls.Shortcut[2]:Trigger(false)
T.eq(#socket.writes, beforeSave, "first Save touch only arms")
T.contains(Controls.Shortcut[2].Legend, "PRESS AGAIN")
Controls.Shortcut[2]:Trigger(true)
Controls.Shortcut[2]:Trigger(false)
T.eq(#socket.writes, beforeSave + 1, "second Save touch emits one write")
T.eq(NovaProtocol.BytesToHex(socket.writes[#socket.writes]:sub(13, 16), ""), "02015113")
T.eq(string.byte(socket.writes[#socket.writes], 19), 3, "preset slot is zero-based on wire")
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.Addresses.PresetSave))
T.eq(Controls.LastCommand.String, "Save preset 4 (confirmed)")
T.falsy(NovaRuntime.state.saveArmShortcut)
local beforeInvalidSave = #socket.writes
local invalidSaveAccepted = NovaRuntime.ExecutePresetSave(0)
T.falsy(invalidSaveAccepted)
T.eq(#socket.writes, beforeInvalidSave, "invalid Save slot fails closed")

-- Arming expires and entering Edit Mode cancels it without a write.
beforeSave = #socket.writes
Controls.Shortcut[2]:Trigger(true)
Controls.Shortcut[2]:Trigger(false)
Stub.Advance(NovaRuntime.SaveArmDuration)
T.eq(#socket.writes, beforeSave)
T.falsy(NovaRuntime.state.saveArmShortcut)
Controls.Shortcut[2]:Trigger(true)
Controls.Shortcut[2]:Trigger(false)
Controls.Shortcut[8]:Trigger(true)
Controls.Shortcut[8]:Trigger(false)
T.falsy(NovaRuntime.state.saveArmShortcut, "another tile cancels Save even when that tile is invalid")
Controls.Shortcut[2]:Trigger(true)
Controls.Shortcut[2]:Trigger(false)
Controls.ShortcutEditMode:Trigger(true)
T.falsy(NovaRuntime.state.saveArmShortcut)
T.eq(#socket.writes, beforeSave)

-- A layer toggle is Main-read -> target-read -> one full write. Every field
-- after Switch must match the freshly read target payload byte-for-byte.
editShortcut(3, "Layer Toggle", "PIP 1")
Controls.ShortcutEditMode:Trigger(false)
local beforeLayer = #socket.writes
Controls.Shortcut[3]:Trigger(true)
Controls.Shortcut[3]:Trigger(false)
T.eq(#socket.writes, beforeLayer + 1)
T.eq(string.byte(socket.writes[#socket.writes], 11), 0, "layer transaction starts with a read")
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.LayerAddress(1),
  layerPayload(1, true, 0, 0x61, 8)))
T.eq(string.byte(socket.writes[#socket.writes], 11), 0)
local targetPayload = layerPayload(2, false, 3, 0x6a, 16)
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.LayerAddress(2), targetPayload))
local layerWrite = socket.writes[#socket.writes]
T.eq(string.byte(layerWrite, 11), 1, "layer transaction ends with one write")
T.eq(NovaProtocol.BytesToHex(layerWrite:sub(13, 16), ""), "40000213")
T.eq(string.byte(layerWrite, 19), 1, "toggle changed only Switch to On")
T.eq(layerWrite:sub(20, 66), targetPayload:sub(2), "all non-Switch bytes are preserved")
T.eq(#socket.writes, beforeLayer + 3, "toggle sends two reads and one write")
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.LayerAddress(2)))
T.contains(NovaRuntime.state.inflight.name, "Verify")
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.LayerAddress(2),
  layerPayload(2, true, 3, 0x6a, 16)))
T.truthy(NovaRuntime.state.layerStates[2].enabled)

-- Main->Mosaic re-reads both PIPs after entering the queue. If a PIP changes
-- while another command occupies the wire, the queued route must fail closed.
local pipOff = NovaProtocol.DecodeLayerState(layerPayload(2, false, 3, 0x6a, 16), 2)
NovaRuntime.StoreLayerState(2, pipOff)
editShortcut(5, "Route Input", "Main", "Mosaic")
Controls.ShortcutEditMode:Trigger(false)
T.falsy(Controls.Shortcut[5].IsDisabled)
local beforeMosaicRace = #socket.writes
Controls.Normal:Trigger(true)
Controls.Normal:Trigger(false)
Controls.Shortcut[5]:Trigger(true)
Controls.Shortcut[5]:Trigger(false)
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.Addresses.Display))
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.LayerAddress(2),
  layerPayload(2, true, 3, 0x6a, 16)))
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.LayerAddress(3),
  layerPayload(3, false, 0, 0x61, 24)))
T.eq(#socket.writes, beforeMosaicRace + 3, "Mosaic race emits one unrelated write and two safety reads")
T.contains(Controls.LastError.String, "PIP is on")
T.falsy(NovaRuntime.state.inflight)

-- A structurally invalid fresh read disables the action and cannot write.
editShortcut(4, "Layer On", "PIP 2")
Controls.ShortcutEditMode:Trigger(false)
local beforeInvalid = #socket.writes
Controls.Shortcut[4]:Trigger(true)
Controls.Shortcut[4]:Trigger(false)
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.LayerAddress(1),
  layerPayload(1, true, 0, 0x61, 8)))
local wrongWindowPayload = layerPayload(2, false, 0, 0x61, 24)
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.LayerAddress(3), wrongWindowPayload))
T.eq(#socket.writes, beforeInvalid + 2, "invalid layer payload produces reads only")
T.eq(NovaRuntime.state.layerCapabilities[3], false)
T.truthy(Controls.Shortcut[4].IsDisabled)

-- Invalid model/layer combinations stay configured but are disabled, never remapped.
editShortcut(6, "Route Input", "PIP 1", "Mosaic")
Controls.ShortcutEditMode:Trigger(false)
T.eq(Controls.ShortcutConfigInput[6].String, "Mosaic")
T.truthy(Controls.Shortcut[6].IsDisabled)
local beforeInvalidRoute = #socket.writes
Controls.Shortcut[6]:Trigger(true)
Controls.Shortcut[6]:Trigger(false)
T.eq(#socket.writes, beforeInvalidRoute)
T.eq(Controls.ShortcutConfigInput[6].String, "Mosaic")

-- Optional capability timeouts do not disconnect or erase the valid handshake.
NovaRuntime.ExecuteRefresh()
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.Addresses.Inputs, inputPayload()))
local disconnectsBeforeProbeTimeout = socket.disconnectCalls
Stub.Advance(NovaRuntime.CommandTimeout)
T.eq(socket.disconnectCalls, disconnectsBeforeProbeTimeout)
T.truthy(Controls.Connected.Boolean)
T.truthy(NovaRuntime.state.profile)
T.eq(NovaRuntime.state.layerCapabilities[1], false)

-- Clear persists an Empty slot without executing, and an unknown future
-- configuration version fails closed instead of attempting a migration.
local beforeClear = #socket.writes
editShortcut(7, "Normal")
Controls.ShortcutClear:Trigger(true)
Controls.ShortcutClear:Trigger(false)
T.eq(Controls.ShortcutConfigAction[7].String, "Empty")
T.eq(#socket.writes, beforeClear)
Controls.ShortcutEditMode:Trigger(false)
Controls.ShortcutConfigVersion.String = "2"
NovaRuntime.InitializeShortcutConfiguration()
T.falsy(NovaRuntime.state.shortcutConfigSupported)
for index = 1, NovaRuntime.ShortcutCount do
  T.truthy(Controls.Shortcut[index].IsDisabled, "unsupported config version disables slot " .. index)
end
T.eq(#socket.writes, beforeClear, "config version checks are write-free")

-- Complete the remaining optional probes, then prove a timeout during the
-- mandatory fresh read cannot fall through to a layer write.
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.LayerAddress(2),
  layerPayload(2, false, 3, 0x6a, 16)))
socket:Feed(response(NovaRuntime.state.inflight.counter, NovaProtocol.LayerAddress(3),
  layerPayload(3, false, 0, 0x61, 24)))
Controls.ShortcutConfigVersion.String = "1"
NovaRuntime.state.shortcutConfigSupported = true
Controls.ShortcutEditMode.Boolean = false
NovaRuntime.SetWritesEnabled(true)
local beforeLayerTimeout = #socket.writes
T.truthy(NovaRuntime.ExecuteLayerSwitch(2, "Layer Off"))
T.eq(string.byte(socket.writes[#socket.writes], 11), 0)
Stub.Advance(NovaRuntime.CommandTimeout)
T.eq(#socket.writes, beforeLayerTimeout + 1, "RMW timeout sends the read only")
T.falsy(Controls.Connected.Boolean)

T.finish("shortcut editor, safety and layer transactions")
