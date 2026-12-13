import AppKit
import SwiftUI

/// Stippled blue cloudscapes for the Settings banners, generated in code. One
/// point per dot, drawn without smoothing, so they stay crisp on Retina.
enum CloudArt {
    /// Rows write disjoint pixels, so sharing the buffer across
    /// `concurrentPerform` workers is safe; the type erases the compiler's
    /// conservative pointer non-Sendable diagnostic without changing ownership.
    private struct PixelBuffer: @unchecked Sendable {
        let base: UnsafeMutablePointer<UInt8>
    }

    @MainActor private static var cache: [String: NSImage] = [:]

    @MainActor
    static func image(width: Int, height: Int, seed: Int) -> NSImage {
        let key = "\(width)x\(height)-\(seed)"
        if let cached = cache[key] { return cached }
        guard width > 0, height > 0, let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: width * 4, bitsPerPixel: 32
        ), let data = rep.bitmapData else { return NSImage() }

        let h = Double(height)
        let w = Double(width)
        let puffs = cumulus(width: w, height: h, seed: seed)

        // Only a handful of the 52 billows can cover a pixel. Bucket them by
        // conservative bounds (still in their original order) so the per-pixel
        // inner loop checks exactly the same circles as before, just without
        // the dozens that are certainly outside this cell. The lookup point is
        // warped by at most 8pt on each axis, so the buckets include that reach.
        let cellSize = 32
        let gridWidth = max(1, (width + cellSize - 1) / cellSize)
        let gridHeight = max(1, (height + cellSize - 1) / cellSize)
        var puffCells = Array(repeating: [Int](), count: gridWidth * gridHeight)
        let warpReach = 8.0
        for (index, puff) in puffs.enumerated() {
            let reach = puff.r + warpReach
            let minX = max(0, Int(((puff.x - reach) / Double(cellSize)).rounded(.down)))
            let maxX = min(gridWidth - 1, Int(((puff.x + reach) / Double(cellSize)).rounded(.down)))
            let minY = max(0, Int(((puff.y - reach) / Double(cellSize)).rounded(.down)))
            let maxY = min(gridHeight - 1, Int(((puff.y + reach) / Double(cellSize)).rounded(.down)))
            guard minX <= maxX, minY <= maxY else { continue }
            for cellY in minY...maxY {
                for cellX in minX...maxX {
                    puffCells[cellY * gridWidth + cellX].append(index)
                }
            }
        }

        let completedPuffCells = puffCells
        // Rows are independent deterministic pixels. Generating them
        // concurrently keeps the artwork bit-for-bit identical while taking
        // the first Settings paint off the single-core critical path.
        let pixels = PixelBuffer(base: data)
        DispatchQueue.concurrentPerform(iterations: height) { y in
            let data = pixels.base
            for x in 0..<width {
                let u = Double(x) / w
                let v = Double(y) / h
                // Scallop the outlines so the circles don't read as circles.
                let warpX = Double(x) + (noise(Double(x) * 0.05, Double(y) * 0.05, seed &+ 3) - 0.5) * 16
                let warpY = Double(y) + (noise(Double(x) * 0.05, Double(y) * 0.05, seed &+ 4) - 0.5) * 16

                var best = 0.0
                var brightness = 0.0
                let cellX = min(x / cellSize, gridWidth - 1)
                let cellY = min(y / cellSize, gridHeight - 1)
                for puffIndex in completedPuffCells[cellY * gridWidth + cellX] {
                    let puff = puffs[puffIndex]
                    let dx = (warpX - puff.x) / puff.r
                    let dy = (warpY - puff.y) / puff.r
                    let distance = dx * dx + dy * dy
                    guard distance < 1 else { continue }
                    let dome = (1 - distance).squareRoot()
                    let height = dome * puff.r
                    if height > best {
                        best = height
                        // Lit from the upper left.
                        brightness = max(0, -0.45 * dx - 0.62 * dy + 0.64 * dome)
                    }
                }

                var density: Double
                if best > 0 {
                    let grain = fbm(Double(x) * 0.09, Double(y) * 0.09, seed &+ 9)
                    density = min(1, 0.1 + 0.95 * pow(brightness, 1.15) + (grain - 0.5) * 0.35)
                } else {
                    // Long wisps drifting in from the sides.
                    let bend = fbm(u * 2, v * 3, seed &+ 5) * 0.55
                    let streak = fbm(u * 2.4, (v + bend) * 11, seed &+ 6)
                    let reach = pow(abs(2 * u - 1), 1.7)
                    density = smooth(0.46, 0.78, streak) * reach * 0.8
                }

                let lit = hash(x, y, seed &+ 31) < density
                let offset = y * width * 4 + x * 4
                if lit {
                    let shade = 0.84 + 0.16 * hash(x &+ 5, y, seed)
                    data[offset] = UInt8(214 * shade)
                    data[offset + 1] = UInt8(214 * shade)
                    data[offset + 2] = UInt8(255 * shade)
                } else {
                    let depth = 0.88 + 0.12 * v
                    data[offset] = UInt8(22 * depth)
                    data[offset + 1] = UInt8(22 * depth)
                    data[offset + 2] = UInt8(232 * depth)
                }
                data[offset + 3] = 255
            }
        }
        // A few small four-point stars in the open sky.
        if width > 200 {
            for index in 0..<7 {
                let sx = Int(hash(index, 1, seed) * w)
                let sy = Int(hash(index, 2, seed) * h * 0.5)
                for delta in -4...4 {
                    plot(data, width, height, sx + delta, sy)
                    plot(data, width, height, sx, sy + delta)
                }
            }
        }

