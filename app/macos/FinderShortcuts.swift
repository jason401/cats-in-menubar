import Cocoa
import ApplicationServices
import CryptoKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// Finder shortcuts (Settings > Accessibility).
// ⌘X collects items to move. With copy accumulation enabled, ⌘C collects items to copy.
// ⌘V uses the batch while its clipboard is current. ⌃⌘V applies the batch after another copy.
// With "Add images", an image copied in any app joins the copy list as a file in the app's cache; from the
// second item on, the clipboard holds the whole list, so ⌘V in any app pastes all of it.
// Once a copy list is pasted, the panel hides; the list stays for more pastes until the next copy.
// Drag the panel by its title or empty background. Drag file rows to drop items into another app.
// The image shortcut saves a clipboard image as a file in the current folder (PNG, JPEG or as copied).
// A move or copy shows its size, speed, time left and current file, and can be canceled (FinderTransfers.swift).
// Finder Automation reads the selection and destination, and Accessibility identifies text fields.

/// What the tap does with one key press. A pure decision, so it can be tested without a keyboard.
enum FinderKeyAction: Equatable {
    case pass
    case collect(FinderTransfer)
    case transfer(FinderTransfer)
    case waitForSelection
    case swallow
    case pasteImage
    case pasteList   // ⌃⌘V in another app pastes the whole list there
    case pasteThrough // ⌘V in another app while the clipboard holds the list: the app pastes it, the list counts as pasted
}

struct FinderKeyContext: Equatable {
    var cutPaste = false, copyAdds = false, pasteImages = false
    var finderFront = false, editingText = false
    var batchKind: FinderTransfer?
    var clipboardUnchanged = false
    var collecting = false, transferring = false, pastingImage = false, pastingList = false
}

