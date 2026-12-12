local T = dofile("tests/lua/_testlib.lua")
dofile("src/info.lua")
dofile("src/profiles.lua")
dofile("src/design.lua")

T.eq(PluginInfo.Id, "eaeb202d-477f-42f6-b0d5-afd856adca1a", "plugin GUID is stable")
T.eq(PluginInfo.Version, "1.1.1")
T.contains(PluginInfo.Model, "VX400")
T.contains(GetPrettyName({}), "NovaStar VX Series")

local pages = GetPages({})
local expectedPages = { "Setup", "Operation", "Layers", "Inputs", "Diagnostics", "Shortcuts", "Help" }
T.eq(#pages, #expectedPages)
for index, expected in ipairs(expectedPages) do
  T.eq(pages[index].name, expected, "page order")
end

local definitions = GetControls({})
local byName = {}
local expandedPins = 0
for _, definition in ipairs(definitions) do
  T.falsy(byName[definition.Name], "duplicate control definition: " .. definition.Name)
  byName[definition.Name] = definition
  if definition.UserPin then expandedPins = expandedPins + (definition.Count or 1) end
end

local userFacingStrings = {}
local userFacingStringSet = {}
local function addUserFacingString(value)
  if type(value) == "string" and not userFacingStringSet[value] then
    userFacingStringSet[value] = true
    userFacingStrings[#userFacingStrings + 1] = value
  end
end
addUserFacingString(PluginInfo.Name)
addUserFacingString(PluginInfo.Description)
addUserFacingString(PluginInfo.Author)
addUserFacingString(PluginInfo.Model)
addUserFacingString(GetPrettyName({}))
local function collectStrings(value, seen)
  if type(value) == "string" then
    addUserFacingString(value)
  elseif type(value) == "table" and not seen[value] then
    seen[value] = true
    for key, item in pairs(value) do
      collectStrings(key, seen)
      collectStrings(item, seen)
    end
  end
end
collectStrings(definitions, {})

local required = {
  "IPAddress", "Connect", "Connected", "DetectedModel", "ModeID", "Refresh", "LastSeen", "Status",
  "Brightness", "Normal", "Freeze", "Blackout", "TestPattern", "ApplyTestPattern", "PresetRecall",
  "Layer", "Input", "ApplyInput", "InputName", "InputSignalPresent", "InputResolution",
  "InputFrameRate", "InputScanType", "LastCommand", "LastTX", "LastRX", "LastError",
  "AckLatencyMs", "QueueDepth", "TxCount", "RxCount", "TimeoutCount", "ChecksumErrorCount",
  "Shortcut", "ShortcutEditMode", "ShortcutSelectedSlot", "ShortcutAction", "ShortcutLayer",
  "ShortcutInput", "ShortcutPreset", "ShortcutPattern", "ShortcutBrightness", "ShortcutLabel",
  "ShortcutApply", "ShortcutClear", "ShortcutEditorStatus", "ShortcutConfigAction",
  "ShortcutConfigLayer", "ShortcutConfigInput", "ShortcutConfigPreset", "ShortcutConfigPattern",
  "ShortcutConfigBrightness", "ShortcutConfigLabel", "ShortcutConfigVersion",
}
for _, name in ipairs(required) do T.truthy(byName[name], "missing control " .. name) end

T.eq(byName.IPAddress.DefaultValue, "", "distributed plugin IP must be blank")
T.eq(byName.Brightness.Min, 0)
T.eq(byName.Brightness.Max, 100)
T.eq(byName.PresetRecall.Count, 10)
T.eq(byName.InputName.Count, 8)
T.eq(byName.InputSignalPresent.Count, 8)
T.eq(byName.Shortcut.Count, 12)
T.eq(byName.Shortcut.PinStyle, "Input")
T.eq(byName.ShortcutConfigAction.Count, 12)
T.eq(byName.ShortcutConfigVersion.DefaultValue, "1")
T.falsy(byName.ShortcutEditMode.UserPin, "shortcut editor stays internal")
T.falsy(byName.ShortcutConfigAction.UserPin, "shortcut backing store stays internal")
T.eq(byName.Normal.ButtonType, "Momentary")
T.eq(byName.Freeze.ButtonType, "Momentary")
T.eq(byName.Blackout.ButtonType, "Momentary")
T.eq(byName.Connected.PinStyle, "Output")
T.truthy(expandedPins >= 82, "all operational, feedback and shortcut controls must be exposed as pins")

local pageControls = {
  Setup = { "IPAddress", "Connect", "Refresh", "DetectedModel", "ModeID", "LastSeen" },
  Operation = { "Brightness", "Normal", "Freeze", "Blackout", "TestPattern", "ApplyTestPattern", "PresetRecall 1", "PresetRecall 10" },
  Layers = { "Layer", "Input", "ApplyInput" },
  Inputs = { "InputName 1", "InputName 8", "InputSignalPresent 1", "InputResolution 8" },
  Diagnostics = { "LastCommand", "LastTX", "LastRX", "LastError", "AckLatencyMs", "QueueDepth", "TxCount", "RxCount", "TimeoutCount", "ChecksumErrorCount" },
  Shortcuts = { "Shortcut 1", "Shortcut 12", "ShortcutEditMode", "ShortcutSelectedSlot", "ShortcutAction", "ShortcutApply", "ShortcutClear", "ShortcutEditorStatus" },
  Help = {},
}

for index, page in ipairs(expectedPages) do
  local layout, graphics = GetControlLayout({ page_index = { Value = index } })
  collectStrings(layout, {})
  collectStrings(graphics, {})
  T.truthy(type(layout) == "table", page .. " layout")
  T.truthy(type(graphics) == "table" and #graphics > 0, page .. " graphics")
  T.truthy(layout.Connected, page .. " must show Connected feedback")
  T.truthy(layout.Status, page .. " must show Status feedback")
  for _, name in ipairs(pageControls[page]) do
    T.truthy(layout[name], page .. " missing layout for " .. name)
  end
  for name, item in pairs(layout) do
    if item.Position and item.Size then
      T.truthy(item.Position[1] >= 0 and item.Position[2] >= 0, page .. " negative layout position: " .. name)
      T.truthy(item.Position[1] + item.Size[1] <= 900, page .. " layout exceeds width: " .. name)
      T.truthy(item.Position[2] + item.Size[2] <= 560, page .. " layout exceeds height: " .. name)
    end
  end
  for graphicIndex, item in ipairs(graphics) do
    if item.Position and item.Size then
      T.truthy(item.Position[1] >= 0 and item.Position[2] >= 0, page .. " negative graphic position " .. graphicIndex)
      T.truthy(item.Position[1] + item.Size[1] <= 900, page .. " graphic exceeds width " .. graphicIndex)
      T.truthy(item.Position[2] + item.Size[2] <= 560, page .. " graphic exceeds height " .. graphicIndex)
    end
  end
end

local _, helpGraphics = GetControlLayout({ page_index = { Value = 7 } })
local helpTextParts = {}
for _, item in ipairs(helpGraphics) do
  if type(item.Text) == "string" then helpTextParts[#helpTextParts + 1] = item.Text end
end
local helpText = table.concat(helpTextParts, "\n")
for _, requiredText in ipairs({
  "CONNECTED means", "handshake", "Colors:", "8 seconds", "48-byte", "Mosaic", "Bypass",
  "authentication", "V-Can", "LastError", "Q-SYS 10.2+",
  "Developers: Aron Scolaro and Jota Soares",
  "With support from Nova_XD Technology Experience and AVXP Experience"
}) do
  T.contains(helpText, requiredText, "Help must explain " .. requiredText)
end


-- Keep every design-time label, choice, status default and Help paragraph in English.
-- The UTF-8 markers catch both Portuguese accents and common mojibake; the word
-- markers catch unaccented Portuguese that would otherwise look like ASCII.
local forbiddenUtf8Markers = {
  "Ã", "Â", "ï¿½", "á", "à", "â", "ã", "é", "ê", "í", "ó", "ô", "õ", "ú", "ç",
  "Á", "À", "Â", "Ã", "É", "Ê", "Í", "Ó", "Ô", "Õ", "Ú", "Ç"
}
local forbiddenPortugueseWords = {
  "ajuda", "apoio", "atalho", "atalhos", "autenticacao", "brilho", "camada", "camadas",
  "carregar", "configuracao", "conexao", "contato", "cores", "desabilitado", "desabilitados",
  "desenvolvedor", "desenvolvedores", "entrada", "entradas", "modelo", "modelos", "nenhuma",
  "padrao", "pagina", "paginas", "para", "porta", "pressione", "processadora", "processadoras",
  "salvar", "seguranca", "significa", "somente"
}
for _, text in ipairs(userFacingStrings) do
  local problem = nil
  for _, marker in ipairs(forbiddenUtf8Markers) do
    if string.find(text, marker, 1, true) then
      problem = "Portuguese/mojibake marker"
      break
    end
  end
  if not problem then
    local words = " " .. string.lower(text):gsub("[^%w]+", " ") .. " "
    for _, word in ipairs(forbiddenPortugueseWords) do
      if string.find(words, " " .. word .. " ", 1, true) then
        problem = "Portuguese word: " .. word
        break
      end
    end
  end
  T.falsy(problem, tostring(problem) .. " in user-facing text: " .. text)
end

T.finish("Q-SYS design-time interface")