        let image = NSImage(size: NSSize(width: width, height: height))
        image.addRepresentation(rep)
        cache[key] = image
        return image
    }

    private struct Puff { let x: Double; let y: Double; let r: Double }

    /// Billows banked into the two bottom corners, biggest at the outside.
    private static func cumulus(width: Double, height: Double, seed: Int) -> [Puff] {
        var puffs: [Puff] = []
        let unit = height
        for side in 0..<2 {
            for index in 0..<26 {
                let along = Double(index) / 26
                let jitterX = hash(index, side, seed &+ 41)
                let jitterY = hash(index, side, seed &+ 42)
                let size = hash(index, side, seed &+ 43)
                let reach = along * unit * 1.25
                let x = side == 0 ? reach - unit * 0.1 + jitterX * unit * 0.2 : width - reach + unit * 0.1 - jitterX * unit * 0.2
                let drop = along * along * unit * 0.62
                let y = height - unit * 0.34 * (1 - along) + drop * 0.5 + jitterY * unit * 0.26 - unit * 0.05
                let r = unit * (0.3 - 0.2 * along) * (0.65 + 0.6 * size)
                puffs.append(Puff(x: x, y: y, r: max(3, r)))
            }
        }
        return puffs
    }

    private static func plot(_ data: UnsafeMutablePointer<UInt8>, _ width: Int, _ height: Int, _ x: Int, _ y: Int) {
        guard x >= 0, y >= 0, x < width, y < height else { return }
        let offset = y * width * 4 + x * 4
        data[offset] = 200; data[offset + 1] = 200; data[offset + 2] = 255
    }

    private static func smooth(_ low: Double, _ high: Double, _ value: Double) -> Double {
        let t = min(1, max(0, (value - low) / (high - low)))
        return t * t * (3 - 2 * t)
    }

    private static func hash(_ x: Int, _ y: Int, _ seed: Int) -> Double {
        var value = UInt64(truncatingIfNeeded: x &* 374_761_393 &+ y &* 668_265_263 &+ seed &* 2_147_483_647)
        value = (value ^ (value >> 13)) &* 1_274_126_177
        value = (value ^ (value >> 16)) &* 2_246_822_519
        value ^= value >> 15
        return Double(value & 0xFFFF) / 65535
    }

    private static func noise(_ x: Double, _ y: Double, _ seed: Int) -> Double {
        let xi = Int(x.rounded(.down))
        let yi = Int(y.rounded(.down))
        var fx = x - Double(xi)
        var fy = y - Double(yi)
        fx = fx * fx * (3 - 2 * fx)
        fy = fy * fy * (3 - 2 * fy)
        let top = hash(xi, yi, seed) * (1 - fx) + hash(xi + 1, yi, seed) * fx
        let bottom = hash(xi, yi + 1, seed) * (1 - fx) + hash(xi + 1, yi + 1, seed) * fx
        return top * (1 - fy) + bottom * fy
    }

    private static func fbm(_ x: Double, _ y: Double, _ seed: Int) -> Double {
        var amplitude = 0.5
        var frequency = 1.0
        var total = 0.0
        var scale = 0.0
        for octave in 0..<4 {
            total += noise(x * frequency, y * frequency, seed &+ octave) * amplitude
            scale += amplitude
            amplitude *= 0.5
            frequency *= 2
        }
        return total / scale
    }
}

