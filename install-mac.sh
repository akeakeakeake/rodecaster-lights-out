#!/usr/bin/env bash
#
# RØDECaster Lights Out — macOS installer
# STATUS: best-effort, UNTESTED on real macOS hardware. See README.
#
# Usage:
#   curl -fsSL https://github.com/akeakeakeake/rodecaster-lights-out/releases/latest/download/install-mac.sh | bash
#   bash install-mac.sh        # from inside a clone of the repo
#
# What it does:
#   1. Fetches the code into ~/.local/share/rodecaster-lights-out (or updates it)
#   2. npm install (node-hid ships prebuilt darwin binaries — no compiler needed)
#   3. Installs a LaunchAgent that starts the daemon at GUI login and lets
#      logout/shutdown deliver SIGTERM (which triggers save + darken)
#
# No admin rights are required — nothing here touches system directories.
# Safe to re-run: it updates an existing install and reloads the agent.

set -euo pipefail

REPO="akeakeakeake/rodecaster-lights-out"
BRANCH="${RLTS_BRANCH:-main}"
INSTALL_DIR="$HOME/.local/share/rodecaster-lights-out"
LABEL="com.rodecaster.lights-out"
# The template file uses dashes; the dotted form is only the launchd Label
# inside it, so do not derive the filename from $LABEL.
PLIST_NAME="com.rodecaster-lights-out.plist"

log()  { printf '\033[1;36m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m!!\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mxx\033[0m %s\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------- platform guard
[ "$(uname -s)" = "Darwin" ] || die "This installer is for macOS only. Linux: use install.sh. Windows: use install-service.ps1 (elevated shell)."

# ---------------------------------------------------------------- sanity checks
command -v node >/dev/null 2>&1 || die "node not found — install Node.js >= 20 first (e.g. 'brew install node')"
NODE_MAJOR="$(node -p 'process.versions.node.split(".")[0]')"
[ "$NODE_MAJOR" -ge 20 ] || die "Node.js >= 20 required (found $(node -v))"
command -v npm >/dev/null 2>&1 || die "npm not found — install it alongside Node.js"

# Where do we get the source? Prefer a local clone, else download.
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd)" || SRC_DIR=""
HAVE_LOCAL_SRC=0
if [ -n "$SRC_DIR" ] && [ -f "$SRC_DIR/rodecaster-lights-out.mjs" ] && [ -d "$SRC_DIR/macos" ]; then
	HAVE_LOCAL_SRC=1
fi

# ---------------------------------------------------------------- fetch source
fetch_source() {
	if [ "$HAVE_LOCAL_SRC" = 1 ]; then
		log "copying from local clone ($SRC_DIR)"
		mkdir -p "$INSTALL_DIR"
		cp -r "$SRC_DIR"/. "$INSTALL_DIR"/
	elif command -v git >/dev/null 2>&1; then
		log "cloning https://github.com/$REPO"
		git clone --depth 1 --branch "$BRANCH" "https://github.com/$REPO" "$INSTALL_DIR"
	else
		log "downloading source tarball (git not found — install Xcode Command Line Tools for git)"
		mkdir -p "$INSTALL_DIR"
		curl -fsSL "https://codeload.github.com/$REPO/tar.gz/refs/heads/$BRANCH" | tar xz --strip-components=1 -C "$INSTALL_DIR"
	fi
}

if [ -d "$INSTALL_DIR/.git" ]; then
	log "updating existing install in $INSTALL_DIR"
	git -C "$INSTALL_DIR" pull --ff-only
elif [ -d "$INSTALL_DIR" ] && [ -f "$INSTALL_DIR/rodecaster-lights-out.mjs" ]; then
	log "install directory already present — refreshing it in place"
	fetch_source
elif [ -d "$INSTALL_DIR" ]; then
	BACKUP="$INSTALL_DIR.bak.$(date +%s)"
	warn "$INSTALL_DIR exists but doesn't look like this project — moving it aside to $BACKUP"
	mv "$INSTALL_DIR" "$BACKUP"
	fetch_source
else
	fetch_source
fi

# ---------------------------------------------------------------- dependencies
log "installing npm dependencies (node-hid)"
(cd "$INSTALL_DIR" && npm install --omit=dev --no-audit --no-fund --loglevel=error)

# macOS needs no udev-style step: vendor-defined HID collections require no
# special permission for the logged-in user.

# ---------------------------------------------------------------- LaunchAgent
log "installing LaunchAgent $LABEL"
PLIST_SRC="$INSTALL_DIR/macos/$PLIST_NAME"
[ -f "$PLIST_SRC" ] || die "plist template missing at $PLIST_SRC"
mkdir -p "$HOME/Library/LaunchAgents"
# Reload cleanly if an older copy is registered (ignore errors: first run)
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
cp "$PLIST_SRC" "$HOME/Library/LaunchAgents/$PLIST_NAME"
launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/$PLIST_NAME"
log "agent registered and started (RunAtLoad)"

# ---------------------------------------------------------------- done
cat <<EOF

$(printf '\033[1;32m==>\033[0m') RØDECaster Lights Out installed on macOS (best-effort — untested!).

  • The desk goes bright at every GUI login and dark at logout/shutdown.
  • Preferences live in ~/.local/state/rodecaster-lights-out/state.json
  • Watch it live:  tail -f /tmp/rodecaster-lights-out.log
  • Agent status:   launchctl print gui/$(id -u)/$LABEL | head -20
  • Uninstall:
      launchctl bootout gui/$(id -u)/$LABEL
      rm ~/Library/LaunchAgents/$PLIST_NAME
      rm -rf $INSTALL_DIR

If your desk misbehaves, please open an issue with your macOS version and the
log — real-hardware feedback is what turns this from best-effort to supported.

EOF
