# Garmin G5 for X-Plane 12

A Garmin G5 electronic flight instrument (PFD and HSI) for X-Plane 12, drawn live on the unit's own 320 x 240 screen with the original G5 artwork. It has a 3D unit you click in the cockpit, a pop-up window, one or two units with master / slave behaviour, the failures and messages of Garmin's manuals, the installer's configuration mode, and ESP shown on the display when an ESP provider package is installed.

**Manual: [G5_Manual.pdf](G5_Manual.pdf)** covers installation, `settings.ini` and every `config.ini` key, the failure datarefs, two units, the ESP / autopilot interface and the known limitations. It does not repeat how to fly the G5: use Garmin's G5 Pilot's Guide, 190-01112-12 Rev M.

Requires X-Plane 12.4.4 beta 4 or later and the xLua 2.0 runtime in the aircraft.

When you attach `3D/G5.obj` (and `3D/G5_2.obj` for a second unit) in Plane Maker, tick **clickable** for it: X-Plane then clicks the knob and the power button itself, with green click regions (tested on X-Plane 12.4.4). Without it, the plugin picks the clicks itself; see the manual.

ESP comes from a separate package, AFCS_ESP, published in the GMC 507 repository: [X-Plane/GMC-507](https://github.com/X-Plane/GMC-507) (folder `AFCS_ESP`, or `AFCS_ESP_v1.0.zip` under [Release v1.0](https://github.com/X-Plane/GMC-507/releases/tag/v1.0)). The G5 works without it; the ESP items are then not shown.

Released under the MIT License (see [LICENSE](LICENSE)).
