-- Developed by Aron Scolaro
-- SPDX-License-Identifier: GPL-3.0-only
-- NovaStar VX Series controller for Q-SYS Designer/Core 10.2+

PluginInfo = {
  Name = "Video~NovaStar~VX Series",
  Version = "1.1.2",
  BuildVersion = "1.1.2.0",
  Id = "eaeb202d-477f-42f6-b0d5-afd856adca1a",
  Author = "Aron Scolaro and Jota Soares",
  Support = "Nova_XD Technology Experience and AVXP Experience",
  Description = "Controls NovaStar VX400, VX600 and VX1000 processors over TCP port 5200. Developed by Aron Scolaro and Jota Soares. With support from Nova_XD Technology Experience and AVXP Experience.",
  Manufacturer = "NovaStar",
  Model = "VX400 / VX600 / VX1000",
  -- Q-SYS 10.2 exposes the Reflect type table at design time.  Keep the
  -- numeric fallback so the source can still be linted by a plain Lua VM.
  Type = Reflect and Reflect.Types and Reflect.Types.Control or 0,
  IsManaged = false,
  ExcludeLicense = true
}

NovaStarColors = {
  Background = { 27, 30, 32 },
  Panel = { 43, 47, 49 },
  PanelLight = { 61, 66, 69 },
  Text = { 244, 245, 242 },
  Muted = { 178, 184, 181 },
  Accent = { 0, 155, 137 },
  AccentDark = { 0, 111, 99 },
  Green = { 48, 201, 105 },
  Warning = { 238, 166, 47 },
  Danger = { 201, 57, 63 },
  Input = { 34, 38, 40 },
  InputBorder = { 92, 101, 105 },
  White = { 255, 255, 255 }
}

function GetColor(props)
  return NovaStarColors.Accent
end

function GetPrettyName(props)
  return "NovaStar VX Series " .. PluginInfo.Version
end
