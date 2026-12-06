import AppKit

// Draws the DVDaemon app icon as vector paths and writes the PNG sizes of an
// .iconset folder. install.sh turns that folder into AppIcon.icns with iconutil.
//	MakeIcon <output.iconset>

let arguments = CommandLine.arguments
guard arguments.count == 2, arguments[1].hasSuffix(".iconset") else {
	fputs("usage: MakeIcon <output.iconset>\n", stderr)
	exit(2)
}
let output = URL(fileURLWithPath: arguments[1], isDirectory: true)

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
	NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
		blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

// All coordinates are on the 1024 point macOS icon grid (origin bottom left).
func drawIcon() {
	// The body: a rounded square inset to the standard 824 point grid.
	let body = NSRect(x: 100, y: 100, width: 824, height: 824)
	let shape = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)

	NSGraphicsContext.saveGraphicsState()
	let shadow = NSShadow()
	shadow.shadowColor = color(0x000000, 0.35)
	shadow.shadowOffset = NSSize(width: 0, height: -10)
	shadow.shadowBlurRadius = 24
	shadow.set()
	color(0x2B2F8F).setFill()
	shape.fill()
	NSGraphicsContext.restoreGraphicsState()

	NSGraphicsContext.saveGraphicsState()
	shape.addClip()
	NSGradient(colors: [color(0x5B8CFF), color(0x3D4FD6), color(0x2A2478)],
		atLocations: [0, 0.55, 1], colorSpace: .sRGB)?.draw(in: body, angle: -90)
	// A soft highlight on the upper half.
	NSGradient(starting: color(0xFFFFFF, 0.22), ending: color(0xFFFFFF, 0))?
		.draw(in: NSRect(x: 100, y: 512, width: 824, height: 412), angle: -90)
	// Faint key outlines in the background: the hotkeys.
	color(0xFFFFFF, 0.08).setStroke()
	for (x, y) in [(170.0, 190.0), (330.0, 190.0), (650.0, 760.0), (790.0, 620.0)] {
		let key = NSBezierPath(roundedRect: NSRect(x: x, y: y, width: 120, height: 120), xRadius: 26, yRadius: 26)
		key.lineWidth = 10
		key.stroke()
	}
	NSGraphicsContext.restoreGraphicsState()

	// The magnifier: zoom.
	let center = NSPoint(x: 462, y: 560)
	let radius: CGFloat = 196
	NSGraphicsContext.saveGraphicsState()
	let glyphShadow = NSShadow()
	glyphShadow.shadowColor = color(0x10124A, 0.45)
	glyphShadow.shadowOffset = NSSize(width: 0, height: -8)
	glyphShadow.shadowBlurRadius = 16
	glyphShadow.set()

	let lens = NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius,
		width: radius * 2, height: radius * 2))
	color(0xFFFFFF, 0.16).setFill()
	lens.fill()

	let angle = -CGFloat.pi / 4
	let handle = NSBezierPath()
	handle.move(to: NSPoint(x: center.x + cos(angle) * (radius + 20), y: center.y + sin(angle) * (radius + 20)))
	handle.line(to: NSPoint(x: center.x + cos(angle) * (radius + 230), y: center.y + sin(angle) * (radius + 230)))
	handle.lineWidth = 92
	handle.lineCapStyle = .round
	color(0xFFFFFF).setStroke()
	handle.stroke()

	lens.lineWidth = 58
	lens.stroke()

	let plus = NSBezierPath()
	plus.move(to: NSPoint(x: center.x - 92, y: center.y))
	plus.line(to: NSPoint(x: center.x + 92, y: center.y))
	plus.move(to: NSPoint(x: center.x, y: center.y - 92))
	plus.line(to: NSPoint(x: center.x, y: center.y + 92))
	plus.lineWidth = 52
	plus.lineCapStyle = .round
	plus.stroke()
	NSGraphicsContext.restoreGraphicsState()
}

func writePNG(pixels: Int, to url: URL) throws {
	guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
		bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
		bytesPerRow: 0, bitsPerPixel: 0), let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
		throw CocoaError(.fileWriteUnknown)
	}
	bitmap.size = NSSize(width: pixels, height: pixels)
	NSGraphicsContext.saveGraphicsState()
	NSGraphicsContext.current = context
	context.imageInterpolation = .high
	context.shouldAntialias = true
	NSColor.clear.setFill()
	NSRect(x: 0, y: 0, width: pixels, height: pixels).fill()
	let scale = CGFloat(pixels) / 1024
	let transform = NSAffineTransform()
	transform.scale(by: scale)
	transform.concat()
	drawIcon()
	context.flushGraphics()
	NSGraphicsContext.restoreGraphicsState()
	guard let data = bitmap.representation(using: .png, properties: [:]) else {
		throw CocoaError(.fileWriteUnknown)
	}
	try data.write(to: url)
}

// The names iconutil expects.
let sizes: [(name: String, pixels: Int)] = [
	("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
	("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
	("icon_512x512", 512), ("icon_512x512@2x", 1024)
]

do {
	try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
	for size in sizes {
		try writePNG(pixels: size.pixels, to: output.appendingPathComponent(size.name + ".png"))
	}
} catch {
	fputs("MakeIcon: \(error.localizedDescription)\n", stderr)
	exit(1)
}
