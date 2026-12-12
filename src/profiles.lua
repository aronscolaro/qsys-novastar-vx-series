-- Model capabilities and design-time supersets.
-- Runtime code should select a profile only after a valid identification reply.

NovaStarProfiles = {
  Port = 5200,
  ModelOrder = { "VX400", "VX600", "VX1000" },
  LayerChoices = { "Main", "PIP 1", "PIP 2" },
  InputChoices = {
    "HDMI 1", "HDMI 2", "DVI", "DVI 1", "DVI 2",
    "SDI", "OPT 1", "OPT 2", "Mosaic"
  },
  TestPatterns = {
    { name = "Black", code = 0x00 },
    { name = "Red", code = 0x01 },
    { name = "Green", code = 0x02 },
    { name = "Blue", code = 0x03 },
    { name = "White", code = 0x04 },
    { name = "Vertical Bars", code = 0x05 },
    { name = "Horizontal Bars", code = 0x06 },
    { name = "Chess Board", code = 0x07 },
    { name = "Horizontal Gradient", code = 0x10 },
    { name = "Vertical Gradient", code = 0x11 },
    { name = "Diagonal Left", code = 0x12 },
    { name = "Diagonal Right", code = 0x13 },
    { name = "Grid", code = 0x14 },
    { name = "Cross Hatch", code = 0x15 },
    { name = "Red Gradient (H)", code = 0x20 },
    { name = "Green Gradient (H)", code = 0x21 },
    { name = "Blue Gradient (H)", code = 0x22 },
    { name = "White Gradient (H)", code = 0x23 },
    { name = "Red Gradient (V)", code = 0x24 },
    { name = "Green Gradient (V)", code = 0x25 },
    { name = "Blue Gradient (V)", code = 0x26 },
    { name = "White Gradient (V)", code = 0x27 }
  },
  ByModeID = {},
  ByModel = {}
}

local modelDefinitions = {
  {
    model = "VX400",
    modeID = "1162",
    modeLabel = "11 62",
    modeBytes = { 0x11, 0x62 },
    layerCount = 2,
    layerAddresses = { 0x12, 0x42 },
    inputs = {
      { id = "HDMI1", label = "HDMI 1", code = 0x00, connectorCode = 0x11 },
      { id = "HDMI2", label = "HDMI 2", code = 0x01, connectorCode = 0x12 },
      { id = "DVI", label = "DVI", code = 0x02, connectorCode = 0x00 },
      { id = "SDI", label = "SDI", code = 0x03, connectorCode = 0x30 }
    }
  },
  {
    model = "VX600",
    modeID = "0E62",
    modeLabel = "0E 62",
    modeBytes = { 0x0E, 0x62 },
    layerCount = 3,
    layerAddresses = { 0x12, 0x42, 0x72 },
    inputs = {
      { id = "HDMI1", label = "HDMI 1", code = 0x00, connectorCode = 0x11 },
      { id = "HDMI2", label = "HDMI 2", code = 0x01, connectorCode = 0x12 },
      { id = "DVI", label = "DVI", code = 0x02, connectorCode = 0x00 },
      { id = "SDI", label = "SDI", code = 0x03, connectorCode = 0x30 },
      { id = "OPT1", label = "OPT 1", code = 0x04, connectorCode = 0xE9 },
      { id = "OPT2", label = "OPT 2", code = 0x05, connectorCode = 0xEA },
      { id = "MOSAIC", label = "Mosaic", code = 0x06, connectorCode = 0xE0, layers = { 1 } }
    }
  },
  {
    model = "VX1000",
    modeID = "0C62",
    modeLabel = "0C 62",
    modeBytes = { 0x0C, 0x62 },
    layerCount = 3,
    layerAddresses = { 0x12, 0x42, 0x72 },
    inputs = {
      { id = "HDMI1", label = "HDMI 1", code = 0x00, connectorCode = 0x61 },
      { id = "HDMI2", label = "HDMI 2", code = 0x01, connectorCode = 0x62 },
      { id = "DVI1", label = "DVI 1", code = 0x02, connectorCode = 0x69 },
      { id = "DVI2", label = "DVI 2", code = 0x03, connectorCode = 0x6A },
      { id = "SDI", label = "SDI", code = 0x04, connectorCode = 0x30 },
      { id = "OPT1", label = "OPT 1", code = 0x05, connectorCode = 0xE9 },
      { id = "OPT2", label = "OPT 2", code = 0x06, connectorCode = 0xEA },
      { id = "MOSAIC", label = "Mosaic", code = 0x07, connectorCode = 0xE0, layers = { 1 } }
    }
  }
}

