# RØDECaster Lights Out

Keep your RØDECaster Duo **bright while your PC is on, and dark when it's off**

A tiny systemd **user** service that talks to the desk over USB HID:

- **Login** → screen + buttons to max brightness, and your saved preferences
  (idle/inactive button brightness, headphone knob-ring colours) are restored.
- **Shutdown / logout** (SIGTERM) → the daemon first *saves* whatever those
  preferences currently are to a state file, *then* zeroes screen, active and
  inactive button brightness and blanks the headphone colours, so the desk is
  properly dark at night — without destroying your daytime look on the way out.

Tested on a **RØDECaster Duo, firmware 1.7.7**. The protocol stack should also
work on the RØDECaster Pro II (untested).

## Requirements

- Linux with a systemd user session
- Node.js ≥ 20 (tested on v24)
- USB HID access via a udev rule (below)

## Install

```sh
# 1. Get the code + dependencies
git clone https://github.com/akeakeakeake/rodecaster-lights-out ~/.local/share/rodecaster-lights-out
cd ~/.local/share/rodecaster-lights-out
npm install

# 2. Grant USB access (generic uaccess rule — no group hardcoding)
sudo cp udev/50-rodecaster.rules /etc/udev/rules.d/
sudo udevadm control --reload
sudo udevadm trigger --subsystem-match=hidraw --action=add
# then unplug/replug the desk's USB cable once

# 3. Install the service (starts at login, stops + darkens at logout/shutdown)
mkdir -p ~/.config/systemd/user
cp systemd/rodecaster-lights-out.service ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now rodecaster-lights-out.service
```

> **Note:** the unit file assumes the repo lives at
> `~/.local/share/rodecaster-lights-out`. If you install it elsewhere, edit
> `ExecStart` in the copied unit to point at your `rodecaster-lights-out.mjs`.

The desk's saved preferences live in `~/.local/state/rodecaster-lights-out/state.json`.

## How it works

The RØDECaster Duo exposes a control interface over USB HID (vendor `0x19f7`,
interface 9) speaking a JUCE `ValueTree` protocol. The daemon pins device
selection to that interface, because the desk presents *two* HID faces and the
stock node-hid filter can grab the wrong one.

The protocol implementation is vendored (trimmed to the files actually used)
from [gcdkgrnvle/companion-module-rode-rodecaster2](https://github.com/gcdkgrnvle/companion-module-rode-rodecaster2),
MIT © Bitfocus AS — see `src/LICENSE.companion-module`. All light writes go
through that stack; nothing else on your system touches the desk.

## Known quirks

1. **Duo knob rings for channels 1 and 2 are hardware LEDs.** They keep glowing
   pink/green when the PC is off, no matter what software writes. Verified on
   fw 1.7.7: pot rotation events, `inputColour` writes, `headphoneColour`
   writes and the factory all-LEDs hook all leave them untouched (writes
   themselves persist fine). If those two rings bother you at night, the only
   real fix is cutting the power
2. **Freeze quirk:** if the firmware can't push updates while nobody has the
   control interface open, the rodecaster can freeze until you replug it. Optional
   hardening: add `usbhid.quirks=0x19f7:0x0095:0x400` to your kernel cmdline.
3. **Never write `TEST.allLEDSWhite`.** It's a factory test hook; setting it to
   1 can leave every LED stuck white until the desk is power-cycled. This
   daemon never touches it. (Recovery: reboot the desk — all stored settings,
   including this daemon's, survive a reboot.)
4. **Writes persist across desk reboots**, including the shutdown zeros. If you
   run the desk standalone between PC sessions it will stay dark until your
   next login. That's the point, but don't panic like I did when the power
   button seemed dead on an all-dark desk.

## Troubleshooting

- `node tools/probe-state.mjs` — dump every light-related value the desk
  currently reports (read-only). Run it with the service stopped for a clean view.
- `node tools/nudge-repaint.mjs` — forces real value *transitions* on the GUI
  brightness/metering properties, which can unstick firmware LED rendering
  after a stuck-white episode short of a full desk reboot.

## License

MIT — see [LICENSE](LICENSE). Vendored protocol code in `src/` is MIT © Bitfocus AS
and the companion-module authors; their license text is kept at
`src/LICENSE.companion-module`.
