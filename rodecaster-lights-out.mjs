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
 * (MIT). Device selection is pinned to the Duo's control interface
 * (vendor 0x19f7, interface 9) because the stock filter also matches the
 * desk's other HID face and may pick the wrong one.
 */
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { dirname } from 'node:path'
import HID from 'node-hid'
import { HidTransport } from './src/hid-transport.js'
import { RodecasterDevice } from './src/device.js'
import { V } from './src/protocol/index.js'

const MAX = 255
const OFF = 0
const BLACK = 'ff000000' // opaque black: kills the knob-ring colour LEDs
const APPLY_DELAY_MS = 700 // let firmware apply the writes before we close
const HARD_EXIT_MS = 4000 // safety: never outlive systemd's stop window by much
const STATE_FILE = `${process.env.HOME}/.local/state/rodecaster-lights-out/state.json`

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
		mkdirSync(dirname(STATE_FILE), { recursive: true })
		writeFileSync(STATE_FILE, `${JSON.stringify({ ...readState(), ...patch }, null, 1)}\n`)
	} catch (err) {
		console.error(`[rodecaster] could not save state: ${err.message}`)
	}
}

HID.setDriverType('hidraw')

// node-hid shim that only exposes the Duo/Pro II control interface.
const controlOnly = {
	setDriverType: (...args) => HID.setDriverType(...args),
	devices: () => HID.devices().filter((d) => d.vendorId === 0x19f7 && d.interface === 9),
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
	if (state !== 'ready' || brightened) return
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

device.start()
console.error('[rodecaster] waiting for desk...')
