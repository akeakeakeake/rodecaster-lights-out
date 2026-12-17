import HID from 'node-hid'
import { HidTransport } from '../src/hid-transport.js'
import { RodecasterDevice } from '../src/device.js'

HID.setDriverType('hidraw')
const controlOnly = {
	setDriverType: (...a) => HID.setDriverType(...a),
	devices: () => HID.devices().filter((d) => d.vendorId === 0x19f7 && d.interface === 9),
	HIDAsync: HID.HIDAsync,
}
const transport = new HidTransport(controlOnly)
const device = new RodecasterDevice({}, { transport })
device.on('log', () => {})

const show = (label, v) => console.log(label.padEnd(46), JSON.stringify(v))

device.on('status', (state) => {
	if (state !== 'ready') return
	const root = device.tree
	const phys = root.getByPath([0])
	show('PHYSICALINTERFACE.onOffSw', phys?.properties.get('onOffSw'))
	show('PHYSICALINTERFACE.hwScreenBrightness', phys?.properties.get('hwScreenBrightness'))
	phys.children.forEach((c, i) => {
		if (c.type === 'POT') show(`POT[${i}].potLevel`, c.properties.get('potLevel'))
	})
	root.children.forEach((c, i) => {
		if (c.type === 'HEADPHONE') {
			show(`HEADPHONE[${i}].headphoneColour`, c.properties.get('headphoneColour'))
			show(`HEADPHONE[${i}].headphoneType`, c.properties.get('headphoneType'))
		}
		if (c.type === 'INPUTSOURCE' && [0, 1, 2, 3].includes(val(c, 'inputId'))) {
			show(`INPUTSOURCE[${i}] id=${val(c, 'inputId')}.inputColour`, c.properties.get('inputColour'))
		}
	})
	const gui = device.guiPath && root.getByPath(device.guiPath)
	for (const n of ['screenBrightness', 'activeButtonsBrightness', 'inactiveButtonsBrightness', 'metering']) {
		show(`GUI.${n}`, gui?.properties.get(n))
	}
	const enc = root.children.find((c) => c.type === 'ENCODER')
	if (enc) show('ENCODER.encoderColour', enc.properties.get('encoderColour'))
	const test = root.children.find((c) => c.type === 'TEST')
	if (test) show('TEST.allLEDSWhite', test.properties.get('allLEDSWhite'))
	process.exit(0)
})

process.on('SIGTERM', () => process.exit(0))
setTimeout(() => { console.log('timeout'); process.exit(1) }, 12000).unref()
device.start()
