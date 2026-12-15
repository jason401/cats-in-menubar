import Cocoa
import ImageIO

/// Each cat owns its artwork. No runtime recoloring or rectangular coat masks.
enum SpriteAtlas {
    /// One sprite sheet per artwork set: 256 equal cells (8 x 32), unused cells empty.
    /// The build also writes copies already shrunk for the menu bar: `sheet-<density>x-<size>.png`.
    struct Sheet: Decodable {
        struct Frame: Decodable { var lift: Double; var left: Double; var right: Double }
        var columns: Int, rows: Int, cellWidth: Int, cellHeight: Int
        var headX: Double, ground: Double
        var pixelsPerPoint: Double
        var walkStride: Double, creepStride: Double
        var referenceMs: [String: Double]
        var animations: [String: [Int]]
        var frames: [Frame]
        var variants: [String: [Int]]
    }
    private static let folder = Bundle.main.resourceURL?.appendingPathComponent("Cats")
    private static var sheets: [String: Sheet] = [:]
    static func sheet(_ name: String) -> Sheet? {
        if let known = sheets[name] { return known }
        guard let url = folder?.appendingPathComponent("\(name)/sheet.json"), let data = try? Data(contentsOf: url),
              let sheet = try? JSONDecoder().decode(Sheet.self, from: data) else { return nil }
        sheets[name] = sheet
        return sheet
    }
    private static func sheet(for coat: Int) -> Sheet? { artworkName(for: coat).flatMap(sheet) }
    static var frameCount: Int { sheet(for: 0)?.frames.count ?? 0 }
    static let cellCount = 256
    /// Every behavior's cells, in play order, from the sheet's own table of contents (`animations` in sheet.json).
    /// Code asks for poses by name, so artwork can be reordered or given more frames without touching code.
    enum Pose: String, CaseIterable {
        case stand, idle, walk, run, turn, sitDown, sit, loafDown, loaf, sleepDown, sleep
        case groom, stretch, yawn, crouch, creep, wiggle, pounce, bat, held, pawLift
    }
    static func cells(_ pose: Pose, coat: Int) -> [Int] { sheet(for: coat)?.animations[pose.rawValue] ?? [] }
    /// The `step`th cell of a pose, wrapping around; cell 0 if the artwork is missing.
    static func cell(_ pose: Pose, _ step: Int, coat: Int) -> Int {
        let list = cells(pose, coat: coat)
        return list.isEmpty ? 0 : list[step % list.count]
    }
    private static var owners: [String: [Int: (pose: Pose, step: Int)]] = [:]
    /// Which pose a cell belongs to, and its place in that pose.
    static func pose(of cell: Int, coat: Int) -> (pose: Pose, step: Int)? {
        guard let name = artworkName(for: coat), let sheet = sheet(name) else { return nil }
        if owners[name] == nil {
            var map: [Int: (pose: Pose, step: Int)] = [:]
            for pose in Pose.allCases { for (step, cell) in (sheet.animations[pose.rawValue] ?? []).enumerated() { map[cell] = (pose, step) } }
            owners[name] = map
        }
        return owners[name]?[cell]
    }
    static func walkStride(for coat: Int) -> Double { sheet(for: coat)?.walkStride ?? 12 }
    private static let resolvedCoats: [String] = {
        guard let url = folder?.appendingPathComponent("coats.json"), let data = try? Data(contentsOf: url),
              let names = try? JSONDecoder().decode([String].self, from: data), names.count == 8 else { return [] }
        return names
    }()
    static func artworkName(for coat: Int) -> String? { resolvedCoats.indices.contains(coat) ? resolvedCoats[coat] : nil }
    static var available: Bool {
        guard let folder, resolvedCoats.count == 8 else { return false }
        return Set(resolvedCoats).allSatisfy { name in
            let named = Pose.allCases.compactMap { sheet(name)?.animations[$0.rawValue] }
            guard let sheet = sheet(name), sheet.frames.count <= cellCount, sheet.columns == 8, sheet.rows == 32,
                  sheet.pixelsPerPoint > 0, sheet.walkStride > 0, sheet.creepStride > 0, named.count == Pose.allCases.count,
                  named.allSatisfy({ !$0.isEmpty && $0.allSatisfy(sheet.frames.indices.contains) }),
                  Set(named.joined()).count == named.joined().count else { return false }
            return (["sheet.png"] + sheet.variants.keys.map { "sheet-\($0).png" }).allSatisfy {
                FileManager.default.fileExists(atPath: folder.appendingPathComponent("\(name)/\($0)").path)
            }
        }
    }
    // Leg frames advance with distance walked, so feet never slide: slow down and the legs slow down too.
    // Strides scale with cat size like travel speed does, so every size keeps the same rhythm
    static var walkStride: Double { walkStride(for: 0) }
    static let runStride = 29.0
    static var runFPS: Double { Double(cells(.run, coat: 0).count) * 58 / runStride }

