import Cocoa
import ImageIO

/// The CPU wheel as the AI Face board shows it: the round 240 x 240 LCD next to the Mac. The board has room
/// for more than the menu bar's template wheel, so this is its own drawing in the cats' style: a warm wooden
/// wheel with the same dark brown outline as the cat art, soft edges, and the cat at exactly twice its sheet
/// size on a contact shadow. Only the teeth turn; the background, band and shadow stay put between pictures,
/// so AI Face sends the board little more than the teeth and the cat.
enum WheelScene {
    static let size = 240
    static let frameBytes = size * size * 2
    static let center = NSPoint(x: 120, y: 120)
    /// Board pixels per sheet pixel. A whole number keeps the art's pixels on the board's grid, so the cat is
    /// as sharp as the 102 x 68 sheet allows (the sheet is all there is, no bigger original).
    static let catScale: CGFloat = 2
    /// Radii in board pixels: the band the cat runs on, the battery rims inside it, the teeth and outline.
    static let inner: CGFloat = 82, outer: CGFloat = 101.5, rim: CGFloat = 5, line: CGFloat = 1.5
    static let toothRoot: CGFloat = 97, toothTip: CGFloat = 111, toothWidth: CGFloat = 18
    /// Paws stand this far above the band's inner edge.
    static let groundLift: CGFloat = 3

