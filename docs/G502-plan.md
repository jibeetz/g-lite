# G502 family plan

What each G502 still lacks, and the order to work on it. Written on 2026-11-27, after the original G502 (Proteus Core) was saved on and lit from a real one ([G502.md](G502.md)). The README's Supported devices table has each model's status.

## Where each model is

| Model | USB / wireless ID | Status | What's missing |
|---|---|---|---|
| G502 Proteus Core | C07D | Partial, tried on a real one | G-shift layer, macros |
| G502 Proteus Spectrum | C332 | Untested | Button names (only C07D, C08B, 407F and 409F get them); never seen on a real one |
| G502 HERO and HERO SE | C08B | Untested | Built from libratbag, Solaar and g502-hub's notes only |
| G502 LIGHTSPEED | 407F | Partial, tried | G-shift layer, macros |
| G502 X (wired, no lights) | C099 | Untested | Shares the G502 X LIGHTSPEED's open question below |
| G502 X LIGHTSPEED | 409F (USB C098) | Partly tried | After a save, the reload (0x8100 fn 3) answered error 02; the profile read back the same ([G502X.md](G502X.md)) |
| G502 X PLUS | 4099 | Untested | No lighting: its 8 RGB zones are 0x8071, which G-Lite only drives on keyboards. After a firmware update its profiles are format 10, which G-Lite only reads ([newer-mice.md](newer-mice.md)) |

## Steps

1. **Button names for the whole family.** The Proteus Spectrum has the HERO's slots; the G502 X and X PLUS get the names from the G502 X LIGHTSPEED's factory bindings ([reports/g502x-409f.txt](reports/g502x-409f.txt)). `Bindings.Names` picks them by USB or wireless id, as `FoundDevice.IsOriginalG502` does for C07D. Cheap.
2. **The G-shift layer.** Every G502 has a G-shift button. In formats 1 to 5 the layer is at 0x60, 4 bytes per button like the main buttons at 0x20; formats 6 to 8 have it at 0x70 (OMM's builders, [research/omm/](research/omm/README.md)). A second set of rows in the Bindings view, saved like the buttons. It can be tried on the original G502: its profile 3 has a real layer (G-shift on the sniper, key shortcuts on the other buttons, [reports/g502-c07d.txt](reports/g502-c07d.txt)).
3. **G502 X PLUS lighting through 0x8071,** reusing the keyboards' 0x8071 code (`G915Lighting`). Done for every 0x8071 mouse with the G203 LIGHTSYNC ([G203.md](G203.md)): live, one effect for all its clusters, Each LED over its 0x8081 LEDs. Untested on a G502 X PLUS, which may need host mode for it (efaraz27/g502x-control).
4. **Format 10 and the G502 X reload error.** Both need a report and a try from someone with the mouse: format 10's stages and buttons read at their offsets first, then writing.
5. **Macros.** The largest piece, the same for every mouse. The format is known ([research/more-references.md](research/more-references.md), macro format 1; [G815-plan.md](G815-plan.md) for the G815's).
