#!/usr/bin/env bash
# RØDECaster Lights Out - emergency restart (macOS).
#
# Use when the desk came up dark after login: the LaunchAgent daemon did not
# reactivate it, or a shutdown zeroed the knobs and nothing brought them back.
# Stops the LaunchAgent (so two daemons do not fight over the HID handle),
# runs the daemon's --brighten-once restore from the state file, then
# restarts the agent. Safe to run repeatedly.
#
#   bash tools/emergency-restart-mac.sh   (from a clone or the install dir)
#
# BEST-EFFORT, UNTESTED on real macOS hardware, like the rest of the macOS
# support. State lives in ~/.local/state/rodecaster-lights-out/state.json,
# same as the daemon's default on every OS.
set -u

if [ "$(uname -s)" != "Darwin" ]; then
	echo "emergency-restart: this script is for macOS only (uname: $(uname -s))" >&2
	exit 1
fi

INSTALL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$INSTALL_DIR/rodecaster-lights-out.mjs"
LABEL="com.rodecaster.lights-out"
PLIST="$HOME/Library/LaunchAgents/com.rodecaster-lights-out.plist"
NODE="$(command -v node || echo /opt/homebrew/bin/node)"

if [ ! -f "$SCRIPT" ]; then
	echo "emergency-restart: daemon not found at $SCRIPT" >&2
	exit 1
fi
if [ ! -x "$NODE" ]; then
	echo "emergency-restart: node not found - install Node.js >= 20 first (e.g. 'brew install node')" >&2
	exit 1
fi

was_running=0
if launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1; then
	echo "emergency-restart: stopping $LABEL"
	launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
	was_running=1
	sleep 1
fi

echo "emergency-restart: restoring from state file"
if "$NODE" "$SCRIPT" --brighten-once; then
	echo "emergency-restart: desk brightened"
else
	echo "emergency-restart: brighten-once failed (desk off/unplugged? state file missing?)" >&2
fi

if [ "$was_running" = 1 ]; then
	if [ -f "$PLIST" ]; then
		echo "emergency-restart: restarting $LABEL"
		launchctl bootstrap "gui/$(id -u)" "$PLIST" 2>/dev/null || \
			echo "emergency-restart: WARNING: agent restart failed - run 'launchctl bootstrap gui/$(id -u) $PLIST' by hand" >&2
	else
		echo "emergency-restart: WARNING: $PLIST not found - reinstall with install-mac.sh" >&2
	fi
fi