    private static func rgb(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    /// Dark warm charcoal, so a black cat does not vanish, and a lighter back panel inside the wheel.
    static let background = rgb(0x17130F)
    static let panel = rgb(0x392F27)
    /// The cat art's own outline brown and wood tones around it.
    static let outline = rgb(0x4E3020)
    static let wood = rgb(0xC8925E)
    static let woodLight = rgb(0xE4BE8C)
    static let track = rgb(0x6E4A31)
    /// Battery colors a little softer than system green and red, next to the wood.
    static let green = rgb(0x7CC46A)
    static let red = rgb(0xE2685A)
    static let mono = rgb(0xF1DDBB)

    /// One picture as AI Face takes it: RGB565 little-endian, rows top to bottom, 115,200 bytes.
    static func frame(angle: Double, cell: Int, coat: Int, battery: WheelBattery) -> Data {
        rgb565(rgba(angle: angle, cell: cell, coat: coat, battery: battery))
    }
    /// The same picture as RGBA bytes, rows top to bottom.
    static func rgba(angle: Double, cell: Int, coat: Int, battery: WheelBattery) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        pixels.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            background.setFill(); NSRect(x: 0, y: 0, width: size, height: size).fill()
            panel.setFill(); disc(inner).fill()
            drawTeeth(angle: angle)
            drawBand(battery)
            drawShadow()
            drawCat(cell: cell, coat: coat)
            NSGraphicsContext.restoreGraphicsState()
        }
        return pixels
    }
    private static func disc(_ r: CGFloat) -> NSBezierPath {
        NSBezierPath(ovalIn: NSRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
    }
    /// The ring between two radii from 12 o'clock clockwise over `share` of a turn (1 = all around).
    private static func ring(_ r0: CGFloat, _ r1: CGFloat, share: Double = 1) {
        let share = min(1, max(0, share))
        guard share > 0 else { return }
        let band = NSBezierPath()
        band.windingRule = .evenOdd
        if share >= 1 {
            band.append(disc(r1)); band.append(disc(r0))
        } else {
            let start = CGFloat(TowerIcon.gaugeEnd(share: 0)), end = CGFloat(TowerIcon.gaugeEnd(share: share))
            band.appendArc(withCenter: center, radius: r1, startAngle: start, endAngle: end, clockwise: true)
            band.appendArc(withCenter: center, radius: r0, startAngle: end, endAngle: start, clockwise: false)
            band.close()
        }
        band.fill()
    }
    /// 12 short rounded teeth 30° apart, outlined like the cat; their roots hide under the band.
    private static func drawTeeth(angle: Double) {
        let teeth = NSBezierPath()
        for i in 0..<12 {
            let tooth = NSBezierPath(roundedRect: NSRect(x: toothRoot, y: -toothWidth / 2, width: toothTip - toothRoot, height: toothWidth),
                                     xRadius: 5, yRadius: 5)
            let turn = AffineTransform(rotationByDegrees: angle + Double(i) * 30)
            var place = AffineTransform(translationByX: center.x, byY: center.y); place.prepend(turn)
            tooth.transform(using: place)
            teeth.append(tooth)
        }
        outline.setStroke(); teeth.lineWidth = line * 2; teeth.stroke()
        wood.setFill(); teeth.fill()
    }
    /// The band inside an outline: two light rims around a track, all wood without a battery gauge; with
    /// one the track is dark and fills clockwise from the top.
    private static func drawBand(_ battery: WheelBattery) {
        outline.setFill(); ring(inner - line, outer + line)
        woodLight.setFill(); ring(inner, inner + rim); ring(outer - rim, outer)
        let r0 = inner + rim + line, r1 = outer - rim - line
        guard battery.rims else { wood.setFill(); ring(r0, r1); return }
        track.setFill(); ring(r0, r1)
        switch battery.ink { case .template: mono.setFill(); case .green: green.setFill(); case .red: red.setFill() }
        ring(r0, r1, share: battery.share)
    }
    /// A soft shadow where the paws meet the band.
    private static func drawShadow() {
        NSGraphicsContext.saveGraphicsState()
        disc(inner).addClip()
        let y = center.y - inner + groundLift
        for (width, alpha) in [(92.0, 0.12), (70.0, 0.16), (48.0, 0.2)] as [(CGFloat, CGFloat)] {
            NSColor(white: 0, alpha: alpha).setFill()
            NSBezierPath(ovalIn: NSRect(x: center.x - width / 2, y: y - 5, width: width, height: 10)).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
    }
    /// The cell with its paws just above the band and its body centered, placed on whole board pixels.
    private static func drawCat(cell index: Int, coat: Int) {
        guard let name = SpriteAtlas.artworkName(for: coat), let sheet = SpriteAtlas.sheet(name),
              sheet.frames.indices.contains(index), let image = SpriteAtlas.cell(index, coat: coat) else { return }
        // Center on the pose's first cell so the body does not jitter from cell to cell.
        let pose = SpriteAtlas.pose(of: index, coat: coat)
        let anchor = pose.map { SpriteAtlas.cell($0.pose, 0, coat: coat) } ?? index
        let frame = sheet.frames[sheet.frames.indices.contains(anchor) ? anchor : index]
        let middle = CGFloat(frame.left + frame.right) / 2
        let ground = center.y - inner + groundLift
        let rect = NSRect(x: (center.x - middle * catScale).rounded(),
                          y: (ground + CGFloat(sheet.ground - Double(sheet.cellHeight) + sheet.frames[index].lift) * catScale).rounded(),
                          width: CGFloat(sheet.cellWidth) * catScale, height: CGFloat(sheet.cellHeight) * catScale)
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
    }
    /// The same RGBA bytes as an image, for a JPEG.
    static func image(_ rgba: [UInt8]) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        return CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
    /// Opaque RGBA (the background fills every pixel) to RGB565, low byte first.
    static func rgb565(_ rgba: [UInt8]) -> Data {
        var out = Data(count: rgba.count / 2)
        out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
            for i in 0..<rgba.count / 4 {
                let v = UInt16(rgba[i * 4] >> 3) << 11 | UInt16(rgba[i * 4 + 1] >> 2) << 5 | UInt16(rgba[i * 4 + 2] >> 3)
                dst[i * 2] = UInt8(v & 0xFF); dst[i * 2 + 1] = UInt8(v >> 8)
            }
        }
        return out
    }
}

/// How each board picture goes, by AI Face's own rule (its app/macos/StreamEncoder.swift and docs/STREAMING_V3.md):
/// raw RGB565, of which AI Face sends only the changed 16 x 16 tiles, while little changes; one JPEG per picture while
/// most tiles change. Turning teeth change the whole teeth ring, ~30 KB of raw tiles a picture, which AI Face's
/// ~370 KB/s raw path carries only about 12 times a second; as a JPEG the same picture is ~11 KB, 24 a second with room.
struct FaceEncoder {
    static let tile = 16
    static let target = 12 * 1024          // bytes per JPEG the quality aims at
    static let jpegMax = 32768             // the board's limit; bigger pictures go raw
    static let qualities = 10...85         // in hundredths
    static let initialQuality = 55         // the wheel's running pictures are ~11 KB at 0.55, so it starts on target
    static let step = 5
    static let toJPEG = (frames: 2, share: 0.12)
    static let toRaw = (frames: 15, share: 0.06)
    static let maxRefused = 3              // JPEGs refused in a row before this stream goes raw

