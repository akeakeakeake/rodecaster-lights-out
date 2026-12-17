import HID from 'node-hid'
import { HidTransport } from '../src/hid-transport.js'
import { RodecasterDevice } from '../src/device.js'
import { V } from '../src/protocol/index.js'

HID.setDriverType('hidraw')
const controlOnly = {
	setDriverType: (...a) => HID.setDriverType(...a),
	devices: () => HID.devices().filter((d) => d.vendorId === 0x19f7 && d.interface === 9),
	HIDAsync: HID.HIDAsync,
}
const transport = new HidTransport(controlOnly)
const device = new RodecasterDevice({}, { transport })
device.on('log', () => {})

const val = (node, name) => node?.properties.get(name)?.value
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

device.on('status', async (state) => {
	if (state !== 'ready') return
	const gui = device.tree.getByPath(device.guiPath ?? [])
	const test = device.tree.children.find((c) => c.type === 'TEST')
	const ti = device.tree.children.indexOf(test)

	// Remember the user's idle value so we put it back exactly.
	const idle = val(gui, 'inactiveButtonsBrightness') ?? 13
	console.log(`current: screen=${val(gui, 'screenBrightness')} act=${val(gui, 'activeButtonsBrightness')} idle=${idle} allWhite=${val(test, 'allLEDSWhite')}`)

	const w = async (node, path, name, v) => {
		await device.queueOperation(async (g) => { await device.write(path, name, v, g) })
	}

	// 1) Re-assert the test hook is off.
	await w(test, [ti], 'allLEDSWhite', V.int(0))
	await sleep(400)

	// 2) Force real transitions on every light property: down, then back up.
	await w(gui, device.guiPath, 'screenBrightness', V.int(80))
	await w(gui, device.guiPath, 'activeButtonsBrightness', V.int(80))
	await w(gui, device.guiPath, 'inactiveButtonsBrightness', V.int(Math.max(1, idle - 2)))
	await sleep(700)
	await w(gui, device.guiPath, 'screenBrightness', V.int(255))
	await w(gui, device.guiPath, 'activeButtonsBrightness', V.int(255))
	await w(gui, device.guiPath, 'inactiveButtonsBrightness', V.int(idle))

	// 3) Cycle the metering property too — meters are a common white-stuck spot.
	await w(gui, device.guiPath, 'metering', V.int(1))
	await sleep(400)
	await w(gui, device.guiPath, 'metering', V.int(0))

	await sleep(800)
	console.log(`restored: screen=${val(gui, 'screenBrightness')} act=${val(gui, 'activeButtonsBrightness')} idle=${val(gui, 'inactiveButtonsBrightness')}`)
	console.log('>>> should be repainted now — check the desk <<<')
	process.exit(0)
})

process.on('SIGTERM', () => process.exit(0))
setTimeout(() => { console.log('timeout'); process.exit(1) }, 20000).unref()
device.start()
