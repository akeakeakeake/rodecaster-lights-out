#!/usr/bin/env node
/**
 * rodecaster-lights-out — keep the RØDECaster Duo's screen and buttons bright
 * while the desktop session is up, and dark them at logout/shutdown.
 *
 * Runs as a systemd user service. On 'ready' it writes max brightness to
 * screenBrightness + activeButtonsBrightness and restores the user's idle
 * (inactive) button brightness and headphone knob-ring colours from the state
 * file. On SIGTERM/SIGINT it saves those user settings, then writes 0/black to
 * everything light-related (screen, active buttons, inactive buttons, and the
 * four HEADPHONE.n headphoneColour ring colours), so the desk goes dark when
 * the PC powers off even though it has its own power supply — without
 * destroying the daytime look on the way out.
 *
 * Protocol stack vendored from gcdkgrnvle/companion-module-rode-rodecaster2
 * (MIT). Device selection is pinned to the Duo's control face by USB product
 * id (0x19f7:0x0095), which is stable across Linux/macOS/Windows, because the
 * desk presents a second HID face that the stock filter may pick instead.
 */
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { homedir } from 'node:os'
import { join } from 'node:path'
import HID from 'node-hid'
import { HidTransport } from './src/hid-transport.js'
import { RodecasterDevice } from './src/device.js'
import { V } from './src/protocol/index.js'

const MAX = 255
const OFF = 0
const BLACK = 'ff000000' // opaque black: kills the knob-ring colour LEDs
const APPLY_DELAY_MS = 700 // let firmware apply the writes before we close
const HARD_EXIT_MS = 4000 // safety: never outlive systemd's stop window by much
// State dir: env override (used by the Windows service, which runs as SYSTEM
// and must not write into the system profile), else the user's home dir via
// os.homedir() — process.env.HOME is unset on Windows.
const STATE_DIR =
	process.env.RODECASTER_STATE_DIR || join(homedir(), '.local', 'state', 'rodecaster-lights-out')
const STATE_FILE = join(STATE_DIR, 'state.json')

// --darken-once: run the shutdown sequence (save current preferences, then
// zero/black everything light-related) and exit. A one-shot building block for
// platforms whose OS has no "please darken me before power-off" signal for
// user processes — e.g. a Windows service or shutdown watcher can call this.
const DARKEN_ONCE = process.argv.includes('--darken-once')

const clamp = (n) => Math.min(MAX, Math.max(OFF, n))

function readState() {
	try {
		const s = JSON.parse(readFileSync(STATE_FILE, 'utf8'))
		return s && typeof s === 'object' ? s : {}
	} catch {
		return {}
	}
}

function writeState(patch) {
	try {
		mkdirSync(STATE_DIR, { recursive: true })
		writeFileSync(STATE_FILE, `${JSON.stringify({ ...readState(), ...patch }, null, 1)}\n`)
	} catch (err) {
		console.error(`[rodecaster] could not save state: ${err.message}`)
	}
}

if (process.platform === 'linux') HID.setDriverType('hidraw')

// node-hid shim that only exposes the Duo/Pro II control interface.
// Primary pin: USB product id 0x0095 — the control face's PID comes from the
// device's USB descriptor and is therefore identical on Linux, macOS and
// Windows (unlike hidraw interface numbers). The interface/usagePage filter
// mirrors the upstream transport as a fallback for odd enumerations.
const RODE_VENDOR = 0x19f7
const DUO_CONTROL_PID = 0x0095
const controlOnly = {
	setDriverType: (...args) => HID.setDriverType(...args),
	devices: () => {
		const rode = HID.devices().filter((d) => d.vendorId === RODE_VENDOR)
		const byPid = rode.filter((d) => d.productId === DUO_CONTROL_PID)
		return byPid.length ? byPid : rode.filter((d) => d.interface === 9 || d.usagePage === 0xff00)
	},
	HIDAsync: HID.HIDAsync,
}

const transport = new HidTransport(controlOnly)
const device = new RodecasterDevice({}, { transport })