    static func duration(_ pose: Pose, coat: Int) -> Double {
        guard let ms = sheet(for: coat)?.referenceMs[pose.rawValue], ms > 0 else { return 1 }
        return ms / 1000
    }

    // Each segment keeps its own timing, including when the rest ladder plays backwards.
    static func transitionEnds(_ sequence: [Int], coat: Int) -> [Double] {
        var elapsed = 0.0
        return sequence.map { index in
            if let pose = pose(of: index, coat: coat)?.pose {
                switch pose {
                case .sit, .loaf: elapsed += 0.09
                default: elapsed += duration(pose, coat: coat) / Double(cells(pose, coat: coat).count)
                }
            }
            return elapsed
        }
    }

    struct Entry {
        let cells: [Int]
        let ends: [Double]
        var duration: Double { ends.last ?? 0 }
        init(from old: Cat, to new: Cat) {
            cells = transition(from: frameIndex(old), to: frameIndex(new), coat: new.coat)
            ends = transitionEnds(cells, coat: new.coat)
        }
    }

    static func frameIndex(_ cat: Cat) -> Int {
        if !cat.dangling, cat.elapsed < 0, let entry = cat.entry,
           let step = entry.ends.firstIndex(where: { cat.elapsed + entry.duration < $0 }) {
            return entry.cells[step]
        }
        func at(_ pose: Pose, _ step: Int) -> Int { cell(pose, step, coat: cat.coat) }
        func count(_ pose: Pose) -> Int { max(1, cells(pose, coat: cat.coat).count) }
        func seconds(_ pose: Pose) -> Double { duration(pose, coat: cat.coat) }
        func loop(_ pose: Pose, period: Double? = nil) -> Int {
            let phase = max(0, cat.elapsed).truncatingRemainder(dividingBy: period ?? seconds(pose))
            return once(pose, elapsed: phase, period: period)
        }
        func once(_ pose: Pose, elapsed: Double, period: Double? = nil) -> Int {
            let n = count(pose)
            let progress = max(0, elapsed) / (period ?? seconds(pose))
            return at(pose, min(n - 1, Int(progress * Double(n))))
        }
        func cycle(_ pose: Pose, _ stride: Double) -> Int { at(pose, Int(max(0, cat.gait) / (stride * cat.size.scale) * Double(count(pose)))) }
        let stopped = abs(cat.velocity) < 1.5 * cat.size.scale
        let stand = at(.stand, 0)
        let idle = cat.elapsed > 1 && cat.turnCooldown <= 0 ? loop(.idle) : stand
        let walking = stopped ? idle : cycle(.walk, walkStride(for: cat.coat))
        let running = stopped ? stand : cycle(.run, runStride)
        if cat.escaping { return loop(.held, period: 0.5) }
        switch cat.action {
        case .sleeping: return loop(.sleep)
        case .loafing: return at(.loaf, 0)
        case .sitting:
            let yawn = max(0, cat.elapsed - 4).truncatingRemainder(dividingBy: 12)
            return cat.elapsed > 4 && yawn < seconds(.yawn) ? once(.yawn, elapsed: yawn) : at(.sit, 0)
        case .held: return loop(.held, period: abs(cat.swing) > 5 ? 0.5 : nil)
        case .grooming: return loop(.groom)
        case .stretching: return once(.stretch, elapsed: cat.elapsed)
        case .stalking:
            if cat.wiggle > 0 { return loop(.wiggle) }
            if stopped { return loop(.crouch) }
            return cycle(.creep, sheet(for: cat.coat)?.creepStride ?? walkStride)
        case .pouncing: return once(.pounce, elapsed: cat.elapsed)
        case .hopping:
            // Running to (or from) a far tower, then the jump itself.
            guard let q = cat.hopJump else { return cycle(.run, runStride) }
            return at(.pounce, min(count(.pounce) - 1, Int(q * Double(count(.pounce)))))
        case .walking: return walking
        case .running, .chasing, .goingHome: return abs(cat.velocity) > 18 * cat.size.scale ? running : walking
        case .playing:
            // One swipe right after hitting the ball, then sit and watch; crouch again just before the next swipe.
            let sinceBat = cat.phase - cat.batAt
            // At 8 fps a 300 ms swipe would lose half its poses. Keep physics at real time.
            let swipe = max(seconds(.bat), cat.batFrameInterval * Double(count(.bat)))
            if sinceBat < swipe { return once(.bat, elapsed: sinceBat, period: swipe) }
            if abs(cat.velocity) > 20 * cat.size.scale { return running }
            if !stopped { return walking }
            let lift = seconds(.pawLift)
            if sinceBat < swipe + lift {
                return once(.pawLift, elapsed: swipe + lift - sinceBat)
            }
            if cat.ballInReach && cat.pounceCooldown > 0 {
                return cat.pounceCooldown <= lift ? once(.pawLift, elapsed: lift - cat.pounceCooldown) : at(.sit, 0)
            }
            if cat.pounceCooldown > 0.35 { return at(.sit, 0) }
            return loop(.crouch)
        }
    }
    // These poses already include their lead-in or must track a physical event.
    static func directPlayback(_ cat: Cat, frame: Int) -> Bool {
        cat.dangling || cat.action == .hopping || cat.action == .pouncing ||
        cat.action == .stretching || cat.action == .grooming ||
        cat.entry != nil || (cat.action == .playing &&
            (group(frame, coat: cat.coat) == .bat || group(frame, coat: cat.coat) == .pawLift))
    }

