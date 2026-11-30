# VedaSentio — hardware R0
Refs #84, #8–#11, #25–#27, #75–#77, #81, #83. Design only: no flash, purchase, deploy or physical acceptance before #83 SOFTWARE READY. R0 is a printable fit prototype, not an approved product. The historical ESP32-WROOM-32 dev board and esp32dev profile do not establish PCB dimensions, port or pinout for all variants.

## Mechanical design (mm)
| Profile | Base body L × W × H | Assembled height | Application |
|---|---|---|---|
| door | 90 × 56 × 30 | 33 | remote reed contact |
| sos | 132 × 76 × 48 | 51 | panel-mounted pushbutton, provisional Ø22.5 hole |
| flood | 104 × 64 × 36 | 39 | remote low-voltage water contact, electronics above floor |
| smoke / co / gas | 122 × 70 × 38 | 41 | interface ONLY, not detector |
| aa | 110 × 90 × 32 | 35 | optional separate AA power holder, not a validated power system |

Mounting ears extend the overall width by 13 mm. Lid 3 mm, walls/floor 2.4 mm, rounded corners, recessed branding, 4 × pilot holes 2.6 mm and clearance 3.4 mm, cable tie slots, open-top cable notches. No IP/fire rating. No central gateway (see #81). No temperature or motion profile added to the current MQTT contract.

## Export / assembly
Install OpenSCAD with Liberation Sans Bold. Run from repository root:
```powershell
.\hardware\cad\export.ps1
# optional: -OpenSCAD 'C:\path\openscad.exe'
```
15 separate STL outputs under hardware/stl: seven base/lid pairs and one fit coupon. Select profile and part in enclosure.scad to edit. On Anycubic Kobra S1 import STL at mm scale; base floor down, lid outside face down, no support as initial setting; PETG 0.20 mm layer, 3–4 perimeters, 4–5 top/bottom layers, 15–20% infill, filament-specific temperature. Print coupon first (2.5/2.7/2.9/3.1 mm pilots + Ø22.5 button test); select compatible screw/pilot and measure actual switch. Use four suitable M3 plastic-thread screws or change pilot for selected inserts, e.g. 10 mm total screw length, test without electronics. No forced fit.
Mount PCB using insulating spacers and straps through slots, not across components/antenna. Leave clearance for solder joints, USB plug bend and switch terminals; strain relief separately. Wall mounting requires spacers behind base so straps do not bear on wall. Keep antenna clear of batteries, wires and metal, follow chosen board manufacturer keep-out; orient and test RF. Print QR label only after provisioning identity is issued; no real bootstrap secrets in Git. QR can be on a separate sticker outside or under cover as agreed in #75. No label implies a certified safety function.

## Before R1 / hardware gate
Measure PCB length/width/height, USB position and plug, GPIO access, button panel diameter/depth/nut, probe cable and terminals, battery holder/converter, screws, antenna clearance. Record models/datasheets. Check fit, thermal and RF, current, power interruptions, strain relief, ability to access boot/reset, cable routes and safe servicing. For SOS measure button actuation clearance and verify repeated presses. For flood mount electronics dry and test external probe in a small tray only. Smoke/CO/gas use certified independent alarms and vendor-approved dry contact interface only; no gas/smoke generation and no modification of detector. Read [wiring](wiring.md) and [BOM](bom.csv).
Physical acceptance: NOT RUN. CAD geometry is not a guarantee of mechanical fit, print tolerances, reliability or safety. Record measured hardware, firmware SHA, timestamps and evidence in #84.
