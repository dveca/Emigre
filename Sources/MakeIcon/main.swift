// Role: Build-time tool that draws the app icon PNGs for iconutil.

import AppKit

// Draws the Emigre app icon as vector paths and writes the PNG sizes of an
// .iconset folder. install.sh turns that folder into AppIcon.icns with iconutil.
//	MakeIcon <output.iconset>

let arguments = CommandLine.arguments
guard arguments.count == 2, arguments[1].hasSuffix(".iconset") else {
	fputs("usage: MakeIcon <output.iconset>\n", stderr)
	exit(2)
}
let output = URL(fileURLWithPath: arguments[1], isDirectory: true)

/// Makes a color from a hex number.
///
/// - Parameters:
///   - hex: 0xRRGGBB.
///   - alpha: Opacity from 0 to 1.
/// - Returns: The color in the device RGB space.
func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
	NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
		blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

// A small deterministic random generator, so every build draws the same brushing.
struct Grain {
	var state: UInt64 = 0x9E37_79B9_7F4A_7C15

	/// Returns the next pseudo-random number.
	///
	/// - Returns: The next pseudo-random value from 0 to 1. The sequence is fixed, so every build draws the same brushed texture.
	mutating func next() -> CGFloat {
		state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
		return CGFloat(state >> 33) / CGFloat(UInt64(1) << 31)
	}
}

/// Runs drawing code with a colored shadow, which gives the neon look.
/// - Parameters:
///   - hex: The glow color as 0xRRGGBB.
///   - alpha: The glow opacity.
///   - blur: The glow radius in points.
///   - draw: The drawing to glow.
func withGlow(_ hex: UInt32, alpha: CGFloat, blur: CGFloat, _ draw: () -> Void) {
	NSGraphicsContext.saveGraphicsState()
	let glow = NSShadow()
	glow.shadowColor = color(hex, alpha)
	glow.shadowOffset = .zero
	glow.shadowBlurRadius = blur
	glow.set()
	draw()
	NSGraphicsContext.restoreGraphicsState()
}

/// Makes a circle path.
///
/// - Parameters:
///   - center: The middle of the circle.
///   - radius: Its radius.
/// - Returns: The circle as a path.
func circle(_ center: NSPoint, _ radius: CGFloat) -> NSBezierPath {
	NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
}

/// Makes the Command key symbol path.
///
/// - Parameters:
///   - center: The middle of the symbol.
///   - a: Half the side of the inner square.
///   - r: The radius of each loop.
/// - Returns: The Command key symbol as one path.
func commandGlyph(center: NSPoint, a: CGFloat, r: CGFloat) -> NSBezierPath {
	let c = a + r
	let path = NSBezierPath()
	for x in [-a, a] {
		path.move(to: NSPoint(x: center.x + x, y: center.y - c))
		path.line(to: NSPoint(x: center.x + x, y: center.y + c))
	}
	for y in [-a, a] {
		path.move(to: NSPoint(x: center.x - c, y: center.y + y))
		path.line(to: NSPoint(x: center.x + c, y: center.y + y))
	}
	// Each loop starts where a vertical side meets it and ends at a horizontal one.
	let loops: [(dx: CGFloat, dy: CGFloat, start: CGFloat, end: CGFloat, clockwise: Bool)] = [
		(c, c, 180, -90, true), (-c, c, 0, 270, false),
		(-c, -c, 0, -270, true), (c, -c, 180, 450, false)
	]
	for loop in loops {
		let middle = NSPoint(x: center.x + loop.dx, y: center.y + loop.dy)
		let start = loop.start * .pi / 180
		path.move(to: NSPoint(x: middle.x + cos(start) * r, y: middle.y + sin(start) * r))
		path.appendArc(withCenter: middle, radius: r, startAngle: loop.start, endAngle: loop.end,
			clockwise: loop.clockwise)
	}
	return path
}