enum FinderKeys {
    static let x: Int64 = 7, c: Int64 = 8, v: Int64 = 9
    static let batchShortcut = "⌃⌘V"
    private static let modifiers: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]

    /// ⌘ held, without ⌃ or ⌥. ⇧ may be held.
    static func command(_ flags: CGEventFlags) -> Bool {
        flags.contains(.maskCommand) && flags.intersection([.maskControl, .maskAlternate]).isEmpty
    }

    static func explicitTransfer(_ flags: CGEventFlags) -> Bool {
        flags.intersection(modifiers) == [.maskControl, .maskCommand]
    }

    static func plainCopy(_ flags: CGEventFlags) -> Bool {
        flags.intersection(modifiers) == .maskCommand
    }

    static func route(key: Int64, flags: CGEventFlags, _ k: FinderKeyContext) -> FinderKeyAction {
        guard k.finderFront else {
            // Another app: only ⌘V and ⌃⌘V, and only with a list. Its text fields are where the list goes.
            guard k.cutPaste, key == v, k.batchKind != nil else { return .pass }
            if command(flags) { return k.clipboardUnchanged && !k.pastingList ? .pasteThrough : .pass }
            guard explicitTransfer(flags) else { return .pass }
            return k.transferring || k.pastingList ? .swallow : .pasteList
        }
        guard !k.editingText else { return .pass }
        if k.cutPaste && key == x && command(flags) { return k.transferring ? .swallow : .collect(.move) }
        if k.cutPaste && k.copyAdds && key == c && plainCopy(flags) && !k.transferring { return .collect(.copy) }
        guard key == v, command(flags) || explicitTransfer(flags) else { return .pass }

        let explicit = explicitTransfer(flags)
        if k.cutPaste {
            if k.collecting { return .waitForSelection }
            if let kind = k.batchKind, explicit || k.clipboardUnchanged {
                return k.transferring ? .swallow : .transfer(kind)
            }
        }
        if !explicit && k.pasteImages && !flags.contains(.maskShift) && !k.pastingImage { return .pasteImage }
        return .pass
    }

    /// Focused roles that take typing; the keys stay theirs.
    static let textRoles: Set<String> = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, "AXSecureTextField"]

    /// Neither the copied image nor the file it becomes may be larger than this.
    static let maxImageBytes = 64 << 20

    /// How a pasted or collected image is saved (Settings > Accessibility > Finder > Image format).
    enum ImageFormat: String, CaseIterable {
        case png, jpeg, original
        var title: String {
            switch self {
            case .png: "PNG"
            case .jpeg: "JPEG"
            case .original: "As copied"
            }
        }
        static var current: ImageFormat { ImageFormat(rawValue: UserDefaults.standard.string(forKey: Pref.finderImageFormat) ?? "") ?? .png }
    }

    /// The types each format reads first. Kept as copied: the formats apps copy from an image file, then PNG;
    /// TIFF, which macOS adds to most copies, only when nothing else is there.
    private static func preferredTypes(_ format: ImageFormat) -> [String] {
        switch format {
        case .png: [UTType.png.identifier]
        case .jpeg: [UTType.jpeg.identifier, UTType.png.identifier]
        case .original: [UTType.jpeg, .heic, .png, .gif, .webP].map(\.identifier)
        }
    }

    /// The clipboard type to read the image from. Copied files are left to Finder: they carry their icons as images.
    static func imageType(_ types: [String], for format: ImageFormat = .png) -> String? {
        guard !types.contains(UTType.fileURL.identifier) else { return nil }
        let images = types.filter { UTType($0)?.conforms(to: .image) == true }
        return preferredTypes(format).first(where: images.contains) ?? images.first { $0 != UTType.tiff.identifier } ?? images.first
    }

    /// Copies marked private or passing (password managers, generated contents) are never collected.
    static let privateMarkers: Set<String> = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
                                              "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword"]

    /// What may come along with a copied picture (browsers, screenshots, Preview). Anything else, such as
    /// text or an app's own data (a Keynote shape, Excel cells), means the copy is meant for pasting in that app.
    static let imageCompanions: Set<String> = ["public.html", "public.url", "public.url-name", "com.apple.webarchive",
                                               "com.apple.flat-rtfd", "com.adobe.pdf", "org.nspasteboard.source",
                                               "com.apple.is-remote-clipboard"]
    /// Older names macOS adds for the same contents ("NeXT TIFF v4.0 pasteboard type"), and browsers' own markers.
    static let companionPrefixes = ["dyn.", "Apple ", "NeXT ", "CorePasteboardFlavorType", "org.chromium.", "org.webkit.", "org.mozilla."]

    /// The types that keep a copy out of the list as not just a picture.
    static func foreignTypes(_ types: [String]) -> [String] {
        types.filter { type in
            !(UTType(type)?.conforms(to: .image) == true || imageCompanions.contains(type) || companionPrefixes.contains { type.hasPrefix($0) })
        }
    }

    /// The image type a copy in another app adds to the list, if any.
    static func collectableImageType(_ types: [String], for format: ImageFormat = .png) -> String? {
        guard !types.contains(where: privateMarkers.contains), foreignTypes(types).isEmpty else { return nil }
        return imageType(types, for: format)
    }

    /// The file a clipboard image becomes, and its extension, within the size limit. Data already in the
    /// chosen format is written as it is; anything else is encoded again.
    static func imageFile(_ data: Data, type: String, format: ImageFormat) -> (data: Data, ext: String)? {
        guard data.count <= maxImageBytes, let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else { return nil }
        let file: (data: Data, ext: String)?
        switch format {
        case .original: file = (data, fileExtension(type))
        case .png: file = type == UTType.png.identifier ? (data, "png") : encode(source, as: .png).map { ($0, "png") }
        case .jpeg: file = type == UTType.jpeg.identifier ? (data, "jpg") : encode(source, as: .jpeg).map { ($0, "jpg") }
        }
        guard let file, file.data.count <= maxImageBytes else { return nil }
        return file
    }

    static func fileExtension(_ type: String) -> String {
        if type == UTType.jpeg.identifier { return "jpg" }
        return UTType(type)?.preferredFilenameExtension ?? "png"
    }

    /// The first image of the source, keeping its orientation and resolution. JPEG has no transparency,
    /// so see-through parts become white rather than black.
    private static func encode(_ source: CGImageSource, as type: UTType) -> Data? {
        guard var image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        if type == .jpeg, ![CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) {
            let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
            let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(rect)
            context.draw(image, in: rect)
            guard let flat = context.makeImage() else { return nil }
            image = flat
        }
        var options: [CFString: Any] = type == .jpeg ? [kCGImageDestinationLossyCompressionQuality: 0.9] : [:]
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        for key in [kCGImagePropertyOrientation, kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight] { options[key] = properties[key] }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// No more copied images join one list than this.
    static let maxCollectedImages = 50

    /// A saved image that left the list stays this long: an app it was pasted into may still be reading it.
    static let imageGrace: TimeInterval = 600

    /// Images that left the list within the grace time.
    static func recentlyReleased(_ released: [URL: Date], now: Date) -> [URL: Date] {
        released.filter { now.timeIntervalSince($0.value) < imageGrace }
    }

    /// Saved images no list refers to any more.
    static func unusedImages(_ files: [URL], keeping keep: Set<URL>) -> [URL] {
        let kept = Set(keep.map(\.standardizedFileURL.path))
        return files.filter { !kept.contains($0.standardizedFileURL.path) }
    }

    /// "Pasted_Image_20261123_213005.png": when it was copied or pasted, in local time.
    static func imageName(at date: Date, ext: String = "png") -> String {
        let c = Calendar(identifier: .gregorian).dateComponents(in: .current, from: date)
        let stamp = String(format: "%04d%02d%02d_%02d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
        return "Pasted_Image_\(stamp).\(ext)"
    }

    /// A free name like Finder picks: "name.ext", then "name 2.ext", "name 3.ext"…
    static func freeName(_ name: String, taken: (String) -> Bool) -> String {
        guard taken(name) else { return name }
        let ext = (name as NSString).pathExtension, base = (name as NSString).deletingPathExtension
        var n = 2
        while true {
            let candidate = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            if !taken(candidate) { return candidate }
            n += 1
        }
    }

    /// Errors that mean this app may not touch the item, so Finder is asked to move it instead.
    static func needsFinder(_ error: Error) -> Bool {
        func check(_ e: NSError) -> Bool {
            if e.domain == NSCocoaErrorDomain && (e.code == NSFileWriteNoPermissionError || e.code == NSFileReadNoPermissionError) { return true }
            if e.domain == NSPOSIXErrorDomain && (e.code == Int(EACCES) || e.code == Int(EPERM)) { return true }
            return false
        }
        let e = error as NSError
        if check(e) { return true }
        if let under = e.userInfo[NSUnderlyingErrorKey] as? NSError { return check(under) }
        return false
    }

    /// After Finder's move: the items not moved. An item moved once its source is gone ("no such file",
    /// not any other trouble) and its name is in the folder.
    static func remaining(_ items: [URL], sourceGone: (URL) -> Bool, arrived: (URL) -> Bool) -> [URL] {
        items.filter { !(sourceGone($0) && arrived($0)) }
    }

    /// A later ⌘X adds to the cut: new items join the end, once each. An item inside a cut folder is
    /// already part of it, so it is left out (and folders cut later take in what was cut from inside them).
    static func merge(_ cut: [URL], adding new: [URL]) -> [URL] {
        func path(_ url: URL) -> String { url.standardizedFileURL.path }
        func inside(_ item: URL, _ folder: URL) -> Bool { path(item).hasPrefix(path(folder).hasSuffix("/") ? path(folder) : path(folder) + "/") }
        var all: [URL] = []
        for url in cut + new where !all.contains(where: { path($0) == path(url) }) { all.append(url) }
        return all.filter { item in !all.contains { inside(item, $0) } }
    }

    /// How long another app has to read the list before the clipboard is put back.
    static let restoreDelay: TimeInterval = 1.2

    /// The list as Finder puts copied files on the clipboard: one file URL per item. The first item is marked
    /// passing, so clipboard histories (and this app's image collecting) leave it out.
    static func listItems(_ files: [URL]) -> [NSPasteboardItem] {
        files.enumerated().map { index, url in
            let item = NSPasteboardItem()
            item.setString(url.absoluteString, forType: .fileURL)
            if index == 0 {
                item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
                item.setString(Bundle.main.bundleIdentifier ?? "CatsInMenubar", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
            }
            return item
        }
    }

    /// Everything on the clipboard, item by item, to put back after a paste.
    static func snapshot(_ board: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        (board.pasteboardItems ?? []).map { item in
            var types: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types { types[type] = item.data(forType: type) }
            return types
        }
    }

    static func restore(_ saved: [[NSPasteboard.PasteboardType: Data]], to board: NSPasteboard) {
        board.clearContents()
        let items = saved.filter { !$0.isEmpty }.map { types -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in types { item.setData(data, forType: type) }
            return item
        }
        if !items.isEmpty { board.writeObjects(items) }
    }

    /// What a drag out of the panel may do. A copy list only copies. A cut list moves where a drag from
    /// Finder would (on the same disk, ⌘ to force, ⌥ to copy); other apps take a copy.
    static func dragOperations(_ kind: FinderTransfer) -> NSDragOperation {
        kind == .copy ? .copy : [.copy, .move]
    }

    /// Picking panel rows to drag together. A click (or ⌘-click) toggles a row; ⇧-click adds every row
    /// from the last one clicked.
    static func select(_ url: URL, in items: [URL], selected: Set<URL>, anchor: URL?, extend: Bool) -> (selected: Set<URL>, anchor: URL?) {
        guard let index = items.firstIndex(of: url) else { return (selected, anchor) }
        if extend, let anchor, let start = items.firstIndex(of: anchor) {
            return (selected.union(items[min(start, index)...max(start, index)]), anchor)
        }
        var picked = selected
        if picked.remove(url) == nil { picked.insert(url) }
        return (picked, url)
    }

    /// Dragging a picked row takes every picked row, in list order; any other row goes alone.
    static func dragged(_ url: URL, in items: [URL], selected: Set<URL>) -> [URL] {
        selected.contains(url) ? items.filter(selected.contains) : [url]
    }

    /// "2 of 5", shown only for more than one item.
    static func position(_ done: Int, of total: Int) -> String? {
        total > 1 ? "\(min(max(done + 1, 1), total)) of \(total)" : nil
    }

    /// Where the panel goes. Unmoved (or moved onto a screen that is gone), it sits at the top middle of the
    /// pointer's screen. Moved, its top-left corner stays where it was dropped, and it is kept on that screen as it grows.
    static func panelFrame(size: NSSize, topLeft: NSPoint?, screens: [NSRect], pointer: NSRect?) -> NSRect? {
        if let topLeft, let screen = screens.first(where: { $0.contains(NSPoint(x: topLeft.x + size.width / 2, y: topLeft.y - 10)) }) {
            let x = min(max(topLeft.x, screen.minX), screen.maxX - size.width)
            let top = min(max(topLeft.y, screen.minY + size.height), screen.maxY)
            return NSRect(x: x, y: top - size.height, width: size.width, height: size.height)
        }
        guard let screen = pointer ?? screens.first else { return nil }
        return NSRect(x: screen.midX - size.width / 2, y: screen.maxY - 14 - size.height, width: size.width, height: size.height)
    }
}

enum FinderTransfer: Equatable { case move, copy }

struct FinderFileBatch {
    private(set) var kind: FinderTransfer = .move
    private(set) var urls: [URL] = []
    private var pastedCopy = false
    var clipboardCount: Int?

    mutating func collect(_ new: [URL], as kind: FinderTransfer, appending: Bool) {
        let earlier = appending && self.kind == kind && !pastedCopy ? urls : []
        self.kind = kind
        urls = FinderKeys.merge(earlier, adding: new)
        pastedCopy = false
    }

    /// An image copied in another app joins a copy list, or starts one. A cut list is never touched,
    /// and the clipboard stays as it is: the image there stands for the list until something else is copied.
    mutating func addImage(_ url: URL, clipboardCount count: Int?, limit: Int = FinderKeys.maxCollectedImages) -> Bool {
        guard urls.isEmpty || kind == .copy else { return false }
        let fresh = urls.isEmpty || pastedCopy
        guard fresh || urls.count < limit || urls.contains(url) else { return false }
        collect([url], as: .copy, appending: true)
        if let count { clipboardCount = count } else if fresh { clipboardCount = nil }
        return true
    }

    mutating func remove(_ url: URL, from clipboard: NSPasteboard) -> Bool { remove([url], from: clipboard) }

    mutating func remove(_ gone: [URL], from clipboard: NSPasteboard) -> Bool {
        let kept = urls.filter { !gone.contains($0) }
        guard kept.count < urls.count else { return false }
        urls = kept
        let expected = clipboardCount
        syncClipboard(clipboard, expecting: expected)
        return true
    }

    /// Replaces the file list only while the expected clipboard is still current.
    mutating func syncClipboard(_ clipboard: NSPasteboard, expecting expected: Int?) {
        clipboardCount = nil
        guard let expected, clipboard.changeCount == expected else { return }
        clipboard.clearContents()
        if !urls.isEmpty && clipboard.writeObjects(urls as [NSURL]) { clipboardCount = clipboard.changeCount }
    }

    /// A copy list already pasted: it stays for more pastes, out of sight, and the next copy starts a new one.
    var pasted: Bool { pastedCopy }

    /// Pasted into another app: a copy list stays for more pastes, and the next copy starts a new one.
    mutating func markPasted() {
        if kind == .copy { pastedCopy = true }
    }

    mutating func finish(_ transfer: FinderTransfer, remaining: [URL], succeeded: Bool) {
        urls = remaining
        if urls.isEmpty { clipboardCount = nil }
        if kind == .copy && transfer == .copy && succeeded { pastedCopy = true }
    }
}

/// What the floating panel shows.
struct CutHUDState: Equatable {
    struct Item: Equatable, Identifiable { let url: URL; var id: URL { url }; var name: String { url.lastPathComponent } }
    /// A listed item while the transfer runs.
    struct TransferItem: Equatable, Identifiable {
        enum State: Equatable { case waiting, active, done, failed }
        let url: URL
        var id: URL { url }
        var name: String { url.lastPathComponent }
        var bytes: Int64?          // measured; nil for a move within one disk, which writes nothing
        var copied: Int64 = 0
        var state = State.waiting
    }
    struct Progress: Equatable {
        var transfer: FinderTransfer
        var done = 0, total = 0
        var name = ""              // the file being written, inside its item
        /// Measuring what to copy, before anything is written.
        var scanning = false
        var files = 0, filesDone = 0
        var bytes: Int64 = 0, bytesDone: Int64 = 0
        var rate: Double?          // bytes per second
        var secondsLeft: Double?
        var items: [TransferItem] = []
        var canceling = false
        /// Finder is moving what this app could not; only Finder's own window can stop it.
        var handedToFinder = false

        /// By bytes where anything is written, else by files, else by items.
        var fraction: Double? {
            if scanning { return nil }
            if bytes > 0 { return min(Double(bytesDone) / Double(bytes), 1) }
            if files > 0 { return min(Double(filesDone) / Double(files), 1) }
            return total > 0 ? Double(done) / Double(total) : nil
        }
        /// Items after the one being written.
        var left: Int { max(total - done - 1, 0) }

        var title: String {
            let copying = transfer == .copy
            if canceling { return "Canceling…" }
            if scanning { return copying ? "Preparing to copy…" : "Preparing to move…" }
            let verb = copying ? "Copying" : "Moving"
            return FinderKeys.position(done, of: total).map { "\(verb) \($0)" } ?? "\(verb)…"
        }
        var counting: String { "Counting… \(files.formatted()) \(files == 1 ? "file" : "files") · \(FinderKeys.bytes(bytes))" }
        /// "112 MB/s · about 2 min left"; nothing to say for renames within a disk.
        var speed: String {
            guard bytes > 0 || files > 0 else { return "" }
            guard let rate else { return "Estimating time…" }
            let left = secondsLeft.map(FinderKeys.timeLeft) ?? "estimating time…"
            return bytes > 0 ? "\(FinderKeys.rate(rate)) · \(left)" : left
        }
        /// One line for the menu bar panel's card: "4.2 of 18.3 GB · about 2 min left".
        var summary: String {
            if scanning { return counting }
            if handedToFinder, !name.isEmpty { return name }
            guard bytes > 0 else { return speed.isEmpty ? (total == 1 ? "1 item" : "\(total) items") : speed }
            let left = rate == nil ? "estimating time…" : secondsLeft.map(FinderKeys.timeLeft) ?? "estimating time…"
            return "\(FinderKeys.bytes(bytesDone, of: bytes)) · \(left)"
        }
    }
    struct Failure: Equatable, Identifiable {
        let url: URL
        var reason: String
        var retry = true
        var id: URL { url }
        var name: String { url.lastPathComponent }
    }
    /// The copy needs more room than the destination disk has.
    struct Space: Equatable { var needed: Int64; var free: Int64; var volume: String }
    struct Result: Equatable {
        var transfer: FinderTransfer
        var count = 0
        var pasted = false
        var failures: [Failure] = []
        var canceled = false
        var space: Space?
        var bytes: Int64 = 0, seconds: Double = 0
        var folder: URL?
        var placed: [URL] = []
        var failed: Int { failures.count }
        /// Failures stay until closed; anything else goes by itself.
        var sticky: Bool { !failures.isEmpty || space != nil }
        var showLength: TimeInterval { canceled ? 3 : seconds >= 10 ? 5 : 1.8 }
    }
    var items: [Item] = []
    var kind: FinderTransfer = .move
    var clipboardUnchanged = false
    var progress: Progress?
    var result: Result?
    /// A copy list already pasted is kept, but no longer shown.
    var pasted = false

    var showsItems: Bool { !items.isEmpty && progress == nil && result == nil && !pasted }
}

/// The tap runs on its own thread, like scroll direction, so a busy main thread never delays typing.
/// Finder and file work runs on background queues; the panel on the main thread.
final class FinderShortcuts: ObservableObject {
    static let shared = FinderShortcuts()
    static let finderID = "com.apple.finder"
    /// Marks synthetic keys so the tap lets them through.
    static let replayMarker: Int64 = 0x4361_7473   // "Cats"
    @Published private(set) var running = false
    @Published private(set) var hud = CutHUDState() {
        didSet {
            guard !selected.isEmpty else { return }
            if hud.items.isEmpty || hud.pasted { clearSelection(); return }
            let listed = Set(hud.items.map(\.url))
            if !selected.isSubset(of: listed) { selected.formIntersection(listed) }
        }
    }
    /// Rows picked to drag together (main thread).
    @Published private(set) var selected = Set<URL>()
    private var selectionAnchor: URL?
    /// Whether Finder is in front, for the panel's buttons (main thread).
    @Published private(set) var panelInFinder = false
    /// Whether a running transfer lists its items (main thread).
    @Published private(set) var transferItemsShown = false
    /// The floating panel was put away while the transfer runs; the menu bar panel's card shows it instead (main thread).
    @Published private(set) var transferPanelHidden = false

    private let lock = NSLock()
    // Guarded by lock; shared with the tap thread.
    private var cutPaste = false, copyAdds = true, pasteImages = false, showHUD = true, addToCut = true, finderFront = false
    private var showEverywhere = true
    private var collectImages = false
    private var batch = FinderFileBatch()
    private var pendingImages = Set<URL>()      // saved, not yet in the list
    private var imageDigests: [String: URL] = [:] // SHA-256 of a saved image, so a second copy is not added twice
    private var listedImages = Set<URL>()       // the list as of the last prune
    private var releasedImages: [URL: Date] = [:] // left the list, kept for FinderKeys.imageGrace
    private var pendingSelections = 0
    private var transferring = false, pastingImage = false, pastingList = false
    private var generation = 0           // invalidates work when the list is cleared or transferred
    private var cancelToken: Int?        // the transfer asked to stop
    private var tapPort: CFMachPort?
    private var tapLoop: CFRunLoop?
    private var thread: Thread?

    private let work = DispatchQueue(label: "Finder shortcuts", qos: .userInitiated)
    private let pasteboard = DispatchQueue(label: "Finder shortcuts clipboard", qos: .utility)
    private var panel: NSPanel?
    private var clipboardWatch: Timer?
    private var dismiss: DispatchWorkItem?
    private var imageWatch: Timer?
    private var flashing = false            // the list shows briefly in another app after an image joins it
    private var flashEnd: DispatchWorkItem?
    private var lastClipboard = 0
    private var pruneLater: DispatchWorkItem?
    /// Small pictures of the collected images, for the panel (main thread).
    private(set) var thumbnails: [URL: NSImage] = [:]

    private init() {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.setFinderFront(app?.bundleIdentifier == Self.finderID)
        }
    }

    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }

    private func setFinderFront(_ front: Bool) {
        locked { finderFront = front }
        if panelInFinder != front { panelInFinder = front }
        refreshPanel()
    }

    /// Starts or stops the tap from the settings and the Accessibility permission.
    func apply() {
        let defaults = UserDefaults.standard
        let (wanted, clearBatch, watchImages): (Bool, Bool, Bool) = locked {
            cutPaste = defaults.bool(forKey: Pref.finderCutPaste)
            copyAdds = defaults.object(forKey: Pref.finderCopyAdds) as? Bool ?? true
            pasteImages = defaults.bool(forKey: Pref.finderPasteImages)
            showHUD = defaults.object(forKey: Pref.finderCutPasteHUD) as? Bool ?? true
            showEverywhere = defaults.object(forKey: Pref.finderHUDEverywhere) as? Bool ?? true
            addToCut = defaults.object(forKey: Pref.finderCutAdds) as? Bool ?? true
            let trusted = MenuBarMonitor.trusted
            collectImages = defaults.bool(forKey: Pref.finderCollectImages) && cutPaste && copyAdds && trusted
            return ((cutPaste || pasteImages) && trusted, !cutPaste || (!copyAdds && batch.kind == .copy), collectImages)
        }
        if clearBatch { reset() }
        // With the floating panel switched off, Show would have nothing to bring back.
        if transferPanelHidden && !locked({ showHUD }) { transferPanelHidden = false }
        setFinderFront(NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.finderID)
        if wanted && thread == nil { start() } else if !wanted && thread != nil { stop() }
        if watchImages { startImageWatch() } else { stopImageWatch() }
        pruneImages()
    }

    private func start() {
        let thread = Thread { [weak self] in self?.runTap() }
        thread.name = "Finder shortcuts"
        thread.qualityOfService = .userInteractive
        self.thread = thread
        thread.start()
    }
    private func stop() {
        let loop = locked { tapLoop }
        if let loop { CFRunLoopStop(loop) }
        thread = nil
        running = false
        reset()
        AppModel.log("Finder shortcuts stopped")
    }
    private func runTap() {
        let mask = CGEventMask(1) << CGEventType.keyDown.rawValue
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: finderTapCallback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            AppModel.log("Finder shortcuts could not start their event tap (Accessibility needed)")
            DispatchQueue.main.async { self.thread = nil; self.running = false }
            return
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        locked { tapPort = port; tapLoop = CFRunLoopGetCurrent() }
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        DispatchQueue.main.async { self.running = true }
        AppModel.log("Finder shortcuts started")
        CFRunLoopRun()
        CFMachPortInvalidate(port)
        locked { tapPort = nil; tapLoop = nil }
    }
    fileprivate func reenable() {
        locked { if let tapPort, AXIsProcessTrusted() { CGEvent.tapEnable(tap: tapPort, enable: true) } }
    }

    /// The tap's work for one key press, on the tap thread. Returns nil to swallow the key.
    fileprivate func handle(_ event: CGEvent) -> CGEvent? {
        if event.getIntegerValueField(.eventSourceUserData) == Self.replayMarker { return event }
        let key = event.getIntegerValueField(.keyboardEventKeycode)
        let flags = event.flags
        guard (key == FinderKeys.x && FinderKeys.command(flags)) ||
              (key == FinderKeys.c && FinderKeys.plainCopy(flags)) ||
              (key == FinderKeys.v && (FinderKeys.command(flags) || FinderKeys.explicitTransfer(flags))) else { return event }
        let initialCount = NSPasteboard.general.changeCount
        let context = keyContext(clipboardCount: initialCount)
        let first = FinderKeys.route(key: key, flags: flags, context)
        guard first != .pass, AXIsProcessTrusted() else { return event }
        if !context.finderFront {
            switch first {
            case .pasteThrough:
                DispatchQueue.main.async { self.notePasted(clipboardCount: initialCount) }
                return event
            case .pasteList:
                return pasteListHere() ? nil : event
            default:
                return nil
            }
        }
        let editing = editingText()
        // If Finder cannot identify focus, keep its native copy action available.
        guard editing != true, key != FinderKeys.c || editing == false else { return event }
        let count = NSPasteboard.general.changeCount
        let action = FinderKeys.route(key: key, flags: flags, keyContext(clipboardCount: count))
        switch action {
        case .pass:
            return event
        case .collect(let kind):
            return collect(kind, expecting: initialCount) ? nil : event
        case .waitForSelection:
            deferPaste(flags: flags, target: Self.finderPID)
            return nil
        default:
            return performPaste(action, flags: flags, clipboardCount: count, target: Self.finderPID) ? nil : event
        }
    }

    private func keyContext(clipboardCount: Int, waitForSelection: Bool = true) -> FinderKeyContext {
        locked {
            FinderKeyContext(cutPaste: cutPaste, copyAdds: copyAdds, pasteImages: pasteImages, finderFront: finderFront,
                             batchKind: batch.urls.isEmpty ? nil : batch.kind, clipboardUnchanged: batch.clipboardCount == clipboardCount,
                             collecting: waitForSelection && pendingSelections != 0, transferring: transferring, pastingImage: pastingImage,
                             pastingList: pastingList)
        }
    }

    private func performPaste(_ action: FinderKeyAction, flags: CGEventFlags, clipboardCount: Int, target: pid_t) -> Bool {
        switch action {
        case .transfer(let kind):
            let expected: Int? = FinderKeys.explicitTransfer(flags) ? nil : clipboardCount
            return beginTransfer(kind, expectingClipboard: expected)
        case .pasteImage:
            guard locked({
                guard pasteImages, !pastingImage else { return false }
                pastingImage = true
                return true
            }) else { return false }
            pasteImage(into: target, expecting: clipboardCount)
            return true
        case .swallow:
            return true
        default:
            return false
        }
    }

    /// A paste pressed while Finder is answering a selection query runs after that selection is applied.
    private func deferPaste(flags: CGEventFlags, target: pid_t) {
        work.async {
            let editing = self.editingText() == true
            DispatchQueue.main.async {
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target else { return }
                let count = NSPasteboard.general.changeCount
                var context = self.keyContext(clipboardCount: count, waitForSelection: false)
                context.editingText = editing
                let action = FinderKeys.route(key: FinderKeys.v, flags: flags, context)
                if !self.performPaste(action, flags: flags, clipboardCount: count, target: target) {
                    self.replay(FinderKeys.v, flags: flags, ifFront: target)
                }
            }
        }
    }

    private static var finderPID: pid_t { NSRunningApplication.runningApplications(withBundleIdentifier: finderID).first?.processIdentifier ?? 0 }

    /// Asks Finder itself, with a short timeout on Finder's element only: a timeout set on the system-wide
    /// element would become the default for every Accessibility question this app asks.
    private func editingText() -> Bool? {
        let pid = Self.finderPID
        guard pid != 0 else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        var focused: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused)
        if status == .noValue { return false }
        guard status == .success, let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.15)
        var role: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success,
              let role = role as? String else { return nil }
        return FinderKeys.textRoles.contains(role)
    }

    // MARK: Collecting items

    private func collect(_ kind: FinderTransfer, expecting clipboardCount: Int) -> Bool {
        guard let token = locked({ () -> Int? in
            guard cutPaste, finderFront, !transferring, kind == .move || copyAdds else { return nil }
            pendingSelections += 1
            return generation
        }) else { return false }
        let target = Self.finderPID
        work.async {
            let urls = FinderBridge.selection()
            DispatchQueue.main.async {
                let board = NSPasteboard.general
                let updated = self.locked { () -> FinderFileBatch? in
                    guard self.generation == token else { return nil }
                    self.pendingSelections -= 1
                    guard !urls.isEmpty, self.cutPaste, kind == .move || self.copyAdds else { return nil }
                    let count = board.changeCount
                    let canWrite = count == clipboardCount || self.batch.clipboardCount == count
                    self.batch.collect(urls, as: kind, appending: kind == .copy || self.addToCut)
                    // A copy made while Finder was answering takes precedence.
                    self.batch.syncClipboard(board, expecting: canWrite ? count : nil)
                    return self.batch
                }
                if let updated {
                    self.dismiss?.cancel()
                    self.hud = CutHUDState(items: updated.urls.map { .init(url: $0) }, kind: updated.kind)
                    self.refreshPanel()
                    self.pruneImages()
                    let verb = kind == .move ? "cut" : "copied"
                    AppModel.log("Finder: \(verb) \(urls.count) items, \(updated.urls.count) in the list")
                } else if kind == .copy, board.changeCount == clipboardCount, self.locked({ self.generation == token }) {
                    self.replay(FinderKeys.c, ifFront: target)
                }
            }
        }
        return true
    }

    func removeItem(_ url: URL) { takeOff([url]) }

    private func takeOff(_ urls: [URL]) {
        guard let updated = locked({ () -> FinderFileBatch? in
            guard !transferring, batch.remove(urls, from: .general) else { return nil }
            return batch
        }) else { return }
        dismiss?.cancel()
        hud = CutHUDState(items: updated.urls.map { .init(url: $0) }, kind: updated.kind, pasted: updated.pasted)
        refreshPanel()
        pruneImages()
    }

    /// Clears the batch and, if requested, its clipboard while that clipboard is still current.
    func reset(clearClipboard: Bool = false) {
        let count: Int? = locked {
            let count = batch.clipboardCount
            generation += 1
            pendingSelections = 0
            batch = FinderFileBatch()
            transferring = false
            return count
        }
        if clearClipboard, let count, NSPasteboard.general.changeCount == count { NSPasteboard.general.clearContents() }
        pruneImages()
        if transferPanelHidden { transferPanelHidden = false }
        guard hud != CutHUDState() else { return }
        dismiss?.cancel()
        hud = CutHUDState()
        refreshPanel()
    }

    // MARK: Moving or copying marked items

    func transferFromPanel(_ transfer: FinderTransfer) {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.finderID else { return }
        _ = beginTransfer(transfer, fromPanel: true)
    }

    private func beginTransfer(_ transfer: FinderTransfer, expectingClipboard expected: Int? = nil, fromPanel: Bool = false) -> Bool {
        guard let operation = locked({ () -> (urls: [URL], token: Int)? in
            guard cutPaste, finderFront, !transferring, !batch.urls.isEmpty,
                  fromPanel ? pendingSelections == 0 && (transfer == .copy || batch.kind == .move) : transfer == batch.kind else { return nil }
            if let expected {
                guard batch.clipboardCount == expected, NSPasteboard.general.changeCount == expected else { return nil }
            }
            generation += 1
            pendingSelections = 0
            transferring = true
            cancelToken = nil
            return (batch.urls, generation)
        }) else { return false }
        let (urls, token) = operation
        publish(token, .init(transfer: transfer, total: urls.count, scanning: true, items: urls.map { .init(url: $0) }))
        work.async {
            guard let folder = FinderBridge.insertionLocation() else {
                let failures = urls.map { CutHUDState.Failure(url: $0, reason: "Finder didn't say which folder is open", retry: false) }
                DispatchQueue.main.async { self.finishTransfer(token, .init(transfer: transfer, failures: failures), remaining: urls, retry: false) }
                return
            }
            self.runTransfer(urls, transfer, to: folder, token: token)
        }
        return true
    }

    /// Tries one failed item again, into the same folder. The list is left as it is, and the other failures stay listed.
    func retry(_ failure: CutHUDState.Failure) {
        guard failure.retry, let result = hud.result, let folder = result.folder,
              let token = locked({ () -> Int? in
                  guard cutPaste, !transferring else { return nil }
                  generation += 1
                  pendingSelections = 0
                  transferring = true
                  cancelToken = nil
                  return generation
              }) else { return }
        let others = result.failures.filter { $0.url != failure.url }
        publish(token, .init(transfer: result.transfer, total: 1, scanning: true, items: [.init(url: failure.url)]))
        work.async { self.runTransfer([failure.url], result.transfer, to: folder, token: token, retrying: failure, carried: others) }
    }

    /// Stops the running transfer after the file being written. What is partly written is removed.
    func cancelTransfer(_ token: Int? = nil) {
        guard locked({ () -> Bool in
            guard transferring, token == nil || token == generation else { return false }
            cancelToken = generation
            return true
        }) else { return }
        // Finder's × calls this from any thread.
        DispatchQueue.main.async { if self.hud.progress?.canceling == false { self.hud.progress?.canceling = true } }
        AppModel.log("Finder: transfer canceled")
    }

    func showTransferItems(_ shown: Bool) {
        transferItemsShown = shown
        refreshPanel()
    }

    /// Puts the floating panel away until the transfer ends, or brings it back. The result shows in it as usual.
    func hideTransferPanel(_ hidden: Bool) {
        guard transferPanelHidden != hidden, hidden == false || hud.progress != nil else { return }
        transferPanelHidden = hidden
        refreshPanel()
    }

    func closeResult() {
        dismiss?.cancel()
        guard hud.result != nil else { return }
        hud.result = nil
        refreshPanel()
    }

    /// Shows what arrived, or the folder when nothing did.
    func revealResult() {
        guard let result = hud.result else { return }
        let urls = result.placed.filter { FileManager.default.fileExists(atPath: $0.path) }
        if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
        else if let folder = result.folder { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
    }

    /// On the work queue. Moves within one disk are renames; everything else is measured, checked against
    /// the free space, then copied file by file (a move removes the original once its copy is complete).
    /// Items this app may not move go to Finder, as before. `retry` leaves the list as it is.
    private func runTransfer(_ urls: [URL], _ transfer: FinderTransfer, to folder: URL, token: Int,
                             retrying: CutHUDState.Failure? = nil, carried: [CutHUDState.Failure] = []) {
        let retry = retrying != nil
        let fm = FileManager.default
        let started = CFAbsoluteTimeGetCurrent()
        // Canceled, or the list was reset (the feature turned off, access lost) while this ran.
        let stop = { self.locked { self.cancelToken == token || self.generation != token } }
        let folderValues = try? folder.resourceValues(forKeys: [.volumeIdentifierKey, .volumeSupportsFileCloningKey])
        let folderVolume = folderValues?.volumeIdentifier as? NSObjectProtocol
        let clones = folderValues?.volumeSupportsFileCloning == true
        let sameDisk = urls.map { url -> Bool in
            guard let a = Self.volume(url), let b = folderVolume else { return false }
            return a.isEqual(b)
        }
        let copies = urls.indices.map { transfer == .copy || !sameDisk[$0] }
        var progress = CutHUDState.Progress(transfer: transfer, total: urls.count, scanning: copies.contains(true),
                                            items: urls.map { .init(url: $0) })
        var lastSent = 0.0
        var rate = TransferRate(at: started)
        // Bytes and files really written, for the speed: not those of items skipped or failed.
        var written: Int64 = 0, writtenFiles = 0
        func send(now: Bool = false) {
            let time = CFAbsoluteTimeGetCurrent()
            guard now || time - lastSent >= 0.2 else { return }
            lastSent = time
            if !progress.scanning {
                rate.add(bytes: written, files: writtenFiles, at: time)
                progress.rate = rate.bytesPerSecond
                progress.secondsLeft = rate.secondsLeft(bytes: max(progress.bytes - progress.bytesDone, 0),
                                                        files: max(progress.files - progress.filesDone, 0), at: time)
            }
            publish(token, progress)
        }
        var result = CutHUDState.Result(transfer: transfer, folder: folder)
        func finish(remaining: [URL]) {
            // Stopped before it got anywhere, by a cancel or too little room: it keeps its Retry.
            if let retrying, result.count == 0, !result.failures.contains(where: { $0.url == retrying.url }) { result.failures.append(retrying) }
            result.failures = carried + result.failures
            result.seconds = CFAbsoluteTimeGetCurrent() - started
            DispatchQueue.main.async { self.finishTransfer(token, result, remaining: remaining, retry: retry) }
        }
        send(now: true)

        // What must be written, counted first so the bar can go by bytes.
        var itemFiles = urls.map { _ in 0 }
        if progress.scanning {
            for index in urls.indices where copies[index] {
                if stop() {
                    result.canceled = true
                    finish(remaining: urls)
                    return
                }
                let (files, bytes) = (progress.files, progress.bytes)
                guard let size = FinderCopier.measure(urls[index], shouldStop: stop, report: { part in
                    progress.files = files + part.files
                    progress.bytes = bytes + part.bytes
                    send()
                }) else {
                    result.canceled = true
                    finish(remaining: urls)
                    return
                }
                progress.items[index].bytes = size.bytes
                itemFiles[index] = size.files
                progress.files = files + size.files
                progress.bytes = bytes + size.bytes
                send()
            }
            progress.scanning = false
            rate = TransferRate(at: CFAbsoluteTimeGetCurrent())
        }
        let needed = urls.indices.filter { copies[$0] && !(sameDisk[$0] && clones) }.reduce(Int64(0)) { $0 + (progress.items[$1].bytes ?? 0) }
        if needed > 0, let free = Self.freeSpace(folder), needed > free {
            let volume = (try? folder.resourceValues(forKeys: [.volumeLocalizedNameKey]))?.volumeLocalizedName ?? folder.lastPathComponent
            result.space = .init(needed: needed, free: free, volume: volume)
            AppModel.log("Finder: not enough space, \(needed) bytes needed and \(free) free")
            finish(remaining: urls)
            return
        }

        let folderPath = folder.resolvingSymlinksInPath().path
        var refused: [URL] = []
        var stoppedAt: Int?
        for (index, source) in urls.enumerated() {
            if stop() { stoppedAt = index; break }
            let (bytesBefore, filesBefore) = (progress.bytesDone, progress.filesDone)
            progress.done = index
            progress.name = source.lastPathComponent
            progress.items[index].state = .active
            // Throttled like the rest: hundreds of small files would otherwise flood the panel.
            send()
            var state = CutHUDState.TransferItem.State.done
            func fail(_ reason: String, retry: Bool = true) {
                result.failures.append(.init(url: source, reason: reason, retry: retry))
                state = .failed
            }
            var info = stat()
            let sourcePath = source.resolvingSymlinksInPath().path
            if lstat(source.path, &info) != 0 {
                fail(FinderKeys.reason(ENOENT), retry: false)
            } else if transfer == .move && source.deletingLastPathComponent().resolvingSymlinksInPath().path == folderPath {
                result.count += 1
            } else if folderPath == sourcePath || folderPath.hasPrefix(sourcePath + "/") {
                // A folder cannot be transferred into itself or one of its children.
                fail("A folder can't go inside itself", retry: false)
            } else {
                // lstat, as the copy checks it: a broken link there is a name taken too.
                let name = FinderKeys.freeName(source.lastPathComponent) { var taken = stat(); return lstat(folder.appendingPathComponent($0).path, &taken) == 0 }
                let destination = folder.appendingPathComponent(name)
                if !copies[index] {
                    do {
                        try fm.moveItem(at: source, to: destination)
                        result.count += 1
                        result.placed.append(destination)
                    } catch {
                        if FinderKeys.needsFinder(error) { refused.append(source); state = .waiting } else { fail(FinderKeys.reason(error)) }
                    }
                } else if transfer == .move && !fm.isWritableFile(atPath: source.deletingLastPathComponent().path) {
                    // The original could not be removed afterwards; Finder asks for a password instead.
                    refused.append(source)
                    state = .waiting
                } else {
                    let shown = Self.finderProgress(destination, transfer, bytes: progress.items[index].bytes ?? 0) { [weak self] in self?.cancelTransfer(token) }
                    var published = false
                    let (writtenBefore, writtenFilesBefore) = (written, writtenFiles)
                    let outcome = FinderCopier.copy(source, to: destination, clone: sameDisk[index] && clones, shouldStop: stop) { status in
                        // A file that grew since it was measured must not run the bar past this item.
                        let measured = progress.items[index].bytes ?? status.bytes
                        progress.bytesDone = bytesBefore + min(status.bytes, measured)
                        progress.filesDone = filesBefore + min(status.files, itemFiles[index])
                        progress.items[index].copied = min(status.bytes, measured)
                        written = writtenBefore + status.bytes
                        writtenFiles = writtenFilesBefore + status.files
                        let time = CFAbsoluteTimeGetCurrent()
                        guard time - lastSent >= 0.2 else { return }
                        progress.name = FinderKeys.currentPath(status.path, in: source)
                        shown.completedUnitCount = status.bytes
                        if !published, fm.fileExists(atPath: destination.path) { shown.publish(); published = true }
                        send()
                    }
                    if published { shown.unpublish() }
                    switch outcome {
                    case .copied:
                        result.placed.append(destination)
                        if transfer == .move {
                            do { try fm.removeItem(at: source) } catch {
                                // The copy is complete and stays; part of the original may already be gone.
                                fail("Copied, but the original couldn't be removed", retry: false)
                            }
                        }
                        if state == .done { result.count += 1 }
                    case .canceled:
                        stoppedAt = index
                    case .failed(let code):
                        if transfer == .move && (code == EACCES || code == EPERM) { refused.append(source); state = .waiting }
                        else { fail(FinderKeys.reason(code)) }
                    }
                }
            }
            if stoppedAt != nil { break }
            progress.items[index].state = state
            // Items left to Finder are still to do; the bar stops short of them.
            let handed = state == .waiting
            progress.bytesDone = bytesBefore + (copies[index] && !handed ? progress.items[index].bytes ?? 0 : 0)
            progress.filesDone = filesBefore + (handed ? 0 : itemFiles[index])
            progress.done = index + 1
        }
        result.canceled = stoppedAt != nil
        result.bytes = urls.indices.filter { copies[$0] && progress.items[$0].state == .done }.reduce(Int64(0)) { $0 + (progress.items[$1].bytes ?? 0) }
        var remaining: [URL] = transfer == .copy ? urls : stoppedAt.map { Array(urls[$0...]) } ?? []
        if !refused.isEmpty && !result.canceled {
            progress.name = "Finder is moving \(refused.count == 1 ? refused[0].lastPathComponent : "\(refused.count) items")"
            progress.handedToFinder = true
            send(now: true)
            let canceled = FinderBridge.move(refused, to: folder)
            let left = FinderKeys.remaining(refused, sourceGone: { url in
                var info = stat()
                return lstat(url.path, &info) != 0 && errno == ENOENT
            }, arrived: { fm.fileExists(atPath: folder.appendingPathComponent($0.lastPathComponent).path) })
            result.count += refused.count - left.count
            result.placed += refused.filter { !left.contains($0) }.map { folder.appendingPathComponent($0.lastPathComponent) }
            if canceled { remaining = left; result.canceled = !left.isEmpty }
            else { result.failures += left.map { .init(url: $0, reason: "Finder couldn't move it") } }
        } else if !refused.isEmpty && transfer == .move {
            remaining = refused + remaining
        }
        finish(remaining: retry ? [] : remaining)
    }

    private static func volume(_ url: URL) -> NSObjectProtocol? {
        (try? url.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObjectProtocol
    }

    /// Room on the folder's disk, counting what macOS can free for an important file; nil when the disk does not say.
    private static func freeSpace(_ folder: URL) -> Int64? {
        let values = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 { return important }
        return values?.volumeAvailableCapacity.map(Int64.init)
    }

    /// Finder draws its own bar on the item being written once this is published, with an × that cancels.
    private static func finderProgress(_ destination: URL, _ transfer: FinderTransfer, bytes: Int64, cancel: @escaping () -> Void) -> Foundation.Progress {
        let shown = Foundation.Progress(totalUnitCount: max(bytes, 1))
        shown.kind = .file
        shown.fileOperationKind = .copying
        shown.fileURL = destination
        shown.isCancellable = true
        shown.cancellationHandler = cancel
        return shown
    }

    private func publish(_ token: Int, _ progress: CutHUDState.Progress) {
        DispatchQueue.main.async {
            guard let canceling = self.locked({ self.generation == token && self.transferring ? self.cancelToken == token : nil }) else { return }
            if let current = self.hud.progress, current.done > progress.done { return }
            self.dismiss?.cancel()
            var progress = progress
            progress.canceling = canceling
            self.hud.result = nil
            self.hud.progress = progress
            self.refreshPanel()
        }
    }

    private func finishTransfer(_ token: Int, _ result: CutHUDState.Result, remaining: [URL], retry: Bool) {
        guard let (kind, pasted, items) = locked({ () -> (FinderTransfer, Bool, [URL])? in
            guard generation == token else { return nil }
            generation += 1
            transferring = false
            cancelToken = nil
            if !retry { batch.finish(result.transfer, remaining: remaining, succeeded: result.count > 0 && !result.canceled) }
            return (batch.kind, batch.pasted, batch.urls)
        }) else { return }
        let verb = result.transfer == .move ? "moved" : "copied"
        AppModel.log("Finder: \(verb) \(result.count) items" + (result.failed > 0 ? ", \(result.failed) could not be \(verb)" : "")
                     + (result.canceled ? ", canceled" : "") + (result.bytes > 0 ? ", \(result.bytes) bytes in \(Int(result.seconds)) s" : ""))
        // A list with items that could not be copied stays in sight.
        transferPanelHidden = false
        hud = CutHUDState(items: items.map { .init(url: $0) }, kind: kind, result: result, pasted: pasted && result.failures.isEmpty && !result.canceled)
        refreshPanel()
        pruneImages()
        dismiss?.cancel()
        guard !result.sticky else { return }
        let later = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.hud.result = nil
            self.refreshPanel()
        }
        dismiss = later
        DispatchQueue.main.asyncAfter(deadline: .now() + result.showLength, execute: later)
    }

    // MARK: Collecting images copied in other apps

    /// The clipboard's change count is read twice a second; its contents only when it changed to an image.
    private func startImageWatch() {
        guard imageWatch == nil else { return }
        lastClipboard = NSPasteboard.general.changeCount   // an image copied before turning this on stays out
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.clipboardChanged() }
        imageWatch = timer
        RunLoop.main.add(timer, forMode: .common)
        AppModel.log("Finder: collecting copied images")
    }

    private func stopImageWatch() {
        guard let imageWatch else { return }
        imageWatch.invalidate()
        self.imageWatch = nil
    }

    private func clipboardChanged() {
        let board = NSPasteboard.general
        let count = board.changeCount
        guard count != lastClipboard else { return }
        lastClipboard = count
        // The list's own clipboard (files written by ⌘C in Finder) is never collected again.
        guard locked({ collectImages && !transferring && batch.clipboardCount != count }) else { return }
        if #available(macOS 15.4, *), board.accessBehavior == .alwaysDeny { return }
        let format = FinderKeys.ImageFormat.current
        let types = (board.types ?? []).map(\.rawValue)
        guard let type = FinderKeys.collectableImageType(types, for: format) else {
            let foreign = FinderKeys.foreignTypes(types)
            if !foreign.isEmpty, FinderKeys.imageType(types) != nil, !types.contains(where: FinderKeys.privateMarkers.contains) {
                AppModel.log("Finder: left out a copied image that came with \(foreign.prefix(4).joined(separator: ", "))")
            }
            return
        }
        pasteboard.async { self.saveCopiedImage(type, format: format, clipboardCount: count) }
    }

    /// On the clipboard queue: the image is saved to the cache folder, then joins the list on the main thread.
    private func saveCopiedImage(_ type: String, format: FinderKeys.ImageFormat, clipboardCount count: Int) {
        let board = NSPasteboard.general
        guard board.changeCount == count, let data = board.data(forType: NSPasteboard.PasteboardType(type)),
              board.changeCount == count, let image = FinderKeys.imageFile(data, type: type, format: format) else { return }
        let digest = SHA256.hash(data: image.data).map { String(format: "%02x", $0) }.joined()
        let fm = FileManager.default
        // The same picture again: its saved file is used, in the list, pasted or just let go. Pending, so no prune removes it.
        if let saved = locked({ () -> URL? in
            guard let saved = imageDigests[digest] else { return nil }
            pendingImages.insert(saved)
            return saved
        }) {
            if fm.fileExists(atPath: saved.path) {
                let thumbnail = Self.thumbnail(saved)
                DispatchQueue.main.async { self.addCopiedImage(saved, digest: digest, clipboardCount: count, thumbnail: thumbnail) }
                return
            }
            locked { _ = pendingImages.remove(saved) }
        }
        guard let folder = Self.imageFolder(create: true) else { return }
        let name = FinderKeys.freeName(FinderKeys.imageName(at: Date(), ext: image.ext)) { fm.fileExists(atPath: folder.appendingPathComponent($0).path) }
        let url = folder.appendingPathComponent(name)
        locked { _ = pendingImages.insert(url) }
        guard (try? image.data.write(to: url, options: .atomic)) != nil else {
            locked { _ = pendingImages.remove(url) }
            return
        }
        let thumbnail = Self.thumbnail(url)
        DispatchQueue.main.async { self.addCopiedImage(url, digest: digest, clipboardCount: count, thumbnail: thumbnail) }
    }

    /// From the second item on, the clipboard holds the whole list as files, so ⌘V in any app pastes all of it.
    /// A single image stays on the clipboard as copied, for apps that take only pictures. An image already in
    /// the list changes nothing but the clipboard; after a paste it starts a new list.
    private func addCopiedImage(_ url: URL, digest: String, clipboardCount count: Int, thumbnail: NSImage? = nil) {
        let board = NSPasteboard.general
        let current = board.changeCount == count
        let update = locked { () -> (batch: FinderFileBatch, changed: Bool)? in
            pendingImages.remove(url)
            guard collectImages, !transferring else { return nil }
            let before = (batch.urls, batch.pasted)
            guard batch.addImage(url, clipboardCount: current ? count : nil) else { return nil }
            imageDigests[digest] = url
            if current && batch.urls.count > 1 { batch.syncClipboard(board, expecting: count) }
            return (batch, before != (batch.urls, batch.pasted))
        }
        if let update {
            if let listClipboard = update.batch.clipboardCount, listClipboard == board.changeCount { lastClipboard = listClipboard }
            if let thumbnail { thumbnails[url] = thumbnail }
            if update.changed {
                dismiss?.cancel()
                hud = CutHUDState(items: update.batch.urls.map { .init(url: $0) }, kind: update.batch.kind)
                flashList()
                refreshPanel()
                AppModel.log("Finder: added a copied image, \(update.batch.urls.count) in the list")
            }
        }
        pruneImages()
    }

    /// Removes saved images no list holds any more (also those left from an earlier run).
    /// An image that leaves the list stays for FinderKeys.imageGrace, for apps still reading a pasted file.
    private func pruneImages() {
        guard Thread.isMainThread else { DispatchQueue.main.async { self.pruneImages() }; return }
        let now = Date()
        let (keep, waiting) = locked { () -> (Set<URL>, Bool) in
            let listed = Set(batch.urls)
            // Only saved images wait; files collected in Finder are never removed.
            for url in listedImages.subtracting(listed) where url.deletingLastPathComponent().lastPathComponent == "Copied Images" {
                releasedImages[url] = now
            }
            listedImages = listed
            releasedImages = FinderKeys.recentlyReleased(releasedImages, now: now).filter { !listed.contains($0.key) }
            let keep = listed.union(pendingImages).union(releasedImages.keys)
            imageDigests = imageDigests.filter { keep.contains($0.value) }
            return (keep, !releasedImages.isEmpty)
        }
        thumbnails = thumbnails.filter { keep.contains($0.key) }
        pruneLater?.cancel()
        pruneLater = nil
        if waiting {
            let later = DispatchWorkItem { [weak self] in self?.pruneImages() }
            pruneLater = later
            DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: later)
        }
        pasteboard.async {
            guard let folder = Self.imageFolder(create: false) else { return }
            let fm = FileManager.default
            let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            // Read again here: an image saved since then is pending or in the list.
            let current = self.locked { Set(self.batch.urls).union(self.pendingImages).union(self.releasedImages.keys) }
            for file in FinderKeys.unusedImages(files, keeping: current) { try? fm.removeItem(at: file) }
        }
    }

    /// ~/Library/Caches/<bundle id>/Copied Images.
    private static func imageFolder(create: Bool) -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let folder = caches.appendingPathComponent(Bundle.main.bundleIdentifier ?? "CatsInMenubar", isDirectory: true)
            .appendingPathComponent("Copied Images", isDirectory: true)
        if create { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        return FileManager.default.fileExists(atPath: folder.path) ? folder : nil
    }

    private static func thumbnail(_ url: URL) -> NSImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 48,
                                        kCGImageSourceCreateThumbnailWithTransform: true]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }

    // MARK: Pasting the list into other apps

    /// ⌃⌘V in another app, or the panel's Paste button: the list goes on the clipboard as files, as if
    /// copied in Finder, a ⌘V follows, and the clipboard is put back. Any thread.
    @discardableResult func pasteListHere() -> Bool {
        guard let target = NSWorkspace.shared.frontmostApplication?.processIdentifier, target != getpid(),
              locked({ () -> Bool in
                  guard cutPaste, !finderFront, !transferring, !pastingList, !batch.urls.isEmpty else { return false }
                  pastingList = true
                  return true
              }) else { return false }
        DispatchQueue.main.async { self.pasteList(into: target) }
        return true
    }

    private func pasteList(into target: pid_t) {
        let board = NSPasteboard.general
        let (urls, listClipboard) = locked { (batch.urls, batch.clipboardCount) }
        let files = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        let before = board.changeCount
        let saved = FinderKeys.snapshot(board)
        board.clearContents()
        guard !files.isEmpty, board.writeObjects(FinderKeys.listItems(files)) else {
            FinderKeys.restore(saved, to: board)
            lastClipboard = board.changeCount
            locked { pastingList = false }
            NSSound.beep()
            return
        }
        let ours = board.changeCount
        lastClipboard = ours
        replay(FinderKeys.v, ifFront: target)
        AppModel.log("Finder: pasted \(files.count) items into another app")
        DispatchQueue.main.asyncAfter(deadline: .now() + FinderKeys.restoreDelay) {
            // Something copied meanwhile stays; only the list's clipboard is put back.
            let restored = board.changeCount == ours
            if restored {
                FinderKeys.restore(saved, to: board)
                self.lastClipboard = board.changeCount
            }
            let (kind, pasted) = self.locked { () -> (FinderTransfer, Bool) in
                // The list's own clipboard, put back, still stands for the list.
                if restored && listClipboard == before { self.batch.clipboardCount = board.changeCount }
                self.batch.markPasted()
                self.pastingList = false
                return (self.batch.kind, self.batch.pasted)
            }
            self.hud.pasted = pasted
            self.showResult(.init(transfer: kind, count: files.count, pasted: true))
        }
    }

    /// ⌘V in another app pasted the list from the clipboard: a copy list goes out of sight.
    private func notePasted(clipboardCount count: Int) {
        let pasted = locked { () -> Bool in
            guard batch.clipboardCount == count, !batch.urls.isEmpty else { return false }
            batch.markPasted()
            return batch.pasted
        }
        guard pasted, !hud.pasted else { return }
        hud.pasted = true
        refreshPanel()
        AppModel.log("Finder: the list was pasted with ⌘V in another app")
    }

    private func showResult(_ result: CutHUDState.Result) {
        hud.result = result
        refreshPanel()
        dismiss?.cancel()
        let later = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.hud.result = nil
            self.refreshPanel()
        }
        dismiss = later
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: later)
    }

    /// With the panel kept to Finder, an image joining the list still shows it for a moment.
    private func flashList() {
        guard !locked({ finderFront || showEverywhere }) else { return }
        flashing = true
        flashEnd?.cancel()
        let end = DispatchWorkItem { [weak self] in
            self?.flashing = false
            self?.refreshPanel()
        }
        flashEnd = end
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: end)
    }

    // MARK: Dragging items out of the panel

    struct ListDrag { let files: [URL]; let kind: FinderTransfer; let whole: Bool; let token: Int }

    func select(_ url: URL, extend: Bool) {
        (selected, selectionAnchor) = FinderKeys.select(url, in: hud.items.map(\.url), selected: selected, anchor: selectionAnchor, extend: extend)
    }

    func clearSelection() {
        selectionAnchor = nil
        if !selected.isEmpty { selected = [] }
    }

    /// A drag of listed items that are still there (main thread).
    func startDrag(_ urls: [URL], whole: Bool) -> ListDrag? {
        guard let (kind, token) = locked({ () -> (FinderTransfer, Int)? in
            transferring || pastingList || batch.urls.isEmpty ? nil : (batch.kind, generation)
        }) else { return nil }
        let files = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        return files.isEmpty ? nil : ListDrag(files: files, kind: kind, whole: whole, token: token)
    }

    /// Dropping a whole copy list counts as pasting it, so it hides. Items Finder moved out of a cut list
    /// leave it; Finder may still be moving them, so look again for a few seconds.
    func endDrag(_ drag: ListDrag, operation: NSDragOperation) {
        guard !operation.isEmpty else { return }
        clearSelection()
        AppModel.log("Finder: dragged \(drag.files.count) items out of the panel")
        if drag.kind == .copy {
            guard drag.whole, locked({ () -> Bool in
                guard generation == drag.token, batch.kind == .copy, !batch.urls.isEmpty else { return false }
                batch.markPasted()
                return batch.pasted
            }) else { return }
            hud.pasted = true
            refreshPanel()
        } else if operation.contains(.move) {
            for delay in [0.3, 1.5, 5] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    let gone = drag.files.filter { url in
                        var info = stat()
                        return lstat(url.path, &info) != 0 && errno == ENOENT
                    }
                    if !gone.isEmpty { self?.takeOff(gone) }
                }
            }
        }
    }

    // MARK: Pasting an image as a file

    private enum ImagePaste { case notImage, saved, failed }

    private func pasteImage(into target: pid_t, expecting expected: Int) {
        pasteboard.async {
            let board = NSPasteboard.general
            let format = FinderKeys.ImageFormat.current
            guard board.changeCount == expected, let type = FinderKeys.imageType((board.types ?? []).map(\.rawValue), for: format) else {
                DispatchQueue.main.async { self.finishImage(.notImage, target: target) }
                return
            }
            guard let data = board.data(forType: NSPasteboard.PasteboardType(type)), let image = FinderKeys.imageFile(data, type: type, format: format) else {
                DispatchQueue.main.async { self.finishImage(.failed, target: target) }
                return
            }
            self.work.async {
                guard let folder = FinderBridge.insertionLocation() else {
                    DispatchQueue.main.async { self.finishImage(.failed, target: target) }
                    return
                }
                let fm = FileManager.default
                let name = FinderKeys.freeName(FinderKeys.imageName(at: Date(), ext: image.ext)) { fm.fileExists(atPath: folder.appendingPathComponent($0).path) }
                let saved = (try? image.data.write(to: folder.appendingPathComponent(name), options: .atomic)) != nil
                if saved { AppModel.log("Finder: pasted an image as \(name)") }
                DispatchQueue.main.async { self.finishImage(saved ? .saved : .failed, target: target) }
            }
        }
    }

    private func finishImage(_ result: ImagePaste, target: pid_t) {
        locked { pastingImage = false }
        switch result {
        case .saved: break
        case .failed: NSSound.beep()
        case .notImage: replay(FinderKeys.v, ifFront: target)
        }
    }

    /// Replays a key that Finder should handle itself.
    private func replay(_ key: Int64, flags: CGEventFlags = .maskCommand, ifFront target: pid_t) {
        guard target != 0, NSWorkspace.shared.frontmostApplication?.processIdentifier == target,
              let source = CGEventSource(stateID: .hidSystemState) else { return }
        source.userData = Self.replayMarker
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: false) else { return }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { up.post(tap: .cghidEventTap) }
    }

    // MARK: The floating panel

    private func updatePanelClipboardStatus() {
        let count = NSPasteboard.general.changeCount
        let current = locked { batch.clipboardCount == count }
        if hud.clipboardUnchanged != current { hud.clipboardUnchanged = current }
    }

    /// The file list shows in Finder. Transfer progress and results can show in any app.
    private func refreshPanel() {
        guard Thread.isMainThread else { DispatchQueue.main.async { self.refreshPanel() }; return }
        let (show, front, everywhere) = locked { (showHUD, finderFront, showEverywhere) }
        let showItems = show && (front || everywhere || flashing) && hud.showsItems
        if showItems {
            updatePanelClipboardStatus()
            if clipboardWatch == nil {
                let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.updatePanelClipboardStatus() }
                clipboardWatch = timer
                RunLoop.main.add(timer, forMode: .common)
            }
        } else {
            clipboardWatch?.invalidate()
            clipboardWatch = nil
        }
        let visible = show && ((hud.progress != nil && !transferPanelHidden) || hud.result != nil || showItems)
        guard visible else { panel?.orderOut(nil); return }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let size = panel.contentView?.fittingSize ?? NSSize(width: CutHUDView.width, height: 80)
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
        if let frame = FinderKeys.panelFrame(size: size, topLeft: panelTopLeft, screens: NSScreen.screens.map(\.visibleFrame), pointer: screen?.visibleFrame) {
            panel.setFrame(frame, display: true)
        }
        panel.orderFrontRegardless()
    }

    /// Where the user dropped the panel (its top-left corner), kept across launches; nil for the usual place.
    private lazy var panelTopLeft: NSPoint? = {
        guard let saved = UserDefaults.standard.array(forKey: Pref.finderPanelTopLeft) as? [Double], saved.count == 2 else { return nil }
        return NSPoint(x: saved[0], y: saved[1])
    }()

    /// Updates the panel position during a drag (main thread). `done` saves it. Pass nil to restore the default.
    func movePanel(topLeft: NSPoint?, done: Bool) {
        panelTopLeft = topLeft
        guard done else { return }
        if let topLeft { UserDefaults.standard.set([Double(topLeft.x), Double(topLeft.y)], forKey: Pref.finderPanelTopLeft) }
        else { UserDefaults.standard.removeObject(forKey: Pref.finderPanelTopLeft) }
        refreshPanel()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: CutHUDView.width, height: 80), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: CutHUDView(shortcuts: self))
        return panel
    }
}

