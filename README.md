# RØDECaster Lights Out

Keep your RØDECaster Duo **bright while your PC is on, and dark when it's off**

A tiny systemd **user** service that talks to the desk over USB HID:

- **Login** → screen + buttons to max brightness, and your saved preferences
  (idle/inactive button brightness, headphone knob-ring colours, and knob
  levels) are restored.
- **Shutdown / logout** (SIGTERM) → the daemon first *saves* whatever those
  preferences currently are to a state file, *then* zeroes screen, active and
  inactive button brightness, blanks the headphone colours, and zeroes every
  knob level, so the desk is properly dark at night without destroying your
  daytime look on the way out.

Tested on a **RØDECaster Duo, firmware 1.7.7**. The protocol stack should also
work on the RØDECaster Pro II (untested).

## Platform support

| OS              | Status                                                                                            |
| --------------- | ------------------------------------------------------------------------------------------------- |
| Linux (systemd) | Tested; full login/shutdown cycles verified on real hardware                                       |
| macOS           | Best-effort, **untested**; `install-mac.sh` + LaunchAgent provided                                 |
| Windows         | Untested; one install method: the service (admin rights), brightens at boot and darkens at shutdown  |

## Quick install (Linux)

```sh
curl -fsSL https://github.com/akeakeakeake/rodecaster-lights-out/releases/latest/download/install.sh | bash
```

Fetches the code, installs dependencies, asks for admin rights once (udev rule),
and enables the service. Re-running updates an existing install. Prefer to see
what it does first? Read `install.sh`, then run it, or follow the manual steps.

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

# 2. Grant USB access (generic uaccess rule; no group hardcoding)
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

## Other platforms (best-effort, untested)

The protocol layer is portable; node-hid/hidapi enumerates the desk's control
collection with its usage page and product id on all three OSes, no drivers or
admin rights needed. Only the Linux lifecycle has been verified on real
hardware, though. Here's what exists for the rest:

### macOS

No udev-style step is needed (vendor HID collections require no special
permission on macOS). A best-effort LaunchAgent replicates the systemd
behaviour: starts at GUI login (`RunAtLoad`), stays alive (`KeepAlive`), and
receives SIGTERM at logout/shutdown, which triggers the save-and-darken.

**One-shot installer** (untested; review `install-mac.sh` first if you like):

```sh
curl -fsSL https://github.com/akeakeakeake/rodecaster-lights-out/releases/latest/download/install-mac.sh | bash
```

Or manually:

1. Clone to `~/.local/share/rodecaster-lights-out` and `npm install` there
2. `cp macos/com.rodecaster-lights-out.plist ~/Library/LaunchAgents/`
3. `launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.rodecaster-lights-out.plist`

Logs go to `/tmp/rodecaster-lights-out.log`. If your desk misbehaves, please
open an issue with your macOS version and the log; real-hardware feedback is
what turns this from "best-effort" into "supported".

