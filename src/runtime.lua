-- Runtime state machine for NovaStar VX400 / VX600 / VX1000 (non-Pro).
-- The device protocol is closed-loop: only one request may be in flight.

NovaRuntime = {
  Port = NovaStarProfiles.Port or 5200,
  CommandTimeout = 2,
  ReconnectDelay = 5,
  PollInterval = 5,
  BrightnessDebounce = 0.25,
  LayerStateMaxAge = 10,
  SaveArmDuration = 8,
  ShortcutCount = 12,
  ShortcutConfigVersion = "1",
  MaxQueueDepth = 32,
  state = {
    queue = {},
    inflight = nil,
    counter = 0,
    profile = nil,
    socketConnected = false,
    parser = NovaProtocol.Parser.New(),
    connectionGeneration = 0,
    txCount = 0,
    rxCount = 0,
    timeoutCount = 0,
    checksumErrorCount = 0,
    layerStates = {},
    layerCapabilities = {},
    shortcutConfigSupported = true,
    selectedShortcut = 1,
    saveArmShortcut = nil,
    saveArmPreset = nil,
    saveArmExpires = 0,
    saveArmGeneration = 0
  }
}

NovaRuntime.ShortcutActions = {
  "Empty", "Route Input", "Layer On", "Layer Off", "Layer Toggle",
  "Load Preset", "Save Preset", "Normal", "Freeze", "Blackout",
  "Test Pattern", "Set Brightness", "Refresh Status"
}

local ShortcutActionSet = {}
for _, action in ipairs(NovaRuntime.ShortcutActions) do ShortcutActionSet[action] = true end

local ShortcutColors = {
  Empty = "#3D4245",
  Route = "#009B89",
  Layer = "#007C70",
  Preset = "#4169A1",
  Save = "#C9393F",
  Armed = "#EEA62F",
  Normal = "#30C969",
  Freeze = "#EEA62F",
  Blackout = "#C9393F",
  Pattern = "#006F63",
  Brightness = "#009B89",
  Refresh = "#536A78"
}

local StatusState = {
  OK = 0,
  COMPROMISED = 1,
  FAULT = 2,
  NOT_PRESENT = 3,
  MISSING = 4,
  INITIALIZING = 5
}

local function SetControlString(control, value)
  if control then control.String = tostring(value or "") end
end

local function SetControlValue(control, value)
  if control then control.Value = tonumber(value) or 0 end
end

local function SetControlBoolean(control, value)
  if control then control.Boolean = value == true end
end

local function ClampInteger(value, minimum, maximum, fallback)
  local number = tonumber(value)
  if not number then number = fallback or minimum end
  number = math.floor(number + 0.5)
  if number < minimum then return minimum end
  if number > maximum then return maximum end
  return number
end

