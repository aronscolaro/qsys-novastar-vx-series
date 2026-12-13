# NovaStar VX Series for Q-SYS

![Version 1.1.2](docs/badges/version.svg) ![Q-SYS Designer 10.5.1 F6](docs/badges/designer.svg) [![License GPLv3](docs/badges/license.svg)](LICENSE)

Control one NovaStar **VX400, VX600 or VX1000** per instance. The plugin reads the model over TCP and selects its profile automatically. VX Pro models use a different protocol.

[![Download Q-SYS ZIP](docs/badges/download.svg)](https://github.com/aronscolaro/qsys-novastar-vx-series/raw/refs/heads/main/downloads/qsys-novastar-vx-series.zip)　[SHA-256](downloads/SHA256SUMS.txt)　·　**Developed by Aron Scolaro**　·　[aronscolaro.com](https://aronscolaro.com)

![VX1000 identified as 0C62 by the local TCP simulator](docs/images/novastar-vx-02-online.png)

The local TCP simulator at 127.0.0.1 reports a VX1000. The green online indicator shows a simulated connection.

Enter the processor address and press **Connect**. Check the detected model before operating layers or presets. Local VX600 and VX1000 sessions each completed 17 requests and 17 responses.

Extract the ZIP and install **Plugins/NovaStar_VX_Series.qplugx**. Keep one installed copy per plugin ID.

> This project is not compatible with the VX Pro product line. Do not point the plugin at TCP port 15200 on a VX Pro device.

## Panels and properties

Captured in Q-SYS Designer 10.5.1 on Windows in local emulation (F6).

<details>
<summary>Setup before connecting</summary>

![VX Setup before detection with model unknown and writes locked](docs/images/novastar-vx-01-setup.png)

</details>

<details>
<summary>Diagnostic properties</summary>

![VX debug output properties](docs/images/novastar-vx-properties.png)

</details>

## Validation status

| Device | Status |
| --- | --- |
| VX1000 (`ModeID 0C 62`) | Identification and reading of the 48-byte layer block confirmed; version 1.1.0 write commands have not yet been tested on hardware |
| VX600 (`ModeID 0E 62`) | Protocol- and simulator-validated; layer On/Off support depends on the capability probe |
| VX400 (`ModeID 11 62`) | Protocol- and simulator-validated; layer On/Off support depends on the capability probe |

The VX1000 identification query and layer capability read were validated without changing its output. No version 1.1.0 write operation—including Save Preset or Layer On/Off—has been executed on the physical device. Any validation that changes the output must take place during a controlled maintenance window, after recording the current configuration and preparing a recovery path.

## Features

- Binary connection over `TCP/5200`, handshake, and automatic model detection.
- Brightness from 0 to 100%, with 250 ms debounce and ACK confirmation.
- Normal, Freeze, and Blackout/FTB modes.
- Test pattern selection, recall, and protected saving of presets 1 through 10.
- Input selection per layer, limited to the options documented for the detected model.
- Twelve configurable shortcuts on a Stream Deck-style page, with public pins.
- Layer On, Off, and Toggle through read-modify-write when the device exposes the complete 48-byte block.
- Periodic polling of input signal presence and format.
- Strictly serial queue, 2-second timeout, and reconnection after 5 seconds.
- Traffic, ACK, queue, timeout, and checksum diagnostics.
- Built-in **Help** page in English.
- No write command is sent when the plugin starts.

`Connected` becomes active only when the socket is open, the handshake is valid, and the `ModeID` belongs to a supported model. An open TCP socket alone does not mean the device is ready to receive commands.

## Model compatibility

| Model | ModeID | Layers | Available inputs |
| --- | --- | ---: | --- |
| VX400 | `11 62` | 2 | HDMI1, HDMI2, DVI, SDI |
| VX600 | `0E 62` | 3 | HDMI1, HDMI2, DVI, SDI, OPT1, OPT2; Mosaic on Main only |
| VX1000 | `0C 62` | 3 | HDMI1, HDMI2, DVI1, DVI2, SDI, OPT1, OPT2; Mosaic on Main only |

Unavailable options are removed or disabled after model detection. The VX400 strictly follows its own protocol; OPT/Mosaic codes from the larger models are not reused for it. The layer capability probe is experimental: the 48-byte read has been confirmed only on a physical VX1000. If the device does not respond correctly to the probe, Layer On/Off/Toggle shortcuts remain disabled and no layer write is sent.

## Requirements

- Q-SYS Designer and Core OS 10.2 or later.
- Node.js 18 or later and npm, for builds and tests only.
- Windows PowerShell 5.1 or PowerShell 7 for the installer.
- IP routing between the Core/emulation environment and the VX, with access to TCP port 5200.

The protocol has no authentication or TLS. Keep the processor on a controlled AV VLAN/network and do not expose port 5200 to the Internet.

## Build, test, and installation

From the repository root:

```powershell
npm install
npm run check
```

`npm run check` runs the automated tests, builds the `.qplug`, and verifies the artifact. The same steps remain available separately as `npm test`, `npm run build`, and `npm run verify`.

The build recursively expands the following directives, resolved relative to the file that contains them:

```lua
--[[ #include "info.lua" ]]
```

Missing, circular, or out-of-`src/` includes stop the build. The deterministic result is written to:

```text
dist/NovaStar VX Series.qplug
```

To create the encrypted distribution package, run:

```powershell
npm run build:qplugx
```

This command first runs the complete project checks, then uses the official Q-SYS Plugin Encryption Tool to produce:

```text
dist/NovaStar VX Series.qplugx
```

The encryption tool is pinned to a reviewed upstream commit and its executable is verified against the expected SHA-256 hash before use. The generated `.qplugx` protects the Lua source from inspection and editing. Keep the source tree and `.qplug` for development, and distribute the `.qplugx` to production systems. Install either the `.qplug` or the `.qplugx` for this plugin GUID—never both in the same Q-SYS plugin folder.

`npm run verify` confirms that the artifact exactly matches the expanded sources, contains no unresolved includes, uses deterministic line endings, and has valid Lua syntax. It also validates the version/GUID, all seven pages, every public pin name/count/direction, the empty default IP address, and port 5200; it displays the SHA-256 hash when complete.

To build, test, verify, and install in one step:

```powershell
npm run install:qsys
```

The default destination is `Documents\QSC\Q-Sys Designer\Plugins`. To use another folder:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools/install.ps1 `
  -PluginDirectory "D:\Q-SYS\Plugins"
```

The installer compares SHA-256 hashes before and after copying. It installs only `NovaStar VX Series.qplug` and explicitly preserves the `NovaStar_VX600.qplug` prototype. Restart Q-SYS Designer after installation.

## Using the plugin in Q-SYS Designer

1. Extract the .qplugx from the Plugins folder in the package above, copy it to the Q-SYS Designer plugins folder, and restart Designer.
2. Find **NovaStar VX Series** in the plugin inventory and add it to the design.
3. On the **Setup** page, enter the processor's IP address. The port is fixed at 5200.
4. Enable **Connect** and wait for `Connected = true`, the model in **DetectedModel**, and the expected `ModeID`.
5. Confirm the feedback on the **Inputs** page before enabling operational automation.
6. Review **Help** and configure the required tiles on **Shortcuts**.
7. Connect the required pins to the rest of the design.

The distributed plugin does not contain a default IP address. Enter the IPv4 address of the processor before connecting.

## Controls

### Setup

| Control | Function |
| --- | --- |
| `IPAddress` | Processor IPv4 address/hostname |
| `Connect` | Enables connection and automatic reconnection |
| `Connected` | Complete handshake with a supported model |
| `DetectedModel` | VX400, VX600, VX1000, or incompatible state |
| `ModeID` | Identifier returned by the device |
| `Refresh` | Refreshes inputs when the model has already been identified; otherwise requests identification |
| `LastSeen` | Time of the most recent valid frame |
| `Status` | Summary state of the instance |

### Operation

| Control | Function |
| --- | --- |
| `Brightness` | Commanded brightness from 0 to 100% |
| `Normal`, `Freeze`, `Blackout` | Momentary mode selection; Blackout means FTB, not power-off |
| `TestPattern` / `ApplyTestPattern` | Test pattern selection and application |
| `PresetRecall[1]` … `PresetRecall[10]` | Momentary recall of the corresponding preset |

### Layers and Inputs

`Layer` selects the layer, `Input` offers only the inputs valid for the detected profile, and `ApplyInput` sends the selection. The **Inputs** page exposes eight positions for each `InputName`, `InputSignalPresent`, `InputResolution`, `InputFrameRate`, and `InputScanType` pin; positions that do not apply to the model are identified with `-` and kept without signal.

Mosaic can be applied only to the Main layer on the VX600/VX1000. The plugin blocks Main→Mosaic while any PIP is enabled and blocks enabling a PIP while Main uses Mosaic; if layer state is unknown, Mosaic remains unavailable. The plugin never turns off another layer or changes its input automatically. In Bypass mode, only Main works; because Working Mode is not queried, set the processor to `Video Controller` before operating PIPs.

### Shortcuts

The **Shortcuts** page contains 12 momentary tiles arranged in a 4×3 grid. Each `Shortcut[1]` … `Shortcut[12]` is also a public input pin. Pressing and releasing generates at most one execution: releasing the control does not repeat the command.

Enable `Edit Mode`, press the tile to edit, select an action, and fill in only the applicable parameters. `Apply` saves the configuration and `Clear` returns the slot to `Empty`. In Edit Mode, touching a tile only selects it; no action is sent to the VX. Outside Edit Mode, the tile executes its configured action. A custom name may contain up to 24 characters; an empty name uses the automatic label.

Action catalog:

- `Empty`
- `Route Input`
- `Layer On`, `Layer Off`, and `Layer Toggle`
- `Load Preset` and `Save Preset`
- `Normal`, `Freeze`, and `Blackout`
- `Test Pattern`
- `Set Brightness`
- `Refresh Status`

Tiles use colors by category. Configurations that are incompatible with the detected model or state are disabled and the editor displays the reason; the plugin never silently remaps inputs or layers. Layer On/Off/Toggle requires a valid, immediately preceding read of the complete layer block. The plugin copies all 48 bytes, changes only the `Switch` field, and then sends the write; an invalid, missing, or expired read blocks the operation.

`Save Preset` requires double confirmation: the first press arms only that slot for 8 seconds and changes its label; the second press on the same tile saves it. Confirmation is canceled by timeout, disconnection, entering Edit Mode, or selecting another tile. Saving overwrites the selected slot with the complete layer state, including input, geometry, priority, crop, and opacity, and is never retried automatically.

Shortcut configurations are persistent design controls (`ShortcutConfigVersion=1`). After pressing `Apply`, wait at least 30 seconds before shutting down or restarting the Core to ensure the persistence documented by Q-SYS.

### Help

The **Help** page is static, written in English, and summarizes connection setup, pages, shortcut editing, colors, Save Preset confirmation, layer/Mosaic/Bypass limitations, diagnostics, and TCP port 5200 security. It creates no pins and performs no communication with the processor.

### Diagnostics

The page exposes `LastCommand`, `LastTX`, `LastRX`, `LastError`, `AckLatencyMs`, `QueueDepth`, `TxCount`, `RxCount`, `TimeoutCount`, and `ChecksumErrorCount`. Use this information before capturing external traffic or restarting the processor.

Momentary buttons act only on the press edge. Releasing a button does not repeat the command. `Brightness`, `Layer`, `Input`, and `TestPattern` are command setpoints/selectors, not authoritative panel feedback. `LastCommand` is updated only after the ACK and records the latest confirmed command. Signal presence and format, on the other hand, are feedback values queried from the device.

## Simulator

The TCP simulator in `simulator/` lets you exercise VX400, VX600, and VX1000 behavior without hardware. See the tool help for the current options:

```powershell
node simulator/novastar_simulator.js --help
```

Use the simulator to validate ACKs, fragmented/grouped frames, delays, invalid checksums, connection drops, and unknown models. The simulator maintains layer and preset state, can accept or reject the capability probe, and verifies that a layer write changed only `Switch`. Its log also confirms that no more than one request is ever in flight.

## VX1000 hardware

A read-only smoke test is available for the VX Series. It opens `TCP/5200` and queries documented states only; it does not send brightness, mode, preset, test pattern, input selection, or layer commands:

```powershell
npm run test:hardware:readonly -- --host 192.0.2.123 --port 5200
```

Replace the example address with the processor IPv4 address using `--host`. This test depends on access to the AV network and is intentionally separate from `npm test`/`npm run check`, so it is never run automatically during build, verification, or installation. Version 1.1.0 automated tests use the protocol and simulator; there is no automated test that writes to the physical VX.

Before a future manual write validation:

- Reserve a maintenance window during which an output change is acceptable.
- Record the firmware, brightness, mode, input for each layer, and operating configuration.
- Close V-Can and separately verify whether the firmware accepts more than one TCP client.
- Ensure local access to the front panel/V-Can for recovery.
- Identify safe presets before any recall operation.

Recommended sequence:

1. Connect and confirm `VX1000` / `0C 62`.
2. Observe identification and input polling without executing any writes.
3. Keep the session active for 30 minutes and review timeout/checksum counters.
4. Change brightness within a small range and restore the recorded value.
5. Test Normal, Freeze, and Blackout, immediately restoring Normal.
6. Change only one prepared layer and restore its input.
7. Test recall and Save Preset only with a slot previously declared safe, confirming that the double press is required.
8. Test Layer On/Off only after confirming the capability probe, then restore the original state.
9. Restore every recorded value and visually confirm the output.

This sequence is a future test procedure and has not yet been performed for the new version 1.1.0 commands. Never use this project for factory reset, preset deletion, main/backup switching, resolution changes, geometry, or opacity. The plugin preserves these fields during layer read-modify-write but does not expose them as operator commands.

## Version history

- **1.1.2** adds development and license credits to all seven pages.
- **1.1.1:** converts all plugin UI and documentation text to English; adds developer, contact, and support credits; adds verified encrypted `.qplugx` packaging.
- **1.1.0:** adds Shortcuts, Help, Save Preset with double confirmation, and Layer On/Off/Toggle gated by the capability probe; preserves the existing controls and GUID.
- **1.0.0:** first operational release with handshake, brightness, modes, test pattern, preset recall, input selection, polling, and diagnostics. Preset save/delete and layer state control were deliberately outside this release.

## Development

```text
src/plugin.lua        modular plugin entry point
src/*.lua             metadata, design, profiles, protocol, and runtime
tests/run.js          Lua tests executed with Fengari
simulator/            simulated TCP processor
tools/build.js        deterministic include expansion
tools/build-qplugx.ps1  verified encrypted distribution build
tools/verify.js       consistency, syntax, and SHA-256 verification
tools/hardware-readonly.js  physical-device smoke test without write commands
tools/install.ps1     safe installation into Q-SYS Designer
dist/                 final artifact
```

The build adds begin/end comments around each include to simplify diagnostics in the final file. Always edit `src/`; manual changes in `dist/` are rejected by `npm run verify`.

## Credits

- **Developers:** Aron Scolaro and Jota Soares
- **Supported by:** Nova_XD Technology Experience and AVXP Experience

## References and distribution

- [Q-SYS: TcpSocket example](https://help.qsys.com/DeveloperHelp/Content/Code_Examples/TCPSocket_Example.htm)
- [Q-SYS: basic plugin framework](https://help.qsys.com/DeveloperHelp/Content/Code_Examples/Basic_Plugin_Framework.htm)
- [Q-SYS: dynamic control metadata](https://help.qsys.com/Content/Control_Scripting/Using_Lua_in_Q-Sys/Control_Aspects_Metadata.htm)
- [Q-SYS: control persistence](https://help.qsys.com/Content/Q-SYS_Designer/002_Getting_Started.htm)
- [Q-SYS: Plugin Encryption Tool](https://help.qsys.com/DeveloperHelp/Content/Development_Tools/Plugin_Encryption_Tool.htm)
- [Official NovaStar VX comparison](https://www.novastar.tech/product/detail.html?catid=3&id=35)
- [NovaStar: VX1000 user manual](https://oss.novastar.tech/uploads/2024/07/VX1000-All-in-One-Controller-User-Manual-V1.4.0.pdf)
- [Independent implementation in Bitfocus Companion](https://github.com/bitfocus/companion-module-novastar-controller)

NovaStar protocol PDFs are not redistributed in this repository. Consult NovaStar for the current protocol documentation.

## License

This project is licensed under the [GNU General Public License v3.0 only](LICENSE). See [NOTICE](NOTICE) for development attribution. When redistributing a version, preserve the notices and provide its corresponding source under GPLv3.