for _, profile in ipairs(modelDefinitions) do
  NovaStarProfiles.ByModeID[profile.modeID] = profile
  NovaStarProfiles.ByModel[profile.model] = profile
end

NovaStarProfiles.TestPatternChoices = {}
for index, pattern in ipairs(NovaStarProfiles.TestPatterns) do
  NovaStarProfiles.TestPatternChoices[index] = pattern.name
end

function NovaStarProfiles.NormalizeModeID(value, secondByte)
  if type(value) == "number" and type(secondByte) == "number" then
    return string.format("%02X%02X", value % 256, secondByte % 256)
  elseif type(value) == "number" then
    return string.format("%04X", value % 65536)
  elseif type(value) == "table" and #value >= 2 then
    local first = tonumber(value[1])
    local second = tonumber(value[2])
    if not first or not second then return nil end
    return string.format("%02X%02X", first % 256, second % 256)
  elseif type(value) == "string" then
    local normalized = string.upper(string.gsub(value, "[^%x]", ""))
    if #normalized == 4 then return normalized end
  end
  return nil
end

function NovaStarProfiles.FindByModeID(value, secondByte)
  local normalized = NovaStarProfiles.NormalizeModeID(value, secondByte)
  return normalized and NovaStarProfiles.ByModeID[normalized] or nil
end

function NovaStarProfiles.GetLayerChoices(profile)
  local choices = {}
  local count = profile and profile.layerCount or #NovaStarProfiles.LayerChoices
  for index = 1, count do choices[index] = NovaStarProfiles.LayerChoices[index] end
  return choices
end

local function LayerIndexIsValid(profile, layerIndex)
  return type(layerIndex) == "number" and layerIndex == math.floor(layerIndex) and
    layerIndex >= 1 and layerIndex <= profile.layerCount
end

local function InputSupportsLayer(input, layerIndex)
  if not input.layers then return true end
  for _, allowedLayer in ipairs(input.layers) do
    if allowedLayer == layerIndex then return true end
  end
  return false
end

function NovaStarProfiles.IsInputAllowed(profile, inputOrValue, layerIndex)
  if not profile or not LayerIndexIsValid(profile, layerIndex) then return false end
  local input = inputOrValue
  if type(inputOrValue) == "string" then
    local needle = string.upper(inputOrValue)
    input = nil
    for _, candidate in ipairs(profile.inputs) do
      if string.upper(candidate.id) == needle or string.upper(candidate.label) == needle then
        input = candidate
        break
      end
    end
  end
  if type(input) ~= "table" then return false end
  local belongsToProfile = false
  for _, candidate in ipairs(profile.inputs) do
    if candidate == input then belongsToProfile = true break end
  end
  if not belongsToProfile then return false end
  return InputSupportsLayer(input, layerIndex)
end

function NovaStarProfiles.GetInputChoices(profile, layerIndex)
  if not profile then
    local choices = {}
    for index, value in ipairs(NovaStarProfiles.InputChoices) do choices[index] = value end
    return choices
  end
  if layerIndex ~= nil and not LayerIndexIsValid(profile, layerIndex) then return {} end
  local choices = {}
  for _, input in ipairs(profile.inputs) do
    if layerIndex == nil or InputSupportsLayer(input, layerIndex) then
      choices[#choices + 1] = input.label
    end
  end
  return choices
end

function NovaStarProfiles.FindInput(profile, value, layerIndex)
  if not profile or type(value) ~= "string" then return nil end
  if layerIndex ~= nil and not LayerIndexIsValid(profile, layerIndex) then return nil end
  local needle = string.upper(value)
  for _, input in ipairs(profile.inputs) do
    if (string.upper(input.id) == needle or string.upper(input.label) == needle) and
        (layerIndex == nil or InputSupportsLayer(input, layerIndex)) then
      return input
    end
  end
  return nil
end

function NovaStarProfiles.FindTestPattern(value)
  if type(value) ~= "string" then return nil end
  local needle = string.upper(value)
  for _, pattern in ipairs(NovaStarProfiles.TestPatterns) do
    if string.upper(pattern.name) == needle then return pattern end
  end
  return nil
end