    /// Rest poses are connected by their actual in-between art.
    static func transition(from: Int, to: Int, coat: Int) -> [Int] {
        // How far down the rest ladder a pose is: standing, sitting, loafing, asleep.
        func rank(_ cell: Int) -> Int {
            switch pose(of: cell, coat: coat)?.pose {
            case .sit, .loafDown, .groom, .yawn, .bat, .pawLift: return 1
            case .loaf, .sleepDown: return 2
            case .sleep: return 3
            default: return 0 }
        }
        let a = rank(from), b = rank(to)
        guard a != b else { return [] }
        let links = [cells(.sitDown, coat: coat) + cells(.sit, coat: coat), cells(.loafDown, coat: coat) + cells(.loaf, coat: coat), cells(.sleepDown, coat: coat)]
        if a < b { return (a..<b).flatMap { links[$0] } }
        return (b..<a).reversed().flatMap { Array(links[$0].reversed()) }
    }
    /// Screen pixels per point of the menu bar display, as one of the two baked densities.
    static var density: Int { screenScale >= 1.5 ? 2 : 1 }
    static func variant(for size: CatSize, density: Int) -> String { "\(density)x-\(size.rawValue)" }
    private static var sheetImages: [String: CGImage] = [:]
    private static var cells: [String: NSImage] = [:]
    /// One cell of a sheet: the original (`variant` nil) in source pixels, or a menu bar copy sized in points.
    static func cell(_ index: Int, coat: Int, variant: String? = nil) -> NSImage? {
        guard let name = artworkName(for: coat), let sheet = sheet(name), index >= 0, index < sheet.columns * sheet.rows else { return nil }
        let key = "\(name)/\(variant ?? "full")/\(index)"
        if let known = cells[key] { return known }
        guard let cut = bitmap(index, coat: coat, variant: variant) else { return nil }
        let pixelsPerPoint = variant == nil ? 1 : CGFloat(Int(variant!.prefix(1)) ?? 1)
        let result = NSImage(cgImage: cut, size: NSSize(width: CGFloat(cut.width) / pixelsPerPoint, height: CGFloat(cut.height) / pixelsPerPoint))
        cells[key] = result
        return result
    }
    /// Keep PNG decoding and cropping independent of the screen's graphics context.
    static func bitmap(_ index: Int, coat: Int, variant: String? = nil) -> CGImage? {
        guard let name = artworkName(for: coat), let sheet = sheet(name),
              (0..<(sheet.columns * sheet.rows)).contains(index) else { return nil }
        let file = variant.map { "sheet-\($0).png" } ?? "sheet.png"
        let size = variant.flatMap { sheet.variants[$0] } ?? [sheet.cellWidth, sheet.cellHeight]
        guard size.count == 2, let image = sheetImage("\(name)/\(file)"),
              let cut = image.cropping(to: CGRect(x: index % sheet.columns * size[0], y: index / sheet.columns * size[1], width: size[0], height: size[1]))
        else { return nil }
        return cut
    }
    private static func sheetImage(_ path: String) -> CGImage? {
        if let known = sheetImages[path] { return known }
        guard let url = folder?.appendingPathComponent(path), let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        sheetImages[path] = image
        return image
    }
    /// Frames in the same cycle do not need a transition.
    static func group(_ frame: Int, coat: Int) -> Pose? {
        switch pose(of: frame, coat: coat)?.pose {
        case .stand, .idle: return .stand
        case .sitDown, .sit, .yawn: return .sit
        case .loafDown, .loaf: return .loaf
        case .sleepDown, .sleep: return .sleep
        case let other: return other
        }
    }
    // MARK: Ground and body position, measured from the art when the sheet is built
    /// Source pixels to raise a frame so its lowest paw stands on the ground line (232 px from the cell top).
    static func groundFix(_ index: Int, coat: Int) -> Double {
        guard let sheet = sheet(for: coat), sheet.frames.indices.contains(index) else { return 0 }
        return sheet.frames[index].lift
    }
    /// Where the visible body's middle is drawn, in points from the cat's position, for a given facing.
    static func bodyCenter(_ index: Int, cat: Cat, direction: Double) -> CGFloat {
        guard let sheet = sheet(for: cat.coat), sheet.frames.indices.contains(index) else { return 0 }
        let frame = sheet.frames[index]
        let middle = (frame.left + frame.right) / 2 - sheet.headX
        return CGFloat(direction) * (offsetFor(cat, cat.size.scale) + middle / sheet.pixelsPerPoint * cat.size.scale)
    }
    private static func offsetFor(_ cat: Cat, _ scale: CGFloat) -> CGFloat { cat.dangling ? 0 : 9 * scale }
    /// Pixels per point of the menu bar display (the overlay lives on the primary screen).
    static var screenScale: CGFloat { NSScreen.screens.first?.backingScaleFactor ?? 2 }