    /// Tiles with any pixel on the round screen (240 across), as AI Face counts them.
    static let visible: [(x: Int, y: Int)] = stride(from: 0, to: WheelScene.size, by: tile).flatMap { ty in
        stride(from: 0, to: WheelScene.size, by: tile).compactMap { tx -> (x: Int, y: Int)? in
            let r = Double(WheelScene.size) / 2
            let nx = min(max(r, Double(tx)), Double(tx + tile)), ny = min(max(r, Double(ty)), Double(ty + tile))
            return (nx - r) * (nx - r) + (ny - r) * (ny - r) < r * r ? (tx, ty) : nil
        }
    }

    /// Whether the board takes JPEG (`formats` of the /stream/start reply). Off: always raw.
    private(set) var jpegAllowed = false
    private(set) var jpeg = false          // the mode: JPEG pictures now
    private(set) var quality = FaceEncoder.initialQuality
    private var busy = 0, calm = 0, refusals = 0

    /// A new stream: raw first.
    init(jpegAllowed: Bool = false) { self.jpegAllowed = jpegAllowed }

    /// The board takes no JPEG this stream (reason "jpeg_off": older firmware, or no memory for it): raw from now on.
    mutating func refuseJPEG() { jpegAllowed = false; jpeg = false; busy = 0; calm = 0 }
    /// AI Face refused this one JPEG (reason "bad_jpeg"); several in a row: raw from now on.
    mutating func refused() { refusals += 1; if refusals >= Self.maxRefused { refuseJPEG() } }
    mutating func taken() { refusals = 0 }

    /// The share of visible tiles in which `new` differs from `old` (1 without `old`).
    static func changedShare(_ old: Data?, _ new: Data) -> Double {
        guard let old, old.count == new.count, new.count == WheelScene.frameBytes else { return 1 }
        let n = WheelScene.size, row = tile * 2
        let changed = old.withUnsafeBytes { a in
            new.withUnsafeBytes { b in
                visible.reduce(0) { count, t in
                    for y in t.y..<(t.y + tile) where memcmp(a.baseAddress! + (y * n + t.x) * 2, b.baseAddress! + (y * n + t.x) * 2, row) != 0 {
                        return count + 1
                    }
                    return count
                }
            }
        }
        return Double(changed) / Double(visible.count)
    }

    /// What to send for `rgb565` after `last`, the picture the board shows (nil: not known), and whether it is a JPEG.
    /// The same picture again (asked only after a JPEG) goes raw, so the resting cat stands on the board lossless.
    mutating func next(_ rgb565: Data, rgba: [UInt8], last: Data?) -> (body: Data, jpeg: Bool) {
        let share = Self.changedShare(last, rgb565)
        if share == 0 { jpeg = false; busy = 0; calm = 0; return (rgb565, false) }
        if jpegAllowed && last != nil {   // the first picture of a stream is all new: it does not count
            busy = share > Self.toJPEG.share ? busy + 1 : 0
            calm = share < Self.toRaw.share ? calm + 1 : 0
            if !jpeg && busy >= Self.toJPEG.frames { jpeg = true; calm = 0 } else if jpeg && calm >= Self.toRaw.frames { jpeg = false; busy = 0 }
        }
        if jpeg, let data = Self.jpeg(rgba, quality: Double(quality) / 100) {
            adjust(data.count)
            if data.count <= Self.jpegMax { return (data, true) }
        }   // too big even now, or not encoded: this one goes raw
        return (rgb565, false)
    }

    /// One step toward the target size, with a 20% band so the quality does not swing every picture.
    private mutating func adjust(_ size: Int) {
        if size > Self.target { quality -= Self.step } else if size < Self.target * 8 / 10 { quality += Self.step }
        quality = min(max(quality, Self.qualities.lowerBound), Self.qualities.upperBound)
    }

    /// Baseline JPEG, 4:2:0 with restart markers (ImageIO below quality 1.0), as the board draws it; nil on failure.
    /// The tiles wholly outside the round screen go black first (each is one 4:2:0 MCU), so they cost no bytes.
    static func jpeg(_ rgba: [UInt8], quality: Double) -> Data? {
        let n = WheelScene.size
        var pixels = [UInt8](repeating: 0, count: rgba.count)
        for t in visible { for y in t.y..<(t.y + tile) { let at = (y * n + t.x) * 4; pixels[at..<(at + tile * 4)] = rgba[at..<(at + tile * 4)] } }
        guard let image = WheelScene.image(pixels) else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality,
                                        kCGImagePropertyJFIFDictionary: [kCGImagePropertyJFIFIsProgressive: false]]
        CGImageDestinationAddImage(dest, image, options as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }
}

