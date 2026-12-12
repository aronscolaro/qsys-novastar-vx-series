# Q-SYS example design

Create the design in Q-SYS Designer 10.2 after installing the
`dist/NovaStar VX Series.qplug` artifact:

1. Create an empty design compatible with the target Core.
2. Add `Video > NovaStar > VX Series` to the schematic.
3. Open the component's **Setup** page.
4. Enter the processor IPv4 address in `IPAddress`.
5. Save the design as `examples/NovaStar_VX1000_Lab.qsys` before enabling `Connect`.
6. In Emulate Mode, enable `Connect`, confirm `VX1000` / `0C62`, and verify the input feedback.
7. Open **Shortcuts**, enable `Edit Mode`, and configure several tiles using the simulator; touching a tile in Edit Mode must only select it.
8. Press `Apply`, leave Edit Mode, and validate the `Shortcut[1..12]` pins.
9. Wait at least 30 seconds before closing or shutting down the Core, reopen the design, and confirm that the shortcuts persisted.
10. Open **Help** and confirm that all content remains within the canvas.

Use the simulator to exercise `Save Preset` and Layer On/Off/Toggle. Save requires two presses on the same tile within 8 seconds. Layer commands become available only when the capability probe returns a valid 48-byte block; this read has been confirmed on physical hardware only for the VX1000.

Mosaic is allowed only on the Main layer of the VX600/VX1000 and must remain blocked if a PIP is active or layer state is unknown. In Bypass mode, only Main works; set the VX to `Video Controller` before testing PIPs.

Do not run write tests against the physical VX1000 while creating the example. The new version 1.1.0 commands have not yet been write-validated on hardware; Save Preset and Layer On/Off require a controlled maintenance window and a slot previously declared safe.

The `.qsys` file is not generated or modified outside Designer. This prevents creating an invalid binary design or overwriting the legacy VX600 design.
