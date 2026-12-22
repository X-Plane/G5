# Garmin G5 for X-Plane 12

The Garmin G5 electronic flight instrument, rebuilt for X-Plane 12: a PFD, an HSI, or both.

One 320 x 240 screen, one knob, and the whole of Garmin's G5 manuals behind it: two units that talk to each other, the failures, the messages, the installer's own setup pages.

<p align="center"><img src="docs/gallery/g5.png" width="760" alt="Two G5 pop-ups: the PFD on the left, the HSI on the right"></p>

## A quick look

<table>
<tr>
<td width="50%"><img src="docs/gallery/cockpit.png" alt="The G5 pop-up open over the C172 panel"><br>
<sub>Turn and push the knob right in the 3D cockpit. Click the screen and the pop-up opens with the unit's own face: knob and power button work there too.</sub></td>
<td width="50%"><img src="docs/gallery/esp.png" alt="ESP: roll limit marks in a steep bank, then MINSPD and the chevrons"><br>
<sub>Bank too far and ESP pushes back. Run out of speed and it says so: MINSPD, chevrons pointing home.</sub></td>
</tr>
<tr>
<td><img src="docs/gallery/autopilot.png" alt="GP armed, then ALTS capture, on the autopilot annunciator bar"><br>
<sub>The autopilot bar reads X-Plane's own GFC 700: GP armed, ALTS, capture. No panel tricks.</sub></td>
<td><img src="docs/gallery/failures.png" alt="ATTITUDE FAIL, and airspeed and altitude fail with a red AP"><br>
<sub>Break it on purpose. Lose the AHRS, lose the air data, and it fails the way the real one does.</sub></td>
</tr>
<tr>
<td><img src="docs/gallery/pft_vfr.png" alt="The power-up test, and VFR guidance in magenta from an RS-232 GPS"><br>
<sub>A power-up test. Wire it to an RS-232 GPS and the course goes magenta, VFR and all.</sub></td>
<td><img src="docs/gallery/power_up.png" alt="The Garmin start-up screen, then ALIGNING, KEEP WINGS LEVEL"><br>
<sub>Power it up: the Garmin screen, then ALIGNING. Keep the wings level.</sub></td>
</tr>
<tr>
<td><img src="docs/gallery/config_mode.png" alt="Configuration mode: Backlight and Navigation pages"><br>
<sub>Yes, the installer's configuration mode is in there too. Backlight curves, navigation sources, units.</sub></td>
<td><img src="docs/gallery/messages.png" alt="The menu and the message list"><br>
<sub>The menus and the message list, worded as in Garmin's manuals.</sub></td>
</tr>
</table>

## A screen measured in nits

<p align="center"><img src="docs/gallery/brightness_night.png" width="760" alt="The 3D G5 at night: Auto on the left, the knob at 75 % on the right"></p>
<p align="center"><sub>The same cockpit at night. Left: Auto, about 39 nits (ambient light 0.016). Right: the knob at 75 %, about 590 nits. Too bright, as the real screen would be.</sub></p>

The brightness isn't tuned by eye. It works in physical units, and X-Plane's HDR camera does the rest:

- At 100 % the screen puts out **2500 nits**, declared to X-Plane in the 3D model.
- The knob dims it the way a backlight dimmer does, on a log scale: **nits = 2500 x 10^(-2.5 x (1 - level))**. Every 40 % lower is ten times dimmer: 75 % is about 590 nits, 50 % about 140, 20 % is 25.
- Auto is the photocell: **nits = 2500 x X-Plane's ambient light** (1.0 in daylight, about 0.01 to 0.02 at night). The Backlight page's limits stretch and clamp that curve, as on the real unit.
- Nothing else touches it. X-Plane's eye adaptation decides how it looks, so a bright screen at night glares and a dim one in the sun washes out.

Garmin doesn't publish the G5's nits or its dimming curve; the two numbers are ours.

## Read the manual

Everything lives in **[G5_Manual.pdf](G5_Manual.pdf)**: installing it, `settings.ini` and every `config.ini` key, the failure datarefs, two units, the ESP / autopilot interface, the pop-up, and where it differs from the real unit. It does not repeat how to fly the G5: use Garmin's G5 Pilot's Guide, 190-01112-12 Rev M.

This README stays short on purpose. One place to update, one place to look.

## What you get

- PFD and HSI, drawn live with the original G5 artwork
- One unit or two. With two, one is the master and the other follows it, as on the real installation
- The failures and messages of Garmin's manuals, plus datarefs to break AHRS, air data, GPS, magnetometer, OAT and the navs on purpose
- ESP on the display (roll limits, MINSPD, ESP OFF) when the separate AFCS_ESP package is installed
- The autopilot annunciator bar and the knob's heading / altitude / course jobs, driving X-Plane's own autopilot
- The installer's configuration mode, and 131 `config.ini` keys so each aircraft can be set up without touching the code
- The 3D unit and a pop-up, both live. The pop-up has the unit's face: knob and power button work there too
- Knob and button animation shared with the other Laminar avionics (GTX 327, GI 260, GMC 507, E5)

## Quick start (aircraft authors)

1. Copy this folder to `<aircraft>/plugins/xlua/scripts/G5/`.
2. In Plane Maker, attach `3D/G5.obj` (and `3D/G5_2.obj` for a second unit) as an ordinary object and tick **clickable** for it: X-Plane then handles the knob, the power button and the screen click itself (tested on X-Plane 12.4.4). Without it, the plugin picks the clicks itself; see the manual.
3. In `config.ini`, set `power_bus` to the electrical bus that feeds it.
4. Go fly.

**Needs** X-Plane 12.4.4 beta 4 or later, and the xLua 2.0 runtime in the aircraft.

ESP comes from a separate package, AFCS_ESP, published in the GMC 507 repository: [X-Plane/GMC-507](https://github.com/X-Plane/GMC-507) (folder `AFCS_ESP`, or `AFCS_ESP_v1.0.zip` under [Release v1.0](https://github.com/X-Plane/GMC-507/releases/tag/v1.0)). The G5 works without it; the ESP items are then not shown.

## Under the hood

- Drawn live with the XPLM Panel Graphics API through xLua 2.0, onto the unit's own `ATTR_cockpit_device` screen. About 13,000 lines of Lua.
- The text is baked low-resolution raster fonts, so the digits sit on the screen's pixels as the real LCD's do.
- The pop-up's face is a Blender render of the same 3D model. Its screen is colour-matched to how X-Plane renders the 3D screen, and it darkens with the cockpit light at night.
- The knob's light ring follows the GMC 507's: inner shadow on the knob side, a frosted light pipe.
- Every change runs through a headless test harness of 884 checks before it reaches X-Plane.

Released under the X-Plane Add-on License, version 1.0 (see [LICENSE](LICENSE)): you may use, modify and redistribute it, but only in X-Plane or as part of an X-Plane add-on. The raster fonts in `Textures/RFont` and their metrics in `g5_rfont_data.lua` are derived from Noto and stay under the SIL Open Font License 1.1 (see [their license](Textures/RFont/LICENSE-OFL-1.1.txt)). Garmin, G5 and the Garmin logo are trademarks of Garmin Ltd. or its subsidiaries; this license grants no rights to them.
