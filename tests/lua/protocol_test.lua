local T = dofile("tests/lua/_testlib.lua")
dofile("src/profiles.lua")
dofile("src/protocol.lua")

local P = NovaProtocol

local function hex(value)
  return string.lower(P.BytesToHex(value, ""))
end

local function le16(value)
  return string.char(value % 256, math.floor(value / 256) % 256)
end

local function response(counter, address, payload)
  local body = string.char(
    0xaa, 0x55, 0x00, counter,
    0x00, 0xfe, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    address[1], address[2], address[3], address[4]
  ) .. le16(#payload) .. payload
  return body .. le16(P.Checksum(body))
end

T.eq(P.NextCounter(0), 1)
T.eq(P.NextCounter(254), 255)
T.eq(P.NextCounter(255), 0, "counter wraps")

local bytes, reason = P.HexToBytes("AA:55 00 ff")
T.falsy(reason)
T.arrayEq(bytes, { 0xaa, 0x55, 0x00, 0xff })
T.eq(P.BytesToHex(bytes), "AA 55 00 FF")
local badHex, hexError = P.HexToBytes("ABC")
T.falsy(badHex)
T.contains(hexError, "odd")

local model = P.BuildModelQuery(7)
T.eq(hex(model), "55aa0007fe000000000000000200000002005e56", "known model query")
T.eq(#model, 20, "read length is not appended as request payload")
T.eq(P.Checksum(model:sub(1, -3)), 0x565e)

local inputQuery = P.BuildInputQuery(8)
T.eq(#inputQuery, 20)
T.eq(string.byte(inputQuery, 17), 0x00)
T.eq(string.byte(inputQuery, 18), 0x01, "input query requests 256 bytes")

T.eq(hex(P.BuildBrightness(8, 50)), "55aa0008feff01ffffff010001000002010080dd5a")
T.eq(string.byte(P.BuildBrightness(1, 49.9), 19), 127, "brightness rounds to device byte")
T.eq(string.byte(P.BuildBrightness(1, 50.1), 19), 128, "brightness rounds to device byte")
T.eq(string.byte(P.BuildBrightness(1, -50), 19), 0)
T.eq(string.byte(P.BuildBrightness(1, 200), 19), 255)
T.eq(hex(P.BuildDisplayMode(9, "Normal")), "55aa0009fe0000000000010004000013020003007956")
T.eq(hex(P.BuildDisplayMode(9, "Freeze")), "55aa0009fe0000000000010004000013020004007a56")
T.eq(hex(P.BuildDisplayMode(9, "Blackout")), "55aa0009fe0000000000010004000013020005007b56")
T.eq(hex(P.BuildTestPattern(10, 7)), "55aa000afe0000000000010004000013020006078456")
T.eq(hex(P.BuildPresetRecall(11, 10)), "55aa000bfe0000000000010000015113010009ce56")
T.eq(hex(P.BuildLayerInput(12, 2, 0x69)), "55aa000cfe000000000001004200021303006900002357")
T.eq(hex(P.BuildPresetSave(13, 1)), "55aa000dfe0000000000010002015113010000c956")
T.eq(hex(P.BuildPresetSave(13, 10)), "55aa000dfe0000000000010002015113010009d256")

T.eq(hex(P.BuildLayerQuery(0x2b, 1)), "55aa002bfe00000000000000100002133000d356")
T.eq(hex(P.BuildLayerQuery(0x2b, 2)), "55aa002bfe000000000000004000021330000357")
T.eq(hex(P.BuildLayerQuery(0x2b, 3)), "55aa002bfe000000000000007000021330003357")

local layerReserved = {}
for index = 1, 26 do layerReserved[index] = index end
local layerState = {
  enabled = true,
  cardNumber = 3,
  priority = 1,
  sourceCode = 0x6a,
  x = 800,
  y = 600,
  width = 1920,
  height = 1080,
  reserved = layerReserved,
  opacity = 75
}
local layerWrite = P.BuildLayerWrite(0x2a, 2, layerState)
T.eq(hex(layerWrite), "55aa002afe00000000000100400002133000010103016a200300005802000080070000380400000102030405060708090a0b0c0d0e0f101112131415161718191a4b5d5a")
T.eq(#layerWrite, 68, "full layer write contains 48 payload bytes")

local layerPayload = layerWrite:sub(19, 66)
local decodedLayer, decodedLayerError = P.DecodeLayerState(layerPayload, 2)
T.falsy(decodedLayerError)
T.truthy(decodedLayer.enabled)
T.eq(decodedLayer.layerIndex, 2)
T.eq(decodedLayer.cardNumber, 3)
T.eq(decodedLayer.priority, 1)
T.eq(decodedLayer.sourceCode, 0x6a)
T.eq(decodedLayer.x, 800)
T.eq(decodedLayer.y, 600)
T.eq(decodedLayer.width, 1920)
T.eq(decodedLayer.height, 1080)
T.eq(decodedLayer.opacity, 75)
T.arrayEq(decodedLayer.reserved, layerReserved, "reserved bytes survive layer decode")
T.arrayEq(decodedLayer.rawPayload, P.StringToBytes(layerPayload), "raw layer payload is preserved")
T.eq(P.BytesToHex(P.LayerAddress(3), ""), "70000213")

local shortLayer, shortLayerError = P.DecodeLayerState(string.rep("\0", 47))
T.falsy(shortLayer)
T.contains(shortLayerError, "48 bytes")
local wrongLayer, wrongLayerError = P.DecodeLayerState(layerPayload, 1)
T.falsy(wrongLayer)
T.contains(wrongLayerError, "does not match")
local invalidLayerBytes = P.StringToBytes(layerPayload)
invalidLayerBytes[10] = 256
local invalidLayerByteState, invalidLayerByteError = P.DecodeLayerState(invalidLayerBytes)
T.falsy(invalidLayerByteState)
T.contains(invalidLayerByteError, "invalid byte")

local invalidSave, invalidSaveError = pcall(P.BuildPresetSave, 1, 0)
T.falsy(invalidSave)
T.contains(invalidSaveError, "presetNumber")
local invalidQuery, invalidQueryError = pcall(P.BuildLayerQuery, 1, 4)
T.falsy(invalidQuery)
T.contains(invalidQueryError, "layerIndex")
local invalidWidth = {}
for key, value in pairs(layerState) do invalidWidth[key] = value end
invalidWidth.width = 63
local widthAccepted, widthError = pcall(P.BuildLayerWrite, 1, 2, invalidWidth)
T.falsy(widthAccepted)
T.contains(widthError, "width")
local invalidReserved = {}
for key, value in pairs(layerState) do invalidReserved[key] = value end
invalidReserved.reserved = string.rep("\0", 25)
local reservedAccepted, reservedError = pcall(P.BuildLayerWrite, 1, 2, invalidReserved)
T.falsy(reservedAccepted)
T.contains(reservedError, "26 bytes")
local invalidReservedByte = {}
for key, value in pairs(layerState) do invalidReservedByte[key] = value end
invalidReservedByte.reserved = {}
for index = 1, 26 do invalidReservedByte.reserved[index] = index end
invalidReservedByte.reserved[10] = 256
local reservedByteAccepted, reservedByteError = pcall(P.BuildLayerWrite, 1, 2, invalidReservedByte)
T.falsy(reservedByteAccepted)
T.contains(reservedByteError, "reserved byte")

-- Published routing vectors. Together these cover every layer register and
-- model-specific input code family without deriving expectations from profiles.
local routingVectors = {
  { "VX400 Main HDMI1", 0x20, 1, 0x00, "55aa0020fe000000000001001200021303000000009e56" },
  { "VX400 PIP1 SDI", 0x21, 2, 0x03, "55aa0021fe00000000000100420002130300030000d256" },
  { "VX600 Main DVI", 0x22, 1, 0x02, "55aa0022fe00000000000100120002130300020000a256" },
  { "VX600 PIP1 OPT1", 0x23, 2, 0x04, "55aa0023fe00000000000100420002130300040000d556" },
  { "VX600 PIP2 Mosaic", 0x24, 3, 0x06, "55aa0024fe000000000001007200021303000600000857" },
  { "VX1000 Main HDMI2", 0x25, 1, 0x01, "55aa0025fe00000000000100120002130300010000a456" },
  { "VX1000 PIP1 DVI2", 0x26, 2, 0x03, "55aa0026fe00000000000100420002130300030000d756" },
  { "VX1000 PIP2 OPT2", 0x27, 3, 0x06, "55aa0027fe000000000001007200021303000600000b57" }
}
for _, vector in ipairs(routingVectors) do
  T.eq(hex(P.BuildLayerInput(vector[2], vector[3], vector[4])), vector[5], vector[1])
end

local modelReply = response(7, P.Addresses.Model, string.char(0x0c, 0x62))
T.eq(hex(modelReply), "aa55000700fe0000000000000200000002000c62cc56", "captured VX reply envelope")
local decoded, decodeError = P.DecodeFrame(modelReply)
T.falsy(decodeError)
T.eq(decoded.counter, 7)
T.eq(decoded.addressKey, "02000000")
T.eq(decoded.dataLength, 2)
T.arrayEq(decoded.payload, { 0x0c, 0x62 })

local invalidHeader, invalidHeaderError = P.DecodeFrame(string.char(0x55, 0xaa) .. modelReply:sub(3))
T.falsy(invalidHeader)
T.contains(invalidHeaderError, "header")

local corrupt = modelReply:sub(1, -2) .. string.char((modelReply:byte(-1) + 1) % 256)
local invalidChecksum, checksumError = P.DecodeFrame(corrupt)
T.falsy(invalidChecksum)
T.contains(checksumError, "checksum")

-- Incremental parser: leading noise, split frame, concatenated frames and recovery.
local parser = P.Parser.New()
local frames, errors = parser:Feed("noise" .. modelReply:sub(1, 9))
T.eq(#frames, 0)
T.eq(errors.noise, 5)
frames, errors = parser:Feed(modelReply:sub(10))
T.eq(#frames, 1)
T.eq(frames[1].counter, 7)

local reply8 = response(8, P.Addresses.Model, string.char(0x11, 0x62))
frames, errors = parser:Feed(modelReply .. reply8)
T.eq(#frames, 2, "concatenated responses")
T.eq(frames[2].counter, 8)

frames, errors = parser:Feed(corrupt .. reply8)
T.eq(errors.badChecksum, 1)
T.eq(#frames, 1, "parser resumes after invalid checksum")
T.eq(frames[1].counter, 8)

-- Preserve a trailing partial header while discarding preceding noise.
frames, errors = parser:Feed("junk" .. string.char(0xaa))
T.eq(#frames, 0)
T.eq(errors.noise, 4)
frames, errors = parser:Feed(string.char(0x55) .. modelReply:sub(3))
T.eq(#frames, 1)
T.eq(frames[1].counter, 7)

local absurd = string.char(
  0xaa, 0x55, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0,
  0, 0, 0, 0, 0xff, 0xff
)
frames, errors = parser:Feed(absurd)
T.eq(#frames, 0)
T.eq(errors.badLength, 1)

-- Eight 32-byte status records; slot one represents a present 1920x1080p60 DVI1.
local payload = string.char(0x69, 0x00, 0x01, 0x80, 0x07, 0x38, 0x04, 0x1b, 0x41) .. string.rep("\0", 247)
local statuses = P.ParseInputStatus(payload, NovaStarProfiles.ByModel.VX1000)
T.eq(#statuses, 8)
T.eq(statuses[1].name, "DVI 1")
T.truthy(statuses[1].present)
T.falsy(statuses[1].interlaced)
T.eq(statuses[1].width, 1920)
T.eq(statuses[1].height, 1080)
T.truthy(statuses[1].frameRate > 59 and statuses[1].frameRate < 61)

local shortStatuses = P.ParseInputStatus(string.rep("\0", 31), NovaStarProfiles.ByModel.VX1000)
T.eq(#shortStatuses, 0, "partial status record is ignored")

T.finish("binary protocol")
