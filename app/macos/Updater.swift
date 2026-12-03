import Cocoa
import Darwin
import ServiceManagement

// stable is the deployment channel; main is the beta channel, where changes arrive first. Only the
// app-owned checkout in Application Support is ever changed; developer folders are never read or updated by the app.
// Each Mac tests and builds with its own local signing identity.
final class Updater: ObservableObject {
    static let shared = Updater()
    // Only checks run on their own; installing always waits for the button.
    @Published var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: "autoUpdate") }
    }
    @Published private(set) var checking = false
    @Published private(set) var status = ""
    @Published private(set) var available: String?
    /// The branch updates come from: "stable" (default) or "main" (beta).
    @Published private(set) var channel = UpdateChannel.current
    /// True while the user is dragging a cat; installation waits until it ends.
    var isBusy: () -> Bool = { false }

    static let every: TimeInterval = 3 * 3600, retry: TimeInterval = 10, first: TimeInterval = 60
    static let repository = "https://github.com/jason401/cats-in-menubar.git"
    static let bundleID = "local.catsinmenubar"
    static let support = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Cats in Menubar")
    static let target = URL(fileURLWithPath: "/Applications/Cats in Menubar.app")
    let root = Updater.support.appendingPathComponent("source")
    var revision: String { Bundle.main.object(forInfoDictionaryKey: "CatsSourceRevision") as? String ?? "" }
    /// Only the copy in /Applications updates itself. A development build runs as it is.
    var installed: Bool { Bundle.main.bundleURL.standardizedFileURL == Self.target.standardizedFileURL }
    /// True while the installer helper prepares the swap; channel and Update Now wait for it.
    @Published private(set) var installing = false
    @Published private(set) var progress: UpdateProgress?
    private var updates: URL { Self.support.appendingPathComponent("updates") }
    private var staged: URL { root.appendingPathComponent("build/Cats in Menubar.app") }
    private var testedRevision: URL { root.appendingPathComponent("build/tested-revision") }
    private var stateFile: URL { Self.support.appendingPathComponent("update.json") }
    private let work = DispatchQueue(label: "updater")
    private var timer: Timer?
    private struct PreparedUpdate {
        let staged: URL
        let revision: String
        let channel: String?
    }
    private var pendingUpdate: PreparedUpdate?
    private var waitTask: DispatchWorkItem?
    private var stoppingInstaller: Process?

    private init() {
        enabled = UserDefaults.standard.object(forKey: "autoUpdate") as? Bool ?? true
        let state = Self.startupState(loadState(), revision: revision)
        status = Self.describe(state)
        if state["status"] == "available" { available = state["next"] }
    }

    /// The installer saves its result after the new app starts, so startup may read the previous build's offer.
    static func startupState(_ state: [String: String], revision: String) -> [String: String] {
        guard state["status"] == "available" else { return state }
        guard state["current"] == revision, let next = state["next"], !next.isEmpty, next != revision else {
            return [:]
        }
        return state
    }

    func start() {
        acknowledgeInstallation()
        guard installed else {
            status = "Development copy: updates run only in /Applications."
            return
        }
        schedule(after: Self.first) { if $0.enabled { $0.check() } }
        timer = Timer.scheduledTimer(withTimeInterval: Self.every, repeats: true) { [weak self] _ in
            guard let self, self.enabled else { return }
            self.check()
        }
    }

    private func schedule(after seconds: TimeInterval, _ step: @escaping (Updater) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            if let self { step(self) }
        }
    }

    /// Switches between Stable and Beta, then looks right away. What the other channel found no longer applies.
    func setChannel(_ name: String) {
        guard UpdateChannel.all.contains(name), name != channel else { return }
        cancelWaiting()
        progress = nil
        channel = name
        UserDefaults.standard.set(name, forKey: UpdateChannel.key)
        setAvailable(nil)
        report(["status": ""])
        if installed && !checking && !installing { check() }   // a running check looks again when it ends
    }

    /// True while `branch` is still the chosen channel (asked from the update queue).
    private func still(_ branch: String) -> Bool { DispatchQueue.main.sync { channel == branch } }

    /// Looks for a new version on the chosen channel. Changes nothing on this Mac's app.
    func check() {
        guard installed, !checking, !installing, pendingUpdate == nil else { return }
        progress = nil
        checking = true
        let branch = channel
        report(["status": "checking"], save: false)
        work.async {
            defer { DispatchQueue.main.async { self.finished(branch) } }
            do {
                try self.withSource(branch) { step in
                    // The channel changed while this ran: its result belongs to the other channel.
                    guard self.still(branch) else { return }
                    self.report(["status": "available", "current": self.revision, "next": step.new])
                    self.setAvailable(step.new)
                }
            } catch {
                if self.still(branch) { self.report(["status": "failed", "current": self.revision, "detail": String(describing: error)]) }
            }
        }
    }

    /// Ends a check or install; if the channel changed meanwhile, looks again (without installing).
    private func finished(_ branch: String) {
        checking = false
        if channel != branch { check() } else { resumeWhenIdle() }
    }

    /// Runs only after the user asks: tests, builds and installs the chosen channel's version.
    func install() {
        guard installed, !checking, !installing, stoppingInstaller?.isRunning != true else { return }
        if pendingUpdate != nil { resumeWhenIdle(); return }
        let branch = channel
        progress = UpdateProgress(estimates: UpdateProgress.saved)
        // Fetch, build and test during interaction; only replacing the app waits for idle.
        checking = true
        report(["status": "checking"], save: false)
        work.async {
            defer { DispatchQueue.main.async { self.settle(); self.finished(branch) } }
            do {
                try self.withSource(branch) { step in
                    // A build made earlier for this version is reused.
                    let ready = (try? self.git("rev-parse", "HEAD")) == step.new && !step.switching
                        && (try? String(contentsOf: self.testedRevision, encoding: .utf8)) == step.new
                        && (NSDictionary(contentsOf: self.staged.appendingPathComponent("Contents/Info.plist"))?["CatsSourceRevision"] as? String) == step.new
                    if !ready {
                        do {
                            try? FileManager.default.removeItem(at: self.testedRevision)
                            try step.advance(self.gitStep)
                            self.report(["status": "building", "current": self.revision, "next": step.new], save: false)
                            self.update { $0.move(to: 1) }
                            defer { self.dropCompilerCache() }
                            try self.shell(["zsh", "tools/build_app.sh"], timeout: 30 * 60, step: "build")
                            self.report(["status": "testing", "current": self.revision, "next": step.new], save: false)
                            self.update { $0.move(to: 2) }
                            try self.shell(["zsh", "tools/test.sh", "--skip-build"], timeout: 30 * 60, step: "tests")
                            try step.new.write(to: self.testedRevision, atomically: true, encoding: .utf8)
                        } catch {
                            // Only this private, clean checkout can be reset; never a developer folder.
                            step.restore(self.gitStep)
                            throw error
                        }
                    }
                    // Building takes minutes: a channel picked meanwhile waits for a new Update Now.
                    guard self.still(branch) else { return }
                    self.handoff(staged: self.staged, next: step.new, channel: branch)
                }
            } catch {
                if self.still(branch) { self.report(["status": "failed", "current": self.revision, "detail": String(describing: error)]) }
            }
        }
    }

    /// All UI progress mutations stay on the main thread.
    private func update(_ change: @escaping (inout UpdateProgress) -> Void) {
        if Thread.isMainThread {
            if progress != nil { change(&progress!) }
        } else { DispatchQueue.main.async { self.update(change) } }
    }

    private func settle() {
        if let current = progress, !current.failed, !current.waiting, !installing { progress = nil }
    }

    /// One-time move of a development build into /Applications, asked for explicitly (`--install-self`).
    func installSelf() {
        guard !installed else { return }
        handoff(staged: Bundle.main.bundleURL, next: revision)
    }

    /// The Swift module cache (about 280 MB of prebuilt Apple frameworks) is only reused by the next
    /// build, hours away; dropping it keeps the update folder small at the cost of a slower build.
    private func dropCompilerCache() {
        try? FileManager.default.removeItem(at: root.appendingPathComponent("build/module-cache"))
    }

    private func setAvailable(_ next: String?) {
        DispatchQueue.main.async { if self.available != next { self.available = next } }
    }

    // MARK: Steps

    /// Holds the source lock, fetches `branch` and calls `body` only when it is newer than the
    /// running app. Other outcomes are reported here.
    private func withSource(_ branch: String, _ body: (ChannelStep) throws -> Void) throws {
        try FileManager.default.createDirectory(at: Self.support, withIntermediateDirectories: true)
        let lockFD = open(Self.support.appendingPathComponent("source.lock").path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard lockFD >= 0 else { throw Failure(description: "Cannot open update lock") }
        defer { close(lockFD) }
        guard flock(lockFD, LOCK_EX | LOCK_NB) == 0 else { return report(["status": "postponed"]) }
        defer { flock(lockFD, LOCK_UN) }
        guard root.resolvingSymlinksInPath().path == root.path else {
            throw Failure(description: "Update source must not be a symbolic link")
        }
        // The checkout keeps all commits (for the ancestry checks below) but only the file contents it
        // actually checks out, so old artwork in the history is never downloaded. An older full clone
        // is only a cache of this app, and is replaced once.
        if FileManager.default.fileExists(atPath: root.path),
           (try? git("config", "--get", "remote.origin.partialclonefilter")) != "blob:none" {
            try FileManager.default.removeItem(at: root)
        }
        if !FileManager.default.fileExists(atPath: root.path) {
            let temporary = Self.support.appendingPathComponent("source-clone-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: temporary) }
            _ = try execute(["/usr/bin/git", "clone", "--filter=blob:none", "--branch", branch, "--single-branch", Self.repository, temporary.path],
                            timeout: 180, step: "clone", directory: Self.support)
            try FileManager.default.moveItem(at: temporary, to: root)
        }
        guard try git("remote", "get-url", "origin") == Self.repository else {
            throw Failure(description: "Unexpected update repository")
        }
        guard try git("status", "--porcelain", "--untracked-files=normal").isEmpty else {
            return report(["status": "local-changes"])
        }
        let step = try ChannelStep.look(branch: branch, revision: revision, git: gitStep)
        switch step.outcome {
        case .newer: try body(step)
        case .current:
            setAvailable(nil)
            report(["status": "current", "current": revision])
        case .localCommits: report(["status": "local-commits"])
        case .otherBranch: report(["status": "other-branch", "detail": step.head])
        case .localBuild:
            setAvailable(nil)
            report(["status": "local-build", "current": revision])
        case .ahead:
            setAvailable(nil)
            report(["status": "ahead", "current": revision, "channel": branch])
        }
    }

    /// `channel` is the update channel this install came from; nil for moving a development build.
    private func handoff(staged: URL, next: String, channel: String? = nil) {
        DispatchQueue.main.async {
            guard UpdateChannel.proceeds(started: channel, now: self.channel) else {
                self.report(["status": "channel-changed", "current": self.revision])
                return
            }
            guard !self.installing else { return }
            self.update { $0.move(to: 3) }
            guard !self.isBusy() else {
                self.waitForIdle(PreparedUpdate(staged: staged, revision: next, channel: channel))
                return
            }
            do {
                try FileManager.default.createDirectory(at: self.updates, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                let token = UUID().uuidString
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
                var args = [staged.appendingPathComponent("Contents/Resources/install_app.py").path,
                            "--staged", staged.path, "--current", Bundle.main.bundleURL.path,
                            "--target", Self.target.path, "--support", Self.support.path,
                            "--pid", String(ProcessInfo.processInfo.processIdentifier), "--token", token]
                if SMAppService.mainApp.status == .enabled { args.append("--restore-login") }
                process.arguments = args
                process.currentDirectoryURL = URL(fileURLWithPath: "/")
                process.environment = Self.cleanEnvironment()
                process.standardInput = FileHandle.nullDevice
                let log = self.updates.appendingPathComponent("install.log")
                if !FileManager.default.fileExists(atPath: log.path) { FileManager.default.createFile(atPath: log.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
                let output = try FileHandle(forWritingTo: log)
                try output.seekToEnd()
                process.standardOutput = output
                process.standardError = output
                try process.run()
                self.installing = true
                self.report(["status": "installing", "current": self.revision, "next": next], save: false)
                self.waitForInstaller(process, token: token, next: next, channel: channel, deadline: Date().addingTimeInterval(120))
            } catch { self.report(["status": "failed", "detail": String(describing: error)]) }
        }
    }

    private func waitForInstaller(_ process: Process, token: String, next: String, channel: String?, deadline: Date) {
        // Poll without blocking the UI. Recheck busy immediately before quitting.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            let ready = self.updates.appendingPathComponent(token + ".ready")
            if FileManager.default.fileExists(atPath: ready.path) {
                // The last moment before the swap: a channel picked meanwhile cancels this install.
                guard UpdateChannel.proceeds(started: channel, now: self.channel) else {
                    process.terminate()
                    self.installing = false
                    self.report(["status": "channel-changed", "current": self.revision])
                    self.check()
                    return
                }
                guard !self.isBusy() else {
                    process.terminate()
                    self.stoppingInstaller = process
                    self.installing = false
                    self.waitForIdle(PreparedUpdate(staged: self.installed ? self.staged : Bundle.main.bundleURL,
                                                    revision: next, channel: channel))
                    return
                }
                if SMAppService.mainApp.status == .enabled {
                    do { try SMAppService.mainApp.unregister() }
                    catch {
                        process.terminate()
                        self.installing = false
                        self.report(["status": "failed", "detail": "Could not unregister old login item: \(error)"])
                        return
                    }
                }
                self.update { $0.move(to: 4) }
                if let progress = self.progress { UpdateProgress.remember(progress) }
                NSApp.terminate(nil)
            } else if !process.isRunning || Date() > deadline {
                if process.isRunning { process.terminate() }
                self.installing = false
                self.report(["status": "failed", "detail": "Installer preparation failed; see updates/install.log"])
            } else { self.waitForInstaller(process, token: token, next: next, channel: channel, deadline: deadline) }
        }
    }

    /// Called after dragging/laser use ends, and by a short fallback timer.
    func resumeWhenIdle() {
        guard let prepared = pendingUpdate else { return }
        guard UpdateChannel.proceeds(started: prepared.channel, now: channel) else { cancelWaiting(); return }
        guard !checking, !installing else { return }
        // The previous helper must release its install lock and finish cleanup before another starts.
        if stoppingInstaller?.isRunning == true { scheduleWait(after: 0.1); return }
        stoppingInstaller = nil
        if isBusy() { waitForIdle(prepared); return }
        if prepared.channel != nil {
            let built = NSDictionary(contentsOf: prepared.staged.appendingPathComponent("Contents/Info.plist"))?["CatsSourceRevision"] as? String
            let tested = try? String(contentsOf: testedRevision, encoding: .utf8)
            guard built == prepared.revision, tested == prepared.revision else {
                cancelWaiting()
                install()
                return
            }
        }
        cancelWaiting()
        update { $0.resumeAfterWaiting() }
        report(["status": "resuming", "current": revision, "next": prepared.revision], save: false)
        handoff(staged: prepared.staged, next: prepared.revision, channel: prepared.channel)
    }

    private func cancelWaiting() {
        waitTask?.cancel()
        waitTask = nil
        pendingUpdate = nil
    }

    private func scheduleWait(after delay: TimeInterval) {
        waitTask?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.resumeWhenIdle() }
        waitTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: task)
    }

    private func waitForIdle(_ prepared: PreparedUpdate) {
        pendingUpdate = prepared
        update { $0.waitForWork(retry: Self.retry) }
        report(["status": "waiting", "current": revision, "next": prepared.revision])
        scheduleWait(after: Self.retry)
    }

    /// The new app confirms it started, so the installer can finish (or roll back if it never does).
    private func acknowledgeInstallation() {
        let journal = updates.appendingPathComponent("transaction.json")
        guard let data = try? Data(contentsOf: journal),
              let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if record["phase"] as? String == "starting",
           record["target"] as? String == Bundle.main.bundleURL.path,
           record["revision"] as? String == revision, let token = record["token"] as? String,
           UUID(uuidString: token) != nil {
            if record["restoreLogin"] as? Bool == true {
                do { try SMAppService.mainApp.register() }
                catch { report(["status": "failed", "detail": "Login item registration failed: \(error)"]) }
            }
            let confirmation: [String: Any] = ["revision": revision, "pid": ProcessInfo.processInfo.processIdentifier]
            if let ack = try? JSONSerialization.data(withJSONObject: confirmation) {
                try? ack.write(to: updates.appendingPathComponent(token + ".ack"), options: .atomic)
            }
        } else if record["phase"] as? String == "failed", record["restoreLogin"] as? Bool == true {
            try? SMAppService.mainApp.register()
        }
    }

    struct Failure: Error, CustomStringConvertible { let description: String }

    @discardableResult
    private func git(_ arguments: String..., timeout: TimeInterval = 60) throws -> String {
        try gitStep(arguments, timeout)
    }

    /// Git in the update checkout, for ChannelStep.
    private var gitStep: ChannelStep.Git {
        { [unowned self] arguments, timeout in
            try self.execute(["/usr/bin/git", "-C", self.root.path] + arguments, timeout: timeout, step: "git " + (arguments.first ?? ""))
        }
    }

    private func shell(_ arguments: [String], timeout: TimeInterval, step: String) throws {
        _ = try execute(["/usr/bin/env"] + arguments, timeout: timeout, step: step, live: true)
    }

    private static func cleanEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        for key in ["PWD", "OLDPWD"] { env.removeValue(forKey: key) }
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["PYTHONDONTWRITEBYTECODE"] = "1"
        return env
    }

    private func execute(_ command: [String], timeout: TimeInterval, step: String, directory: URL? = nil, live: Bool = false) throws -> String {
        let process = Process(), out = Pipe()
        process.executableURL = URL(fileURLWithPath: command[0])
        process.arguments = Array(command.dropFirst())
        process.currentDirectoryURL = directory ?? root
        process.environment = Self.cleanEnvironment()
        process.standardOutput = out
        process.standardError = out
        process.standardInput = FileHandle.nullDevice
        try process.run()
        var data = Data()
        let reader = DispatchQueue(label: "updater-read"), done = DispatchSemaphore(value: 0)
        reader.async {
            while true {
                let chunk = out.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                data.append(chunk)
                if live {
                    if data.count > 65_536 { data = Data(data.suffix(65_536)) }
                    if let line = UpdateProgress.lastLine(data) { self.update { $0.show(line) } }
                }
            }
            done.signal()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            process.waitUntilExit()
            throw Failure(description: "\(step) timed out")
        }
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0 else {
            throw Failure(description: "\(step) failed" + (text.isEmpty ? "" : ": " + String(text.suffix(160))))
        }
        return text
    }

    // MARK: State

    private func loadState() -> [String: String] {
        guard let data = try? Data(contentsOf: stateFile),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: String] else { return [:] }
        return json
    }

    private func report(_ state: [String: String], save: Bool = true) {
        var state = state
        state["at"] = ISO8601DateFormatter().string(from: Date())
        if save {
            try? FileManager.default.createDirectory(at: Self.support, withIntermediateDirectories: true)
            if let data = try? JSONSerialization.data(withJSONObject: state, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: stateFile, options: .atomic)
            }
        }
        let text = Self.describe(state)
        AppModel.log("Update: \(text)")
        let publish = {
            self.status = text
            if state["status"] == "failed" { self.progress?.failed = true }
            if state["status"] == "waiting" { self.progress?.waiting = true }
            if state["status"] == "channel-changed" { self.progress = nil }
        }
        if Thread.isMainThread { publish() } else { DispatchQueue.main.async(execute: publish) }
    }

    static func describe(_ s: [String: String]) -> String {
        func short(_ rev: String?) -> String { String((rev ?? "").prefix(7)) }
        let when: String = {
            guard let at = s["at"].flatMap({ ISO8601DateFormatter().date(from: $0) }) else { return "" }
            let f = DateFormatter()
            f.dateFormat = Calendar.current.isDateInToday(at) ? "h:mm a" : "M/d h:mm a"
            return " · " + f.string(from: at)
        }()
        switch s["status"] ?? "" {
        case "checking": return "Checking for a new version…"
        case "testing": return "Testing \(short(s["next"]))…"
        case "building": return "Building \(short(s["next"]))…"
        case "installing": return "Installing \(short(s["next"]))…"
        case "available": return "New version \(short(s["next"])) is available. Click Update Now to install." + when
        case "waiting": return "Update prepared. Waiting for you to finish dragging or using the laser pointer."
        case "resuming": return "Interaction finished. Applying the prepared update…"
        case "current": return "Up to date (\(short(s["current"])))" + when
        case "updated":
            if s["previous"] == nil || s["previous"] == s["current"] { return "Installed: \(short(s["current"]))" + when }
            return "Updated: \(short(s["previous"])) → \(short(s["current"]))" + when
        case "postponed": return "Another update step is running" + when
        case "local-changes": return "Skipped: the update copy has local changes" + when
        case "local-commits": return "Skipped: the update copy has commits not on GitHub" + when
        case "other-branch": return "Skipped: the update copy is on \(s["detail"] ?? "another branch"), not stable or main" + when
        case "local-build": return "Waiting: this Mac runs a local build that is not on GitHub yet, so it cannot be compared. It checks again once pushed (for an old install, reinstall with the installer)" + when
        case "channel-changed": return "Installation cancelled: the channel changed" + when
        case "ahead":
            let label = UpdateChannel.label(s["channel"] ?? "stable")
            return "This Mac already runs a newer version than \(label); it updates once \(label) catches up." + when
        case "failed": return "Update failed; keeping this version: " + (s["detail"] ?? "") + when
        default: return ""
        }
    }
}

