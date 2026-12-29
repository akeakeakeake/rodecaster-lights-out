#!/usr/bin/env bash
# RØDECaster Lights Out - emergency restart (Linux).
#
# Use when the desk came up dark after login: the resident service did not
# reactivate it, or a shutdown zeroed the knobs and nothing brought them back.
# Stops the resident service (so two daemons do not fight over the HID
# handle), runs the daemon's --brighten-once restore from the state file,
# then restarts the service. Safe to run repeatedly.
#
#   bash tools/emergency-restart-linux.sh        (from a clone)
#   rodecaster-emergency-restart           (installed copy, see README)
set -u

INSTALL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$INSTALL_DIR/rodecaster-lights-out.mjs"
NODE="$(command -v node || echo /usr/bin/node)"

if [ ! -f "$SCRIPT" ]; then
	echo "emergency-restart: daemon not found at $SCRIPT" >&2
	exit 1
fi

was_running=0
for unit in rodecaster-lights-out.service rodecaster-screen.service; do
	if systemctl --user is-active --quiet "$unit" 2>/dev/null; then
		echo "emergency-restart: stopping $unit"
		systemctl --user stop "$unit"
		was_running=1
	fi
done
sleep 1

echo "emergency-restart: restoring from state file"
if "$NODE" "$SCRIPT" --brighten-once; then
	echo "emergency-restart: desk brightened"
else
	echo "emergency-restart: brighten-once failed (desk off/unplugged? state file missing?)" >&2
fi

if [ "$was_running" = 1 ]; then
	for unit in rodecaster-lights-out.service rodecaster-screen.service; do
		if systemctl --user is-enabled --quiet "$unit" 2>/dev/null; then
			echo "emergency-restart: restarting $unit"
			systemctl --user start "$unit"
			break
		fi
	done
fi
