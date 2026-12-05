import Foundation

// What a long move or copy shows while it runs: the size measured first, the bytes written as they go,
// the speed and time left, and why an item failed. The panel is in FinderShortcuts.swift.

/// Copies one item, a file or a whole folder, with copyfile(3), reporting each file and the bytes written.
/// On one disk that allows it, files are cloned, as FileManager does. Symbolic links are copied as links.
enum FinderCopier {
    enum Outcome: Equatable { case copied, canceled, failed(Int32) }

    /// How far one item has got: the file being written and everything written so far, in it included.
    struct Status: Equatable { var path = ""; var bytes: Int64 = 0; var files = 0 }

    struct Size: Equatable { var bytes: Int64 = 0; var files = 0 }

    /// Every file in the item and the bytes they hold, as copyfile will count them. Nil when stopped.
    static func measure(_ url: URL, shouldStop: () -> Bool, report: (Size) -> Void) -> Size? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return Size() }
        guard info.st_mode & S_IFMT == S_IFDIR else {
            let size = Size(bytes: info.st_mode & S_IFMT == S_IFREG ? Int64(info.st_size) : 0, files: 1)
            report(size)
            return shouldStop() ? nil : size
        }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .fileSizeKey]
        guard let walk = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) else { return Size() }
        var size = Size(), last = CFAbsoluteTimeGetCurrent()
        for case let item as URL in walk {
            let values = try? item.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true { continue }
            size.files += 1
            if values?.isRegularFile == true { size.bytes += Int64(values?.fileSize ?? 0) }
            if size.files % 64 == 0 {
                if shouldStop() { return nil }
                let now = CFAbsoluteTimeGetCurrent()
                if now - last >= 0.1 { last = now; report(size) }
            }
        }
        return shouldStop() ? nil : size
    }

    /// Copies `source` to `destination`, which must not exist yet: onto a folder, copyfile would copy into it.
    /// A stopped or failed copy is removed, but only what this copy created.
    static func copy(_ source: URL, to destination: URL, clone: Bool, shouldStop: @escaping () -> Bool, report: @escaping (Status) -> Void) -> Outcome {
        var info = stat()
        guard lstat(destination.path, &info) != 0 else { return .failed(EEXIST) }
        guard let state = copyfile_state_alloc() else { return .failed(ENOMEM) }
        defer { copyfile_state_free(state) }
        let context = Unmanaged.passRetained(CopyContext(destination: destination.path, shouldStop: shouldStop, report: report))
        defer { context.release() }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(copyCallback, to: UnsafeRawPointer.self))
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), context.toOpaque())
        var flags = COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_EXCL | COPYFILE_NOFOLLOW_SRC
        if clone { flags |= COPYFILE_CLONE }
        let result = copyfile(source.path, destination.path, state, copyfile_flags_t(flags))
        let code = errno
        let copied = context.takeUnretainedValue()
        let outcome: Outcome = copied.canceled ? .canceled : copied.error != 0 ? .failed(copied.error)
            : result == 0 ? .copied : .failed(code != 0 ? code : EIO)
        // EEXIST can only mean an item that appeared there meanwhile: inside a folder this copy made, nothing else writes.
        if outcome != .copied && outcome != .failed(EEXIST) && copied.owns { try? FileManager.default.removeItem(at: destination) }
        return outcome
    }
}

private final class CopyContext {
    let destination: String
    /// Whether copyfile started writing the destination itself, not something inside an item already there.
    var owns = false
    let shouldStop: () -> Bool
    let report: (FinderCopier.Status) -> Void
    var status = FinderCopier.Status()
    var finished: Int64 = 0   // bytes of the files already written
    var error: Int32 = 0
    var canceled = false
    init(destination: String, shouldStop: @escaping () -> Bool, report: @escaping (FinderCopier.Status) -> Void) {
        self.destination = destination
        self.shouldStop = shouldStop
        self.report = report
    }
}

