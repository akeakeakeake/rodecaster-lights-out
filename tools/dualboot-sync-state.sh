#!/usr/bin/env bash
# RØDECaster Lights Out - dual-boot state sync (Linux only).
#
# Linux and Windows keep separate state files, because each OS only sees its
# own partition. Without a copy, the first boot into the other OS has no
# saved knob levels or ring colours to restore (screen and buttons still
# come back, they are hardcoded to max). This script copies one OS's state
# file over the other's, so both sides restore the same daytime look.
#
# Do it from Linux, where the Windows drive can be mounted. Windows usually
# cannot read Linux ext4, so the Windows-to-Linux direction also runs here.
#
# Linux state (first found wins):
#   $RODECASTER_STATE_DIR/state.json        (if set)
#   ~/.local/state/rodecaster-lights-out/state.json
#   ~/.local/state/rodecaster-screen/state.json   (pre-rename installs)
# Windows state, as seen from Linux (Windows drive mounted):
#   <windows-mount>/ProgramData/rodecaster-lights-out/state.json
#   e.g. /mnt/c/ProgramData/rodecaster-lights-out/state.json
#
# Usage:
#   tools/dualboot-sync-state.sh --to-windows /mnt/c/ProgramData/rodecaster-lights-out/state.json
#   tools/dualboot-sync-state.sh --from-windows /mnt/c/ProgramData/rodecaster-lights-out/state.json
#   tools/dualboot-sync-state.sh --to-windows        (auto-detect a mounted Windows drive)
#   tools/dualboot-sync-state.sh --from-windows      (auto-detect a mounted Windows drive)
#
# The destination is backed up to <dest>.bak-YYYYMMDD-HHMMSS first, and the
# source must be a non-empty JSON object before anything is copied.
set -eu

MODE=""
WIN_PATH=""

while [ $# -gt 0 ]; do
	case "$1" in
		--to-windows)
			MODE="to-windows"
			WIN_PATH="${2:-}"
			[ -n "$WIN_PATH" ] && shift 2 || shift
			;;
		--from-windows)
			MODE="from-windows"
			WIN_PATH="${2:-}"
			[ -n "$WIN_PATH" ] && shift 2 || shift
			;;
		-h|--help)
			sed -n '2,32p' "$0"
			exit 0
			;;
		*)
			echo "dualboot-sync-state: unknown argument: $1" >&2
			exit 2
			;;
	esac
done

if [ -z "$MODE" ]; then
	echo "usage: $0 --to-windows [path] | --from-windows [path]" >&2
	exit 2
fi

linux_state() {
	if [ -n "${RODECASTER_STATE_DIR:-}" ] && [ -f "$RODECASTER_STATE_DIR/state.json" ]; then
		echo "$RODECASTER_STATE_DIR/state.json"
		return 0
	fi
	for f in \
		"$HOME/.local/state/rodecaster-lights-out/state.json" \
		"$HOME/.local/state/rodecaster-screen/state.json"; do
		if [ -f "$f" ]; then echo "$f"; return 0; fi
	done
	return 1
}

# Find exactly one mounted Windows drive that has the Windows state file
# (or its parent directory, for --to-windows). Errors if none or ambiguous.
detect_windows_state() {
	local found=""
	for mount in /mnt/c /mnt/Windows /mnt/* /media/$USER/* /run/media/$USER/*; do
		[ -d "$mount" ] || continue
		if [ -f "$mount/ProgramData/rodecaster-lights-out/state.json" ]; then
			if [ -n "$found" ]; then
				echo "dualboot-sync-state: ambiguous, both $found and $mount/ProgramData/rodecaster-lights-out/state.json exist - pass the path explicitly" >&2
				return 1
			fi
			found="$mount/ProgramData/rodecaster-lights-out/state.json"
		fi
	done
	if [ -n "$found" ]; then echo "$found"; return 0; fi
	# --to-windows only: a mounted Windows drive whose state dir exists but
	# whose state file does not yet (first Windows install) is still usable.
	if [ "$MODE" = "to-windows" ]; then
		for mount in /mnt/c /mnt/Windows /mnt/* /media/$USER/* /run/media/$USER/*; do
			if [ -d "$mount/ProgramData/rodecaster-lights-out" ]; then
				echo "$mount/ProgramData/rodecaster-lights-out/state.json"
				return 0
			fi
		done
	fi
	echo "dualboot-sync-state: no mounted Windows drive found with ProgramData/rodecaster-lights-out - mount the Windows drive first, or pass the state path explicitly" >&2
	return 1
}

if [ -z "$WIN_PATH" ]; then
	WIN_PATH="$(detect_windows_state)"
fi

if [ "$MODE" = "to-windows" ]; then
	SRC="$(linux_state)" || { echo "dualboot-sync-state: no Linux state file found" >&2; exit 1; }
	DST="$WIN_PATH"
else
	SRC="$WIN_PATH"
	DST="$(linux_state)" || { echo "dualboot-sync-state: no Linux state file found to copy over" >&2; exit 1; }
fi

if [ ! -s "$SRC" ]; then echo "dualboot-sync-state: source is missing or empty: $SRC" >&2; exit 1; fi
if ! python3 -c "import json,sys; d=json.load(open(sys.argv[1])); assert isinstance(d, dict)" "$SRC" 2>/dev/null; then
	echo "dualboot-sync-state: source is not a valid JSON object: $SRC" >&2
	exit 1
fi
if [ ! -d "$(dirname "$DST")" ]; then
	echo "dualboot-sync-state: destination directory does not exist: $(dirname "$DST")" >&2
	exit 1
fi

if [ -f "$DST" ]; then
	BACKUP="$DST.bak-$(date +%Y%m%d-%H%M%S)"
	cp -a "$DST" "$BACKUP"
	echo "dualboot-sync-state: backed up $DST -> $BACKUP"
fi

cp -a "$SRC" "$DST"
echo "dualboot-sync-state: copied $SRC -> $DST"
echo "dualboot-sync-state: both OSes now share the same saved brightness, ring colours and knob levels"