local function Trim(value)
  return tostring(value or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function TruncateLabel(value)
  local label = Trim(value):gsub("[%c]", " ")
  local index, characters, finish = 1, 0, 0
  while index <= #label and characters < 24 do
    local first = string.byte(label, index)
    local length = 1
    if first >= 0xF0 and first <= 0xF4 then length = 4
    elseif first >= 0xE0 and first <= 0xEF then length = 3
    elseif first >= 0xC2 and first <= 0xDF then length = 2 end
    if index + length - 1 > #label then length = 1 end
    finish = index + length - 1
    index = finish + 1
    characters = characters + 1
  end
  return label:sub(1, finish)
end

local function LayerLabel(index)
  return NovaStarProfiles.LayerChoices[index] or ("Layer " .. tostring(index))
end

local function LayerIndexForLabel(profile, label)
  if not profile or type(label) ~= "string" then return nil end
  for index, choice in ipairs(NovaStarProfiles.GetLayerChoices(profile)) do
    if string.upper(choice) == string.upper(label) then return index end
  end
  return nil
end

local function IsMosaicInput(profile, inputOrState)
  if type(inputOrState) == "table" and inputOrState.id then
    return string.upper(tostring(inputOrState.id)) == "MOSAIC"
  end
  if type(inputOrState) == "table" then
    local mosaic = NovaStarProfiles.FindInput(profile, "Mosaic", 1)
    return mosaic ~= nil and
      (inputOrState.cardNumber == mosaic.code or inputOrState.sourceCode == mosaic.connectorCode)
  end
  return false
end

local function DebugEnabled(direction)
  if not Properties or not Properties["Debug Print"] then return false end
  local value = tostring(Properties["Debug Print"].Value or "None")
  return value == "All" or value == "Tx/Rx" or value == direction
end

local function DebugPrint(direction, value)
  if DebugEnabled(direction) then print("NovaStar " .. direction .. ": " .. tostring(value)) end
end

function NovaRuntime.ReportStatus(code, message)
  if Controls and Controls.Status then
    Controls.Status.Value = code
    Controls.Status.String = message or ""
  end
end

function NovaRuntime.UpdateCounters()
  if not Controls then return end
  SetControlValue(Controls.TxCount, NovaRuntime.state.txCount)
  SetControlValue(Controls.RxCount, NovaRuntime.state.rxCount)
  SetControlValue(Controls.TimeoutCount, NovaRuntime.state.timeoutCount)
  SetControlValue(Controls.ChecksumErrorCount, NovaRuntime.state.checksumErrorCount)
  SetControlValue(Controls.QueueDepth, #NovaRuntime.state.queue + (NovaRuntime.state.inflight and 1 or 0))
end

local function SetArrayDisabled(array, disabled)
  if type(array) ~= "table" then return end
  for _, control in ipairs(array) do control.IsDisabled = disabled end
end

local function SetInputSlotDisabled(index, disabled)
  local groups = { "InputName", "InputSignalPresent", "InputResolution", "InputFrameRate", "InputScanType" }
  for _, name in ipairs(groups) do
    local group = Controls and Controls[name]
    if type(group) == "table" and group[index] then group[index].IsDisabled = disabled end
  end
end

function NovaRuntime.SetWritesEnabled(enabled)
  if not Controls then return end
  if Controls.ShortcutEditMode and Controls.ShortcutEditMode.Boolean then enabled = false end
  local disabled = enabled ~= true
  local names = { "Brightness", "Normal", "Freeze", "Blackout", "TestPattern", "ApplyTestPattern", "Layer", "Input", "ApplyInput" }
  for _, name in ipairs(names) do
    if Controls[name] then Controls[name].IsDisabled = disabled end
  end
  SetArrayDisabled(Controls.PresetRecall, disabled)
  if NovaRuntime.UpdateShortcutTiles then NovaRuntime.UpdateShortcutTiles() end
end

local function ClearInputFeedback()
  if not Controls then return end
  for index = 1, 8 do
    SetControlString(Controls.InputName and Controls.InputName[index], "-")
    SetControlBoolean(Controls.InputSignalPresent and Controls.InputSignalPresent[index], false)
    SetControlString(Controls.InputResolution and Controls.InputResolution[index], "-")
    SetControlString(Controls.InputFrameRate and Controls.InputFrameRate[index], "-")
    SetControlString(Controls.InputScanType and Controls.InputScanType[index], "-")
    SetInputSlotDisabled(index, true)
  end
end

function NovaRuntime.ResetIdentity()
  NovaRuntime.state.profile = nil
  NovaRuntime.state.layerStates = {}
  NovaRuntime.state.layerCapabilities = {}
  if NovaRuntime.CancelPresetSaveArm then NovaRuntime.CancelPresetSaveArm() end
  if Controls then
    SetControlBoolean(Controls.Connected, false)
    SetControlString(Controls.DetectedModel, "Unknown")
    SetControlString(Controls.ModeID, "")
    if Controls.Layer then Controls.Layer.Choices = NovaStarProfiles.GetLayerChoices(nil) end
    if Controls.Input then Controls.Input.Choices = NovaStarProfiles.GetInputChoices(nil) end
  end
  NovaRuntime.SetWritesEnabled(false)
  ClearInputFeedback()
  if NovaRuntime.UpdateShortcutEditorChoices then NovaRuntime.UpdateShortcutEditorChoices() end
  if NovaRuntime.UpdateShortcutTiles then NovaRuntime.UpdateShortcutTiles() end
end

function NovaRuntime.ApplyProfile(profile)
  NovaRuntime.state.profile = profile
  if not Controls then return end
  SetControlString(Controls.DetectedModel, profile.model)
  SetControlString(Controls.ModeID, profile.modeID)
  SetControlBoolean(Controls.Connected, true)
  Controls.Layer.Choices = NovaStarProfiles.GetLayerChoices(profile)
  local selectedLayer = LayerIndexForLabel(profile, Controls.Layer.String) or 1
  Controls.Input.Choices = NovaRuntime.GetSafeInputChoices and NovaRuntime.GetSafeInputChoices(profile, selectedLayer) or
    NovaStarProfiles.GetInputChoices(profile, selectedLayer)
  if not NovaStarProfiles.FindInput(profile, Controls.Input.String, selectedLayer) then
    Controls.Input.String = profile.inputs[1].label
  end
  local validLayer = false
  for _, label in ipairs(Controls.Layer.Choices) do
    if label == Controls.Layer.String then validLayer = true break end
  end
  if not validLayer then Controls.Layer.String = Controls.Layer.Choices[1] end
  NovaRuntime.SetWritesEnabled(true)
  if NovaRuntime.UpdateShortcutEditorChoices then NovaRuntime.UpdateShortcutEditorChoices() end
  if NovaRuntime.UpdateShortcutTiles then NovaRuntime.UpdateShortcutTiles() end
  NovaRuntime.ReportStatus(StatusState.OK, profile.model .. " online")
end

local function ControlMomentaryPressed(control)
  return control and control.Boolean == true
end

local function NowSeconds()
  if Timer and Timer.Now then return tonumber(Timer.Now()) or 0 end
  return 0
end

local function LastSeenText()
  if os and os.date then return os.date("%Y-%m-%d %H:%M:%S") end
  return string.format("%.3f", NowSeconds())
end

local function AddressKey(address)
  return NovaProtocol.BytesToHex(address, "")
end

function NovaRuntime.QueueCommand(command)
  command = command or {}
  if type(command.build) ~= "function" then return false, "command has no frame builder" end
  if command.write and Controls and Controls.ShortcutEditMode and Controls.ShortcutEditMode.Boolean then
    SetControlString(Controls.LastError, "Write rejected while Shortcut Edit Mode is active")
    return false, "shortcut edit mode is active"
  end
  if command.write and not NovaRuntime.state.profile then
    SetControlString(Controls and Controls.LastError, "Write rejected: model handshake is incomplete")
    return false, "model handshake is incomplete"
  end
  if command.coalesceKey then
    if command.skipIfInflight and NovaRuntime.state.inflight and
        NovaRuntime.state.inflight.coalesceKey == command.coalesceKey then
      return true
    end
    for index = #NovaRuntime.state.queue, 1, -1 do
      if NovaRuntime.state.queue[index].coalesceKey == command.coalesceKey then
        table.remove(NovaRuntime.state.queue, index)
      end
    end
  end
  if #NovaRuntime.state.queue >= NovaRuntime.MaxQueueDepth then
    SetControlString(Controls and Controls.LastError, "Command queue is full")
    NovaRuntime.ReportStatus(StatusState.COMPROMISED, "Command queue is full")
    return false, "command queue is full"
  end
  if command.priority then
    table.insert(NovaRuntime.state.queue, 1, command)
  else
    NovaRuntime.state.queue[#NovaRuntime.state.queue + 1] = command
  end
  NovaRuntime.UpdateCounters()
  NovaRuntime.DispatchNext()
  return true
end

function NovaRuntime.DispatchNext()
  local state = NovaRuntime.state
  if state.inflight or not state.socketConnected or not NovaRuntime.socket or not NovaRuntime.socket.IsConnected then
    NovaRuntime.UpdateCounters()
    return false
  end
  local command = table.remove(state.queue, 1)
  if not command then NovaRuntime.UpdateCounters() return false end
  if command.write and Controls and Controls.ShortcutEditMode and Controls.ShortcutEditMode.Boolean then
    SetControlString(Controls.LastError, "Queued write cancelled because Shortcut Edit Mode is active")
    NovaRuntime.UpdateCounters()
    NovaRuntime.DispatchNext()
    return false
  end

  local counter = state.counter
  state.counter = NovaProtocol.NextCounter(state.counter)
  local built, frame = pcall(command.build, counter)
  if not built or type(frame) ~= "string" then
    SetControlString(Controls and Controls.LastError, "Command builder failed: " .. tostring(frame))
    NovaRuntime.ReportStatus(StatusState.COMPROMISED, "Command builder failed")
    NovaRuntime.UpdateCounters()
    NovaRuntime.DispatchNext()
    return false
  end
  command.counter = counter
  command.sentAt = NowSeconds()
  command.frame = frame
  state.inflight = command
  state.txCount = state.txCount + 1
  SetControlString(Controls and Controls.LastTX, NovaProtocol.BytesToHex(frame, " "))
  SetControlString(Controls and Controls.LastError, "")
  DebugPrint("Tx", NovaProtocol.BytesToHex(frame, " "))

  local ok, errorText = pcall(function() NovaRuntime.socket:Write(frame) end)
  if not ok then
    SetControlString(Controls and Controls.LastError, tostring(errorText))
    NovaRuntime.ReportStatus(StatusState.COMPROMISED, "TCP write failed")
    if NovaRuntime.socket then NovaRuntime.socket:Disconnect() end
    NovaRuntime.ClearTransport()
    NovaRuntime.ResetIdentity()
    NovaRuntime.ScheduleReconnect()
    return false
  end
  if NovaRuntime.commandTimer then
    NovaRuntime.commandTimer:Stop()
    NovaRuntime.commandTimer:Start(NovaRuntime.CommandTimeout)
  end
  NovaRuntime.UpdateCounters()
  return true
end

function NovaRuntime.QueueModelQuery(priority)
  return NovaRuntime.QueueCommand({
    name = "Read model ID",
    write = false,
    priority = priority == true,
    coalesceKey = "model-query",
    skipIfInflight = true,
    expectedAddress = AddressKey(NovaProtocol.Addresses.Model),
    expectedCode = 0,
    expectedDataLength = 2,
    build = function(counter) return NovaProtocol.BuildModelQuery(counter) end,
    onAck = function(frame)
      local modeID = NovaStarProfiles.NormalizeModeID(frame.payload)
      SetControlString(Controls and Controls.ModeID, modeID or "Invalid")
      local profile = modeID and NovaStarProfiles.FindByModeID(modeID) or nil
      if not profile then
        NovaRuntime.ResetIdentity()
        SetControlString(Controls and Controls.ModeID, modeID or "Invalid")
        SetControlString(Controls and Controls.LastError, "Unsupported ModeID " .. tostring(modeID or ""))
        NovaRuntime.ReportStatus(StatusState.FAULT, "Unsupported NovaStar model")
        return
      end
      NovaRuntime.ApplyProfile(profile)
      NovaRuntime.QueueInputQuery()
      NovaRuntime.QueueLayerCapabilityProbes(false)
      if NovaRuntime.pollTimer then NovaRuntime.pollTimer:Start(NovaRuntime.PollInterval) end
    end
  })
end

function NovaRuntime.UpdateInputFeedback(statuses)
  if not Controls then return end
  local applicableCount = NovaRuntime.state.profile and #NovaRuntime.state.profile.inputs or 0
  for index = 1, 8 do
    local status = index <= applicableCount and statuses[index] or nil
    if status then
      SetInputSlotDisabled(index, false)
      SetControlString(Controls.InputName[index], status.name)
      SetControlBoolean(Controls.InputSignalPresent[index], status.present)
      if status.width > 0 and status.height > 0 then
        SetControlString(Controls.InputResolution[index], string.format("%dx%d", status.width, status.height))
      else
        SetControlString(Controls.InputResolution[index], "-")
      end
      if status.frameRate > 0 then
        SetControlString(Controls.InputFrameRate[index], string.format("%.2f Hz", status.frameRate))
      else
        SetControlString(Controls.InputFrameRate[index], "-")
      end
      SetControlString(Controls.InputScanType[index], status.interlaced and "Interlaced" or "Progressive")
    else
      SetInputSlotDisabled(index, true)
      SetControlString(Controls.InputName[index], "-")
      SetControlBoolean(Controls.InputSignalPresent[index], false)
      SetControlString(Controls.InputResolution[index], "-")
      SetControlString(Controls.InputFrameRate[index], "-")
      SetControlString(Controls.InputScanType[index], "-")
    end
  end
end

function NovaRuntime.QueueInputQuery()
  if not NovaRuntime.state.profile then return false, "model handshake is incomplete" end
  -- A poll already in flight or queued does not need a duplicate.
  if NovaRuntime.state.inflight and NovaRuntime.state.inflight.coalesceKey == "input-poll" then return true end
  return NovaRuntime.QueueCommand({
    name = "Read input status",
    write = false,
    coalesceKey = "input-poll",
    skipIfInflight = true,
    expectedAddress = AddressKey(NovaProtocol.Addresses.Inputs),
    expectedCode = 0,
    expectedDataLength = 256,
    build = function(counter) return NovaProtocol.BuildInputQuery(counter) end,
    onAck = function(frame)
      local statuses = NovaProtocol.ParseInputStatus(frame.payload, NovaRuntime.state.profile)
      NovaRuntime.UpdateInputFeedback(statuses)
    end
  })
end

function NovaRuntime.LayerStateIsFresh(layerIndex)
  local state = NovaRuntime.state.layerStates[layerIndex]
  return state ~= nil and state.observedAt ~= nil and
    (NowSeconds() - state.observedAt) <= NovaRuntime.LayerStateMaxAge
end

function NovaRuntime.CanUseMosaic()
  local profile = NovaRuntime.state.profile
  if not profile or not NovaStarProfiles.FindInput(profile, "Mosaic", 1) then return false end
  for layerIndex = 2, profile.layerCount do
    if NovaRuntime.state.layerCapabilities[layerIndex] ~= true or
        not NovaRuntime.LayerStateIsFresh(layerIndex) or
        NovaRuntime.state.layerStates[layerIndex].enabled then
      return false
    end
  end
  return true
end

function NovaRuntime.GetSafeInputChoices(profile, layerIndex)
  local choices = NovaStarProfiles.GetInputChoices(profile, layerIndex)
  if not profile or layerIndex ~= 1 or NovaRuntime.CanUseMosaic() then return choices end
  local filtered = {}
  for _, choice in ipairs(choices) do
    if string.upper(choice) ~= "MOSAIC" then filtered[#filtered + 1] = choice end
  end
  return filtered
end

function NovaRuntime.StoreLayerState(layerIndex, state)
  state.observedAt = NowSeconds()
  NovaRuntime.state.layerStates[layerIndex] = state
  NovaRuntime.state.layerCapabilities[layerIndex] = true
  if NovaRuntime.UpdateLegacyInputChoices then NovaRuntime.UpdateLegacyInputChoices() end
  if NovaRuntime.UpdateShortcutEditorChoices then NovaRuntime.UpdateShortcutEditorChoices() end
  if NovaRuntime.UpdateShortcutTiles then NovaRuntime.UpdateShortcutTiles() end
end

function NovaRuntime.QueueLayerRead(layerIndex, options)
  options = options or {}
  local profile = NovaRuntime.state.profile
  if not profile or layerIndex < 1 or layerIndex > profile.layerCount then
    return false, "invalid layer for detected model"
  end
  local function fail(reason)
    NovaRuntime.state.layerStates[layerIndex] = nil
    if options.disableCapabilityOnFailure then NovaRuntime.state.layerCapabilities[layerIndex] = false end
    if type(options.onFailure) == "function" then options.onFailure(reason) end
    if NovaRuntime.UpdateLegacyInputChoices then NovaRuntime.UpdateLegacyInputChoices() end
    if NovaRuntime.UpdateShortcutEditorChoices then NovaRuntime.UpdateShortcutEditorChoices() end
    if NovaRuntime.UpdateShortcutTiles then NovaRuntime.UpdateShortcutTiles() end
  end
  return NovaRuntime.QueueCommand({
    name = options.name or ("Read " .. LayerLabel(layerIndex) .. " layer state"),
    write = false,
    optional = options.optional == true,
    priority = options.priority == true,
    coalesceKey = options.coalesceKey,
    skipIfInflight = options.skipIfInflight,
    expectedAddress = AddressKey(NovaProtocol.LayerAddress(layerIndex)),
    expectedCode = 0,
    expectedDataLength = NovaProtocol.LayerPayloadLength,
    build = function(counter) return NovaProtocol.BuildLayerQuery(counter, layerIndex) end,
    onAck = function(frame)
      local decoded, reason = NovaProtocol.DecodeLayerState(frame.payload, layerIndex)
      if not decoded then
        fail("Invalid " .. LayerLabel(layerIndex) .. " layer state: " .. tostring(reason))
        return
      end
      NovaRuntime.StoreLayerState(layerIndex, decoded)
      if type(options.onState) == "function" then options.onState(decoded) end
    end,
    onFailure = fail
  })
end

function NovaRuntime.QueueLayerCapabilityProbes(force)
  local profile = NovaRuntime.state.profile
  if not profile then return false end
  for layerIndex = 1, profile.layerCount do
    if force or NovaRuntime.state.layerCapabilities[layerIndex] == nil then
      NovaRuntime.state.layerCapabilities[layerIndex] = nil
      NovaRuntime.state.layerStates[layerIndex] = nil
      NovaRuntime.QueueLayerRead(layerIndex, {
        name = "Probe " .. LayerLabel(layerIndex) .. " layer state",
        optional = true,
        coalesceKey = "layer-probe-" .. layerIndex,
        skipIfInflight = true,
        disableCapabilityOnFailure = true
      })
    end
  end
  if NovaRuntime.UpdateShortcutTiles then NovaRuntime.UpdateShortcutTiles() end
  return true
end

function NovaRuntime.QueuePollingCycle()
  if not NovaRuntime.state.profile then return false end
  NovaRuntime.QueueInputQuery()
  for layerIndex = 1, NovaRuntime.state.profile.layerCount do
    if NovaRuntime.state.layerCapabilities[layerIndex] == true then
      NovaRuntime.QueueLayerRead(layerIndex, {
        name = "Poll " .. LayerLabel(layerIndex) .. " layer state",
        optional = true,
        coalesceKey = "layer-poll-" .. layerIndex,
        skipIfInflight = true,
        disableCapabilityOnFailure = false
      })
    end
  end
  return true
end

local function FailOptionalCommand(command, reason)
  if NovaRuntime.commandTimer then NovaRuntime.commandTimer:Stop() end
  NovaRuntime.state.inflight = nil
  SetControlString(Controls and Controls.LastError, reason)
  if type(command.onFailure) == "function" then
    local ok, errorText = pcall(command.onFailure, reason)
    if not ok then SetControlString(Controls and Controls.LastError, tostring(errorText)) end
  end
  NovaRuntime.UpdateCounters()
  NovaRuntime.DispatchNext()
end

function NovaRuntime.HandleFrame(frame)
  if type(frame) == "string" then
    local decoded, reason = NovaProtocol.DecodeFrame(frame)
    if not decoded then return false, reason end
    frame = decoded
  end
  if type(frame) ~= "table" then return false, "invalid response" end

  local state = NovaRuntime.state
  state.rxCount = state.rxCount + 1
  SetControlString(Controls and Controls.LastRX, NovaProtocol.BytesToHex(frame.raw or frame.bytes or {}, " "))
  SetControlString(Controls and Controls.LastSeen, LastSeenText())
  DebugPrint("Rx", NovaProtocol.BytesToHex(frame.raw or frame.bytes or {}, " "))

  local command = state.inflight
  if not command or frame.counter ~= command.counter then
    SetControlString(Controls and Controls.LastError, "Unmatched response counter " .. tostring(frame.counter))
    NovaRuntime.UpdateCounters()
    return false, "unmatched response counter"
  end
  if command.expectedAddress and frame.addressKey ~= command.expectedAddress then
    local reason = "Unexpected response address " .. tostring(frame.addressKey)
    if command.optional then FailOptionalCommand(command, reason) else
      SetControlString(Controls and Controls.LastError, reason)
      NovaRuntime.UpdateCounters()
    end
    return false, "unexpected response address"
  end
  if command.expectedCode ~= nil and frame.code ~= command.expectedCode then
    local reason = "Unexpected response code " .. tostring(frame.code)
    if command.optional then FailOptionalCommand(command, reason) else
      SetControlString(Controls and Controls.LastError, reason)
      NovaRuntime.UpdateCounters()
    end
    return false, "unexpected response code"
  end
  if command.expectedDataLength ~= nil and frame.dataLength ~= command.expectedDataLength then
    local reason = string.format("Unexpected response length %d (expected %d)", frame.dataLength, command.expectedDataLength)
    if command.optional then FailOptionalCommand(command, reason) else
      SetControlString(Controls and Controls.LastError, reason)
      NovaRuntime.UpdateCounters()
    end
    return false, "unexpected response length"
  end

  if NovaRuntime.commandTimer then NovaRuntime.commandTimer:Stop() end
  state.inflight = nil
  local latencyMs = math.max(0, math.floor((NowSeconds() - command.sentAt) * 1000 + 0.5))
  SetControlValue(Controls and Controls.AckLatencyMs, latencyMs)
  local handlerOK = true
  if type(command.onAck) == "function" then
    local ok, errorText = pcall(command.onAck, frame)
    if not ok then
      handlerOK = false
      SetControlString(Controls and Controls.LastError, tostring(errorText))
      NovaRuntime.ReportStatus(StatusState.COMPROMISED, "Response handler failed")
    end
  end
  if command.write then
    SetControlString(Controls and Controls.LastCommand, command.name .. " (confirmed)")
  end
  if handlerOK and state.profile then NovaRuntime.ReportStatus(StatusState.OK, state.profile.model .. " online") end
  NovaRuntime.UpdateCounters()
  NovaRuntime.DispatchNext()
  return true
end

function NovaRuntime.HandleSocketData(socket)
  local chunk = socket:Read(socket.BufferLength)
  local frames, errors = NovaRuntime.state.parser:Feed(chunk)
  if errors.badChecksum > 0 then
    NovaRuntime.state.checksumErrorCount = NovaRuntime.state.checksumErrorCount + errors.badChecksum
    SetControlString(Controls and Controls.LastError, "Discarded response with invalid checksum")
    NovaRuntime.ReportStatus(StatusState.COMPROMISED, "Invalid response checksum")
  end
  if errors.badLength > 0 or errors.badHeader > 0 then
    SetControlString(Controls and Controls.LastError, "Discarded malformed response")
  end
  for _, frame in ipairs(frames) do NovaRuntime.HandleFrame(frame) end
  NovaRuntime.UpdateCounters()
end

function NovaRuntime.ClearTransport()
  if NovaRuntime.commandTimer then NovaRuntime.commandTimer:Stop() end
  if NovaRuntime.pollTimer then NovaRuntime.pollTimer:Stop() end
  if NovaRuntime.brightnessTimer then NovaRuntime.brightnessTimer:Stop() end
  NovaRuntime.state.queue = {}
  NovaRuntime.state.inflight = nil
  NovaRuntime.state.socketConnected = false
  NovaRuntime.state.parser:Reset()
  NovaRuntime.UpdateCounters()
end

function NovaRuntime.ScheduleReconnect()
  if not Controls or not Controls.Connect.Boolean then return end
  NovaRuntime.state.connectionGeneration = NovaRuntime.state.connectionGeneration + 1
  local generation = NovaRuntime.state.connectionGeneration
  Timer.CallAfter(function()
    if Controls.Connect.Boolean and generation == NovaRuntime.state.connectionGeneration then NovaRuntime.Connect() end
  end, NovaRuntime.ReconnectDelay)
end

function NovaRuntime.HandleCommandTimeout()
  if NovaRuntime.commandTimer then NovaRuntime.commandTimer:Stop() end
  local command = NovaRuntime.state.inflight
  if not command then return end
  NovaRuntime.state.timeoutCount = NovaRuntime.state.timeoutCount + 1
  NovaRuntime.state.inflight = nil
  local timeoutMessage = "Timeout waiting for " .. tostring(command.name)
  SetControlString(Controls and Controls.LastError, timeoutMessage)
  if command.optional then
    if type(command.onFailure) == "function" then
      local ok, errorText = pcall(command.onFailure, timeoutMessage)
      if not ok then SetControlString(Controls and Controls.LastError, tostring(errorText)) end
    end
    NovaRuntime.UpdateCounters()
    NovaRuntime.DispatchNext()
    return
  end
  NovaRuntime.state.queue = {}
  NovaRuntime.ReportStatus(StatusState.COMPROMISED, "Command timeout")
  NovaRuntime.UpdateCounters()
  if NovaRuntime.socket then NovaRuntime.socket:Disconnect() end
  NovaRuntime.ClearTransport()
  NovaRuntime.ResetIdentity()
  NovaRuntime.ScheduleReconnect()
end

function NovaRuntime.SocketEventHandler(socket, event, errorText)
  if event == TcpSocket.Events.Connected then
    if not Controls or not Controls.Connect or not Controls.Connect.Boolean then
      socket:Disconnect()
      NovaRuntime.ClearTransport()
      NovaRuntime.ResetIdentity()
      NovaRuntime.ReportStatus(StatusState.NOT_PRESENT, "Connection disabled")
      return
    end
    NovaRuntime.ClearTransport()
    NovaRuntime.state.socketConnected = true
    NovaRuntime.state.parser:Reset()
    NovaRuntime.ResetIdentity()
    NovaRuntime.ReportStatus(StatusState.INITIALIZING, "Identifying NovaStar processor")
    NovaRuntime.QueueModelQuery(true)
  elseif event == TcpSocket.Events.Data then
    NovaRuntime.HandleSocketData(socket)
  elseif event == TcpSocket.Events.Reconnect then
    NovaRuntime.ReportStatus(StatusState.INITIALIZING, "Reconnecting")
  elseif event == TcpSocket.Events.Closed or event == TcpSocket.Events.Error or event == TcpSocket.Events.Timeout then
    NovaRuntime.ClearTransport()
    NovaRuntime.ResetIdentity()
    SetControlString(Controls and Controls.LastError, tostring(errorText or "TCP connection closed"))
    NovaRuntime.ReportStatus(StatusState.MISSING, "NovaStar disconnected")
  end
end

function NovaRuntime.Connect()
  if not Controls then return false end
  local host = tostring(Controls.IPAddress.String or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if host == "" then
    SetControlString(Controls.LastError, "Enter an IP address")
    NovaRuntime.ReportStatus(StatusState.MISSING, "Enter an IP address")
    Controls.Connect.Boolean = false
    return false
  end
  NovaRuntime.state.connectionGeneration = NovaRuntime.state.connectionGeneration + 1
  NovaRuntime.ClearTransport()
  NovaRuntime.ResetIdentity()
  NovaRuntime.ReportStatus(StatusState.INITIALIZING, "Connecting to " .. host)
  NovaRuntime.socket:Connect(host, NovaRuntime.Port)
  return true
end

function NovaRuntime.Disconnect()
  NovaRuntime.state.connectionGeneration = NovaRuntime.state.connectionGeneration + 1
  if NovaRuntime.socket then NovaRuntime.socket:Disconnect() end
  NovaRuntime.ClearTransport()
  NovaRuntime.ResetIdentity()
  NovaRuntime.ReportStatus(StatusState.NOT_PRESENT, "Disconnected")
end

function NovaRuntime.RefreshKnownLayerStates(priority)
  local profile = NovaRuntime.state.profile
  if not profile then return end
  local first, last, step = 1, profile.layerCount, 1
  if priority then first, last, step = profile.layerCount, 1, -1 end
  for layerIndex = first, last, step do
    if NovaRuntime.state.layerCapabilities[layerIndex] == true then
      NovaRuntime.QueueLayerRead(layerIndex, {
        name = "Refresh " .. LayerLabel(layerIndex) .. " layer state",
        optional = true,
        priority = priority == true,
        coalesceKey = "layer-refresh-" .. layerIndex,
        disableCapabilityOnFailure = false
      })
    end
  end
end

function NovaRuntime.ExecuteDisplayMode(name)
  if not NovaProtocol.DisplayModes[name] then return false, "unknown display mode" end
  return NovaRuntime.QueueCommand({
    name = name,
    write = true,
    expectedAddress = AddressKey(NovaProtocol.Addresses.Display),
    expectedCode = 1,
    expectedDataLength = 0,
    build = function(counter) return NovaProtocol.BuildDisplayMode(counter, name) end
  })
end

function NovaRuntime.ExecuteBrightness(value)
  local requested = math.max(0, math.min(100, tonumber(value) or 0))
  return NovaRuntime.QueueCommand({
    name = string.format("Brightness %d%%", math.floor(requested + 0.5)),
    write = true,
    coalesceKey = "brightness",
    expectedAddress = AddressKey(NovaProtocol.Addresses.Brightness),
    expectedCode = 1,
    expectedDataLength = 0,
    build = function(counter) return NovaProtocol.BuildBrightness(counter, requested) end
  })
end

function NovaRuntime.ExecuteTestPattern(patternName)
  local pattern = NovaStarProfiles.FindTestPattern(patternName)
  if not pattern then
    SetControlString(Controls and Controls.LastError, "Unknown test pattern")
    return false, "unknown test pattern"
  end
  return NovaRuntime.QueueCommand({
    name = "Test pattern " .. pattern.name,
    write = true,
    expectedAddress = AddressKey(NovaProtocol.Addresses.Display),
    expectedCode = 1,
    expectedDataLength = 0,
    build = function(counter) return NovaProtocol.BuildTestPattern(counter, pattern.code) end
  })
end

function NovaRuntime.ExecutePresetRecall(presetNumber)
  local slot = ClampInteger(presetNumber, 1, 10, 1)
  return NovaRuntime.QueueCommand({
    name = "Recall preset " .. slot,
    write = true,
    expectedAddress = AddressKey(NovaProtocol.Addresses.Preset),
    expectedCode = 1,
    expectedDataLength = 0,
    build = function(counter) return NovaProtocol.BuildPresetRecall(counter, slot) end,
    onAck = function() NovaRuntime.RefreshKnownLayerStates(true) end
  })
end

function NovaRuntime.ExecutePresetSave(presetNumber)
  local slot = tonumber(presetNumber)
  if not slot or slot ~= math.floor(slot) or slot < 1 or slot > 10 then
    local reason = "Preset save slot must be an integer from 1 to 10"
    SetControlString(Controls and Controls.LastError, reason)
    return false, reason
  end
  return NovaRuntime.QueueCommand({
    name = "Save preset " .. slot,
    write = true,
    expectedAddress = AddressKey(NovaProtocol.Addresses.PresetSave),
    expectedCode = 1,
    expectedDataLength = 0,
    build = function(counter) return NovaProtocol.BuildPresetSave(counter, slot) end
  })
end

function NovaRuntime.UpdateLegacyInputChoices()
  if not Controls or not Controls.Input then return end
  local profile = NovaRuntime.state.profile
  if not profile then Controls.Input.Choices = NovaStarProfiles.GetInputChoices(nil) return end
  local layerIndex = LayerIndexForLabel(profile, Controls.Layer.String) or 1
  Controls.Input.Choices = NovaRuntime.GetSafeInputChoices(profile, layerIndex)
end

function NovaRuntime.ValidateRoute(layerIndex, inputName)
  local profile = NovaRuntime.state.profile
  if not profile then return nil, "model handshake is incomplete" end
  if not layerIndex or layerIndex < 1 or layerIndex > profile.layerCount then return nil, "invalid layer" end
  local input = NovaStarProfiles.FindInput(profile, inputName, layerIndex)
  if not input then return nil, "input is not available for this model/layer" end
  if IsMosaicInput(profile, input) and not NovaRuntime.CanUseMosaic() then
    return nil, "Mosaic requires known layer states and all PIP layers off"
  end
  return input
end

function NovaRuntime.ExecuteLayerInput(layerIndex, inputName)
  local input, reason = NovaRuntime.ValidateRoute(layerIndex, inputName)
  if not input then
    SetControlString(Controls and Controls.LastError, reason)
    return false, reason
  end
  local function queueWrite(priority)
    return NovaRuntime.QueueCommand({
      name = string.format("%s -> %s", LayerLabel(layerIndex), input.label),
      write = true,
      priority = priority == true,
      expectedAddress = string.format("%02X000213", 0x12 + (layerIndex - 1) * 0x30),
      expectedCode = 1,
      expectedDataLength = 0,
      build = function(counter) return NovaProtocol.BuildLayerInput(counter, layerIndex, input.code) end,
      onAck = function()
        if NovaRuntime.state.layerCapabilities[layerIndex] == true then
          NovaRuntime.QueueLayerRead(layerIndex, {
            name = "Refresh " .. LayerLabel(layerIndex) .. " after route",
            optional = true, priority = true, disableCapabilityOnFailure = false
          })
        end
      end
    })
  end
  if not IsMosaicInput(NovaRuntime.state.profile, input) then return queueWrite(false) end

  local pipLayers = {}
  for pipIndex = 2, NovaRuntime.state.profile.layerCount do
    if NovaRuntime.state.layerCapabilities[pipIndex] ~= true then
      reason = "Mosaic requires readable PIP layer states"
      SetControlString(Controls and Controls.LastError, reason)
      return false, reason
    end
    pipLayers[#pipLayers + 1] = pipIndex
  end
  return NovaRuntime.QueueLayerReadSequence(pipLayers, 1, {}, function(states)
    for _, pipIndex in ipairs(pipLayers) do
      if not states[pipIndex] or states[pipIndex].enabled then
        SetControlString(Controls and Controls.LastError, "Mosaic route blocked because a PIP is on")
        return
      end
    end
    queueWrite(true)
  end)
end

local function CopyLayerState(state)
  local copy = {}
  for key, value in pairs(state or {}) do
    if key ~= "reserved" and key ~= "rawPayload" then copy[key] = value end
  end
  copy.reserved = {}
  for index, value in ipairs(state and state.reserved or {}) do copy.reserved[index] = value end
  return copy
end

function NovaRuntime.QueueLayerReadSequence(indices, position, states, onComplete)
  position = position or 1
  states = states or {}
  if position > #indices then onComplete(states) return true end
  local layerIndex = indices[position]
  return NovaRuntime.QueueLayerRead(layerIndex, {
    name = "Read " .. LayerLabel(layerIndex) .. " before layer switch",
    priority = true,
    disableCapabilityOnFailure = true,
    onState = function(state)
      states[layerIndex] = state
      NovaRuntime.QueueLayerReadSequence(indices, position + 1, states, onComplete)
    end,
    onFailure = function(reason)
      SetControlString(Controls and Controls.LastError, "Layer switch blocked: " .. tostring(reason))
    end
  })
end

function NovaRuntime.LayerActionAvailability(layerIndex, action)
  local profile = NovaRuntime.state.profile
  if not profile then return false, "Connect a supported processor" end
  if not layerIndex or layerIndex < 1 or layerIndex > profile.layerCount then return false, "Layer is unavailable" end
  if NovaRuntime.state.layerCapabilities[layerIndex] ~= true then
    local value = NovaRuntime.state.layerCapabilities[layerIndex]
    return false, value == false and "Layer read is unsupported" or "Layer probe is pending"
  end
  if action == "Layer On" or action == "Layer Toggle" then
    if layerIndex > 1 then
      if NovaRuntime.state.layerCapabilities[1] ~= true then return false, "Main layer state is unavailable" end
    else
      for pipIndex = 2, profile.layerCount do
        if NovaRuntime.state.layerCapabilities[pipIndex] ~= true then
          return false, "PIP layer state is unavailable"
        end
      end
    end
  end
  return true
end

function NovaRuntime.ExecuteLayerSwitch(layerIndex, action)
  local available, reason = NovaRuntime.LayerActionAvailability(layerIndex, action)
  if not available then SetControlString(Controls and Controls.LastError, reason) return false, reason end
  local profile = NovaRuntime.state.profile
  local sequence = {}
  if action ~= "Layer Off" then
    if layerIndex > 1 then
      sequence[#sequence + 1] = 1
    else
      for pipIndex = 2, profile.layerCount do sequence[#sequence + 1] = pipIndex end
    end
  end
  sequence[#sequence + 1] = layerIndex

  return NovaRuntime.QueueLayerReadSequence(sequence, 1, {}, function(states)
    local current = states[layerIndex]
    local desired = action == "Layer On" or (action == "Layer Toggle" and not current.enabled)
    if action == "Layer Off" then desired = false end
    if current.enabled == desired then
      SetControlString(Controls and Controls.LastCommand,
        LayerLabel(layerIndex) .. (desired and " already On" or " already Off") .. " (no change)")
      return
    end
    if desired and layerIndex > 1 and IsMosaicInput(profile, states[1]) then
      SetControlString(Controls and Controls.LastError, "Cannot enable PIP while Main uses Mosaic")
      return
    end
    if desired and layerIndex == 1 and IsMosaicInput(profile, current) then
      for pipIndex = 2, profile.layerCount do
        if states[pipIndex] and states[pipIndex].enabled then
          SetControlString(Controls and Controls.LastError, "Cannot enable Mosaic Main while a PIP is on")
          return
        end
      end
    end

    local nextState = CopyLayerState(current)
    nextState.enabled = desired
    nextState.switch = desired and 1 or 0
    NovaRuntime.QueueCommand({
      name = LayerLabel(layerIndex) .. (desired and " On" or " Off"),
      write = true,
      priority = true,
      expectedAddress = AddressKey(NovaProtocol.LayerAddress(layerIndex)),
      expectedCode = 1,
      expectedDataLength = 0,
      build = function(counter) return NovaProtocol.BuildLayerWrite(counter, layerIndex, nextState) end,
      onAck = function()
        NovaRuntime.QueueLayerRead(layerIndex, {
          name = "Verify " .. LayerLabel(layerIndex) .. " layer state",
          optional = true, priority = true, disableCapabilityOnFailure = false
        })
      end
    })
  end)
end

function NovaRuntime.ExecuteRefresh()
  if NovaRuntime.state.profile then
    NovaRuntime.QueueInputQuery()
    NovaRuntime.QueueLayerCapabilityProbes(true)
    return true
  end
  if NovaRuntime.state.socketConnected then return NovaRuntime.QueueModelQuery(true) end
  SetControlString(Controls and Controls.LastError, "Refresh requires an open connection")
  return false, "connection is not open"
end

function NovaRuntime.CancelPresetSaveArm()
  NovaRuntime.state.saveArmGeneration = NovaRuntime.state.saveArmGeneration + 1
  NovaRuntime.state.saveArmShortcut = nil
  NovaRuntime.state.saveArmPreset = nil
  NovaRuntime.state.saveArmExpires = 0
  if NovaRuntime.UpdateShortcutTiles then NovaRuntime.UpdateShortcutTiles() end
end

function NovaRuntime.ArmPresetSave(shortcutIndex, presetNumber)
  NovaRuntime.CancelPresetSaveArm()
  local generation = NovaRuntime.state.saveArmGeneration
  NovaRuntime.state.saveArmShortcut = shortcutIndex
  NovaRuntime.state.saveArmPreset = presetNumber
  NovaRuntime.state.saveArmExpires = NowSeconds() + NovaRuntime.SaveArmDuration
  if NovaRuntime.UpdateShortcutTiles then NovaRuntime.UpdateShortcutTiles() end
  Timer.CallAfter(function()
    if generation == NovaRuntime.state.saveArmGeneration then NovaRuntime.CancelPresetSaveArm() end
  end, NovaRuntime.SaveArmDuration)
end

function NovaRuntime.GetShortcutConfig(index)
  return {
    action = Trim(Controls.ShortcutConfigAction[index].String),
    layer = Trim(Controls.ShortcutConfigLayer[index].String),
    input = Trim(Controls.ShortcutConfigInput[index].String),
    preset = ClampInteger(Controls.ShortcutConfigPreset[index].Value, 1, 10, 1),
    pattern = Trim(Controls.ShortcutConfigPattern[index].String),
    brightness = ClampInteger(Controls.ShortcutConfigBrightness[index].Value, 0, 100, 100),
    label = TruncateLabel(Controls.ShortcutConfigLabel[index].String)
  }
end

function NovaRuntime.ShortcutValidity(config)
  local action = config.action
  if not ShortcutActionSet[action] then return false, "Unknown shortcut action" end
  if action == "Empty" then return false, "Empty slot" end
  if action == "Refresh Status" then
    return NovaRuntime.state.socketConnected == true, "Connection is not open"
  end
  local profile = NovaRuntime.state.profile
  if not profile then return false, "Connect a supported processor" end
  if action == "Route Input" then
    local layerIndex = LayerIndexForLabel(profile, config.layer)
    local input, reason = NovaRuntime.ValidateRoute(layerIndex, config.input)
    return input ~= nil, reason
  end
  if action == "Layer On" or action == "Layer Off" or action == "Layer Toggle" then
    return NovaRuntime.LayerActionAvailability(LayerIndexForLabel(profile, config.layer), action)
  end
  if action == "Test Pattern" and not NovaStarProfiles.FindTestPattern(config.pattern) then
    return false, "Unknown test pattern"
  end
  return true
end

local function ShortcutAutoLegend(config)
  local action = config.action
  if action == "Route Input" then return string.upper(config.layer .. "\n" .. config.input) end
  if action == "Layer On" then return string.upper(config.layer .. "\nON") end
  if action == "Layer Off" then return string.upper(config.layer .. "\nOFF") end
  if action == "Layer Toggle" then return string.upper(config.layer .. "\nTOGGLE") end
  if action == "Load Preset" then return "LOAD\nPRESET " .. config.preset end
  if action == "Save Preset" then return "SAVE\nPRESET " .. config.preset end
  if action == "Test Pattern" then return "PATTERN\n" .. string.upper(config.pattern) end
  if action == "Set Brightness" then return "BRIGHTNESS\n" .. config.brightness .. "%" end
  if action == "Refresh Status" then return "REFRESH\nSTATUS" end
  if action == "Empty" or action == "" then return "EMPTY" end
  return string.upper(action)
end

local function ShortcutColor(action)
  if action == "Route Input" then return ShortcutColors.Route end
  if action == "Layer On" or action == "Layer Off" or action == "Layer Toggle" then return ShortcutColors.Layer end
  if action == "Load Preset" then return ShortcutColors.Preset end
  if action == "Save Preset" then return ShortcutColors.Save end
  if action == "Normal" then return ShortcutColors.Normal end
  if action == "Freeze" then return ShortcutColors.Freeze end
  if action == "Blackout" then return ShortcutColors.Blackout end
  if action == "Test Pattern" then return ShortcutColors.Pattern end
  if action == "Set Brightness" then return ShortcutColors.Brightness end
  if action == "Refresh Status" then return ShortcutColors.Refresh end
  return ShortcutColors.Empty
end

function NovaRuntime.UpdateShortcutTiles()
  if not Controls or type(Controls.Shortcut) ~= "table" then return end
  local editMode = Controls.ShortcutEditMode and Controls.ShortcutEditMode.Boolean == true
  for index, control in ipairs(Controls.Shortcut) do
    local config = NovaRuntime.GetShortcutConfig(index)
    local valid, reason = NovaRuntime.ShortcutValidity(config)
    local armed = NovaRuntime.state.saveArmShortcut == index and
      NovaRuntime.state.saveArmPreset == config.preset and NowSeconds() <= NovaRuntime.state.saveArmExpires
    control.Legend = armed and ("PRESS AGAIN\nSAVE PRESET " .. config.preset) or
      (config.label ~= "" and config.label or ShortcutAutoLegend(config))
    control.Color = armed and ShortcutColors.Armed or ShortcutColor(config.action)
    control.IsDisabled = not NovaRuntime.state.shortcutConfigSupported or (not editMode and not valid)
    if index == NovaRuntime.state.selectedShortcut and Controls.ShortcutEditorStatus and not editMode then
      SetControlString(Controls.ShortcutEditorStatus, valid and "Ready" or reason)
    end
  end
end

function NovaRuntime.UpdateShortcutEditorVisibility()
  if not Controls then return end
  local action = Trim(Controls.ShortcutAction.String)
  local editMode = Controls.ShortcutEditMode.Boolean == true
  local needsLayer = action == "Route Input" or action == "Layer On" or action == "Layer Off" or action == "Layer Toggle"
  Controls.ShortcutLayer.IsInvisible = not needsLayer
  Controls.ShortcutInput.IsInvisible = action ~= "Route Input"
  Controls.ShortcutPreset.IsInvisible = action ~= "Load Preset" and action ~= "Save Preset"
  Controls.ShortcutPattern.IsInvisible = action ~= "Test Pattern"
  Controls.ShortcutBrightness.IsInvisible = action ~= "Set Brightness"
  local editable = {
    Controls.ShortcutSelectedSlot, Controls.ShortcutAction, Controls.ShortcutLayer, Controls.ShortcutInput,
    Controls.ShortcutPreset, Controls.ShortcutPattern, Controls.ShortcutBrightness, Controls.ShortcutLabel,
    Controls.ShortcutApply, Controls.ShortcutClear
  }
  for _, control in ipairs(editable) do control.IsDisabled = not editMode end
end

function NovaRuntime.UpdateShortcutEditorChoices()
  if not Controls then return end
  Controls.ShortcutAction.Choices = NovaRuntime.ShortcutActions
  Controls.ShortcutPattern.Choices = NovaStarProfiles.TestPatternChoices
  local profile = NovaRuntime.state.profile
  Controls.ShortcutLayer.Choices = NovaStarProfiles.GetLayerChoices(profile)
  local layerIndex = profile and LayerIndexForLabel(profile, Controls.ShortcutLayer.String) or nil
  Controls.ShortcutInput.Choices = profile and NovaRuntime.GetSafeInputChoices(profile, layerIndex or 1) or
    NovaStarProfiles.GetInputChoices(nil)
  NovaRuntime.UpdateShortcutEditorVisibility()
end

function NovaRuntime.LoadShortcutEditor(index)
  index = ClampInteger(index, 1, NovaRuntime.ShortcutCount, 1)
  NovaRuntime.state.selectedShortcut = index
  Controls.ShortcutSelectedSlot.Value = index
  local config = NovaRuntime.GetShortcutConfig(index)
  Controls.ShortcutAction.String = config.action ~= "" and config.action or "Empty"
  Controls.ShortcutLayer.String = config.layer ~= "" and config.layer or "Main"
  Controls.ShortcutInput.String = config.input
  Controls.ShortcutPreset.Value = config.preset
  Controls.ShortcutPattern.String = config.pattern
  Controls.ShortcutBrightness.Value = config.brightness
  Controls.ShortcutLabel.String = config.label
  NovaRuntime.UpdateShortcutEditorChoices()
  local valid, reason = NovaRuntime.ShortcutValidity(config)
  SetControlString(Controls.ShortcutEditorStatus, valid and "Ready" or reason)
  NovaRuntime.UpdateShortcutTiles()
end

function NovaRuntime.ApplyShortcutEditor()
  if not NovaRuntime.state.shortcutConfigSupported then return false end
  local index = NovaRuntime.state.selectedShortcut
  local action = Trim(Controls.ShortcutAction.String)
  if not ShortcutActionSet[action] then
    SetControlString(Controls.ShortcutEditorStatus, "Select a valid action")
    return false
  end
  Controls.ShortcutConfigAction[index].String = action
  Controls.ShortcutConfigLayer[index].String = Trim(Controls.ShortcutLayer.String)
  Controls.ShortcutConfigInput[index].String = Trim(Controls.ShortcutInput.String)
  Controls.ShortcutConfigPreset[index].Value = ClampInteger(Controls.ShortcutPreset.Value, 1, 10, 1)
  Controls.ShortcutConfigPattern[index].String = Trim(Controls.ShortcutPattern.String)
  Controls.ShortcutConfigBrightness[index].Value = ClampInteger(Controls.ShortcutBrightness.Value, 0, 100, 100)
  Controls.ShortcutConfigLabel[index].String = TruncateLabel(Controls.ShortcutLabel.String)
  Controls.ShortcutConfigVersion.String = NovaRuntime.ShortcutConfigVersion
  SetControlString(Controls.ShortcutEditorStatus, "Saved; wait 30 seconds before powering off")
  NovaRuntime.UpdateShortcutTiles()
  return true
end

function NovaRuntime.ClearShortcutEditor()
  local index = NovaRuntime.state.selectedShortcut
  Controls.ShortcutConfigAction[index].String = "Empty"
  Controls.ShortcutConfigLayer[index].String = "Main"
  Controls.ShortcutConfigInput[index].String = NovaStarProfiles.InputChoices[1]
  Controls.ShortcutConfigPreset[index].Value = 1
  Controls.ShortcutConfigPattern[index].String = NovaStarProfiles.TestPatternChoices[1]
  Controls.ShortcutConfigBrightness[index].Value = 100
  Controls.ShortcutConfigLabel[index].String = ""
  NovaRuntime.LoadShortcutEditor(index)
  SetControlString(Controls.ShortcutEditorStatus, "Slot cleared; wait 30 seconds before powering off")
end

function NovaRuntime.ExecuteShortcut(index)
  local config = NovaRuntime.GetShortcutConfig(index)
  if NovaRuntime.state.saveArmShortcut and
      (NovaRuntime.state.saveArmShortcut ~= index or config.action ~= "Save Preset" or
        NovaRuntime.state.saveArmPreset ~= config.preset) then
    NovaRuntime.CancelPresetSaveArm()
  end
  local valid, reason = NovaRuntime.ShortcutValidity(config)
  if not valid then SetControlString(Controls and Controls.LastError, reason) return false, reason end
  if config.action == "Save Preset" then
    if NovaRuntime.state.saveArmShortcut == index and NovaRuntime.state.saveArmPreset == config.preset and
        NowSeconds() <= NovaRuntime.state.saveArmExpires then
      NovaRuntime.CancelPresetSaveArm()
      return NovaRuntime.ExecutePresetSave(config.preset)
    end
    NovaRuntime.ArmPresetSave(index, config.preset)
    return true
  end
  NovaRuntime.CancelPresetSaveArm()
  local profile = NovaRuntime.state.profile
  if config.action == "Route Input" then
    return NovaRuntime.ExecuteLayerInput(LayerIndexForLabel(profile, config.layer), config.input)
  elseif config.action == "Layer On" or config.action == "Layer Off" or config.action == "Layer Toggle" then
    return NovaRuntime.ExecuteLayerSwitch(LayerIndexForLabel(profile, config.layer), config.action)
  elseif config.action == "Load Preset" then return NovaRuntime.ExecutePresetRecall(config.preset)
  elseif config.action == "Normal" or config.action == "Freeze" or config.action == "Blackout" then
    return NovaRuntime.ExecuteDisplayMode(config.action)
  elseif config.action == "Test Pattern" then return NovaRuntime.ExecuteTestPattern(config.pattern)
  elseif config.action == "Set Brightness" then return NovaRuntime.ExecuteBrightness(config.brightness)
  elseif config.action == "Refresh Status" then return NovaRuntime.ExecuteRefresh() end
  return false, "unsupported shortcut action"
end

function NovaRuntime.InitializeShortcutConfiguration()
  local version = Trim(Controls.ShortcutConfigVersion.String)
  if version == "" or version == "0" then
    Controls.ShortcutConfigVersion.String = NovaRuntime.ShortcutConfigVersion
    version = NovaRuntime.ShortcutConfigVersion
  end
  NovaRuntime.state.shortcutConfigSupported = version == NovaRuntime.ShortcutConfigVersion
  if not NovaRuntime.state.shortcutConfigSupported then
    SetControlString(Controls.ShortcutEditorStatus, "Unsupported shortcut configuration version " .. version)
  end
  NovaRuntime.LoadShortcutEditor(1)
end

local function SelectedLayerIndex()
  return LayerIndexForLabel(NovaRuntime.state.profile, Controls and Controls.Layer and Controls.Layer.String)
end

function NovaRuntime.BindControls()
  if not Controls then return end
  Controls.TestPattern.Choices = NovaStarProfiles.TestPatternChoices
  Controls.Layer.Choices = NovaStarProfiles.GetLayerChoices(nil)
  Controls.Input.Choices = NovaStarProfiles.GetInputChoices(nil)
  NovaRuntime.InitializeShortcutConfiguration()

  Controls.Connect.EventHandler = function(control)
    if control.Boolean then NovaRuntime.Connect() else NovaRuntime.Disconnect() end
  end
  Controls.IPAddress.EventHandler = function()
    if Controls.Connect.Boolean then
      NovaRuntime.Disconnect()
      Controls.Connect.Boolean = true
      NovaRuntime.state.connectionGeneration = NovaRuntime.state.connectionGeneration + 1
      local generation = NovaRuntime.state.connectionGeneration
      Timer.CallAfter(function()
        if Controls.Connect.Boolean and generation == NovaRuntime.state.connectionGeneration then NovaRuntime.Connect() end
      end, 0.1)
    end
  end
  Controls.Refresh.EventHandler = function(control)
    if ControlMomentaryPressed(control) then NovaRuntime.ExecuteRefresh() end
  end
  Controls.Brightness.EventHandler = function()
    if Controls.Brightness.IsDisabled then return end
    NovaRuntime.brightnessTimer:Stop()
    NovaRuntime.brightnessTimer:Start(NovaRuntime.BrightnessDebounce)
  end
  Controls.Normal.EventHandler = function(control) if ControlMomentaryPressed(control) then NovaRuntime.ExecuteDisplayMode("Normal") end end
  Controls.Freeze.EventHandler = function(control) if ControlMomentaryPressed(control) then NovaRuntime.ExecuteDisplayMode("Freeze") end end
  Controls.Blackout.EventHandler = function(control) if ControlMomentaryPressed(control) then NovaRuntime.ExecuteDisplayMode("Blackout") end end
  Controls.ApplyTestPattern.EventHandler = function(control)
    if ControlMomentaryPressed(control) then NovaRuntime.ExecuteTestPattern(Controls.TestPattern.String) end
  end
  for index, control in ipairs(Controls.PresetRecall or {}) do
    control.EventHandler = function(button)
      if ControlMomentaryPressed(button) then NovaRuntime.ExecutePresetRecall(index) end
    end
  end
  Controls.Layer.EventHandler = function() NovaRuntime.UpdateLegacyInputChoices() end
  Controls.ApplyInput.EventHandler = function(control)
    if ControlMomentaryPressed(control) then NovaRuntime.ExecuteLayerInput(SelectedLayerIndex(), Controls.Input.String) end
  end

  for index, control in ipairs(Controls.Shortcut or {}) do
    control.EventHandler = function(button)
      if not ControlMomentaryPressed(button) then return end
      if Controls.ShortcutEditMode.Boolean then
        NovaRuntime.CancelPresetSaveArm()
        NovaRuntime.LoadShortcutEditor(index)
      else
        NovaRuntime.ExecuteShortcut(index)
      end
    end
  end
  Controls.ShortcutEditMode.EventHandler = function()
    if Controls.ShortcutEditMode.Boolean then NovaRuntime.CancelPresetSaveArm() end
    NovaRuntime.SetWritesEnabled(NovaRuntime.state.profile ~= nil)
    NovaRuntime.UpdateShortcutEditorVisibility()
    NovaRuntime.UpdateShortcutTiles()
  end
  Controls.ShortcutSelectedSlot.EventHandler = function(control)
    if Controls.ShortcutEditMode.Boolean then NovaRuntime.LoadShortcutEditor(control.Value) end
  end
  Controls.ShortcutAction.EventHandler = function()
    NovaRuntime.UpdateShortcutEditorChoices()
  end
  Controls.ShortcutLayer.EventHandler = function()
    NovaRuntime.UpdateShortcutEditorChoices()
  end
  Controls.ShortcutApply.EventHandler = function(control)
    if ControlMomentaryPressed(control) and Controls.ShortcutEditMode.Boolean then NovaRuntime.ApplyShortcutEditor() end
  end
  Controls.ShortcutClear.EventHandler = function(control)
    if ControlMomentaryPressed(control) and Controls.ShortcutEditMode.Boolean then NovaRuntime.ClearShortcutEditor() end
  end
end

function NovaRuntime.Initialize()
  if not Controls then return end
  NovaRuntime.state.queue = {}
  NovaRuntime.state.inflight = nil
  NovaRuntime.state.counter = 0
  NovaRuntime.state.profile = nil
  NovaRuntime.state.socketConnected = false
  NovaRuntime.state.layerStates = {}
  NovaRuntime.state.layerCapabilities = {}
  NovaRuntime.state.selectedShortcut = 1
  NovaRuntime.state.saveArmGeneration = 0
  NovaRuntime.state.parser = NovaProtocol.Parser.New()
  NovaRuntime.socket = TcpSocket.New()
  NovaRuntime.socket.ReadTimeout = 0
  NovaRuntime.socket.WriteTimeout = NovaRuntime.CommandTimeout
  NovaRuntime.socket.ReconnectTimeout = NovaRuntime.ReconnectDelay
  NovaRuntime.socket.EventHandler = NovaRuntime.SocketEventHandler
  NovaRuntime.commandTimer = Timer.New()
  NovaRuntime.commandTimer.EventHandler = NovaRuntime.HandleCommandTimeout
  NovaRuntime.pollTimer = Timer.New()
  NovaRuntime.pollTimer.EventHandler = function() NovaRuntime.QueuePollingCycle() end
  NovaRuntime.brightnessTimer = Timer.New()
  NovaRuntime.brightnessTimer.EventHandler = function(timer)
    timer:Stop()
    NovaRuntime.ExecuteBrightness(Controls.Brightness.Value)
  end
  NovaRuntime.BindControls()
  ClearInputFeedback()
  NovaRuntime.ResetIdentity()
  NovaRuntime.ReportStatus(StatusState.NOT_PRESENT, "Disconnected")
  NovaRuntime.UpdateCounters()
  print("NovaStar VX Series plugin v" .. tostring(PluginInfo and PluginInfo.Version or "") .. " started")
end

if Controls then NovaRuntime.Initialize() end