    @discardableResult static func draw(_ cat: Cat, at point: NSPoint, scale: CGFloat, frame override: Int? = nil, direction: Double? = nil, alpha: CGFloat = 1) -> Bool {
        let index = override ?? frameIndex(cat)
        guard let sheet = sheet(for: cat.coat), sheet.frames.indices.contains(index), var drawn = cell(index, coat: cat.coat) else { return false }
        var scale = scale * cat.size.scale
        var lift: CGFloat = 0
        if cat.action == .hopping, let jump = cat.hopJump {
            let q = CGFloat(jump)
            scale *= cat.hopIn ? 1 - 0.55 * q * q : 0.45 + 0.55 * q
            lift = sin(q * .pi) * 7
        } else if cat.action == .pouncing { lift = sin(min(1, cat.elapsed / duration(.pounce, coat: cat.coat)) * .pi) * 4.5 }
        let factor = scale / sheet.pixelsPerPoint
        let breathing: CGFloat = [.sleeping, .loafing].contains(cat.action) ? 1 + sin(cat.phase * 1.5) * 0.015 : 1
        // In the menu bar (scale 1) draw the cell from the sheet shrunk at build time for this screen and cat size,
        // snapped to the pixel grid; previews at other scales and the brief tower hop draw the original.
        let pixels = scale == cat.size.scale && (cat.action != .hopping || cat.hopJump == nil) ? CGFloat(density) : 0
        func snap(_ value: CGFloat) -> CGFloat { pixels > 0 ? (value * pixels).rounded() / pixels : value }
        // The cell bottom sits 24 source px below the ground line.
        let bottom = sheet.ground - Double(sheet.cellHeight) + sheet.frames[index].lift
        var rect = NSRect(x: snap(offsetFor(cat, scale) - sheet.headX * factor), y: snap(bottom * factor),
                          width: Double(sheet.cellWidth) * factor, height: Double(sheet.cellHeight) * factor)
        if pixels > 0, let small = cell(index, coat: cat.coat, variant: variant(for: cat.size, density: density)) {
            drawn = small
            rect.size = small.size
        }
        rect.size.height *= breathing
        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.translateX(by: snap(point.x), yBy: snap(point.y + lift * scale))
        transform.scaleX(by: direction ?? cat.direction, yBy: 1)
        if cat.dangling {
            // Keep the head/grab point fixed; both new dangling drawings sway with the existing spring.
            transform.translateX(by: 0, yBy: 24 * scale)
            transform.rotate(byDegrees: cat.heldLean * cat.direction * 12)
            transform.translateX(by: 0, yBy: -24 * scale)
        }
        transform.concat()
        NSGraphicsContext.current?.imageInterpolation = .high
        drawn.draw(in: rect, from: .zero, operation: .sourceOver, fraction: alpha)
        NSGraphicsContext.restoreGraphicsState()
        return true
    }
}