device.on('log', (level, message) => console.error(`[rodecaster] ${level}: ${message}`))

/** Property write through the operation queue. */
function writeProp(path, name, value) {
	return device.queueOperation(async (guard) => {
		await device.write(path, name, value, guard)
	})
}

/** Root-child indices of every HEADPHONE node, in tree order (HP1..HPn). */
function headphonePaths() {
	const out = []
	device.tree?.children.forEach((child, i) => {
		if (child.type === 'HEADPHONE') out.push([i])
	})
	return out
}

let brightened = false
device.on('status', (state) => {
	if (state !== 'ready' || brightened || stopping) return
	if (DARKEN_ONCE) {
		brightened = true
		void shutdown()
		return
	}
	brightened = true
	void (async () => {
		try {
			const st = readState()
			const writes = [
				writeProp(device.guiPath, 'screenBrightness', V.int(MAX)),
				writeProp(device.guiPath, 'activeButtonsBrightness', V.int(MAX)),
			]
			if (Number.isInteger(st.inactiveButtonsBrightness)) {
				writes.push(writeProp(device.guiPath, 'inactiveButtonsBrightness', V.int(clamp(st.inactiveButtonsBrightness))))
			}
			const colours = Array.isArray(st.headphoneColours) ? st.headphoneColours : []
			headphonePaths().forEach((path, i) => {
				if (typeof colours[i] === 'string') writes.push(writeProp(path, 'headphoneColour', V.string(colours[i])))
			})
			const failed = (await Promise.allSettled(writes)).filter((r) => r.status === 'rejected')
			if (failed.length) throw failed[0].reason
			console.error(
				`[rodecaster] brightened: screen + buttons -> max, idle -> ${st.inactiveButtonsBrightness ?? 'kept'}, ` +
					`ring colours -> ${colours.filter((c) => typeof c === 'string').length || 'kept'}`,
			)
		} catch (err) {
			brightened = false // allow retry on next ready
			console.error(`[rodecaster] brighten failed: ${err.message}`)
		}
	})()
})

let stopping = false
async function shutdown() {
	if (stopping) return
	stopping = true
	const hardExit = setTimeout(() => process.exit(0), HARD_EXIT_MS)
	try {
		if (device.ready) {
			// Remember the user's settings before darkening, so the next login
			// restores exactly what was on the desk.
			const paths = headphonePaths()
			const colours = paths.map((p) => device.tree.getByPath(p)?.properties.get('headphoneColour')?.value)
			writeState({
				inactiveButtonsBrightness: device.propInt(device.guiPath, 'inactiveButtonsBrightness'),
				headphoneColours: colours,
			})
			const results = await Promise.allSettled([
				writeProp(device.guiPath, 'screenBrightness', V.int(OFF)),
				writeProp(device.guiPath, 'activeButtonsBrightness', V.int(OFF)),
				writeProp(device.guiPath, 'inactiveButtonsBrightness', V.int(OFF)),
				...paths.map((p) => writeProp(p, 'headphoneColour', V.string(BLACK))),
			])
			for (const r of results) {
				if (r.status === 'rejected') console.error(`[rodecaster] dim write failed: ${r.reason?.message ?? r.reason}`)
			}
			console.error('[rodecaster] everything light-related -> off')
			await new Promise((resolve) => setTimeout(resolve, APPLY_DELAY_MS))
		}
	} catch (err) {
		console.error(`[rodecaster] shutdown failed: ${err.message}`)
	}
	try {
		await device.stop()
	} catch {
		/* already gone */
	}
	clearTimeout(hardExit)
	process.exit(0)
}

process.on('SIGTERM', () => void shutdown())
process.on('SIGINT', () => void shutdown())

if (DARKEN_ONCE) {
	// One-shot mode: don't wait forever if the desk is off/unplugged.
	setTimeout(() => {
		console.error('[rodecaster] --darken-once: desk never became ready')
		process.exit(1)
	}, 15000).unref()
}

device.start()
console.error('[rodecaster] waiting for desk...')