/// Streams the wheel to the AI Face board through the AI Face app (its docs/STREAMING_API.md): pictures go
/// one at a time, the next only after AI Face replies (raw: the board drew it; JPEG: the board took it and
/// draws it while the next one is on its way). The board keeps its own wheel angle and cell, so a slow USB
/// line slows the board's wheel instead of making the teeth jump.
/// A swipe on the board (or another screen picked in AI Face) is the user's choice: the stream stays off
/// until the setting is switched off and on again. A missing AI Face, board or busy board is tried again.
final class FaceStream: ObservableObject {
    static let shared = FaceStream()
    static let app = "Cats in Menubar"
    /// Board pictures a second at most: the menu bar's fastest gallop (24 cells a second, 180°/s), so the board
    /// runs at the menu bar's pace and a frame turns the teeth 7.5° at most. JPEG makes room for it (FaceEncoder).
    static let maxFPS = 24.0
    /// Degrees the teeth may turn between two board pictures, under half the 30° between teeth, so they
    /// never seem to spin backwards even when the board shows fewer pictures than asked.
    static let maxTurn = 10.0
    /// Seconds AI Face keeps the board after our last request (a hung app loses it quickly).
    static let lease = 3
    static let retryDelay = 5.0
    static let discovery = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/AI Face/controller.json")

    struct Input: Equatable { var gait: WheelPace.Gait; var motion: WheelPace.Motion; var coat: Int; var battery: WheelBattery }
    struct Endpoint: Equatable { var port: Int; var token: String }
    enum State: Equatable { case off, connecting, waiting(String), streaming, left }
    @Published private(set) var state = State.off { didSet { if state != oldValue { changed?() } } }
    /// Called when `state` changes (the menu bar hides its wheel while the board shows it).
    var changed: (() -> Void)?
    @Published private(set) var fps = 0.0

    /// The wheel to show now; nil while there is none.
    var source: (() -> Input?)?
    /// One request to AI Face: path, body (a JPEG when `jpeg`), session, timeout; replies (HTTP status, JSON) on the main thread. 0 = no answer.
    typealias Transport = (_ endpoint: Endpoint, _ method: String, _ path: String, _ body: Data, _ jpeg: Bool, _ session: String?, _ timeout: Double,
                           _ done: @escaping (Int, [String: Any]) -> Void) -> Void
    var transport: Transport = FaceStream.http
    var locate: () -> Endpoint? = FaceStream.readDiscovery
    var clock: () -> Double = { ProcessInfo.processInfo.systemUptime }
    /// Schedules the next step; tests run steps by hand.
    var schedule: (Double, @escaping () -> Void) -> Timer? = { delay, work in
        let timer = Timer(timeInterval: max(0.001, delay), repeats: false) { _ in work() }
        RunLoop.main.add(timer, forMode: .common); return timer
    }

    private var left = false
    private var endpoint: Endpoint?
    private var session: String?
    private var timer: Timer?
    private var busy = false
    private var generation = 0   // bumped on every stop, so a late reply from before is dropped
    private var angle = 0.0, step = 0.0, gait = WheelPace.Gait.rest, last = 0.0
    private var sent: Data?        // the picture the board shows, as RGB565
    private var sentJPEG = false   // ... drawn from a JPEG, so not exactly
    private var encoder = FaceEncoder()
    private var answered = 0.0   // when AI Face last renewed our lease
    private var counted = 0, countedSince = 0.0
    private(set) var framesSent = 0

    /// `enabled`: the setting. `available`: the wheel is on and the Mac awake. Safe to call often.
    func update(enabled: Bool, available: Bool) {
        if !enabled { left = false }
        if enabled && available && !left {
            if state == .off { connect() }
            return
        }
        stop()
        let rest: State = left ? .left : .off
        if state != rest { state = rest }
    }

