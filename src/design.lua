NovaStarPageNames = { "Setup", "Operation", "Layers", "Inputs", "Diagnostics", "Shortcuts", "Help" }

function GetPages(props)
  local pages = {}
  for _, name in ipairs(NovaStarPageNames) do pages[#pages + 1] = { name = name } end
  return pages
end

function GetProperties()
  return {
    {
      Name = "Debug Print", Type = "enum",
      Choices = { "None", "Tx/Rx", "Tx", "Rx" }, Value = "None"
    }
  }
end

local function AddControl(controls, definition)
  definition.Count = definition.Count or 1
  controls[#controls + 1] = definition
end

function GetControls(props)
  local controls = {}

  -- Setup and connection feedback.
  AddControl(controls, { Name = "IPAddress", ControlType = "Text", UserPin = true, PinStyle = "Both", DefaultValue = "" })
  AddControl(controls, { Name = "Connect", ControlType = "Button", ButtonType = "Toggle", UserPin = true, PinStyle = "Both" })
  AddControl(controls, { Name = "Connected", ControlType = "Indicator", IndicatorType = "Led", UserPin = true, PinStyle = "Output" })
  AddControl(controls, { Name = "DetectedModel", ControlType = "Text", UserPin = true, PinStyle = "Output" })
  AddControl(controls, { Name = "ModeID", ControlType = "Text", UserPin = true, PinStyle = "Output" })
  AddControl(controls, { Name = "Refresh", ControlType = "Button", ButtonType = "Momentary", UserPin = true, PinStyle = "Input" })
  AddControl(controls, { Name = "LastSeen", ControlType = "Text", UserPin = true, PinStyle = "Output" })
  AddControl(controls, {
    Name = "Status", ControlType = "Indicator", IndicatorType = Reflect and "StatusGP" or "Status",
    UserPin = true, PinStyle = "Output"
  })

  -- Operational writes. Runtime keeps these disabled until a known model completes its handshake.
  AddControl(controls, {
    Name = "Brightness", ControlType = "Knob", ControlUnit = "Percent", Min = 0, Max = 100,
    DefaultValue = 100, UserPin = true, PinStyle = "Both"
  })
  AddControl(controls, { Name = "Normal", ControlType = "Button", ButtonType = "Momentary", UserPin = true, PinStyle = "Input" })
  AddControl(controls, { Name = "Freeze", ControlType = "Button", ButtonType = "Momentary", UserPin = true, PinStyle = "Input" })
  AddControl(controls, { Name = "Blackout", ControlType = "Button", ButtonType = "Momentary", UserPin = true, PinStyle = "Input" })
  AddControl(controls, { Name = "TestPattern", ControlType = "Text", UserPin = true, PinStyle = "Both", DefaultValue = "Black" })
  AddControl(controls, { Name = "ApplyTestPattern", ControlType = "Button", ButtonType = "Momentary", UserPin = true, PinStyle = "Input" })
  AddControl(controls, { Name = "PresetRecall", ControlType = "Button", ButtonType = "Momentary", UserPin = true, PinStyle = "Input", Count = 10 })

  -- A static superset is declared here; runtime narrows Choices for the detected model.
  AddControl(controls, { Name = "Layer", ControlType = "Text", UserPin = true, PinStyle = "Both", DefaultValue = NovaStarProfiles.LayerChoices[1] })
  AddControl(controls, { Name = "Input", ControlType = "Text", UserPin = true, PinStyle = "Both", DefaultValue = NovaStarProfiles.InputChoices[1] })
  AddControl(controls, { Name = "ApplyInput", ControlType = "Button", ButtonType = "Momentary", UserPin = true, PinStyle = "Input" })

  -- Physical input signal feedback. Eight slots cover the largest supported model.
  AddControl(controls, { Name = "InputName", ControlType = "Text", UserPin = true, PinStyle = "Output", Count = 8 })
  AddControl(controls, { Name = "InputSignalPresent", ControlType = "Indicator", IndicatorType = "Led", UserPin = true, PinStyle = "Output", Count = 8 })
  AddControl(controls, { Name = "InputResolution", ControlType = "Text", UserPin = true, PinStyle = "Output", Count = 8 })
  AddControl(controls, { Name = "InputFrameRate", ControlType = "Text", UserPin = true, PinStyle = "Output", Count = 8 })
  AddControl(controls, { Name = "InputScanType", ControlType = "Text", UserPin = true, PinStyle = "Output", Count = 8 })

  -- Diagnostics.
  AddControl(controls, { Name = "LastCommand", ControlType = "Text", UserPin = true, PinStyle = "Output" })
  AddControl(controls, { Name = "LastTX", ControlType = "Text", UserPin = true, PinStyle = "Output" })
  AddControl(controls, { Name = "LastRX", ControlType = "Text", UserPin = true, PinStyle = "Output" })
  AddControl(controls, { Name = "LastError", ControlType = "Text", UserPin = true, PinStyle = "Output" })
  AddControl(controls, { Name = "AckLatencyMs", ControlType = "Knob", ControlUnit = "Integer", Min = 0, Max = 60000, UserPin = true, PinStyle = "Output" })
  AddControl(controls, { Name = "QueueDepth", ControlType = "Knob", ControlUnit = "Integer", Min = 0, Max = 100, UserPin = true, PinStyle = "Output" })
  AddControl(controls, { Name = "TxCount", ControlType = "Knob", ControlUnit = "Integer", Min = 0, Max = 999999999, UserPin = true, PinStyle = "Output" })
  AddControl(controls, { Name = "RxCount", ControlType = "Knob", ControlUnit = "Integer", Min = 0, Max = 999999999, UserPin = true, PinStyle = "Output" })
  AddControl(controls, { Name = "TimeoutCount", ControlType = "Knob", ControlUnit = "Integer", Min = 0, Max = 999999999, UserPin = true, PinStyle = "Output" })
  AddControl(controls, { Name = "ChecksumErrorCount", ControlType = "Knob", ControlUnit = "Integer", Min = 0, Max = 999999999, UserPin = true, PinStyle = "Output" })

  -- Stream Deck-style shortcut surface. Only the twelve action buttons are
  -- exposed as pins; editing and persisted configuration stay internal.
  AddControl(controls, {
    Name = "Shortcut", ControlType = "Button", ButtonType = "Momentary",
    UserPin = true, PinStyle = "Input", Count = 12
  })
  AddControl(controls, { Name = "ShortcutEditMode", ControlType = "Button", ButtonType = "Toggle", UserPin = false })
  AddControl(controls, {
    Name = "ShortcutSelectedSlot", ControlType = "Knob", ControlUnit = "Integer",
    Min = 1, Max = 12, DefaultValue = 1, UserPin = false
  })
  AddControl(controls, { Name = "ShortcutAction", ControlType = "Text", DefaultValue = "Empty", UserPin = false })
  AddControl(controls, { Name = "ShortcutLayer", ControlType = "Text", DefaultValue = "Main", UserPin = false })
  AddControl(controls, { Name = "ShortcutInput", ControlType = "Text", DefaultValue = NovaStarProfiles.InputChoices[1], UserPin = false })
  AddControl(controls, {
    Name = "ShortcutPreset", ControlType = "Knob", ControlUnit = "Integer",
    Min = 1, Max = 10, DefaultValue = 1, UserPin = false
  })
  AddControl(controls, { Name = "ShortcutPattern", ControlType = "Text", DefaultValue = NovaStarProfiles.TestPatternChoices[1], UserPin = false })
  AddControl(controls, {
    Name = "ShortcutBrightness", ControlType = "Knob", ControlUnit = "Integer",
    Min = 0, Max = 100, DefaultValue = 100, UserPin = false
  })
  AddControl(controls, { Name = "ShortcutLabel", ControlType = "Text", DefaultValue = "", UserPin = false })
  AddControl(controls, { Name = "ShortcutApply", ControlType = "Button", ButtonType = "Momentary", UserPin = false })
  AddControl(controls, { Name = "ShortcutClear", ControlType = "Button", ButtonType = "Momentary", UserPin = false })
  AddControl(controls, { Name = "ShortcutEditorStatus", ControlType = "Text", DefaultValue = "", UserPin = false })

  -- Hidden controls are the persisted backing store for each shortcut. Q-SYS
  -- saves control values with the design and restores them on the Core.
  AddControl(controls, { Name = "ShortcutConfigAction", ControlType = "Text", DefaultValue = "Empty", UserPin = false, Count = 12 })
  AddControl(controls, { Name = "ShortcutConfigLayer", ControlType = "Text", DefaultValue = "Main", UserPin = false, Count = 12 })
  AddControl(controls, { Name = "ShortcutConfigInput", ControlType = "Text", DefaultValue = NovaStarProfiles.InputChoices[1], UserPin = false, Count = 12 })
  AddControl(controls, {
    Name = "ShortcutConfigPreset", ControlType = "Knob", ControlUnit = "Integer",
    Min = 1, Max = 10, DefaultValue = 1, UserPin = false, Count = 12
  })
  AddControl(controls, { Name = "ShortcutConfigPattern", ControlType = "Text", DefaultValue = NovaStarProfiles.TestPatternChoices[1], UserPin = false, Count = 12 })
  AddControl(controls, {
    Name = "ShortcutConfigBrightness", ControlType = "Knob", ControlUnit = "Integer",
    Min = 0, Max = 100, DefaultValue = 100, UserPin = false, Count = 12
  })
  AddControl(controls, { Name = "ShortcutConfigLabel", ControlType = "Text", DefaultValue = "", UserPin = false, Count = 12 })
  AddControl(controls, { Name = "ShortcutConfigVersion", ControlType = "Text", DefaultValue = "1", UserPin = false })

  return controls
end

local C = NovaStarColors

local function Graphic(graphics, definition)
  graphics[#graphics + 1] = definition
end

local function Canvas(graphics)
  Graphic(graphics, {
    Type = "GroupBox", Position = { 0, 0 }, Size = { 900, 560 }, Fill = C.Background,
    StrokeColor = C.Background, StrokeWidth = 0, CornerRadius = 0
  })
end

local function Header(graphics, title)
  Graphic(graphics, {
    Type = "Header", Text = "NovaStar VX Series", Position = { 18, 10 }, Size = { 330, 26 },
    Color = C.Text, FontSize = 18, IsBold = true, HTextAlign = "Left"
  })
  Graphic(graphics, {
    Type = "Label", Text = title .. "  |  TCP 5200  |  Q-SYS 10.2+", Position = { 18, 36 }, Size = { 420, 16 },
    Color = C.Muted, FontSize = 9, HTextAlign = "Left", VTextAlign = "Center"
  })
end

local function Group(graphics, text, x, y, width, height)
  Graphic(graphics, {
    Type = "GroupBox", Text = text, Position = { x, y }, Size = { width, height },
    Fill = C.Panel, StrokeColor = C.PanelLight, StrokeWidth = 1, CornerRadius = 4,
    Color = C.Text, FontSize = 10, HTextAlign = "Left"
  })
end

local function Label(graphics, text, x, y, width, height, align, color)
  Graphic(graphics, {
    Type = "Label", Text = text, Position = { x, y }, Size = { width, height },
    Color = color or C.Muted, FontSize = 10, HTextAlign = align or "Left", VTextAlign = "Center"
  })
end

local function HelpParagraph(graphics, text, x, y, width, height, color)
  Graphic(graphics, {
    Type = "Label", Text = text, Position = { x, y }, Size = { width, height },
    Color = color or C.Text, FontSize = 9, HTextAlign = "Left", VTextAlign = "Top",
    WordWrap = true
  })
end

local function TextControl(layout, name, prettyName, x, y, width, height, readOnly)
  layout[name] = {
    PrettyName = prettyName, Style = "Text", Position = { x, y }, Size = { width, height },
    Fill = C.Input, Color = C.Input, TextColor = C.Text, StrokeColor = C.InputBorder,
    StrokeWidth = 1, CornerRadius = 2, TextBoxStyle = "Normal", FontSize = 10,
    HTextAlign = "Left", VTextAlign = "Center", IsReadOnly = readOnly or false, Padding = 4
  }
end

local function ComboControl(layout, name, prettyName, x, y, width, height)
  layout[name] = {
    PrettyName = prettyName, Style = "ComboBox", Position = { x, y }, Size = { width, height },
    Fill = C.Input, Color = C.Input, TextColor = C.Text, StrokeColor = C.InputBorder,
    StrokeWidth = 1, CornerRadius = 2, FontSize = 10, HTextAlign = "Left", Padding = 4
  }
end

local function ButtonControl(layout, name, prettyName, legend, x, y, width, height, toggle, color)
  layout[name] = {
    PrettyName = prettyName, Style = "Button", ButtonStyle = toggle and "Toggle" or "Momentary", Legend = legend,
    Position = { x, y }, Size = { width, height }, Color = color or C.Accent,
    OffColor = C.PanelLight, UnlinkOffColor = true, StrokeWidth = 0, CornerRadius = 3, FontSize = 10
  }
end

local function LedControl(layout, name, prettyName, x, y, size)
  size = size or 16
  layout[name] = {
    PrettyName = prettyName, Style = "LED", Position = { x, y }, Size = { size, size },
    Color = C.Green, OffColor = C.Danger, UnlinkOffColor = true, CornerRadius = math.floor(size / 2)
  }
end

local function NumberControl(layout, name, prettyName, x, y, width, height, readOnly)
  layout[name] = {
    PrettyName = prettyName, Style = "Text", Position = { x, y }, Size = { width, height },
    Fill = C.Input, Color = C.Input, TextColor = C.Text, StrokeColor = C.InputBorder,
    StrokeWidth = 1, CornerRadius = 2, TextBoxStyle = "Normal", FontSize = 10,
    HTextAlign = "Center", VTextAlign = "Center", IsReadOnly = readOnly or false
  }
end

local function StatusControl(layout, name, prettyName, x, y, width, height)
  -- Status indicators are rendered as text, but Q-SYS owns their severity
  -- appearance.  IsReadOnly must not be supplied for this indicator subtype.
  layout[name] = {
    PrettyName = prettyName, Style = "Text", Position = { x, y }, Size = { width, height },
    TextColor = C.Text, StrokeColor = C.InputBorder, StrokeWidth = 1,
    CornerRadius = 2, TextBoxStyle = "Normal", FontSize = 10,
    HTextAlign = "Left", VTextAlign = "Center", Padding = 4
  }
end

local function HeaderStatus(layout)
  LedControl(layout, "Connected", "Setup~Connected", 650, 19, 18)
  StatusControl(layout, "Status", "Setup~Status", 680, 15, 202, 26)
end

function GetControlLayout(props)
  local layout, graphics = {}, {}
  local pageIndex = props and props["page_index"] and props["page_index"].Value or 1
  local page = NovaStarPageNames[pageIndex] or NovaStarPageNames[1]

  Canvas(graphics)
  Header(graphics, page)
  HeaderStatus(layout)
  Label(graphics, "Developed by Aron Scolaro  ·  GPLv3", 352, 10, 278, 20, "Right", C.Muted)
  Label(graphics, "Co-developer: Jota Soares", 442, 32, 188, 20, "Right", C.Muted)

  if page == "Setup" then
    Group(graphics, "Connection", 16, 68, 868, 130)
    Label(graphics, "Processor IP / host", 34, 96, 118, 24, "Right")
    TextControl(layout, "IPAddress", "Setup~IP Address", 162, 96, 294, 26, false)
    ButtonControl(layout, "Connect", "Setup~Connect", "CONNECT", 474, 96, 180, 26, true, C.Accent)
    ButtonControl(layout, "Refresh", "Setup~Refresh", "REFRESH NOW", 672, 96, 186, 26, false, C.AccentDark)
    Label(graphics, "Port", 34, 145, 118, 24, "Right")
    Label(graphics, "5200 (fixed)", 162, 145, 130, 24, "Left", C.Text)
    Label(graphics, "Writes remain locked until a supported ModeID completes the handshake.", 316, 145, 542, 24, "Left", C.Warning)

    Group(graphics, "Detected processor", 16, 216, 868, 156)
    Label(graphics, "Model", 34, 250, 118, 24, "Right")
    TextControl(layout, "DetectedModel", "Setup~Detected Model", 162, 250, 294, 26, true)
    Label(graphics, "ModeID", 474, 250, 92, 24, "Right")
    TextControl(layout, "ModeID", "Setup~ModeID", 576, 250, 282, 26, true)
    Label(graphics, "Last seen", 34, 304, 118, 24, "Right")
    TextControl(layout, "LastSeen", "Setup~Last Seen", 162, 304, 294, 26, true)
    Label(graphics, "Supported", 474, 304, 92, 24, "Right")
    Label(graphics, "VX400  11 62   |   VX600  0E 62   |   VX1000  0C 62", 576, 304, 282, 26, "Left", C.Text)

    Group(graphics, "Network and safety", 16, 390, 868, 150)
    Label(graphics, "This protocol has no authentication or TLS. Keep the processor on a controlled AV network/VLAN.", 38, 424, 820, 24, "Left", C.Warning)
    Label(graphics, "The component never sends a write at startup. Identification and input polling are read-only.", 38, 464, 820, 24, "Left", C.Text)
    Label(graphics, "VX Pro devices and TCP port 15200 are intentionally unsupported.", 38, 500, 820, 24, "Left", C.Muted)

  elseif page == "Operation" then
    Group(graphics, "Brightness", 16, 68, 420, 178)
    Label(graphics, "Commanded brightness", 38, 101, 160, 24, "Left")
    layout["Brightness"] = {
      PrettyName = "Operation~Brightness", Style = "Fader", Position = { 38, 135 }, Size = { 372, 52 },
      Color = C.Accent, Fill = C.Input, TextColor = C.Text, StrokeColor = C.InputBorder,
      StrokeWidth = 1, CornerRadius = 2, ShowTextbox = true
    }
    Label(graphics, "0%", 38, 199, 60, 20, "Left")
    Label(graphics, "100%", 350, 199, 60, 20, "Right")

    Group(graphics, "Display mode", 452, 68, 432, 178)
    ButtonControl(layout, "Normal", "Operation~Normal", "NORMAL", 476, 112, 118, 72, false, C.Green)
    ButtonControl(layout, "Freeze", "Operation~Freeze", "FREEZE", 608, 112, 118, 72, false, C.Warning)
    ButtonControl(layout, "Blackout", "Operation~Blackout", "BLACKOUT / FTB", 740, 112, 118, 72, false, C.Danger)
    Label(graphics, "Buttons act on press only; confirmed state is reported in Diagnostics.", 476, 202, 382, 22, "Center")

    Group(graphics, "Test pattern", 16, 264, 868, 100)
    Label(graphics, "Pattern", 36, 301, 88, 26, "Right")
    ComboControl(layout, "TestPattern", "Operation~Test Pattern", 134, 301, 456, 26)
    ButtonControl(layout, "ApplyTestPattern", "Operation~Apply Test Pattern", "APPLY PATTERN", 612, 301, 246, 26, false, C.AccentDark)

    Group(graphics, "Recall preset", 16, 382, 868, 158)
    Label(graphics, "Recall commands are write-only and are confirmed by ACK. Validate safe slots before using hardware.", 36, 412, 820, 20, "Left", C.Warning)
    for index = 1, 10 do
      local column = (index - 1) % 5
      local row = math.floor((index - 1) / 5)
      local x = 36 + column * 164
      local y = 446 + row * 40
      ButtonControl(layout, "PresetRecall " .. index, "Operation~Recall Preset " .. index, "PRESET " .. index, x, y, 146, 30, false, C.Accent)
    end

  elseif page == "Layers" then
    Group(graphics, "Layer routing", 16, 68, 868, 212)
    Label(graphics, "Layer", 44, 112, 110, 28, "Right")
    ComboControl(layout, "Layer", "Layers~Layer", 166, 112, 280, 28)
    Label(graphics, "Input", 464, 112, 90, 28, "Right")
    ComboControl(layout, "Input", "Layers~Input", 566, 112, 292, 28)
    ButtonControl(layout, "ApplyInput", "Layers~Apply Input", "ROUTE INPUT TO LAYER", 166, 176, 692, 40, false, C.Accent)
    Label(graphics, "Available choices are filtered automatically after model detection.", 166, 232, 692, 20, "Center", C.Muted)

    Group(graphics, "Automatic model profile", 16, 298, 868, 242)
    Label(graphics, "MODEL", 46, 334, 132, 22, "Left", C.Muted)
    Label(graphics, "MODE ID", 198, 334, 100, 22, "Left", C.Muted)
    Label(graphics, "LAYERS", 318, 334, 80, 22, "Left", C.Muted)
    Label(graphics, "AVAILABLE INPUTS", 418, 334, 422, 22, "Left", C.Muted)
    for index, model in ipairs(NovaStarProfiles.ModelOrder) do
      local profile = NovaStarProfiles.ByModel[model]
      local y = 370 + (index - 1) * 48
      Label(graphics, profile.model, 46, y, 132, 26, "Left", C.Text)
      Label(graphics, profile.modeLabel, 198, y, 100, 26, "Left", C.Text)
      Label(graphics, tostring(profile.layerCount), 318, y, 80, 26, "Left", C.Text)
      Label(graphics, table.concat(NovaStarProfiles.GetInputChoices(profile), ", "), 418, y, 422, 26, "Left", C.Text)
    end

  elseif page == "Inputs" then
    Group(graphics, "Physical input signal feedback", 16, 68, 868, 472)
    Label(graphics, "INPUT", 38, 98, 168, 22, "Left", C.Muted)
    Label(graphics, "SIGNAL", 222, 98, 72, 22, "Center", C.Muted)
    Label(graphics, "RESOLUTION", 314, 98, 204, 22, "Left", C.Muted)
    Label(graphics, "FRAME RATE", 538, 98, 132, 22, "Left", C.Muted)
    Label(graphics, "SCAN", 690, 98, 166, 22, "Left", C.Muted)
    for index = 1, 8 do
      local y = 128 + (index - 1) * 49
      TextControl(layout, "InputName " .. index, "Inputs~" .. index .. " Name", 38, y, 168, 28, true)
      LedControl(layout, "InputSignalPresent " .. index, "Inputs~" .. index .. " Signal Present", 248, y + 5, 18)
      TextControl(layout, "InputResolution " .. index, "Inputs~" .. index .. " Resolution", 314, y, 204, 28, true)
      TextControl(layout, "InputFrameRate " .. index, "Inputs~" .. index .. " Frame Rate", 538, y, 132, 28, true)
      TextControl(layout, "InputScanType " .. index, "Inputs~" .. index .. " Scan Type", 690, y, 166, 28, true)
    end

  elseif page == "Diagnostics" then
    Group(graphics, "Transport", 16, 68, 868, 110)
    Label(graphics, "ACK ms", 32, 105, 72, 24, "Right")
    NumberControl(layout, "AckLatencyMs", "Diagnostics~ACK Latency ms", 114, 105, 72, 24, true)
    Label(graphics, "Queue", 198, 105, 64, 24, "Right")
    NumberControl(layout, "QueueDepth", "Diagnostics~Queue Depth", 272, 105, 64, 24, true)
    Label(graphics, "TX", 350, 105, 44, 24, "Right")
    NumberControl(layout, "TxCount", "Diagnostics~TX Count", 404, 105, 82, 24, true)
    Label(graphics, "RX", 500, 105, 44, 24, "Right")
    NumberControl(layout, "RxCount", "Diagnostics~RX Count", 554, 105, 82, 24, true)
    Label(graphics, "Timeout", 646, 105, 68, 24, "Right")
    NumberControl(layout, "TimeoutCount", "Diagnostics~Timeout Count", 724, 105, 60, 24, true)
    Label(graphics, "Checksum", 790, 90, 80, 18, "Center")
    NumberControl(layout, "ChecksumErrorCount", "Diagnostics~Checksum Errors", 806, 112, 64, 24, true)
    Label(graphics, "Checksum denotes the NovaStar additive checksum error counter.", 32, 143, 838, 18, "Right", C.Muted)

    Group(graphics, "Last confirmed operation", 16, 196, 868, 92)
    Label(graphics, "Command", 34, 232, 92, 26, "Right")
    TextControl(layout, "LastCommand", "Diagnostics~Last Command", 136, 232, 722, 26, true)

    Group(graphics, "Wire data (hex)", 16, 306, 868, 136)
    Label(graphics, "Last TX", 34, 338, 92, 26, "Right")
    TextControl(layout, "LastTX", "Diagnostics~Last TX", 136, 338, 722, 26, true)
    Label(graphics, "Last RX", 34, 386, 92, 26, "Right")
    TextControl(layout, "LastRX", "Diagnostics~Last RX", 136, 386, 722, 26, true)

    Group(graphics, "Last error", 16, 460, 868, 80)
    TextControl(layout, "LastError", "Diagnostics~Last Error", 34, 492, 824, 28, true)

  elseif page == "Shortcuts" then
    Group(graphics, "Configurable shortcuts", 16, 68, 868, 266)
    for index = 1, 12 do
      local column = (index - 1) % 4
      local row = math.floor((index - 1) / 4)
      local x = 36 + column * 207
      local y = 94 + row * 72
      ButtonControl(layout, "Shortcut " .. index, "Shortcuts~Shortcut " .. index,
        "EMPTY " .. index, x, y, 194, 58, false, C.PanelLight)
      layout["Shortcut " .. index].WordWrap = true
      layout["Shortcut " .. index].FontSize = 11
    end
    Label(graphics,
      "Edit Mode: press a tile to select it. Outside Edit Mode, pressing a tile runs the shortcut.",
      36, 308, 828, 18, "Center", C.Muted)

    Group(graphics, "Shortcut editor", 16, 350, 868, 190)
    Label(graphics, "EDIT", 36, 366, 130, 16, "Left", C.Muted)
    Label(graphics, "SLOT", 180, 366, 60, 16, "Left", C.Muted)
    Label(graphics, "ACTION", 254, 366, 250, 16, "Left", C.Muted)
    Label(graphics, "CUSTOM LABEL", 518, 366, 340, 16, "Left", C.Muted)
    ButtonControl(layout, "ShortcutEditMode", "Shortcuts~Edit Mode", "EDIT MODE", 36, 383, 130, 26, true, C.Warning)
    NumberControl(layout, "ShortcutSelectedSlot", "Shortcuts~Selected Slot", 180, 383, 60, 26, false)
    ComboControl(layout, "ShortcutAction", "Shortcuts~Action", 254, 383, 250, 26)
    TextControl(layout, "ShortcutLabel", "Shortcuts~Custom Label", 518, 383, 340, 26, false)

    Label(graphics, "LAYER", 36, 416, 120, 16, "Left", C.Muted)
    Label(graphics, "INPUT", 168, 416, 180, 16, "Left", C.Muted)
    Label(graphics, "PATTERN", 360, 416, 180, 16, "Left", C.Muted)
    Label(graphics, "PRESET", 552, 416, 72, 16, "Left", C.Muted)
    Label(graphics, "BRIGHTNESS %", 636, 416, 100, 16, "Left", C.Muted)
    ComboControl(layout, "ShortcutLayer", "Shortcuts~Layer", 36, 433, 120, 26)
    ComboControl(layout, "ShortcutInput", "Shortcuts~Input", 168, 433, 180, 26)
    ComboControl(layout, "ShortcutPattern", "Shortcuts~Pattern", 360, 433, 180, 26)
    NumberControl(layout, "ShortcutPreset", "Shortcuts~Preset", 552, 433, 72, 26, false)
    NumberControl(layout, "ShortcutBrightness", "Shortcuts~Brightness", 636, 433, 100, 26, false)

    ButtonControl(layout, "ShortcutApply", "Shortcuts~Apply Configuration", "APPLY", 36, 476, 130, 28, false, C.Accent)
    ButtonControl(layout, "ShortcutClear", "Shortcuts~Clear Configuration", "CLEAR", 178, 476, 130, 28, false, C.Danger)
    TextControl(layout, "ShortcutEditorStatus", "Shortcuts~Editor Status", 330, 476, 528, 28, true)
    Label(graphics, "After configuring the Core, wait at least 30 seconds before powering it down.",
      330, 510, 528, 18, "Left", C.Warning)

  elseif page == "Help" then
    Group(graphics, "Quick start", 16, 68, 422, 205)
    HelpParagraph(graphics,
      "1. Enter the processor IP address on the Setup page.\n" ..
      "2. Enable CONNECT and wait for model detection. CONNECTED means the socket is open, the handshake is valid, and the model is known.\n" ..
      "3. Use Operation for brightness, display mode, patterns, and presets.\n" ..
      "4. Use Layers to select the input for each layer.\n\n" ..
      "Models: VX400, VX600, and VX1000 (non-Pro). Fixed TCP port: 5200.",
      36, 96, 382, 156, C.Text)

    Group(graphics, "Pages and commands", 452, 68, 432, 205)
    HelpParagraph(graphics,
      "Setup - connection and identification.\n" ..
      "Operation - brightness, Normal, Freeze, Blackout, patterns, and recall.\n" ..
      "Layers - model-aware input routing.\n" ..
      "Inputs - live signal, resolution, and frame-rate feedback.\n" ..
      "Diagnostics - ACK, queue, TX/RX, and errors.\n" ..
      "Shortcuts - configurable action panel.",
      472, 96, 392, 156, C.Text)

    Group(graphics, "Shortcuts", 16, 290, 422, 250)
    HelpParagraph(graphics,
      "Enable EDIT MODE, press one of the 12 tiles, choose the action and its parameters, then press APPLY. CLEAR empties the slot. Outside Edit Mode, the tile runs the action.\n\n" ..
      "Colors: green = Normal; yellow = Freeze/confirmation; red = Blackout/Save; blue = presets; teal = input/layer; gray = Empty. Incompatible shortcuts are disabled and never remapped.\n\n" ..
      "SAVE PRESET: the first press arms the slot for 8 seconds; only a second press on the same tile saves it. Edit Mode, disconnection, or timeout cancels confirmation.\n\n" ..
      "LAYER ON/OFF/TOGGLE is available only after a valid read of the layer's 48-byte block. A failed capability probe blocks the write.",
      36, 318, 382, 202, C.Text)

    Group(graphics, "Safety, diagnostics, and credits", 452, 290, 432, 250)
    HelpParagraph(graphics,
      "The NovaStar protocol has no authentication or TLS. Use a controlled AV network/VLAN. VX Pro and TCP port 15200 are unsupported.\n\n" ..
      "No writes are sent at startup. Commands unlock after a known-model handshake. Mosaic: Main only, all PIPs off. Bypass: Main only; use Video Controller for PIPs.\n\n" ..
      "Troubleshooting: check IP/VLAN/port, close V-Can, and review LastError, LastTX/LastRX, timeouts, and checksum.\n\n" ..
      "Plugin " .. tostring(PluginInfo.Version) .. "  |  Q-SYS 10.2+\n" ..
      "Developers: Aron Scolaro and Jota Soares\n" ..
      "With support from Nova_XD Technology Experience and AVXP Experience.",
      472, 318, 392, 202, C.Text)
  end

  return layout, graphics
end