/// The update channels: stable (default) and main, the beta channel where new changes arrive first.
enum UpdateChannel {
    static let all = ["stable", "main"]
    static let key = "updateChannel"
    static var current: String { valid(UserDefaults.standard.string(forKey: key)) }
    static func valid(_ name: String?) -> String { name.flatMap { all.contains($0) ? $0 : nil } ?? "stable" }
    /// An install started on `started` goes on only while that is still the chosen channel (nil: no channel, e.g. moving a development build).
    static func proceeds(started: String?, now: String) -> Bool { started == nil || started == now }
    static func label(_ name: String) -> String { name == "main" ? "Beta (main)" : "Stable" }
    /// The branch this app was built from (written by build_app.sh); "main" shows as Beta.
    static var built: String { Bundle.main.object(forInfoDictionaryKey: "CatsSourceChannel") as? String ?? "" }
}

/// One look at an update channel from the app's private checkout: what it found, and how to move there.
struct ChannelStep {
    enum Outcome: Equatable { case current, newer, ahead, localBuild, localCommits, otherBranch }
    typealias Git = (_ arguments: [String], _ timeout: TimeInterval) throws -> String
    let branch: String, head: String, old: String, new: String, outcome: Outcome
    /// The user picked the other channel: the checkout follows it.
    var switching: Bool { head != branch }