/// Answering QUIT to any later call, not only to the one that saw the stop, ends the whole folder:
/// copyfile otherwise drops just the file being written and goes on with the next.
private let copyCallback: copyfile_callback_t = { what, stage, state, source, destination, pointer in
    let code = errno   // before anything else here can change it
    guard let pointer else { return COPYFILE_CONTINUE }
    let context = Unmanaged<CopyContext>.fromOpaque(pointer).takeUnretainedValue()
    if context.canceled || context.error != 0 { return COPYFILE_QUIT }
    if context.shouldStop() { context.canceled = true; return COPYFILE_QUIT }
    let top = destination.map { String(cString: $0) == context.destination } ?? false
    if stage == COPYFILE_ERR {
        // EXCL found something that appeared there after the check: it is not ours to remove.
        if top && code == EEXIST { context.owns = false }
        context.error = code != 0 ? code : EIO
        return COPYFILE_QUIT
    }
    // Claimed only once copyfile goes ahead with it; a stop above leaves the path untouched.
    if !context.owns, top, stage == COPYFILE_START, what == COPYFILE_RECURSE_FILE || what == COPYFILE_RECURSE_DIR { context.owns = true }
    switch (what, stage) {
    case (COPYFILE_RECURSE_FILE, COPYFILE_START):
        if let source { context.status.path = String(cString: source) }
    case (COPYFILE_COPY_DATA, COPYFILE_PROGRESS):
        var copied: off_t = 0
        if copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied) == 0 { context.status.bytes = context.finished + Int64(copied) }
    case (COPYFILE_RECURSE_FILE, COPYFILE_FINISH):
        var info = stat()
        if let source, lstat(source, &info) == 0, info.st_mode & S_IFMT == S_IFREG { context.finished += Int64(info.st_size) }
        context.status.bytes = context.finished
        context.status.files += 1
    default:
        return COPYFILE_CONTINUE
    }
    context.report(context.status)
    return COPYFILE_CONTINUE
}

/// Bytes and files per second, smoothed over a few seconds so one slow file or a burst of small ones does not swing it.
struct TransferRate {
    static let smoothing: Double = 5, warmUp: Double = 2
    private(set) var bytesPerSecond: Double?, filesPerSecond: Double?
    private var last: (time: Double, bytes: Int64, files: Int)?
    private let started: Double

    init(at time: Double) { started = time }

    mutating func add(bytes: Int64, files: Int, at time: Double) {
        guard let last else { self.last = (time, bytes, files); return }
        let span = time - last.time
        guard span >= 0.2 else { return }
        let weight = 1 - exp(-span / Self.smoothing)
        func blend(_ old: Double?, _ new: Double) -> Double { old.map { $0 + weight * (new - $0) } ?? new }
        bytesPerSecond = blend(bytesPerSecond, Double(bytes - last.bytes) / span)
        filesPerSecond = blend(filesPerSecond, Double(files - last.files) / span)
        self.last = (time, bytes, files)
    }

    /// Time left for what is still to do; nil in the first seconds, while the speed is still a guess.
    /// Bytes decide it; only a transfer of empty files goes by the file count.
    func secondsLeft(bytes: Int64, files: Int, at time: Double) -> Double? {
        guard time - started >= Self.warmUp else { return nil }
        if bytes > 0 { return bytesPerSecond.flatMap { $0 > 0 ? Double(bytes) / $0 : nil } }
        if files > 0 { return filesPerSecond.flatMap { $0 > 0 ? Double(files) / $0 : nil } }
        return 0
    }
}

extension FinderKeys {
    private static let byteUnits: [(Double, String)] = [(1e12, "TB"), (1e9, "GB"), (1e6, "MB"), (1e3, "KB")]

    /// Sizes as Finder counts them, in powers of 1000: "18.3 GB", "640 KB".
    static func bytes(_ count: Int64) -> String {
        let value = Double(count)
        guard let (scale, unit) = byteUnits.first(where: { value >= $0.0 }) else { return count == 1 ? "1 byte" : "\(count) bytes" }
        return unit == "KB" ? "\(Int((value / scale).rounded())) KB" : String(format: "%.1f %@", value / scale, unit)
    }

