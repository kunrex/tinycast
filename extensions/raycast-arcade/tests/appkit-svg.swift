import AppKit

func rasterize(_ svg: String) -> [UInt8] {
    guard let image = NSImage(data: Data(svg.utf8)) else {
        fatalError("AppKit could not decode SVG")
    }
    let width = Int(image.size.width)
    let height = Int(image.size.height)
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: width * 4, bitsPerPixel: 32
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGraphicsContext.current!.cgContext.clear(CGRect(x: 0, y: 0, width: width, height: height))
    image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
    NSGraphicsContext.restoreGraphicsState()
    return Array(UnsafeBufferPointer(start: bitmap.bitmapData!, count: bitmap.bytesPerRow * height))
}

let input = FileHandle.standardInput.readDataToEndOfFile()
let cases = try JSONDecoder().decode([[String: String]].self, from: input)
for (index, fixture) in cases.enumerated() {
    let actual = rasterize(fixture["actual"]!)
    let expected = rasterize(fixture["expected"]!)
    precondition(expected.contains { $0 != 0 }, "Reference must contain visible glyphs")
    if actual != expected {
        print("Fixture \(index): glyphs moved off the monospace grid")
        exit(1)
    }
}
print("AppKit raster grid checks passed: \(cases.count)")