    private func connect() {
        timer?.invalidate(); timer = nil
        if state == .off { state = .connecting }
        if endpoint == nil { endpoint = locate() }
        guard let endpoint else { retry("AI Face isn't running."); return }
        let body = (try? JSONSerialization.data(withJSONObject: ["app": Self.app, "lease": Self.lease])) ?? Data()
        let ticket = generation
        busy = true
        transport(endpoint, "POST", "stream/start", body, false, nil, 10) { [weak self] code, reply in
            guard let self, ticket == self.generation else { return }
            self.busy = false
            guard code == 200, let session = reply["session"] as? String else { self.failed(code, reply); return }
            self.session = session; self.sent = nil; self.sentJPEG = false
            let jpeg = (reply["formats"] as? [String])?.contains("jpeg") == true
            self.encoder = FaceEncoder(jpegAllowed: jpeg)
            self.answered = self.clock(); self.last = self.answered
            self.counted = 0; self.countedSince = self.answered; self.fps = 0
            self.state = .streaming
            AppModel.log("AI Face: streaming the wheel (\(jpeg ? "JPEG while it turns" : "raw tiles, the board takes no JPEG"))")
            self.pump()
        }
    }

    /// Why AI Face said no, and when to ask again.
    private func failed(_ code: Int, _ reply: [String: Any]) {
        session = nil
        switch code {
        case 0: endpoint = nil; retry("AI Face isn't running.")
        case 403: endpoint = nil; retry("AI Face restarted.", after: 1)
        case 409: retry("\(reply["busy_by"] as? String ?? "Another app") is using the board.")
        case 503: retry("AI Face is installing an update.")
        default: retry(reply["message"] as? String ?? "AI Face can't stream now.")
        }
    }
    private func retry(_ why: String, after delay: Double = FaceStream.retryDelay) {
        state = .waiting(why)
        timer?.invalidate()
        timer = schedule(delay) { [weak self] in self?.connect() }
    }

    /// One board picture: the next cell and teeth angle, sent when it differs from the last one.
    func pump() {
        timer?.invalidate(); timer = nil
        guard state == .streaming, !busy, let endpoint, let session else { return }
        guard let input = source?() else { return }
        let started = clock(), dt = min(0.25, max(0, started - last)); last = started
        if input.gait != gait { gait = input.gait; step = 0 } else { step += dt * input.motion.frameRate }
        angle = (angle - min(Self.maxTurn, dt * input.motion.degreesPerSecond)).truncatingRemainder(dividingBy: 360)
        let rgba = WheelScene.rgba(angle: angle, cell: WheelOverlayView.cell(gait, step: Int(step), coat: input.coat),
                                   coat: input.coat, battery: input.battery)
        let picture = WheelScene.rgb565(rgba)
        // A resting wheel looks again four times a second (a new cat, the battery) and renews the lease every second.
        let interval = input.motion.frameRate > 0 ? 1 / min(Self.maxFPS, input.motion.frameRate) : 0.25
        // After a JPEG the same picture goes once more, raw, so the resting cat shows no JPEG traces.
        let same = picture == sent && !sentJPEG
        if same && started - answered < 1 { timer = schedule(interval) { [weak self] in self?.pump() }; return }
        let send = same ? (body: Data(), jpeg: false) : encoder.next(picture, rgba: rgba, last: sent)
        let ticket = generation
        busy = true
        transport(endpoint, "POST", same ? "stream/keepalive" : "stream/frame", send.body, send.jpeg, session, 5) { [weak self] code, reply in
            guard let self, ticket == self.generation else { return }
            self.busy = false
            guard code == 200 else {
                // 400 leaves a running stream alone when `streaming` still says so. A refused JPEG costs only that
                // picture (the board keeps the last one); "jpeg_off" means raw pictures for the rest of the stream.
                if code == 400, reply["streaming"] as? Bool == true {
                    guard send.jpeg else { self.timer = self.schedule(1) { [weak self] in self?.pump() }; return }
                    if reply["reason"] as? String == "jpeg_off" {
                        self.encoder.refuseJPEG(); AppModel.log("AI Face: the board takes no JPEG now, raw tiles from here")
                    } else {
                        self.encoder.refused()
                    }
                    self.timer = self.schedule(interval) { [weak self] in self?.pump() }; return
                }
                self.failed(code, reply); return
            }
            let now = self.clock()
            guard reply["streaming"] as? Bool == true else { self.ended(lapsed: now - self.answered > Double(Self.lease) - 0.5); return }
            self.answered = now
            if !same {
                self.encoder.taken()
                self.sent = (reply["lost"] as? Bool == true) ? nil : picture; self.sentJPEG = send.jpeg
                self.framesSent += 1; self.counted += 1
                if now - self.countedSince >= 1 { self.fps = Double(self.counted) / (now - self.countedSince); self.counted = 0; self.countedSince = now }
            }
            self.timer = self.schedule(max(0, interval - (now - started))) { [weak self] in self?.pump() }
        }
    }

