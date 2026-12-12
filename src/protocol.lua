-- NovaStar VX400 / VX600 / VX1000 (non-Pro) binary protocol helpers.
-- Frames are byte strings because Q-SYS TcpSocket reads and writes Lua strings.

NovaProtocol = {
  RequestHeader = { 0x55, 0xAA },
  ResponseHeader = { 0xAA, 0x55 },
  MaxDataLength = 4096,
  LayerPayloadLength = 48,
  UInt32Max = 4294967295,
  DisplayModes = { Normal = 0x03, Freeze = 0x04, Blackout = 0x05 },
  Addresses = {
    Model = { 0x02, 0x00, 0x00, 0x00 },
    Inputs = { 0x01, 0x00, 0x01, 0x13 },
    Brightness = { 0x01, 0x00, 0x00, 0x02 },
    Display = { 0x04, 0x00, 0x00, 0x13 },
    Preset = { 0x00, 0x01, 0x51, 0x13 },
    PresetSave = { 0x02, 0x01, 0x51, 0x13 }
  }
}

local function ClampInteger(value, minimum, maximum)
  value = math.floor(tonumber(value) or 0)
  if value < minimum then return minimum end
  if value > maximum then return maximum end
  return value
end

local function RequireInteger(value, minimum, maximum, name)
  local number = tonumber(value)
  if not number or number ~= math.floor(number) or number < minimum or number > maximum then
    error(string.format("%s must be an integer from %s to %s", name, tostring(minimum), tostring(maximum)), 3)
  end
  return number
end

local function RequireLayerIndex(value)
  return RequireInteger(value, 1, 3, "layerIndex")
end

local function CopyBytes(source)
  local result = {}
  if type(source) == "string" then
    for index = 1, #source do result[index] = string.byte(source, index) end
  elseif type(source) == "table" then
    for index, value in ipairs(source) do result[index] = ClampInteger(value, 0, 255) end
  end
  return result
end

