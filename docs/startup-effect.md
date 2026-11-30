# The startup effect

The animation a device plays when it powers on: G HUB's "Device startup effect". It's kept in the device apart from its onboard profiles, so turning it off holds at every boot, with no G-Lite or G HUB running. Onboard Memory Manager doesn't touch it: it only writes profiles.

## Why it came up

A G203 owner (in a Logitech support thread) set an onboard profile with every light off in OMM. The mouse kept it through replugs, but at every PC boot it cycled through bright colours, cutting out every few seconds, until a few seconds after the Windows login, when G HUB took over. Two settings below match that: the startup effect, which plays on each power-on (the BIOS and Windows reset the USB ports several times while booting), and "demo at startup", which Logitech describes as a demo that plays at start-up and stops as soon as an effect is set. Neither has been read on that mouse yet: its report will say which it advertises and how they're set. G-Lite offers both.

## Protocol

From Logitech's 0x8070 and 0x8071 descriptions, as collected in [logirgb's research](https://github.com/mevdschee/logirgb/tree/4282d82e00ffb5bd79f96088500a930ca32bc05f/research) (MIT): `8070-color-led-effects.md` and `8071-rgb-effects.md`.

fn 0 lists the NV settings a device has, as bits: 0x8070 in bytes 1–2 of its reply, 0x8071 in bytes 3–4 of the reply to `FF FF 00`.

| Bit | Setting |
|---|---|
| 0x0001 | Startup effect ("when off, the effect does not play on power reset") |
| 0x0002 | Demo (point-of-purchase firmware) |
| 0x0004 | Demo at startup: plays on start-up, stops as soon as an effect is set |
| 0x0008 | Events display, like the DPI shown for a few seconds (0x8071) |
| 0x0010 | Active dimming (0x8071) |
| 0x0020 | Ramp down to off (0x8071) |
| 0x0040 | Shutdown effect (0x8071) |

A setting's state is 1 on, 2 off, 0 unchanged (on).

- **0x8070:** fn 4 `<setting BE16>` reads it, `<setting> <state> <param1> <param2>`; fn 5 `<setting> <state>` sets it. Tried on a G413: fn 4 `00 01` read `00 01 01`, fn 5 `00 01 02` turned it off and fn 4 then read `00 01 02` ([G413.md](G413.md)).
- **0x8071:** fn 3 `00 <setting>` reads it, `00 <setting> <state> <param1..6>`; fn 3 `01 <setting> <state> <param1..6>` sets it. For the startup and shutdown effects the six parameters are two colours. Solaar writes the same (`_RgbBootEffectSetting`), for models on an allowlist since the write is persistent; a G515 LIGHTSPEED TKL honours both colours, a G502 X PLUS only the state. G-Lite sends back the colours it read. The G815 and G915 don't advertise it (fn 0 `FF 00 02 00 02 00 04`: only demo), and their fn 3 answers error 02.

See [G203.md](G203.md) for the mouse itself. The G203 LIGHTSYNC (C092) has its lights on 0x8071 ([lghub-linux](https://github.com/Airp2008/lghub-linux), MIT, tested on one); the first G203 (C084, Prodigy) on 0x8070. [smasty/g203-led](https://github.com/smasty/g203-led) (MIT, both models) sends the startup effect the same way on each: the Prodigy's "intro" is 0x8070 fn 5 `00 01 01|02` (feature index 0x0E there), the LIGHTSYNC's 0x8071 fn 3 `01 00 01 01|02` (also index 0x0E). Its other LIGHTSYNC commands: software control with 0x8071 fn 5 `01 03 05`, then fn 1 `00 <effect index> <colour> …` with byte 12 `01` (01 solid, 02 cycle, 03 wave, 04 breathe, 06 blend), and the strip's three LEDs left to right with 0x8081 fn 1 `01 RGB 02 RGB 03 RGB` then fn 7 (index 0x12); it notes the LIGHTSYNC's lighting doesn't persist that way. pinkwerks/g203led (PowerShell, no licence) builds the same bytes; carlos-menezes/libg203lightsync has no licence.

## What G-Lite does

`StartupEffect` (`app/StartupEffect.cs`) reads and sets two of these: the startup effect (0x0001) and the demo at startup (0x0004), on 0x8071 when the device advertises either there, else on 0x8070 (not one flagged hidden and internal, like the PRO X SUPERLIGHT's status light). The mouse screen has a Startup effect row and a Demo at startup row in Lighting, and the zones screen (the G560 and the 0x8070 keyboards) the same in Saving, each shown when the device advertises it. Logitech marks the demo at startup unused, so a device may refuse it: the status line then says so. Switching it writes to the device at once; it isn't part of Save to mouse, presets or what G-Lite sends again on load.

The demo has both G203s (`FakeMouse.G203`, `G203Lightsync`), each with both rows and a picture on the G305's outline with the logo and the rear strip lit (`G203Shape`, from a photo of the LIGHTSYNC); nothing else about them comes from a real one. Their profile format isn't recorded anywhere: lghub-linux, tested on a C092, reads its DPI stages as 2-byte values from byte 3, which puts the LIGHTSYNC in formats 1 to 5 (all saved by G-Lite), not which one. Solaar has no G203 dump.

The report reads every NV setting fn 0 advertises, on both features (0x8070 fn 4, 0x8071 fn 3 with `00`), and sets none.

## Next

1. The G203 owner's report: which features, which NV settings, and their states.
2. Turn the startup effect off, shut the PC down and start it: does the boot light show stop?
3. If the report shows demo at startup, turn it off too, and try again.
