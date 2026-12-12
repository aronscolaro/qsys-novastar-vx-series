local T = dofile("tests/lua/_testlib.lua")
dofile("src/profiles.lua")

local P = NovaStarProfiles
T.truthy(P, "NovaStarProfiles global must be exported")
T.eq(P.Port, 5200, "fixed TCP port")

local vx400 = P.FindByModeID("11 62")
local vx600 = P.FindByModeID({ 0x0e, 0x62 })
local vx1000 = P.FindByModeID(0x0c, 0x62)

local expectedProfiles = {
  VX400 = {
    layers = { 0x12, 0x42 },
    inputs = {
      { "HDMI1", 0x00, 0x11 },
      { "HDMI2", 0x01, 0x12 },
      { "DVI", 0x02, 0x00 },
      { "SDI", 0x03, 0x30 }
    }
  },
  VX600 = {
    layers = { 0x12, 0x42, 0x72 },
    inputs = {
      { "HDMI1", 0x00, 0x11 },
      { "HDMI2", 0x01, 0x12 },
      { "DVI", 0x02, 0x00 },
      { "SDI", 0x03, 0x30 },
      { "OPT1", 0x04, 0xe9 },
      { "OPT2", 0x05, 0xea },
      { "MOSAIC", 0x06, 0xe0 }
    }
  },
  VX1000 = {
    layers = { 0x12, 0x42, 0x72 },
    inputs = {
      { "HDMI1", 0x00, 0x61 },
      { "HDMI2", 0x01, 0x62 },
      { "DVI1", 0x02, 0x69 },
      { "DVI2", 0x03, 0x6a },
      { "SDI", 0x04, 0x30 },
      { "OPT1", 0x05, 0xe9 },
      { "OPT2", 0x06, 0xea },
      { "MOSAIC", 0x07, 0xe0 }
    }
  }
}

for model, expected in pairs(expectedProfiles) do
  local profile = P.ByModel[model]
  T.truthy(profile, model .. " profile must exist")
  T.arrayEq(profile.layerAddresses, expected.layers, model .. " layer register map")
  T.eq(#profile.inputs, #expected.inputs, model .. " input count")
  for index, values in ipairs(expected.inputs) do
    local input = profile.inputs[index]
    T.eq(input.id, values[1], model .. " input id " .. index)
    T.eq(input.code, values[2], model .. " routing code " .. input.id)
    T.eq(input.connectorCode, values[3], model .. " feedback connector " .. input.id)
  end
end

T.eq(vx400.model, "VX400")
T.eq(vx400.layerCount, 2)
T.eq(#vx400.inputs, 4)
T.eq(P.FindInput(vx400, "DVI").code, 0x02)
T.falsy(P.FindInput(vx400, "OPT 1"), "VX400 must not inherit optical inputs")
T.falsy(P.FindInput(vx400, "Mosaic"), "VX400 must not inherit Mosaic")

T.eq(vx600.model, "VX600")
T.eq(vx600.modeID, "0E62")
T.eq(vx600.layerCount, 3)
T.eq(#vx600.inputs, 7)
T.truthy(P.FindInput(vx600, "OPT2"))
T.truthy(P.FindInput(vx600, "Mosaic"))

T.eq(vx1000.model, "VX1000")
T.eq(vx1000.modeID, "0C62")
T.eq(vx1000.layerCount, 3)
T.eq(#vx1000.inputs, 8)
T.eq(P.FindInput(vx1000, "DVI 1").connectorCode, 0x69)
T.eq(P.FindInput(vx1000, "DVI2").connectorCode, 0x6a)

T.eq(P.NormalizeModeID("0c:62"), "0C62")
T.eq(P.NormalizeModeID({ 17, 98 }), "1162")
T.falsy(P.NormalizeModeID("not-a-mode"))
T.falsy(P.FindByModeID("FFFF"), "unknown device must not get a writable profile")

T.eq(#P.GetLayerChoices(vx400), 2)
T.eq(#P.GetLayerChoices(vx1000), 3)
T.eq(#P.GetInputChoices(vx400), 4)
T.eq(#P.GetInputChoices(vx600), 7)
T.eq(#P.GetInputChoices(vx1000), 8)
T.eq(#P.GetInputChoices(vx400, 1), 4)
T.eq(#P.GetInputChoices(vx400, 2), 4)
T.eq(#P.GetInputChoices(vx400, 3), 0, "VX400 has no third layer")
T.eq(#P.GetInputChoices(vx600, 1), 7)
T.eq(#P.GetInputChoices(vx600, 2), 6)
T.eq(#P.GetInputChoices(vx600, 3), 6)
T.eq(#P.GetInputChoices(vx1000, 1), 8)
T.eq(#P.GetInputChoices(vx1000, 2), 7)
T.eq(#P.GetInputChoices(vx1000, 3), 7)
T.truthy(P.FindInput(vx600, "Mosaic", 1))
T.falsy(P.FindInput(vx600, "Mosaic", 2), "VX600 PIP1 cannot route Mosaic")
T.falsy(P.FindInput(vx1000, "Mosaic", 3), "VX1000 PIP2 cannot route Mosaic")
T.truthy(P.FindInput(vx600, "OPT 1", 2), "VX600 PIP1 supports OPT1")
T.truthy(P.FindInput(vx1000, "OPT 2", 3), "VX1000 PIP2 supports OPT2")
T.truthy(P.IsInputAllowed(vx1000, "Mosaic", 1))
T.falsy(P.IsInputAllowed(vx1000, "Mosaic", 2))
T.falsy(P.IsInputAllowed(vx400, "OPT 1", 1))
T.falsy(P.IsInputAllowed(vx600, { id = "HDMI1" }, 1), "input must belong to the profile")
T.truthy(#P.TestPatterns >= 8, "test pattern choices should be populated")
T.eq(#P.TestPatternChoices, #P.TestPatterns)
T.eq(P.FindTestPattern("black").code, 0)

T.finish("model profiles")