    /// Fetches `branch` and compares it with the checkout and with `revision`, the running app's commit.
    /// The checkout is cloned with one branch only, so the fetched commit is read from FETCH_HEAD.
    static func look(branch: String, revision: String, git: Git) throws -> ChannelStep {
        let head = try git(["rev-parse", "--abbrev-ref", "HEAD"], 60), old = try git(["rev-parse", "HEAD"], 60)
        func step(_ new: String, _ outcome: Outcome) -> ChannelStep {
            ChannelStep(branch: branch, head: head, old: old, new: new, outcome: outcome)
        }
        guard UpdateChannel.all.contains(head) else { return step(old, .otherBranch) }
        _ = try git(["fetch", "-q", "origin", branch], 90)
        let new = try git(["rev-parse", "FETCH_HEAD"], 60)
        func ancestor(_ a: String, _ b: String) -> Bool { (try? git(["merge-base", "--is-ancestor", a, b], 60)) != nil }
        func known(_ commit: String) -> Bool { (try? git(["cat-file", "-e", commit + "^{commit}"], 60)) != nil }
        // Compare against the running app, not only the checkout (a failed build may leave the checkout newer).
        if revision == new {
            if head != branch { _ = try git(["checkout", "-q", "-B", branch, new], 60) }
            return step(new, .current)
        }
        if head == branch && !ancestor(old, new) { return step(new, .localCommits) }
        if !revision.isEmpty {
            // A build from the other channel may be ahead of this one: never go back.
            for other in UpdateChannel.all where other != branch && !known(revision) {
                _ = try? git(["fetch", "-q", "origin", other], 90)
            }
            // A commit GitHub does not have (a local build not pushed yet) cannot be compared: wait.
            if !known(revision) { return step(new, .localBuild) }
            if !ancestor(revision, new) { return step(new, .ahead) }
        }
        return step(new, .newer)
    }