/// Draws the whole icon into the current graphics context.
func drawIcon() {
	// The body: a rounded square inset to the standard 824 point grid.
	let body = NSRect(x: 100, y: 100, width: 824, height: 824)
	let shape = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
	let center = NSPoint(x: 512, y: 512)

	// Drop shadow under the tile.
	NSGraphicsContext.saveGraphicsState()
	let shadow = NSShadow()
	shadow.shadowColor = color(0x000000, 0.45)
	shadow.shadowOffset = NSSize(width: 0, height: -12)
	shadow.shadowBlurRadius = 28
	shadow.set()
	color(0x1A1E24).setFill()
	shape.fill()
	NSGraphicsContext.restoreGraphicsState()

	// Anodized slate titanium: a cool vertical gradient with brushed hairlines.
	NSGraphicsContext.saveGraphicsState()
	shape.addClip()
	NSGradient(colors: [color(0x56606B), color(0x343B44), color(0x1C2128)],
		atLocations: [0, 0.5, 1], colorSpace: .sRGB)?.draw(in: body, angle: -90)
	var grain = Grain()
	var y: CGFloat = 100
	while y < 924 {
		let light = grain.next() > 0.5
		let alpha = 0.015 + grain.next() * 0.05
		(light ? color(0xFFFFFF, alpha) : color(0x000000, alpha * 1.4)).setFill()
		let height = 0.8 + grain.next() * 1.8
		NSRect(x: 100, y: y, width: 824, height: height).fill()
		y += height + grain.next() * 2.2
	}
	// A soft sheen across the upper left, like light on brushed metal.
	NSGradient(colors: [color(0xFFFFFF, 0.16), color(0xFFFFFF, 0)], atLocations: [0, 1], colorSpace: .sRGB)?
		.draw(fromCenter: NSPoint(x: 330, y: 820), radius: 0, toCenter: NSPoint(x: 330, y: 820), radius: 620,
			options: [])
	// Shade behind the loupe so it reads as set into the plate.
	NSGradient(colors: [color(0x000000, 0.5), color(0x000000, 0)], atLocations: [0.55, 1], colorSpace: .sRGB)?
		.draw(fromCenter: center, radius: 0, toCenter: center, radius: 400, options: [])
	NSGraphicsContext.restoreGraphicsState()

	// The metallic rim: a bevelled ring along the edge, bright at the top.
	let rim = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
	rim.append(NSBezierPath(roundedRect: body.insetBy(dx: 14, dy: 14), xRadius: 171, yRadius: 171))
	rim.windingRule = .evenOdd
	NSGradient(colors: [color(0xE4EAF0), color(0x8A949F), color(0x4B535D), color(0xA7B0BA)],
		atLocations: [0, 0.35, 0.7, 1], colorSpace: .sRGB)?.draw(in: rim, angle: -90)
	color(0x0B0E12, 0.7).setStroke()
	let inner = NSBezierPath(roundedRect: body.insetBy(dx: 14, dy: 14), xRadius: 171, yRadius: 171)
	inner.lineWidth = 2.5
	inner.stroke()

	// The loupe: dark glass inside an illuminated cyan ring.
	let lensRadius: CGFloat = 292
	NSGraphicsContext.saveGraphicsState()
	circle(center, lensRadius).addClip()
	NSGradient(colors: [color(0x0E3346), color(0x07161F), color(0x03090D)],
		atLocations: [0, 0.65, 1], colorSpace: .sRGB)?
		.draw(fromCenter: center, radius: 0, toCenter: center, radius: lensRadius, options: [])
	// Glass reflection in the upper left.
	NSGradient(colors: [color(0xFFFFFF, 0.14), color(0xFFFFFF, 0)], atLocations: [0, 1], colorSpace: .sRGB)?
		.draw(in: NSBezierPath(ovalIn: NSRect(x: 260, y: 560, width: 420, height: 230)), angle: -90)
	NSGraphicsContext.restoreGraphicsState()

	// Reticle: minor ticks every 10 degrees, major ticks at the four points.
	let ticks = NSBezierPath()
	for step in 0..<36 where step % 9 != 0 {
		let angle = CGFloat(step) * 10 * .pi / 180
		ticks.move(to: NSPoint(x: center.x + cos(angle) * 244, y: center.y + sin(angle) * 244))
		ticks.line(to: NSPoint(x: center.x + cos(angle) * (step % 3 == 0 ? 222 : 232),
			y: center.y + sin(angle) * (step % 3 == 0 ? 222 : 232)))
	}
	ticks.lineWidth = 5
	ticks.lineCapStyle = .round
	color(0x39DFFF, 0.55).setStroke()
	ticks.stroke()

	let cross = NSBezierPath()
	for step in 0..<4 {
		let angle = CGFloat(step) * .pi / 2
		cross.move(to: NSPoint(x: center.x + cos(angle) * 206, y: center.y + sin(angle) * 206))
		cross.line(to: NSPoint(x: center.x + cos(angle) * 340, y: center.y + sin(angle) * 340))
	}
	cross.lineWidth = 14
	cross.lineCapStyle = .round

	let ring = circle(center, lensRadius)
	ring.lineWidth = 24
	let innerRing = circle(center, 256)
	innerRing.lineWidth = 3

	withGlow(0x19D3FF, alpha: 0.95, blur: 42) {
		color(0x19D3FF).setStroke()
		ring.stroke()
		cross.stroke()
	}
	withGlow(0x19D3FF, alpha: 0.6, blur: 14) {
		color(0x7CEBFF).setStroke()
		ring.lineWidth = 8
		ring.stroke()
		cross.lineWidth = 5
		cross.stroke()
	}
	color(0x39DFFF, 0.45).setStroke()
	innerRing.stroke()

	// The Command glyph, lit from inside.
	let glyph = commandGlyph(center: center, a: 56, r: 52)
	glyph.lineCapStyle = .round
	glyph.lineJoinStyle = .round
	glyph.lineWidth = 30
	withGlow(0x2FE0FF, alpha: 1, blur: 36) {
		color(0x2FE0FF).setStroke()
		glyph.stroke()
	}
	withGlow(0x2FE0FF, alpha: 0.8, blur: 10) {
		color(0xEAFCFF).setStroke()
		glyph.lineWidth = 22
		glyph.stroke()
	}
}

/// Renders the icon at one size.
/// - Parameters:
///   - pixels: The width and height in pixels.
///   - url: Where to write the PNG.
/// - Throws: A Cocoa error if the bitmap cannot be made or written.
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