local function AppendBytes(target, source)
  for _, value in ipairs(source or {}) do target[#target + 1] = ClampInteger(value, 0, 255) end
end

local function AppendUInt32LE(target, value)
  value = RequireInteger(value, 0, NovaProtocol.UInt32Max, "32-bit value")
  target[#target + 1] = value % 256
  target[#target + 1] = math.floor(value / 0x100) % 256
  target[#target + 1] = math.floor(value / 0x10000) % 256
  target[#target + 1] = math.floor(value / 0x1000000) % 256
end

local function ReadUInt32LE(bytes, index)
  return bytes[index] +
    bytes[index + 1] * 0x100 +
    bytes[index + 2] * 0x10000 +
    bytes[index + 3] * 0x1000000
end

function NovaProtocol.BytesToString(bytes)
  local parts = {}
  for index, value in ipairs(bytes or {}) do parts[index] = string.char(ClampInteger(value, 0, 255)) end
  return table.concat(parts)
end

function NovaProtocol.StringToBytes(value)
  return CopyBytes(value)
end

function NovaProtocol.BytesToHex(value, separator)
  local bytes = CopyBytes(value)
  local parts = {}
  for index, byte in ipairs(bytes) do parts[index] = string.format("%02X", byte) end
  return table.concat(parts, separator or " ")
end

function NovaProtocol.HexToBytes(value)
  if type(value) ~= "string" then return {} end
  local compact = string.gsub(value, "[^%x]", "")
  if #compact % 2 ~= 0 then return nil, "hex string has an odd number of digits" end
  local bytes = {}
  for index = 1, #compact, 2 do bytes[#bytes + 1] = tonumber(compact:sub(index, index + 1), 16) end
  return bytes
end

-- Checksum is the 16-bit sum of bytes after the two-byte header plus 0x5555.
function NovaProtocol.Checksum(value, lastIndex)
  local bytes = CopyBytes(value)
  local finish = lastIndex and math.min(lastIndex, #bytes) or #bytes
  local sum = 0x5555
  for index = 3, finish do sum = (sum + bytes[index]) % 0x10000 end
  return sum
end

function NovaProtocol.NextCounter(value)
  return ((tonumber(value) or 0) + 1) % 256
end

local function AddressKey(address)
  return NovaProtocol.BytesToHex(address or {}, "")
end

-- opts: counter, destination[5], code (0 read / 1 write), address[4],
-- payload, length (requested read length or payload length).
function NovaProtocol.BuildFrame(opts)
  opts = opts or {}
  local counter = ClampInteger(opts.counter, 0, 255)
  local destination = opts.destination or { 0, 0, 0, 0, 0 }
  local address = opts.address or { 0, 0, 0, 0 }
  local payload = CopyBytes(opts.payload or {})
  local dataLength = opts.length
  if dataLength == nil then dataLength = #payload end
  dataLength = ClampInteger(dataLength, 0, 0xFFFF)

  local bytes = { 0x55, 0xAA, 0x00, counter, 0xFE }
  AppendBytes(bytes, destination)
  while #bytes < 10 do bytes[#bytes + 1] = 0 end
  bytes[#bytes + 1] = ClampInteger(opts.code, 0, 255)
  bytes[#bytes + 1] = 0x00
  AppendBytes(bytes, address)
  while #bytes < 16 do bytes[#bytes + 1] = 0 end
  bytes[#bytes + 1] = dataLength % 256
  bytes[#bytes + 1] = math.floor(dataLength / 256)
  AppendBytes(bytes, payload)
  local checksum = NovaProtocol.Checksum(bytes)
  bytes[#bytes + 1] = checksum % 256
  bytes[#bytes + 1] = math.floor(checksum / 256)
  return NovaProtocol.BytesToString(bytes)
end

function NovaProtocol.BuildModelQuery(counter)
  return NovaProtocol.BuildFrame({ counter = counter, code = 0, address = NovaProtocol.Addresses.Model, length = 2 })
end

function NovaProtocol.BuildInputQuery(counter)
  return NovaProtocol.BuildFrame({ counter = counter, code = 0, address = NovaProtocol.Addresses.Inputs, length = 256 })
end

function NovaProtocol.BuildBrightness(counter, percent)
  local bounded = math.max(0, math.min(100, tonumber(percent) or 0))
  local deviceValue = math.floor((bounded * 255 / 100) + 0.5)
  return NovaProtocol.BuildFrame({
    counter = counter,
    destination = { 0xFF, 0x01, 0xFF, 0xFF, 0xFF },
    code = 1,
    address = NovaProtocol.Addresses.Brightness,
    payload = { deviceValue }
  })
end

function NovaProtocol.BuildDisplayMode(counter, mode)
  local value = mode
  if type(mode) == "string" then value = NovaProtocol.DisplayModes[mode] end
  value = ClampInteger(value or NovaProtocol.DisplayModes.Normal, 0, 255)
  return NovaProtocol.BuildFrame({ counter = counter, code = 1, address = NovaProtocol.Addresses.Display, payload = { value, 0x00 } })
end

function NovaProtocol.BuildTestPattern(counter, patternCode)
  return NovaProtocol.BuildFrame({
    counter = counter,
    code = 1,
    address = NovaProtocol.Addresses.Display,
    payload = { 0x06, ClampInteger(patternCode, 0, 255) }
  })
end

function NovaProtocol.BuildPresetRecall(counter, presetNumber)
  local zeroBased = ClampInteger((tonumber(presetNumber) or 1) - 1, 0, 9)
  return NovaProtocol.BuildFrame({ counter = counter, code = 1, address = NovaProtocol.Addresses.Preset, payload = { zeroBased } })
end

-- Saving is destructive because it overwrites the selected slot, so unlike the
-- legacy recall builder this helper rejects invalid values instead of clamping.
function NovaProtocol.BuildPresetSave(counter, presetNumber)
  local number = RequireInteger(presetNumber, 1, 10, "presetNumber")
  return NovaProtocol.BuildFrame({
    counter = counter,
    code = 1,
    address = NovaProtocol.Addresses.PresetSave,
    payload = { number - 1 }
  })
end

-- Full layer state lives at 0x13020010 with a 0x30-byte stride. This is a
-- different register family from the narrow input-routing addresses below.
function NovaProtocol.LayerAddress(layerIndex)
  local index = RequireLayerIndex(layerIndex)
  return { 0x10 + ((index - 1) * 0x30), 0x00, 0x02, 0x13 }
end

function NovaProtocol.BuildLayerQuery(counter, layerIndex)
  return NovaProtocol.BuildFrame({
    counter = counter,
    code = 0,
    address = NovaProtocol.LayerAddress(layerIndex),
    length = NovaProtocol.LayerPayloadLength
  })
end

local function NormalizeLayerSwitch(state)
  if type(state.enabled) == "boolean" then return state.enabled and 1 or 0 end
  local value = state.enabled
  if value == nil then value = state.switch end
  return RequireInteger(value, 0, 1, "enabled")
end

local function RequireLayerField(state, primary, alias, minimum, maximum)
  local value = state[primary]
  if value == nil and alias then value = state[alias] end
  return RequireInteger(value, minimum, maximum, primary)
end

local function RequireReservedBytes(value)
  local bytes = {}
  if type(value) == "string" then
    if #value ~= 26 then error("reserved must contain exactly 26 bytes", 3) end
    for index = 1, #value do bytes[index] = string.byte(value, index) end
  elseif type(value) == "table" then
    if #value ~= 26 then error("reserved must contain exactly 26 bytes", 3) end
    for index = 1, #value do
      bytes[index] = RequireInteger(value[index], 0, 255, "reserved byte")
    end
  else
    error("reserved must contain exactly 26 bytes", 3)
  end
  return bytes
end

-- Build the documented, atomic 48-byte layer write. Callers must start from a
-- freshly decoded state so fields they are not changing remain untouched.
function NovaProtocol.BuildLayerWrite(counter, layerIndex, state)
  local index = RequireLayerIndex(layerIndex)
  if type(state) ~= "table" then error("layer state must be a table", 2) end
  if state.layerIndex ~= nil and state.layerIndex ~= index then
    error("layer state does not match layerIndex", 2)
  end
  if state.windowNo ~= nil and state.windowNo ~= index - 1 then
    error("windowNo does not match layerIndex", 2)
  end

  local payload = {
    NormalizeLayerSwitch(state),
    index - 1,
    RequireLayerField(state, "cardNumber", "cardNo", 0, 255),
    RequireLayerField(state, "priority", nil, 0, 2),
    RequireLayerField(state, "sourceCode", "source", 0, 255)
  }
  AppendUInt32LE(payload, RequireLayerField(state, "x", "initialX", 0, NovaProtocol.UInt32Max))
  AppendUInt32LE(payload, RequireLayerField(state, "y", "initialY", 0, NovaProtocol.UInt32Max))
  AppendUInt32LE(payload, RequireLayerField(state, "width", "hWidth", 64, 32768))
  AppendUInt32LE(payload, RequireLayerField(state, "height", "vHeight", 64, 32768))
  AppendBytes(payload, RequireReservedBytes(state.reserved))
  payload[#payload + 1] = RequireLayerField(state, "opacity", nil, 0, 100)
  if #payload ~= NovaProtocol.LayerPayloadLength then error("invalid layer payload length", 2) end

  return NovaProtocol.BuildFrame({
    counter = counter,
    code = 1,
    address = NovaProtocol.LayerAddress(index),
    payload = payload
  })
end

function NovaProtocol.DecodeLayerState(payload, expectedLayerIndex)
  if type(payload) ~= "string" and type(payload) ~= "table" then
    return nil, "layer payload must be a byte string or table"
  end
  if #payload ~= NovaProtocol.LayerPayloadLength then
    return nil, string.format("layer payload must be %d bytes", NovaProtocol.LayerPayloadLength)
  end
  local bytes = {}
  if type(payload) == "string" then
    for index = 1, #payload do bytes[index] = string.byte(payload, index) end
  else
    for index = 1, #payload do
      local value = tonumber(payload[index])
      if not value or value ~= math.floor(value) or value < 0 or value > 255 then
        return nil, "layer payload contains an invalid byte"
      end
      bytes[index] = value
    end
  end
  if bytes[1] ~= 0 and bytes[1] ~= 1 then return nil, "invalid layer switch" end
  if bytes[2] > 2 then return nil, "invalid layer window number" end
  local layerIndex = bytes[2] + 1
  if expectedLayerIndex ~= nil then
    local ok, expected = pcall(RequireLayerIndex, expectedLayerIndex)
    if not ok then return nil, expected end
    if layerIndex ~= expected then return nil, "layer window number does not match request" end
  end
  if bytes[4] > 2 then return nil, "invalid layer priority" end
  if bytes[48] > 100 then return nil, "invalid layer opacity" end

  local reserved = {}
  for byteIndex = 22, 47 do reserved[#reserved + 1] = bytes[byteIndex] end
  local rawPayload = {}
  for byteIndex, value in ipairs(bytes) do rawPayload[byteIndex] = value end
  return {
    enabled = bytes[1] == 1,
    switch = bytes[1],
    layerIndex = layerIndex,
    windowNo = bytes[2],
    cardNumber = bytes[3],
    cardNo = bytes[3],
    priority = bytes[4],
    sourceCode = bytes[5],
    source = bytes[5],
    x = ReadUInt32LE(bytes, 6),
    y = ReadUInt32LE(bytes, 10),
    width = ReadUInt32LE(bytes, 14),
    height = ReadUInt32LE(bytes, 18),
    reserved = reserved,
    opacity = bytes[48],
    rawPayload = rawPayload
  }
end

function NovaProtocol.BuildLayerInput(counter, layerIndex, cardNumber)
  local zeroBasedLayer = ClampInteger((tonumber(layerIndex) or 1) - 1, 0, 2)
  local addressValue = 0x12 + (zeroBasedLayer * 0x30)
  return NovaProtocol.BuildFrame({
    counter = counter,
    code = 1,
    address = { addressValue, 0x00, 0x02, 0x13 },
    payload = { ClampInteger(cardNumber, 0, 255), 0x00, 0x00 }
  })
end

-- Decode a complete response frame (AA 55). Requests deliberately use different
-- length semantics for reads and are decoded by the simulator, not this parser.
function NovaProtocol.DecodeFrame(frame)
  local bytes = CopyBytes(frame)
  if #bytes < 20 then return nil, "frame too short" end
  if bytes[1] ~= 0xAA or bytes[2] ~= 0x55 then return nil, "invalid response header" end
  local dataLength = bytes[17] + bytes[18] * 256
  if dataLength > NovaProtocol.MaxDataLength then return nil, "data length exceeds limit" end
  local totalLength = 20 + dataLength
  if #bytes ~= totalLength then return nil, "frame length mismatch" end
  local receivedChecksum = bytes[totalLength - 1] + bytes[totalLength] * 256
  local calculatedChecksum = NovaProtocol.Checksum(bytes, totalLength - 2)
  if receivedChecksum ~= calculatedChecksum then return nil, "checksum mismatch" end
  local payload = {}
  for index = 1, dataLength do payload[index] = bytes[18 + index] end
  local address = { bytes[13], bytes[14], bytes[15], bytes[16] }
  return {
    raw = frame,
    bytes = bytes,
    counter = bytes[4],
    code = bytes[11],
    address = address,
    addressKey = AddressKey(address),
    dataLength = dataLength,
    payload = payload,
    payloadString = NovaProtocol.BytesToString(payload),
    checksum = receivedChecksum
  }
end

NovaProtocol.Parser = {}

function NovaProtocol.Parser.New(maxDataLength)
  local parser = { buffer = "", maxDataLength = maxDataLength or NovaProtocol.MaxDataLength }

  function parser:Reset()
    self.buffer = ""
  end

  function parser:Feed(chunk)
    self.buffer = self.buffer .. (chunk or "")
    local frames = {}
    local errors = { noise = 0, badChecksum = 0, badLength = 0, badHeader = 0 }

    while #self.buffer > 0 do
      local headerStart = self.buffer:find(string.char(0xAA, 0x55), 1, true)
      if not headerStart then
        if self.buffer:byte(#self.buffer) == 0xAA then
          errors.noise = errors.noise + math.max(0, #self.buffer - 1)
          self.buffer = string.char(0xAA)
        else
          errors.noise = errors.noise + #self.buffer
          self.buffer = ""
        end
        break
      end
      if headerStart > 1 then
        errors.noise = errors.noise + headerStart - 1
        self.buffer = self.buffer:sub(headerStart)
      end
      if #self.buffer < 18 then break end

      local low, high = self.buffer:byte(17, 18)
      local dataLength = low + high * 256
      if dataLength > self.maxDataLength then
        errors.badLength = errors.badLength + 1
        self.buffer = self.buffer:sub(2)
      else
        local totalLength = 20 + dataLength
        if #self.buffer < totalLength then break end
        local candidate = self.buffer:sub(1, totalLength)
        self.buffer = self.buffer:sub(totalLength + 1)
        local decoded, reason = NovaProtocol.DecodeFrame(candidate)
        if decoded then
          frames[#frames + 1] = decoded
        elseif reason == "checksum mismatch" then
          errors.badChecksum = errors.badChecksum + 1
        elseif reason == "data length exceeds limit" or reason == "frame length mismatch" then
          errors.badLength = errors.badLength + 1
        else
          errors.badHeader = errors.badHeader + 1
        end
      end
    end
    return frames, errors
  end

  return parser
end

function NovaProtocol.ParseInputStatus(payload, profile)
  local bytes = CopyBytes(payload)
  local result = {}
  local slotCount = profile and profile.inputs and #profile.inputs or 8
  for slot = 1, slotCount do
    local offset = (slot - 1) * 32
    -- Status records are fixed 32-byte blocks. Never expose a partially
    -- received record as valid feedback, even if its first nine fields exist.
    if #bytes >= offset + 32 then
      local sourceCode = bytes[offset + 1]
      local frameCount = bytes[offset + 8] + bytes[offset + 9] * 256
      local name = string.format("Source %d (0x%02X)", slot, sourceCode)
      if profile and profile.inputs then
        for _, input in ipairs(profile.inputs) do
          if input.connectorCode == sourceCode then name = input.label break end
        end
      end
      local width = bytes[offset + 4] + bytes[offset + 5] * 256
      local height = bytes[offset + 6] + bytes[offset + 7] * 256
      local frameRate = frameCount > 0 and (1000000 / frameCount) or 0
      result[slot] = {
        slot = slot,
        sourceCode = sourceCode,
        name = name,
        interlaced = bytes[offset + 2] == 1,
        present = bytes[offset + 3] == 1,
        width = width,
        height = height,
        frameCount = frameCount,
        frameRate = frameRate
      }
    end
  end
  return result
end

-- Lower-camel aliases make the protocol module easy to reuse in external tests.
NovaProtocol.checksum = NovaProtocol.Checksum
NovaProtocol.buildFrame = NovaProtocol.BuildFrame
NovaProtocol.bytesToHex = NovaProtocol.BytesToHex
NovaProtocol.hexToBytes = NovaProtocol.HexToBytes
NovaProtocol.nextCounter = NovaProtocol.NextCounter