    /// "4.2 of 18.3 GB": both in the unit of the whole.
    static func bytes(_ done: Int64, of total: Int64) -> String {
        let whole = bytes(total)
        guard let (scale, unit) = byteUnits.first(where: { Double(total) >= $0.0 }) else { return "\(done) of \(whole)" }
        let part = Double(min(done, total)) / scale
        return (unit == "KB" ? "\(Int(part.rounded()))" : String(format: "%.1f", part)) + " of " + whole
    }

    /// "112 MB/s", "8.4 MB/s".
    static func rate(_ bytesPerSecond: Double) -> String {
        let value = max(bytesPerSecond, 0)
        guard let (scale, unit) = byteUnits.first(where: { value >= $0.0 }) else { return "\(Int(value)) bytes/s" }
        let scaled = value / scale
        return (scaled >= 10 || unit == "KB" ? "\(Int(scaled.rounded()))" : String(format: "%.1f", scaled)) + " \(unit)/s"
    }

    /// Rounded the way people say it: "a few seconds left", "about 30 sec left", "about 2 min left".
    static func timeLeft(_ seconds: Double) -> String {
        if seconds < 10 { return "a few seconds left" }
        if seconds < 55 { return "about \(Int((seconds / 10).rounded(.up)) * 10) sec left" }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "about \(max(minutes, 1)) min left" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "about \(hours) hr left" : "about \(hours) hr \(rest) min left"
    }

    /// How long a finished transfer took: "12 s", "2 min 48 s", "1 hr 5 min".
    static func duration(_ seconds: Double) -> String {
        let total = max(Int(seconds.rounded()), 0)
        if total < 60 { return "\(total) s" }
        if total < 3600 { return total % 60 == 0 ? "\(total / 60) min" : "\(total / 60) min \(total % 60) s" }
        let minutes = (total % 3600) / 60
        return minutes == 0 ? "\(total / 3600) hr" : "\(total / 3600) hr \(minutes) min"
    }

    /// Why an item could not be moved or copied, in a few words.
    static func reason(_ code: Int32) -> String {
        switch code {
        case EACCES, EPERM: "Permission denied"
        case ENOSPC, EDQUOT: "Not enough space"
        case EEXIST: "An item with that name is already there"
        case ENOENT: "It's no longer there"
        case EROFS: "The disk is read-only"
        case ENAMETOOLONG: "The name is too long for that disk"
        case EFBIG: "Too large for that disk's format"
        case EIO, ENXIO, ENODEV: "The disk couldn't be read or written"
        default: String(cString: strerror(code))
        }
    }

    static func reason(_ error: Error) -> String {
        let e = error as NSError
        if e.domain == NSPOSIXErrorDomain { return reason(Int32(e.code)) }
        if let under = e.userInfo[NSUnderlyingErrorKey] as? NSError, under.domain == NSPOSIXErrorDomain { return reason(Int32(under.code)) }
        if needsFinder(error) { return reason(EACCES) }
        if e.domain == NSCocoaErrorDomain && e.code == NSFileWriteOutOfSpaceError { return reason(ENOSPC) }
        if e.domain == NSCocoaErrorDomain && (e.code == NSFileNoSuchFileError || e.code == NSFileReadNoSuchFileError) { return reason(ENOENT) }
        if e.domain == NSCocoaErrorDomain && e.code == NSFileWriteFileExistsError { return reason(EEXIST) }
        return e.localizedDescription
    }

    /// The file being written, inside the item: "Scans/raw/scan_012.mat".
    static func currentPath(_ path: String, in item: URL) -> String {
        let root = item.path
        guard path.count > root.count, path.hasPrefix(root + "/") else { return item.lastPathComponent }
        return item.lastPathComponent + path.dropFirst(root.count)
    }
}
