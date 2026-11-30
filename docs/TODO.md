# To do

The larger pieces have their own plans:

- [G502-plan.md](G502-plan.md): what each G502 still lacks (button names, the G-shift layer, the G502 X PLUS's lighting, format 10, macros).
- [G815-plan.md](G815-plan.md): the G815's onboard profiles, following M1 to M3, G1 to G5 bindings and macros (most of it for the G915 too).
- [readability-plan.md](readability-plan.md): the code's readability.

## G Pro Wireless settings

G HUB has these for the G Pro Wireless (4079, firmware 15.2.26) and G-Lite doesn't yet. Which HID++ feature holds each is still to find: the report's features first ([reports/gprowireless-4079.txt](reports/gprowireless-4079.txt)), then libratbag, Solaar and OMM.

- DPI lighting: Always on (a checkbox).
- Device startup effect: Enable (a checkbox). Done for any device that advertises it in 0x8070 or 0x8071 ([startup-effect.md](startup-effect.md)); the G Pro Wireless's report shows whether it does.
- Low battery mode: Auto (on or off), then Breathing red, Breathing red (primary only), Fixed red or Off.

G HUB's screen also shows Button layout (which side buttons are fitted, four pictures) and "Restore all profile slots to default".