    /// The board left our stream. Our own lease running out (a stalled Mac) or an unplugged board comes back
    /// by itself; a swipe or another screen stays as the user left it.
    private func ended(lapsed: Bool) {
        session = nil; sent = nil; sentJPEG = false
        guard !lapsed, let endpoint else { connect(); return }
        let ticket = generation
        transport(endpoint, "GET", "stream/info", Data(), false, nil, 5) { [weak self] code, info in
            guard let self, ticket == self.generation else { return }
            if code == 200, info["board"] as? Bool == false { self.retry("Connect the AI Face board."); return }
            self.left = true; self.state = .left
            AppModel.log("AI Face: the board left the stream")
        }
    }

    /// Gives the board back to AI Face (its last screen returns at once instead of after the lease).
    func stop() {
        generation += 1
        timer?.invalidate(); timer = nil
        busy = false; sent = nil; sentJPEG = false
        if fps != 0 { fps = 0 }
        if let endpoint, let session { transport(endpoint, "POST", "stream/stop", Data(), false, session, 2) { _, _ in } }
        session = nil
    }
    /// At quit: stop and wait a moment for AI Face to take the board back.
    func stopNow() {
        guard let endpoint, let session else { return }
        generation += 1
        let done = DispatchSemaphore(value: 0)
        Self.send(endpoint, "POST", "stream/stop", Data(), false, session, 0.5) { _, _ in done.signal() }
        _ = done.wait(timeout: .now() + 0.6)
        self.session = nil
    }

    // MARK: AI Face's local server

    /// Port and token AI Face writes each time it starts; nil while it is not running.
    static func readDiscovery() -> Endpoint? {
        guard let data = try? Data(contentsOf: discovery), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let port = json["port"] as? Int, let token = json["token"] as? String, (1...65535).contains(port) else { return nil }
        if let pid = json["pid"] as? Int32, kill(pid, 0) != 0, errno == ESRCH { return nil }   // left behind by a crash
        return Endpoint(port: port, token: token)
    }
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]   // never through a proxy: 127.0.0.1 only
        return URLSession(configuration: configuration)
    }()
    /// The request itself; `done` runs on URLSession's queue.
    private static func send(_ endpoint: Endpoint, _ method: String, _ path: String, _ body: Data, _ jpeg: Bool, _ stream: String?, _ timeout: Double,
                             _ done: @escaping (Int, [String: Any]) -> Void) {
        // "127.0.0.1:<port>" is also the Host header, which AI Face checks.
        guard let url = URL(string: "http://127.0.0.1:\(endpoint.port)/\(path)") else { done(0, [:]); return }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue(endpoint.token, forHTTPHeaderField: "X-ESP-Token")
        if let stream { request.setValue(stream, forHTTPHeaderField: "X-Stream-Session") }
        if method == "POST" {
            request.setValue(path == "stream/start" ? "application/json" : jpeg ? "image/jpeg" : "application/octet-stream", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        session.dataTask(with: request) { data, response, _ in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let reply = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            done(code, reply)
        }.resume()
    }
    static func http(_ endpoint: Endpoint, _ method: String, _ path: String, _ body: Data, _ jpeg: Bool, _ stream: String?, _ timeout: Double,
                     _ done: @escaping (Int, [String: Any]) -> Void) {
        send(endpoint, method, path, body, jpeg, stream, timeout) { code, reply in DispatchQueue.main.async { done(code, reply) } }
    }

    /// The line under the switch in Settings → Monitor.
    /// What streaming does, for the setting's info badge.
    static let about = "Shows the wheel cat on the AI Face board instead of the menu bar. Needs the AI Face app with a board that has the streaming firmware."
    /// The current state in a line; empty while off (the info badge explains the setting).
    var note: String {
        switch state {
        case .off: return ""
        case .connecting: return "Connecting to AI Face…"
        case .waiting(let why): return "\(why) Trying again…"
        case .streaming: return fps > 0 ? String(format: "On the AI Face board · %.0f fps. The menu bar shows only the tower.", fps) : "On the AI Face board. The menu bar shows only the tower."
        case .left: return "The board went back to its own screen. Switch this off and on to show the wheel again."
        }
    }
}