/// The file list and its transfer status.
struct CutHUDView: View {
    static let width: CGFloat = 286
    private let visibleRows = 5
    private let rowHeight: CGFloat = 22
    private let rowSpacing: CGFloat = 4
    @ObservedObject var shortcuts: FinderShortcuts
    /// For the preview pictures: a state to draw instead of the live one.
    var preview: CutHUDState?
    var previewItemsShown: Bool?
    var body: some View {
        let hud = preview ?? shortcuts.hud
        VStack(alignment: .leading, spacing: 8) {
            if let result = hud.result {
                resultView(result)
            } else if let progress = hud.progress {
                progressView(progress)
            } else {
                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: hud.kind == .move ? "scissors" : "document.on.document").foregroundStyle(.orange)
                        Text(hud.kind == .move ? "Cut" : "Copy").font(.system(size: 13, weight: .semibold))
                        Text("\(hud.items.count)").font(.system(size: 11, weight: .semibold)).padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Capsule().fill(Color.orange.opacity(0.25)))
                        if !shortcuts.selected.isEmpty {
                            Text("\(shortcuts.selected.count) selected").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .overlay(PanelMoveArea(shortcuts: shortcuts, onClick: { shortcuts.clearSelection() }))
                    Button { shortcuts.reset(clearClipboard: true) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain).help("Clear file list")
                }
                if hud.items.count > visibleRows {
                    ScrollView { fileRows(hud.items).padding(.trailing, 8) }
                        .frame(height: CGFloat(visibleRows) * rowHeight + CGFloat(visibleRows - 1) * rowSpacing)
                } else {
                    fileRows(hud.items)
                }
                HStack(spacing: 6) {
                    if shortcuts.panelInFinder {
                        Button { shortcuts.transferFromPanel(hud.kind) } label: {
                            HStack(spacing: 5) {
                                Text(hud.kind == .move ? "Move \(hud.items.count) Here" : "Copy \(hud.items.count) Here")
                                Text(hud.clipboardUnchanged ? "⌘V" : FinderKeys.batchShortcut).foregroundStyle(.secondary)
                            }
                        }
                        if hud.kind == .move {
                            Button("Copy Here") { shortcuts.transferFromPanel(.copy) }
                        }
                    } else {
                        // Another app: the items paste there as files; nothing is moved.
                        Button { shortcuts.pasteListHere() } label: {
                            HStack(spacing: 5) {
                                Text("Paste \(hud.items.count) Here")
                                Text(hud.clipboardUnchanged ? "⌘V" : FinderKeys.batchShortcut).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: Self.width, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16).fill(.regularMaterial)
            .overlay(PanelMoveArea(shortcuts: shortcuts).clipShape(RoundedRectangle(cornerRadius: 16))))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.12), lineWidth: 1).allowsHitTesting(false))
    }

    @ViewBuilder private func progressView(_ progress: CutHUDState.Progress) -> some View {
        let itemsShown = previewItemsShown ?? shortcuts.transferItemsShown
        HStack(spacing: 8) {
            Image(systemName: progress.transfer == .move ? "arrow.forward.circle" : "plus.circle").foregroundStyle(.blue)
            Text(progress.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 6)
            if progress.scanning {
                Text(progress.total == 1 ? "1 item" : "\(progress.total) items").font(.system(size: 11)).foregroundStyle(.secondary)
            } else if progress.bytes > 0 {
                Text(FinderKeys.bytes(progress.bytesDone, of: progress.bytes)).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
            }
            // Away, the transfer goes on in the menu bar panel's card, which can bring this back.
            Button { shortcuts.hideTransferPanel(true) } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }
                .buttonStyle(.plain).help("Hide; the transfer keeps running in the menu bar panel")
        }
        if let fraction = progress.fraction { ProgressView(value: fraction).progressViewStyle(.linear) }
        else { ProgressView().progressViewStyle(.linear) }
        if progress.scanning {
            HStack(spacing: 6) {
                Text(progress.counting)
                    .font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                Spacer(minLength: 0)
                cancelButton(progress)
            }
        } else {
            HStack(spacing: 6) {
                Text(progress.speed).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                Spacer(minLength: 0)
                if let fraction = progress.fraction {
                    Text("\(Int(fraction * 100))%").font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            if !progress.name.isEmpty {
                Text(progress.name).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            HStack(spacing: 6) {
                if progress.total > 1 {
                    Button { shortcuts.showTransferItems(!itemsShown) } label: {
                        HStack(spacing: 4) {
                            Image(systemName: itemsShown ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold))
                            Text(itemsShown ? "Items" : progress.left == 1 ? "1 item left" : "\(progress.left) items left")
                        }
                        .font(.system(size: 11)).foregroundStyle(.secondary).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                cancelButton(progress)
            }
            if itemsShown && progress.total > 1 { transferRows(progress.items) }
        }
    }

    private func cancelButton(_ progress: CutHUDState.Progress) -> some View {
        Button("Cancel") { shortcuts.cancelTransfer() }
            .controlSize(.small)
            .disabled(progress.canceling || progress.handedToFinder)
    }

    private func transferRows(_ items: [CutHUDState.TransferItem]) -> some View {
        let rows = VStack(alignment: .leading, spacing: rowSpacing) {
            ForEach(items) { item in
                HStack(spacing: 6) {
                    Group {
                        switch item.state {
                        case .done: Image(systemName: "checkmark").foregroundStyle(.green)
                        case .active: Image(systemName: "circle.lefthalf.filled").foregroundStyle(.blue)
                        case .failed: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                        case .waiting: Image(systemName: "circle").foregroundStyle(.secondary)
                        }
                    }
                    .font(.system(size: 9, weight: .semibold)).frame(width: 12)
                    Image(nsImage: shortcuts.thumbnails[item.url] ?? NSWorkspace.shared.icon(forFile: item.url.path)).resizable().aspectRatio(contentMode: .fit)
                        .frame(width: 15, height: 15)
                    Text(item.name).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if item.state == .active, let bytes = item.bytes, bytes > 0 {
                        ProgressView(value: min(Double(item.copied) / Double(bytes), 1)).progressViewStyle(.linear).controlSize(.mini).frame(width: 60)
                    } else if let bytes = item.bytes {
                        Text(FinderKeys.bytes(bytes)).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                .frame(height: rowHeight)
                .opacity(item.state == .waiting ? 0.55 : 1)
            }
        }
        return Group {
            if items.count > visibleRows {
                ScrollView { rows.padding(.trailing, 8) }
                    .frame(height: CGFloat(visibleRows) * rowHeight + CGFloat(visibleRows - 1) * rowSpacing)
            } else {
                rows
            }
        }
    }

    @ViewBuilder private func resultView(_ result: CutHUDState.Result) -> some View {
        let verb = result.pasted ? "pasted" : result.transfer == .move ? "moved" : "copied"
        HStack(alignment: .top, spacing: 8) {
            Group {
                if result.space != nil { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange) }
                else if result.failed > 0 { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                else if result.canceled { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                else { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
            }
            .padding(.top, 1)
            VStack(alignment: .leading, spacing: 1) {
                if let space = result.space {
                    Text("Not enough space").font(.system(size: 13, weight: .semibold))
                    Text("Needs \(FinderKeys.bytes(space.needed)), “\(space.volume)” has \(FinderKeys.bytes(space.free)) free.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    if result.canceled {
                        Text(result.transfer == .move ? "Move canceled" : "Copy canceled").font(.system(size: 13, weight: .semibold))
                    }
                    if result.count > 0 {
                        Text(result.count == 1 ? "1 item \(verb)" : "\(result.count) items \(verb)")
                            .font(result.canceled ? .system(size: 11) : .system(size: 13, weight: .semibold))
                            .foregroundStyle(result.canceled ? .secondary : .primary)
                    }
                    if result.failed > 0 {
                        Text(result.failed == 1 ? "1 item couldn't be \(verb)" : "\(result.failed) items couldn't be \(verb)")
                            .font(.system(size: 11)).foregroundStyle(.orange)
                    }
                }
            }
            Spacer(minLength: 0)
            if result.sticky {
                Button { shortcuts.closeResult() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).help("Close")
            }
        }
        if !result.failures.isEmpty {
            Divider()
            ForEach((result.failures.filter(\.retry) + result.failures.filter { !$0.retry }).prefix(3)) { failure in
                HStack(spacing: 6) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: failure.url.path)).resizable().aspectRatio(contentMode: .fit)
                        .frame(width: 17, height: 17)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(failure.name).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                        Text(failure.reason).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if failure.retry && result.folder != nil {
                        Button("Retry") { shortcuts.retry(failure) }.controlSize(.small)
                    }
                }
            }
            if result.failures.count > 3 {
                Text("and \(result.failures.count - 3) more").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        let summary = result.bytes > 0 && result.seconds >= 2 ? "\(FinderKeys.bytes(result.bytes)) in \(FinderKeys.duration(result.seconds))" : nil
        let reveal = result.space == nil && result.folder != nil && (result.sticky || (result.seconds >= 10 && !result.placed.isEmpty))
        if summary != nil || reveal {
            HStack(spacing: 6) {
                if let summary { Text(summary).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit() }
                Spacer(minLength: 0)
                if reveal { Button("Show in Finder") { shortcuts.revealResult() }.controlSize(.small) }
            }
        }
    }

    private func fileRows(_ items: [CutHUDState.Item]) -> some View {
        let urls = items.map(\.url)
        let selected = shortcuts.selected
        return LazyVStack(spacing: rowSpacing) {
            ForEach(items) { item in
                let dragged = FinderKeys.dragged(item.url, in: urls, selected: selected)
                HStack(spacing: 6) {
                    HStack(spacing: 6) {
                        Image(nsImage: shortcuts.thumbnails[item.url] ?? NSWorkspace.shared.icon(forFile: item.url.path)).resizable().aspectRatio(contentMode: .fit)
                            .frame(width: 17, height: 17)
                        Text(item.name).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.accentColor.opacity(selected.contains(item.url) ? 0.3 : 0))
                        .padding(.horizontal, -4))
                    .overlay(ListDragArea(shortcuts: shortcuts, urls: dragged, whole: dragged.count == urls.count,
                                          tip: selected.count > 1 && selected.contains(item.url)
                                              ? "Drag to drop the \(selected.count) selected items"
                                              : "Click to select, ⇧-click for a range, then drag them together",
                                          click: { shortcuts.select(item.url, extend: $0) }))
                    Button { shortcuts.removeItem(item.url) } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                            .frame(width: rowHeight, height: rowHeight)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(item.name) from list")
                    .help("Remove from list")
                }
                .frame(height: rowHeight)
            }
        }
    }
}

/// Drags listed files out of the panel, into Finder or any app that takes files.
struct ListDragArea: NSViewRepresentable {
    let shortcuts: FinderShortcuts
    let urls: [URL]
    let whole: Bool
    let tip: String?
    /// A click without a drag; true with ⇧ held.
    let click: (Bool) -> Void

    func makeNSView(context: Context) -> ListDragView { ListDragView() }
    func updateNSView(_ view: ListDragView, context: Context) {
        view.shortcuts = shortcuts
        view.urls = urls
        view.whole = whole
        view.click = click
        if view.toolTip != tip { view.toolTip = tip }
    }
}

final class ListDragView: NSView, NSDraggingSource {
    weak var shortcuts: FinderShortcuts?
    var urls: [URL] = []
    var whole = false
    var click: ((Bool) -> Void)?
    private var pressed: NSPoint?
    private var drag: FinderShortcuts.ListDrag?
    /// Keeps the source alive while a drag outlasts its row.
    private static var dragging: ListDragView?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) { pressed = event.locationInWindow }
    override func mouseUp(with event: NSEvent) {
        guard pressed != nil else { return }
        pressed = nil
        click?(event.modifierFlags.contains(.shift))
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = pressed, hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 3 else { return }
        pressed = nil
        guard let shortcuts, let drag = shortcuts.startDrag(urls, whole: whole) else { return }
        let point = convert(event.locationInWindow, from: nil)
        let items = drag.files.enumerated().map { index, url -> NSDraggingItem in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let offset = CGFloat(min(index, 3)) * 4
            item.setDraggingFrame(NSRect(x: point.x - 16 + offset, y: point.y - 16 - offset, width: 32, height: 32),
                                  contents: shortcuts.thumbnails[url] ?? NSWorkspace.shared.icon(forFile: url.path))
            return item
        }
        self.drag = drag
        Self.dragging = self
        let session = beginDraggingSession(with: items, event: event, source: self)
        session.draggingFormation = .pile
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        guard context == .outsideApplication, let drag else { return [] }
        return FinderKeys.dragOperations(drag.kind)
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if let drag { shortcuts?.endDrag(drag, operation: operation) }
        drag = nil
        Self.dragging = nil
    }
}

/// Drag the title or background to move the panel, or double-click to restore its default position.
struct PanelMoveArea: NSViewRepresentable {
    let shortcuts: FinderShortcuts
    var onClick: (() -> Void)? = nil

    func makeNSView(context: Context) -> PanelMoveView { PanelMoveView() }
    func updateNSView(_ view: PanelMoveView, context: Context) {
        view.shortcuts = shortcuts
        view.onClick = onClick
    }
}

final class PanelMoveView: NSView {
    weak var shortcuts: FinderShortcuts?
    var onClick: (() -> Void)?
    private var start: (pointer: NSPoint, origin: NSPoint)?
    private var moved = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        if event.clickCount == 2 { start = nil; shortcuts?.movePanel(topLeft: nil, done: true); return }
        start = (NSEvent.mouseLocation, window.frame.origin)
        moved = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start, let window else { return }
        let pointer = NSEvent.mouseLocation
        let origin = NSPoint(x: start.origin.x + pointer.x - start.pointer.x, y: start.origin.y + pointer.y - start.pointer.y)
        if !moved { moved = true; NSCursor.closedHand.push() }
        window.setFrameOrigin(origin)
        shortcuts?.movePanel(topLeft: NSPoint(x: origin.x, y: origin.y + window.frame.height), done: false)
    }

    override func mouseUp(with event: NSEvent) {
        defer { start = nil; moved = false }
        guard start != nil else { return }
        if moved {
            NSCursor.pop()
            guard let window else { return }
            shortcuts?.movePanel(topLeft: NSPoint(x: window.frame.minX, y: window.frame.maxY), done: true)
        } else {
            onClick?()
        }
    }
}

/// Finder over Automation. macOS asks the user once, the first time.
enum FinderBridge {
    private static let queue = DispatchQueue(label: "Finder scripts")

    /// Whether this app may control Finder, asking the user if they have not decided yet.
    static func mayControlFinder() -> Bool { finderPermission(ask: true) == noErr }

    /// The Automation answer for Finder: noErr, errAEEventNotPermitted, errAEEventWouldRequireUserConsent
    /// (not asked, when `ask` is false) or procNotFound. Blocks while macOS asks, or while Finder hangs.
    static func finderPermission(ask: Bool) -> OSStatus {
        var target = AEAddressDesc()
        let created = FinderShortcuts.finderID.withCString { AECreateDesc(DescType(typeApplicationBundleID), $0, strlen($0), &target) }
        guard created == noErr else { return OSStatus(created) }
        defer { AEDisposeDesc(&target) }
        return AEDeterminePermissionToAutomateTarget(&target, AEEventClass(typeWildCard), AEEventID(typeWildCard), ask)
    }

    /// Runs a script; nil on any error. `canceled` reports the user's Cancel (-128).
    private static func run(_ source: String, canceled: UnsafeMutablePointer<Bool>? = nil) -> NSAppleEventDescriptor? {
        queue.sync {
            guard mayControlFinder(), let script = NSAppleScript(source: source) else { return nil }
            var error: NSDictionary?
            let result = script.executeAndReturnError(&error)
            if let error {
                if (error[NSAppleScript.errorNumber] as? Int) == -128 { canceled?.pointee = true }
                return nil
            }
            return result
        }
    }

    static func literal(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Finder's selected items.
    static func selection() -> [URL] {
        let script = """
        tell application "Finder"
            set paths to {}
            repeat with f in (get selection)
                set end of paths to POSIX path of (f as alias)
            end repeat
            return paths
        end tell
        """
        guard let result = run(script), result.numberOfItems > 0 else { return [] }
        var urls: [URL] = []
        for index in 1...result.numberOfItems {
            guard let path = result.atIndex(index)?.stringValue, path.hasPrefix("/") else { return [] }
            urls.append(URL(fileURLWithPath: path))
        }
        return urls
    }

    /// The folder Finder would paste into.
    static func insertionLocation() -> URL? {
        guard let path = run("tell application \"Finder\" to return POSIX path of (insertion location as alias)")?.stringValue,
              path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Has Finder move items this app may not touch (Finder asks for a password if needed). True when canceled.
    static func move(_ items: [URL], to folder: URL) -> Bool {
        let targets = items.map { "POSIX file \(literal($0.path)) as alias" }.joined(separator: ", ")
        let script = """
        with timeout of 600 seconds
            tell application "Finder"
                set targets to {\(targets)}
                move targets to folder (POSIX file \(literal(folder.path)) as alias) without replacing
            end tell
        end timeout
        """
        var canceled = false
        _ = run(script, canceled: &canceled)
        return canceled
    }
}

private func finderTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, userInfo: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let shortcuts = Unmanaged<FinderShortcuts>.fromOpaque(userInfo).takeUnretainedValue()
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { shortcuts.reenable(); return Unmanaged.passUnretained(event) }
    guard type == .keyDown else { return Unmanaged.passUnretained(event) }
    return shortcuts.handle(event).map { Unmanaged.passUnretained($0) }
}