struct CloudBanner<Overlay: View>: View {
    let width: CGFloat
    let height: CGFloat
    var seed = 3
    var radius: CGFloat = 14
    @ViewBuilder var overlay: () -> Overlay

    var body: some View {
        Image(nsImage: CloudArt.image(width: Int(width), height: Int(height), seed: seed))
            .interpolation(.none)
            .resizable()
            .frame(width: width, height: height)
            .overlay { overlay() }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// The black notch shape used in the banners and option thumbnails.
struct NotchMock: Shape {
    var bottomRadius: CGFloat = 26

    func path(in rect: CGRect) -> Path {
        UnevenRoundedRectangle(
            topLeadingRadius: 0,
            bottomLeadingRadius: bottomRadius,
            bottomTrailingRadius: bottomRadius,
            topTrailingRadius: 0,
            style: .continuous
        ).path(in: rect)
    }
}

/// A sample album tile; the banners never show the user's real media.
struct SampleArtwork: View {
    var size: CGFloat
    var radius: CGFloat = 6

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(LinearGradient(colors: [Color(hex: "#F59E0B"), Color(hex: "#7C3AED"), Color(hex: "#0EA5E9")], startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
    }
}

/// Now Playing card shared by the Shelf and Lock screen previews.
struct MockPlayer: View {
    var scale: CGFloat = 1

    var body: some View {
        VStack(spacing: 13 * scale) {
            HStack(spacing: 14 * scale) {
                SampleArtwork(size: 46 * scale)
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.s("Sample Track"))
                        .font(DroppyUI.font(14 * scale, .semibold))
                    Text(L10n.s("Sample Artist"))
                        .font(DroppyUI.font(13 * scale))
                        .foregroundStyle(DroppyUI.whiteForeground(0.65))
                }
                Spacer(minLength: 0)
                HStack(spacing: 2 * scale) {
                    ForEach(0..<5, id: \.self) { _ in
                        Circle().fill(Color(hex: "#F87171")).frame(width: 3 * scale, height: 3 * scale)
                    }
                }
            }
            HStack(spacing: 10 * scale) {
                Text("6:15")
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(DroppyUI.Opacity.a22))
                        Capsule().fill(.white).frame(width: proxy.size.width * 0.2)
                    }
                }
                .frame(height: 4 * scale)
                Text("-25:01")
            }
            .font(DroppyUI.font(11 * scale, .medium))
            .foregroundStyle(DroppyUI.whiteForeground(0.7))
            HStack(spacing: 28 * scale) {
                Image(systemName: "backward.fill")
                Image(systemName: "play.fill").font(.system(size: 26 * scale))
                Image(systemName: "forward.fill")
                Image(systemName: "laptopcomputer")
                    .font(DroppyUI.font(15 * scale))
                    .foregroundStyle(DroppyUI.whiteForeground(0.7))
            }
            .font(DroppyUI.font(22 * scale))
        }
        .foregroundStyle(.white)
    }
}

/// App tile in the banners and the store: a gradient square with a glyph.
struct SettingsTile: View {
    let symbol: String
    let colors: [Color]
    var size: CGFloat = 20
    var glyphScale: CGFloat = 0.55

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: symbol)
                    .font(DroppyUI.font(size * glyphScale, .semibold))
                    .foregroundStyle(.white)
            }
    }
}

extension SettingsTile {
    init(route: SettingsRoute, size: CGFloat = 20) {
        self.init(symbol: route.symbol, colors: route.tint, size: size)
    }
}