If the desk comes up dark after login, run
`bash tools/emergency-restart-mac.sh` from the install directory (see
[Emergency restart](#emergency-restart)).

### Windows

The protocol works on Windows, but darkening at shutdown needs a real Windows
service, because Windows kills user-session processes at power-off without any
signal. So there is exactly one install method: the service.

A small C# wrapper (`windows/RODECasterLightsOutService.cs`) is compiled at
install time with the .NET Framework compiler that ships with every Windows
10/11 machine, so nothing third-party is downloaded. The service runs the
daemon from boot, restarts it if it dies, and catches the shutdown control, so
it can run the daemon's one-shot mode before power-off:

```
node rodecaster-lights-out.mjs --darken-once
```

(connects, saves your current preferences, zeroes everything light-related,
exits; the exact shutdown sequence, on demand).

**One-shot installer** (elevated PowerShell; untested on real hardware;
review `install-service.ps1` first if you like):

```powershell
irm https://github.com/akeakeakeake/rodecaster-lights-out/releases/latest/download/install-service.ps1 | iex
```

It fetches the code and dependencies when nothing is installed there yet,
compiles the wrapper, registers and starts the service, and removes a
leftover logon task from older installs so only one daemon runs.

Caveats:

- SCM allows stopping services only a few seconds at shutdown. The wrapper
  budgets ~4 seconds for darkening; if that isn't enough (or the desk is off),
  the desk simply stays bright until your next login, no worse than not
  installing anything.
- With Fast Startup the shutdown path may differ; worst case the desk stays
  bright until the next login.
- Service state and logs live in `C:\ProgramData\rodecaster-lights-out\`
  (the service runs as SYSTEM).
- Test without installing: stop the service, then run
  `RodeCasterLightsOutService.exe --console <install-dir>`; Ctrl+C darkens the
  desk and exits.

## How it works

The RØDECaster Duo exposes a control interface over USB HID (vendor `0x19f7`,
product `0x0095`) speaking a JUCE `ValueTree` protocol. The daemon pins device
selection to the control face by USB product id (stable across Linux, macOS and
Windows), because the desk presents *two* HID faces and the stock node-hid
filter can grab the wrong one.

The protocol implementation is vendored (trimmed to the files actually used)
from [gcdkgrnvle/companion-module-rode-rodecaster2](https://github.com/gcdkgrnvle/companion-module-rode-rodecaster2),
MIT © Bitfocus AS; see `src/LICENSE.companion-module`. All light writes go
through that stack; nothing else on your system touches the desk.

## Known quirks

1. **The headphone knob rings are level meters, not colour settings.** They
   fill with the knob's `potLevel`, so blacking `headphoneColour` or
   `inputColour` never extinguished them (verified on fw 1.7.7: both writes,
   opaque and transparent black, plus the factory all-LEDs hook, all leave
   them untouched). The fix is `potLevel` itself, which *is* writable: the
   daemon saves all knob levels at shutdown, zeroes them (rings go dark), and
   restores them at login. Turning a knob back up by hand works too, of
   course, but then your saved level is whatever you left it at.
2. **Freeze quirk:** if the firmware can't push updates while nobody has the
   control interface open, the rodecaster can freeze until you replug it. Optional
   hardening: add `usbhid.quirks=0x19f7:0x0095:0x400` to your kernel cmdline.
3. **Never write `TEST.allLEDSWhite`.** It's a factory test hook; setting it to
   1 can leave every LED stuck white until the desk is power-cycled. This
   daemon never touches it. (Recovery: reboot the desk; all stored settings,
   including this daemon's, survive a reboot.)
4. **Writes persist across desk reboots**, including the shutdown zeros. If you
   run the desk standalone between PC sessions it will stay dark until your
   next login. That's the point, but don't panic like I did when the power
   button seemed dead on an all-dark desk.

## Emergency restart

**Lights are still off after restart? Run `tools/emergency-restart.sh`
(Linux), `tools/emergency-restart-mac.sh` (macOS), or
`tools/emergency-restart.ps1` (Windows).** That is the whole recovery
procedure.

If the desk comes up dark after login, the resident daemon did not reactivate
it. Don't fiddle with the knobs by hand: the emergency restart stops the
resident daemon, restores screen, buttons, ring colours and knob levels from
the state file, then restarts the daemon. Safe to run repeatedly.

- **Linux:** `bash tools/emergency-restart.sh` from a clone, or install a
  `rodecaster-emergency-restart` wrapper on your `PATH` that does the same
  against your installed copy.
- **macOS:** `bash tools/emergency-restart-mac.sh` from the install
  directory. It boots out the LaunchAgent, runs `--brighten-once`, then
  bootstraps the agent again. Untested on real macOS hardware, like the
  rest of the macOS support.
- **Windows:** `.\tools\emergency-restart.ps1` from the install directory.
- **Any OS, from the install directory:** `node rodecaster-lights-out.mjs
  --brighten-once` (set `RODECASTER_STATE_DIR` first if your state lives
  somewhere other than the default). Stop the resident daemon first, or the
  two will fight over the HID handle.

## Dual-boot

Linux and Windows keep **separate** state files, because each OS only sees
its own partition:

| OS      | State file                                                          |
| ------- | ------------------------------------------------------------------- |
| Linux   | `~/.local/state/rodecaster-lights-out/state.json`                   |
| Windows | `C:\ProgramData\rodecaster-lights-out\state.json`                   |

(Pre-rename Linux installs use `~/.local/state/rodecaster-screen/state.json`;
the sync script below checks both.) Shutting down one OS zeroes the desk,
and the first boot into the other OS brightens the screen and buttons but
cannot restore knob levels or ring colours it has never saved. Turn the
knobs up by hand once, and the next shutdown on that OS saves them, so it
restores them from then on. The same applies in reverse.

To share one state instead, copy the file across. Do it from **Linux**, with
the Windows drive mounted, because Windows usually cannot read Linux ext4:

```sh
# Linux state -> Windows (before booting Windows)
tools/dualboot-sync-state.sh --to-windows /mnt/c/ProgramData/rodecaster-lights-out/state.json

# Windows state -> Linux (before booting Linux)
tools/dualboot-sync-state.sh --from-windows /mnt/c/ProgramData/rodecaster-lights-out/state.json
```

Pass no path and the script tries to find a mounted Windows drive
(`/mnt/c`, `/mnt/Windows`, `/mnt/*`, `/media/$USER/*`, `/run/media/$USER/*`)
itself, and refuses to guess if it finds more than one. The destination is
backed up to `<dest>.bak-YYYYMMDD-HHMMSS` first, and the source must be a
valid JSON object before anything is copied.

By hand, the same thing is just: find `state.json` at either path above
(on Windows, mount the Linux partition first, or copy the file to a USB
stick / shared folder), copy it over the file at the other path, and reboot
into that OS. The next login restores exactly what the file says.

## Troubleshooting

- `node tools/probe-state.mjs`: dump every light-related value the desk
  currently reports (read-only). Run it with the service stopped for a clean view.
- `node tools/nudge-repaint.mjs`: forces real value *transitions* on the GUI
  brightness/metering properties, which can unstick firmware LED rendering
  after a stuck-white episode short of a full desk reboot.

## License

MIT; see [LICENSE](LICENSE). Vendored protocol code in `src/` is MIT © Bitfocus AS
and the companion-module authors; their license text is kept at
`src/LICENSE.companion-module`.