    /// Moves the checkout to the new commit: a fast-forward, or onto the other channel's branch.
    func advance(_ git: Git) throws {
        if switching { _ = try git(["checkout", "-q", "-B", branch, new], 60) }
        else { _ = try git(["merge", "--ff-only", "-q", new], 60) }
    }

    /// After failed tests or build: back to the branch and commit the running app came from.
    func restore(_ git: Git) {
        if switching { _ = try? git(["checkout", "-q", "--force", "-B", head, old], 60) }
        else { _ = try? git(["reset", "-q", "--hard", old], 60) }
    }
}

/// Actual update order: fetch, build, test, prepare, restart.
struct UpdateProgress: Equatable {
    static let names = ["Fetch", "Build", "Test", "Prepare", "Restart"]
    static let count = names.count
    static let key = "updateStepSeconds"
    var stage = 0
    var started: Date, stageStarted: Date, lineAt: Date
    var line = ""
    var waiting = false, failed = false
    var waitCheckedAt: Date?, waitNextAt: Date?
    var skipped: Set<Int> = []
    var seconds: [Int: TimeInterval] = [:]
    var estimates: [Int: TimeInterval]
    init(estimates: [Int: TimeInterval] = [:], at now: Date = Date()) {
        self.estimates = estimates
        started = now; stageStarted = now; lineAt = now
    }
    mutating func move(to next: Int, at now: Date = Date()) {
        guard next > stage, next < Self.count else { return }
        seconds[stage] = max(0, now.timeIntervalSince(stageStarted))
        for step in stage + 1..<next { skipped.insert(step) }
        stage = next; stageStarted = now; lineAt = now; line = ""; waiting = false
    }
    mutating func waitForWork(at now: Date = Date(), retry: TimeInterval) {
        waiting = true
        waitCheckedAt = now
        waitNextAt = now.addingTimeInterval(retry)
        line = ""
    }
    mutating func resumeAfterWaiting(at now: Date = Date()) {
        waiting = false
        waitCheckedAt = nil
        waitNextAt = nil
        stageStarted = now
        lineAt = now
    }
    mutating func show(_ text: String, at now: Date = Date()) { line = text; lineAt = now }
    func remaining(at now: Date) -> TimeInterval? {
        var left: TimeInterval = 0
        for step in stage..<Self.count - 1 where !skipped.contains(step) {
            guard let last = estimates[step] else { return nil }
            left += step == stage ? max(0, last - now.timeIntervalSince(stageStarted)) : last
        }
        return left
    }
    func fraction(at now: Date) -> Double? {
        if failed || waiting { return 1 }
        guard let last = estimates[stage], last > 0 else { return nil }
        return min(0.95, max(0.05, now.timeIntervalSince(stageStarted) / last))
    }
    func quiet(at now: Date) -> TimeInterval? {
        guard (1...2).contains(stage), !waiting, !failed else { return nil }
        let silent = now.timeIntervalSince(lineAt)
        return silent >= 30 ? silent : nil
    }
    func summary(at now: Date) -> String {
        let prefix = "\(stage + 1)/\(Self.count) "
        if failed { return prefix + "Stopped at \(Self.names[stage])" }
        if waiting {
            let seconds = max(0, Int(ceil((waitNextAt ?? now).timeIntervalSince(now))))
            return "Ready · waiting for interaction to finish · checking again in \(seconds)s"
        }
        let doing = ["Fetching", "Building", "Testing", "Preparing", "Restarting"][stage]
        var text = prefix + doing + " · \(Self.duration(now.timeIntervalSince(started))) elapsed"
        if let left = remaining(at: now), stage < Self.count - 1 {
            text += left < 60 ? " · under a minute left" : " · about \(Int(ceil(left / 60))) min left"
        }
        return text
    }
    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return total < 60 ? "\(total)s" : "\(total / 60)m \(total % 60)s"
    }
    static func lastLine(_ data: Data) -> String? {
        let text = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "\u{1B}\\[[0-9;]*[A-Za-z]", with: "", options: .regularExpression)
        return text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .last(where: { !$0.isEmpty }).map { String($0.prefix(160)) }
    }
    static var saved: [Int: TimeInterval] {
        let stored = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        return Dictionary(uniqueKeysWithValues: stored.compactMap { name, value in
            guard let step = Int(name), (0..<count).contains(step), value.isFinite, value > 0 else { return nil }
            return (step, value)
        })
    }
    static func remember(_ progress: UpdateProgress) {
        var times = progress.estimates
        for (step, value) in progress.seconds where !progress.skipped.contains(step) { times[step] = value }
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: times.map { (String($0.key), $0.value) }), forKey: key)
    }
}
