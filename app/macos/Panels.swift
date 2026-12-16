import Cocoa
import ServiceManagement
import SwiftUI

/// Preference keys in the app's own UserDefaults domain.
enum Pref {
    static let count = "catCount", paused = "paused", quiet = "quiet"
    static let fixedLineup = "useCustomLineup", lineup = "catLineup"
    static let rotate = "rotateCats", rotatePace = "rotatePace"   // pace: 0 often, 1 normal, 2 now and then
    static let activity = "activity", adaptivePower = "adaptivePower", allowDrag = "allowDrag"
    static let nightQuiet = "nightQuiet", nightFrom = "nightFrom", nightTo = "nightTo"
    static let interval = "monitorInterval", topApps = "topApps"
    static let toyColor = "toyColor"           // -1 = a different color each time
    static let laser = "laserPointer"
    static let scrollReverse = "scrollReverse", scrollSources = "scrollSources"
    static let display = "catDisplay", displayName = "catDisplayName"   // "" = the main display
    static let cpuWheel = "cpuWheel"   // a cat in a running wheel next to the tower shows CPU use
    static let wheelSwapRange = "wheelSwapRange" // WheelShift preset for wheel cats taking turns, 0 = the wheel cat stays
    static let wheelCat = "wheelCat"             // the cat in the wheel (CatAppearance JSON), one of the colony
    static let wheelSwapSeconds = "wheelSwapSeconds" // unregistered: a fixed wait in seconds, for checking turns by hand
    static let wheelSwap = "wheelSwap"           // old fixed minutes, migrated once to wheelSwapRange
    static let wheelBattery = "wheelBattery"         // the wheel's band shows the battery charge
    static let wheelBatteryMono = "wheelBatteryMono" // that gauge in the menu bar's color instead of green
    static let faceStream = "aiFaceStream"           // the wheel also shows on the AI Face board (FaceStream)
    static let showCPU = "showCPU", showGPU = "showGPU", showMemory = "showMemory", showDisk = "showDisk", showBattery = "showBattery", showNetwork = "showNetwork"
    static let tidy = "menuBarTidy"                 // picked apps leave the menu bar and show in the panel (macOS 27)
    static let tidyApps = "menuBarTidyApps"         // their bundle ids, in panel order
    static let tidyLeftmost = "menuBarTidyLeftmost" // keep the tower left of every other icon while tidying
    static let finderCutPaste = "finderCutPaste"       // ⌘X then ⌘V moves files in Finder (FinderShortcuts)
    static let finderPasteImages = "finderPasteImages" // ⌘V in Finder saves a copied image as a PNG file
    static let finderCutPasteHUD = "finderCutPasteHUD" // the floating panel listing cut items (on unless turned off)
    static let finderHUDEverywhere = "finderHUDEverywhere" // the panel shows over every app, not only Finder
    static let finderPanelTopLeft = "finderPanelTopLeft" // unregistered: [x, y] where the panel was dragged to; unset, it sits at the top middle
    static let finderCutAdds = "finderCutAdds"         // another ⌘X adds to the cut instead of replacing it
    static let finderCopyAdds = "finderCopyAdds"       // ⌘C in Finder collects items for the next paste
    static let finderCollectImages = "finderCollectImages" // images copied in any app join the copy list
    static let finderImageFormat = "finderImageFormat" // how pasted and collected images are saved: png, jpeg or original
    static let quitOnClose = "quitOnClose"             // picked apps quit when their last window closes (QuitOnClose)
    static let quitOnCloseApps = "quitOnCloseApps"     // picked bundle ids: the only apps that quit, none by default
    static let panelOnHover = "panelOnHover"           // resting the pointer on the icon opens the panel (DashboardPanel)
    static let playground = "playground"               // a strip the cats play on instead of the whole menu bar (Playground JSON)
    static let defaults: [String: Any] = [
        count: 3, fixedLineup: false, rotate: false, rotatePace: 1, paused: false, quiet: false, activity: 1, adaptivePower: true, allowDrag: true,
        nightQuiet: false, nightFrom: 23, nightTo: 7, interval: 2.0, topApps: 2, toyColor: -1, laser: true, scrollReverse: false, display: "",
        showCPU: true, showGPU: true, showMemory: true, showDisk: true, showBattery: true, showNetwork: true, cpuWheel: false, wheelSwapRange: WheelShift.defaultRange, wheelBattery: true, wheelBatteryMono: false, faceStream: false,
        tidy: false, tidyLeftmost: true, finderCutPaste: false, finderPasteImages: false, finderCutPasteHUD: true, finderHUDEverywhere: true, finderCutAdds: true, finderCopyAdds: true, finderCollectImages: false, finderImageFormat: "png", quitOnClose: false,
        panelOnHover: true,
    ]
}

private func bytes(_ value: Double) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .memory)
}
/// Disks count in decimal units, as Finder and the storage note do.
private func diskBytes(_ value: Double) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .file)
}
/// Short enough for up and down to share one line: "819 B/s", "21 KB/s", "1.4 MB/s".
private func rate(_ value: Double) -> String {
    let units = ["B", "KB", "MB", "GB"]
    var amount = max(0, value), unit = 0
    while amount >= 1000 && unit < units.count - 1 { amount /= 1000; unit += 1 }
    let number = unit == 0 || amount >= 10 ? String(Int(amount.rounded())) : String(format: "%.1f", amount)
    return "\(number) \(units[unit])/s"
}
private func percent(_ value: Double) -> String { String(format: "%.1f%%", value * 100) }
/// "7.4 W", "112 W": one decimal while it still reads at a glance.
func watts(_ value: Double) -> String { value < 100 ? String(format: "%.1f W", value) : String(format: "%.0f W", value) }

/// The short gray line beside a summary row's name. Each gives its longest form first and shorter ones
/// after, for a row whose name leaves less room.
enum SummaryNote {
    /// Whole gigabytes in the memory's binary units (as Activity Monitor counts them): "13/24 GB free".
    static func memory(free: Double, total: Double) -> [String] {
        let gb = 1_073_741_824.0
        let left = Int((max(0, free) / gb).rounded()), all = Int((total / gb).rounded())
        return ["\(left)/\(all) GB free", "\(left) GB free"]
    }

    /// Decimal units as Finder counts a disk: "236/994 GB free", or "1.2/2.0 TB free" from a terabyte up.
    static func disk(free: Double, total: Double) -> [String] {
        let free = max(0, free)
        if total >= 999.5e9 {
            let all = String(format: "%.1f", total / 1e12)
            // Under 0.1 TB the tenths would round to nothing, so the free part stays in gigabytes.
            if free < 99.5e9 {
                let left = Int((free / 1e9).rounded())
                return ["\(left) GB/\(all) TB free", "\(left) GB free"]
            }
            let left = String(format: "%.1f", free / 1e12)
            return ["\(left)/\(all) TB free", "\(left) TB free"]
        }
        let left = Int((free / 1e9).rounded()), all = Int((total / 1e9).rounded())
        return ["\(left)/\(all) GB free", "\(left) GB free"]
    }

    /// One number for the battery's state: what goes into it while charging, what the Mac draws while the
    /// adapter holds the charge, the time left on battery, or the draw while macOS still estimates that.
    static func battery(_ s: SystemStats) -> [String] {
        guard s.hasBattery else { return [] }
        if s.charging {
            guard let flow = s.batteryWatts, flow >= 0.5 else { return ["Charging"] }
            return ["+" + watts(flow)]
        }
        if s.onAC {
            let state = s.charged || BatteryTone.percent(s) >= 100 ? "Full" : "Hold"
            return s.power.map { ["\(state) · \(watts($0))", state] } ?? [state]
        }
        if let minutes = s.minutesLeft { return [String(format: "%d:%02d left", minutes / 60, minutes % 60)] }
        return s.power.map { ["\u{2212}" + watts($0)] } ?? []
    }

    /// The system memory the GPU is using: one decimal, since it often stays under a gigabyte.
    static func gpu(_ load: GPULoad?) -> [String] {
        guard let bytes = load?.memory else { return [] }
        let gb = bytes / 1_073_741_824
        let amount = String(format: gb < 9.95 ? "%.1f GB" : "%.0f GB", gb)
        return ["\(amount) used", amount]
    }

    /// The app with the most CPU over the last minute.
    static func cpu(_ s: SystemStats) -> [String] { s.topCPU.first.map { [$0.name] } ?? [] }
}

// MARK: Dashboard (opens from the menu bar icon)
// Two parts: a short summary under the icon with one row per stat, and beside it the full section of the
// row the pointer rests on (details, top apps, graphs). DashboardPanel puts them in windows and picks the row.

/// The stats the panel can show, in panel order.
enum DashboardStat: String, CaseIterable {
    case cpu, gpu, memory, disk, battery, network
}

/// Which row's section shows beside the summary, and where the rows are (summary points, from the top left).
final class DashboardHover: ObservableObject {
    @Published var detail: DashboardStat?
    var rows: [DashboardStat: CGRect] = [:]
    /// A row or button that opens something else closes the panel first.
    var close: () -> Void = {}
    /// A card that comes or goes measures the panel again.
    var resize: () -> Void = {}
}

private struct RowFrames: PreferenceKey {
    static let defaultValue: [DashboardStat: CGRect] = [:]
    static func reduce(value: inout [DashboardStat: CGRect], nextValue: () -> [DashboardStat: CGRect]) { value.merge(nextValue()) { $1 } }
}

struct DashboardView: View {
    static let width: CGFloat = 256
    static let space = "dashboard"
    @ObservedObject var model: AppModel
    @ObservedObject var system: SystemMonitor
    @ObservedObject var hover: DashboardHover
    @AppStorage(Pref.paused) private var paused = false
    @AppStorage(Pref.showCPU) private var showCPU = true
    @AppStorage(Pref.showGPU) private var showGPU = true
    @AppStorage(Pref.showMemory) private var showMemory = true
    @AppStorage(Pref.showDisk) private var showDisk = true
    @AppStorage(Pref.showBattery) private var showBattery = true
    @AppStorage(Pref.showNetwork) private var showNetwork = true
    @AppStorage(Pref.tidy) private var tidyOn = false
    @ObservedObject var tidy = MenuBarTidy.shared
    var openSettings: () -> Void
    var play: () -> Void
    var previewApps: [TidyApp]? = nil   // rendered previews only, without touching the saved settings
    var previewUpdate: (available: String?, progress: UpdateProgress?)? = nil   // rendered previews only, instead of Updater.shared
    var previewTransfer: (progress: CutHUDState.Progress, hidden: Bool)? = nil   // rendered previews only, instead of FinderShortcuts.shared

    /// The stats switched on under Settings → Monitor → Show in the panel (GPU only where the driver reports it).
    private var stats: [DashboardStat] {
        DashboardStat.allCases.filter { stat in
            switch stat {
            case .cpu: showCPU
            case .gpu: showGPU && system.stats.gpu != nil
            case .memory: showMemory
            case .disk: showDisk
            case .battery: showBattery
            case .network: showNetwork
            }
        }
    }

    var body: some View {
        let s = system.stats
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                // The menu bar tower in the same quiet cat-eared tile as the stat badges below.
                Image(nsImage: TowerIcon.menuBar()).resizable().renderingMode(.template).foregroundStyle(.primary)
                    .frame(width: 20, height: 20).frame(width: 34, height: 34).padding(.top, 7)
                    .background(CatTile().fill(Color.primary.opacity(0.12)))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Cats in Menubar").font(.headline).lineLimit(1).fixedSize()
                    Text(paused ? "Cats are paused" : model.catSummary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            // Menu bar apps moved into the panel: up to two rows under the header.
            if let apps = previewApps ?? (tidyOn ? tidy.panelApps : nil), !apps.isEmpty {
                PanelAppsGrid(apps: apps) { model.openHiddenApp?($0) }
            }
            if tidyOn, let notice = tidy.notice {
                Label(notice, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.secondary)
            }
            if !stats.isEmpty {
                VStack(spacing: 2) {
                    ForEach(stats, id: \.self) { stat in
                        row(stat, s)
                            .background(GeometryReader { geometry in
                                Color.clear.preference(key: RowFrames.self, value: [stat: geometry.frame(in: .named(Self.space))])
                            })
                            // The row opens the same app or settings page as its section's badge.
                            .onTapGesture { hover.close(); DashboardDetailView.opener(stat, s)() }
                    }
                }
                .padding(3)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08)))
            }
            if s.thermal == .serious || s.thermal == .critical {
                Label("Your Mac is running hot", systemImage: "thermometer.high").font(.caption).foregroundStyle(.orange)
            }
            if let transfer = previewTransfer {
                TransferSpace(progress: transfer.progress, hidden: transfer.hidden, show: {}, cancel: {})
            } else {
                TransferBanner(shortcuts: FinderShortcuts.shared, hover: hover)
            }
            if let update = previewUpdate {
                UpdateSpace(available: update.available, progress: update.progress) {}
            } else {
                UpdateBanner(updater: Updater.shared)
            }
            // The cats on one line, the app on the other.
            VStack(spacing: 4) {
                HStack(spacing: 4) {
                    PanelButton(icon: model.catsAway ? "door.left.hand.open" : "house.fill", label: model.catsAway ? "Let out" : "Call home") { model.home?() }
                        .disabled(paused || !model.access)
                    PanelButton(icon: "circle.fill", label: "Ball", action: play).disabled(paused || !model.access || model.catsAway)
                    PanelButton(icon: paused ? "play.fill" : "pause.fill", label: paused ? "Resume" : "Pause") { paused.toggle() }
                }
                HStack(spacing: 4) {
                    PanelButton(icon: "gearshape", label: "Settings", action: openSettings)
                    PanelButton(icon: "power", label: "Quit") { NSApp.terminate(nil) }
                }
            }
        }
        .padding(12)
        .frame(width: Self.width)
        .coordinateSpace(.named(Self.space))
        .onPreferenceChange(RowFrames.self) { hover.rows = $0 }
    }

    @ViewBuilder private func row(_ stat: DashboardStat, _ s: SystemStats) -> some View {
        let shown = hover.detail == stat
        switch stat {
        case .cpu:
            SummaryRow(icon: "gauge.with.dots.needle.67percent", title: "CPU", note: SummaryNote.cpu(s), value: percent(s.cpu), meter: s.cpu, selected: shown)
        case .gpu:
            SummaryRow(icon: "cube.transparent", title: "GPU", note: SummaryNote.gpu(s.gpu), value: percent(s.gpu?.device ?? 0), meter: s.gpu?.device ?? 0, selected: shown)
        case .memory:
            let used = s.memoryUsed / max(1, s.memoryTotal)
            SummaryRow(icon: "square.stack.3d.up.fill", title: "Memory", note: SummaryNote.memory(free: s.memoryTotal - s.memoryUsed, total: s.memoryTotal),
                       value: percent(used), meter: used, selected: shown)
        case .disk:
            let used = s.diskUsed / max(1, s.diskTotal)
            SummaryRow(icon: "externaldrive.fill", title: "Storage", note: s.diskTotal > 0 ? SummaryNote.disk(free: s.diskFree, total: s.diskTotal) : [],
                       value: percent(used), meter: used, selected: shown)
        case .battery:
            if s.hasBattery {
                let tone = BatteryTone(s)
                SummaryRow(icon: BatteryTone.icon(s), title: "Battery", note: SummaryNote.battery(s), value: "\(BatteryTone.percent(s))%", valueColor: tone == .red ? .red : .primary,
                           meter: s.batteryLevel, tint: tone.color, selected: shown)
            } else {
                SummaryRow(icon: "bolt.fill", title: "Power", value: s.power.map(watts) ?? "Adapter", selected: shown)
            }
        case .network:
            SummaryRow(icon: s.wifi != nil ? "wifi" : (s.networkName == "Offline" ? "wifi.slash" : "cable.connector"),
                       title: s.wifi != nil ? "Wi-Fi" : "Network",
                       value: s.networkName == "Offline" && s.wifi == nil ? "Offline" : "↓\(rate(s.download)) ↑\(rate(s.upload))", valueSize: 11, selected: shown)
        }
    }
}

/// One stat in the summary: badge, name, a gray note beside it, the number that matters, and a meter where there is one.
private struct SummaryRow: View {
    let icon: String
    let title: String
    /// Longest form first; the first that fits beside the name and value shows, else the last one cut short.
    var note: [String] = []
    let value: String
    var valueColor = Color.primary
    /// Network's two rates take a smaller size to fit beside the name.
    var valueSize: CGFloat = 12
    var meter: Double? = nil
    var tint: Color? = nil
    let selected: Bool
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(.primary)
                .frame(width: 24, height: 24).padding(.top, 4)
                .background(CatTile().fill(Color.primary.opacity(selected ? 0.2 : 0.12)))
            VStack(alignment: .leading, spacing: 0) {
                // Spacing by hand: a 256 pt panel leaves the note about 82 pt beside "Storage" and its value, just enough for "236/994 GB free".
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1).fixedSize()
                    if !note.isEmpty {
                        ViewThatFits(in: .horizontal) {
                            ForEach(note, id: \.self) { Text($0) }
                        }
                        .font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                        .padding(.leading, 4)
                        .layoutPriority(1)   // offered all the room the name and value leave, not a share with the spacer
                    }
                    Spacer(minLength: 4)
                    Text(value).font(.system(size: valueSize)).monospacedDigit().foregroundStyle(valueColor).lineLimit(1).fixedSize()
                }
                if let meter { Meter(value: meter, tint: tint) }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(selected ? 0.09 : 0)))
        .contentShape(Rectangle())
    }
}

/// The side panel: what the summary row does not show (its number and meter are already there).
struct DashboardDetailView: View {
    static let width: CGFloat = 320
    /// The details' column; the top apps take the rest.
    private static let column: CGFloat = 124
    @ObservedObject var system: SystemMonitor
    let stat: DashboardStat
    @AppStorage(Pref.topApps) private var topApps = 2

    var body: some View {
        section(system.stats).frame(width: Self.width).padding(.vertical, 2)
    }

    @ViewBuilder private func section(_ s: SystemStats) -> some View {
        let open = Self.opener(stat, s)
        switch stat {
        case .cpu:
            StatSection(icon: "gauge.with.dots.needle.67percent", title: "CPU", open: open, divider: false) {
                // Details on the left, the heaviest apps beside them, and the last minute under them.
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Detail("System", percent(s.cpuSystem)); Detail("User", percent(s.cpuUser))
                    }.frame(width: Self.column, alignment: .leading)
                    TopApps(title: "Most CPU, 1 min", apps: s.topCPU, count: topApps, value: percent)
                }
                Sparkline(values: system.cpuHistory).frame(height: 30).padding(.top, 4)
            }
        case .gpu:
            StatSection(icon: "cube.transparent", title: "GPU", open: open, divider: false) {
                if let gpu = s.gpu, gpu.renderer != nil || gpu.tiler != nil {
                    HStack(spacing: 10) {
                        if let renderer = gpu.renderer { Detail("Renderer", percent(renderer)).frame(width: Self.column, alignment: .leading) }
                        if let tiler = gpu.tiler { Detail("Tiler", percent(tiler)) }
                    }
                } else {
                    Detail(nil, "The driver reports only the total.")
                }
            }
        case .memory:
            StatSection(icon: "square.stack.3d.up.fill", title: "Memory", open: open, divider: false) {
                Pressure(level: s.pressureLevel, value: s.memoryPressure)
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Detail("App", bytes(s.memoryApp))
                        Detail("Wired", bytes(s.memoryWired)); Detail("Compressed", bytes(s.memoryCompressed))
                    }.frame(width: Self.column, alignment: .leading)
                    TopApps(title: "Most memory", apps: s.topMemory, count: topApps, value: bytes)
                }
            }
        case .disk:
            StatSection(icon: "externaldrive.fill", title: "Storage", open: open, help: "Open Storage settings", divider: false) {
                Detail("Used", "\(diskBytes(s.diskUsed)) of \(diskBytes(s.diskTotal))")
                Detail("Free", diskBytes(max(0, s.diskTotal - s.diskUsed)))
            }
        case .battery:
            if s.hasBattery {
                StatSection(icon: BatteryTone.icon(s), title: "Battery", open: open, help: "Open Battery settings", divider: false) {
                    Detail(nil, s.charging ? "Charging" : (s.onAC ? "On power adapter" : (s.lowPowerMode ? "On battery · Low Power Mode" : "On battery")))
                    if let power = s.power { Detail("Using", watts(power)) }
                }
            } else {
                StatSection(icon: "bolt.fill", title: "Power", open: open, help: "Open Energy settings", divider: false) {
                    Detail(nil, "On power adapter")
                    if let power = s.power { Detail("Using", watts(power)) }
                }
            }
        case .network:
            if let wifi = s.wifi {
                StatSection(icon: "wifi", title: wifi.name.map { "Wi-Fi: \($0)" } ?? "Wi-Fi", open: open, help: "Open Wi-Fi settings", divider: false) {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Text("Security:").foregroundStyle(.secondary)
                                Text(wifi.security).foregroundStyle(wifi.secure ? Color.primary : Color.orange)
                                if !wifi.secure { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                            }.font(.system(size: 11))
                            Detail("Signal", "\(wifi.signal) (\(wifi.rssi) dBm)")
                            Detail("Band", wifi.rate > 0 ? "\(wifi.band) · \(Int(wifi.rate)) Mbps" : wifi.band)
                            Detail("Local IP", s.localIP)
                        }.fixedSize()
                        Traffic(up: s.upload, down: s.download, test: SpeedTest.shared, network: wifi.name ?? s.networkName, showsTraffic: false)
                    }
                }
            } else {
                StatSection(icon: s.networkName == "Offline" ? "wifi.slash" : "cable.connector", title: "Network: \(s.networkName)", open: open, help: "Open Network settings", divider: false) {
                    HStack(alignment: .top, spacing: 10) {
                        Detail("Local IP", s.localIP).fixedSize()
                        Traffic(up: s.upload, down: s.download, test: SpeedTest.shared, network: s.networkName, showsTraffic: false)
                    }
                }
            }
        }
    }

    /// What a stat's badge (and its summary row) opens.
    static func opener(_ stat: DashboardStat, _ s: SystemStats) -> () -> Void {
        switch stat {
        case .cpu, .gpu, .memory: return openActivityMonitor
        case .disk: return { openSystemSettings("com.apple.settings.Storage") }
        case .battery: return { openSystemSettings("com.apple.Battery-Settings.extension") }
        case .network:
            let pane = s.wifi != nil ? "com.apple.wifi-settings-extension" : "com.apple.Network-Settings.extension"
            return { openSystemSettings(pane) }
        }
    }
}

private struct UpdateBanner: View {
    @ObservedObject var updater: Updater
    var body: some View {
        UpdateSpace(available: updater.available, progress: updater.progress, busy: updater.checking || updater.installing) { updater.install() }
    }
}

/// The update's own card above the buttons, styled like the stat card: the install's progress while it runs,
/// and a line with the new build on the left and a small Update pill on the right. Only the pill takes the click,
/// so a pass over the card on its way out of the panel never starts an install. The buttons below never move.
private struct UpdateSpace: View {
    let available: String?
    let progress: UpdateProgress?
    var busy = false
    let install: () -> Void
    var body: some View {
        // The line hides while an install runs and comes back under the red bar, as Retry, when one fails.
        let failed = progress?.failed ?? false
        let next = available.flatMap { progress?.failed ?? true ? $0 : nil }
        if progress != nil || next != nil {
            VStack(alignment: .leading, spacing: 8) {
                if let progress { UpdateProgressBar(progress: progress) }
                if let next {
                    HStack(spacing: 8) {
                        Image(systemName: failed ? "exclamationmark.circle.fill" : "arrow.down.circle.fill")
                            .font(.system(size: 15)).foregroundStyle(failed ? Color.red : Color.accentColor)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(failed ? "Update failed" : "New version").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                            Text(next.prefix(7)).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        UpdatePill(label: failed ? "Retry" : "Update", action: install).disabled(busy)
                    }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08)))
        }
    }
}

/// A Finder move or copy, in the update's place, so it can be followed with the floating panel put away
/// (or switched off in Settings). Only its own view follows the transfer's frequent changes.
private struct TransferBanner: View {
    @ObservedObject var shortcuts: FinderShortcuts
    let hover: DashboardHover
    var body: some View {
        let progress = shortcuts.hud.progress
        // A Group hands its modifiers to its children, so with no card an onChange there never runs;
        // the card itself tells the panel when it comes and goes.
        if let progress {
            TransferSpace(progress: progress, hidden: shortcuts.transferPanelHidden,
                          show: { shortcuts.hideTransferPanel(false) }, cancel: { shortcuts.cancelTransfer() })
                .onAppear { DispatchQueue.main.async { hover.resize() } }
                .onDisappear { DispatchQueue.main.async { hover.resize() } }
        }
    }
}

/// The update card's look: what runs and how far on top, the bar underneath with Show (when the floating panel
/// is away) and × beside it, so the words keep the card's full width. Only the buttons take clicks.
private struct TransferSpace: View {
    let progress: CutHUDState.Progress
    let hidden: Bool
    let show: () -> Void
    let cancel: () -> Void
    private var cancelOff: Bool { progress.canceling || progress.handedToFinder }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: progress.transfer == .move ? "arrow.forward.circle.fill" : "plus.circle.fill")
                    .font(.system(size: 15)).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text(progress.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text(progress.summary).font(.system(size: 10)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                Group {
                    if let fraction = progress.fraction { ProgressView(value: fraction) } else { ProgressView() }
                }
                .progressViewStyle(.linear).controlSize(.small)
                if hidden { UpdatePill(label: "Show", action: show) }
                Button(action: cancel) { Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
                    .help(progress.handedToFinder ? "Finder is moving the rest; stop it in Finder" : progress.transfer == .move ? "Cancel the move" : "Cancel the copy")
                    .disabled(cancelOff)
                    .opacity(cancelOff ? 0.35 : 1)
            }
            .frame(height: 22) // the Show pill's height, so the card keeps its size when Show comes and goes
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08)))
    }
}

/// The blue pill of Settings' Update Now, at the size of the panel buttons.
private struct UpdatePill: View {
    let label: String
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            Text(label).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                .padding(.horizontal, 12).frame(height: 22)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor))
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.4)
        .fixedSize()
    }
}

/// A System Settings page by its extension ID (listed in /System/Library/ExtensionKit/Extensions).
private func openSystemSettings(_ pane: String) {
    if let url = URL(string: "x-apple.systempreferences:" + pane) { NSWorkspace.shared.open(url) }
}

private func openActivityMonitor() {
    NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"),
                                       configuration: NSWorkspace.OpenConfiguration())
}

/// A badge with cat ears: the tile's top corners grow two small triangles.
private struct CatTile: Shape {
    func path(in rect: CGRect) -> Path {
        let ear = rect.width * 0.3, rise = rect.height * 0.22, top = rect.minY + rise
        var path = Path(roundedRect: CGRect(x: rect.minX, y: top, width: rect.width, height: rect.height - rise), cornerRadius: rect.width * 0.27)
        for x in [rect.minX + rect.width * 0.08, rect.maxX - rect.width * 0.08 - ear] {
            path.move(to: CGPoint(x: x, y: top + rise * 0.9))
            path.addLine(to: CGPoint(x: x + (x < rect.midX ? ear * 0.2 : ear * 0.8), y: rect.minY))
            path.addLine(to: CGPoint(x: x + ear, y: top + rise * 0.9))
            path.closeSubpath()
        }
        return path
    }
}

/// Hover state in a class: the Command Line Tools toolchain lacks the macro plugin behind @State.
private final class Hover: ObservableObject { @Published var on = false }

private struct StatSection<Content: View>: View {
    let icon: String
    let title: String
    /// Clicking the badge opens a related app or settings page (Activity Monitor for CPU and memory).
    var open: (() -> Void)? = nil
    var help = "Open Activity Monitor"
    var titleColor = Color.primary
    /// A line under the section, between sections in a list; a section on its own leaves it out.
    var divider = true
    @ViewBuilder var content: Content
    @StateObject private var hover = Hover()
    private var hovering: Bool { hover.on }
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // One quiet color for every badge; the cat ears tie the dashboard to the cats.
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).foregroundStyle(.primary)
                .frame(width: 26, height: 26).padding(.top, 5)
                .background(CatTile().fill(Color.primary.opacity(hovering && open != nil ? 0.22 : 0.12)))
                // Only the badge takes the click; the rest of the section is just for reading.
                .contentShape(CatTile())
                .onHover { hover.on = $0 }
                .onTapGesture { open?() }
                .help(open == nil ? "" : help)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(titleColor)
                    if open != nil {
                        Image(systemName: "arrow.up.forward.app").font(.system(size: 10)).foregroundStyle(.secondary).opacity(hovering ? 1 : 0)
                    }
                }
                content
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .overlay(alignment: .bottom) { if divider { Divider().opacity(0.6) } }
    }
}

private struct Detail: View {
    let name: String?
    let value: String
    init(_ name: String?, _ value: String) { self.name = name; self.value = value }
    var body: some View {
        HStack(spacing: 4) {
            if let name { Text("\(name):").foregroundStyle(.secondary) }
            Text(value).monospacedDigit()
        }.font(.system(size: 11))
    }
}

/// Upload and download on one line, each with its own arrow and color.
/// The network's right-hand column: live up and down traffic with a speed test button. While a test runs,
/// and for a moment after, the same spot shows the test instead, so the panel never grows a row for it.
private struct Traffic: View {
    let up: Double
    let down: Double
    @ObservedObject var test: SpeedTest
    let network: String?
    /// Up and down are in the summary row already; the side panel leaves them out.
    var showsTraffic = true
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if test.running {
                Text("Speed test").font(.system(size: 10)).foregroundStyle(.tertiary)
                HStack(spacing: 4) { ProgressView().controlSize(.mini); Text("Testing…") }
                Text("about 20 s").foregroundStyle(.secondary)
            } else if test.showing, let failure = test.failure {
                Text("Speed test").font(.system(size: 10)).foregroundStyle(.tertiary)
                Text(failure).foregroundStyle(.orange).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            } else if test.showing, let r = test.result {
                let grade = SpeedTest.grade(r)
                HStack(spacing: 4) {
                    Text("Speed").font(.system(size: 10)).foregroundStyle(.tertiary)
                    Circle().fill(grade.color).frame(width: 6, height: 6)
                    Text(grade.label).font(.system(size: 10)).foregroundStyle(grade.color)
                }
                Label { Text(SpeedTest.rate(r.download)) } icon: { Image(systemName: "arrow.down").foregroundStyle(.blue) }
                Label { Text(SpeedTest.rate(r.upload)) } icon: { Image(systemName: "arrow.up").foregroundStyle(.orange) }
                if let ms = r.latency { Text("Ping \(Int(ms.rounded())) ms").foregroundStyle(.secondary) }
            } else {
                Text(showsTraffic ? "Traffic" : "Speed test").font(.system(size: 10)).foregroundStyle(.tertiary)
                if showsTraffic {
                    Label { Text("Up \(rate(up))") } icon: { Image(systemName: "arrow.up").foregroundStyle(.orange) }
                    Label { Text("Down \(rate(down))") } icon: { Image(systemName: "arrow.down").foregroundStyle(.blue) }
                }
                // The line beside Local IP is free, so the button costs no height.
                Button("Test speed") { test.run(network: network) }
                    .buttonStyle(.bordered).controlSize(.mini).padding(.top, 1)
                    .help("Measures with macOS's networkQuality against Apple's test servers (about 20 s, uses the connection fully). Results and history: Settings → Monitor.")
            }
        }
        .labelStyle(TightLabel()).font(.system(size: 11)).monospacedDigit().lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(summary)
    }
    private var summary: String {
        guard test.showing, test.failure == nil, let r = test.result else { return "" }
        var lines = [SpeedTest.grade(r).meaning]
        if let comparison = test.comparison(for: r) { lines.append(comparison) }
        if let busy = r.loadedLatency { lines.append("Delay while busy \(Int(busy.rounded())) ms (\(Int(r.responsiveness!.rounded())) RPM)") }
        lines.append("History: Settings → Monitor")
        return lines.joined(separator: "\n")
    }
}

/// Settings → Monitor: past speed tests, each network's usual speed, and how grades are worked out.
struct SpeedHistoryCard: View {
    @ObservedObject var test: SpeedTest
    var body: some View {
        SettingsCard(title: "Speed tests", info: SpeedTest.scale + "\n\n" + SpeedTest.scaleRule) {
            if test.history.isEmpty {
                SettingsNote(text: "Run a test from the panel's network section. The last \(SpeedTest.keep) results stay on this Mac.")
            } else {
                ForEach(test.usual, id: \.network) { usual in
                    HStack {
                        Text(usual.network).lineLimit(1)
                        Spacer()
                        Text("usually ↓ \(SpeedTest.rate(usual.download)) ↑ \(SpeedTest.rate(usual.upload))").foregroundStyle(.secondary)
                    }.font(.system(size: 11)).monospacedDigit().padding(.horizontal, 10).padding(.vertical, 3)
                }
                Divider()
                ForEach(Array(test.history.enumerated()), id: \.offset) { _, r in
                    let grade = SpeedTest.grade(r)
                    HStack(spacing: 6) {
                        Circle().fill(grade.color).frame(width: 6, height: 6).help(grade.label)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(DateFormatter.localizedString(from: r.date, dateStyle: .short, timeStyle: .short))
                            if let network = r.network { Text(network).foregroundStyle(.secondary).lineLimit(1) }
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 0) {
                            Text("↓ \(SpeedTest.rate(r.download))  ↑ \(SpeedTest.rate(r.upload))")
                            Text(r.latency.map { "\(Int($0.rounded())) ms · \(grade.label)" } ?? grade.label).foregroundStyle(.secondary)
                        }
                    }.font(.system(size: 10)).monospacedDigit().padding(.horizontal, 10).padding(.vertical, 3)
                }
                Divider()
                SettingsRow(title: "History") { SettingsAction(title: "Clear") { test.clear() } }
            }
        }
    }
}

private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2) { configuration.icon.font(.system(size: 9, weight: .bold)); configuration.title }
    }
}

/// The kernel's own pressure level in words, with the percentage.
private struct Pressure: View {
    let level: Int
    let value: Double
    var body: some View {
        let (word, color): (String, Color) = level >= 4 ? ("Critical", .red) : level >= 2 ? ("Warning", .orange) : ("Normal", .green)
        HStack(spacing: 4) {
            Text("Pressure:").foregroundStyle(.secondary)
            Text(word).foregroundStyle(color)
            Text(percent(value)).foregroundStyle(.secondary).monospacedDigit()
        }.font(.system(size: 11))
    }
}

/// The CPU and memory details share one width, so both top-app lists start at the same place.
private let detailColumn: CGFloat = 160

/// The heaviest apps, name on the left and amount on the right.
private struct TopApps: View {
    let title: String
    let apps: [AppUsage]
    let count: Int
    let value: (Double) -> String
    var body: some View {
        if count > 0 && !apps.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 10)).foregroundStyle(.tertiary)
                ForEach(Array(apps.prefix(count).enumerated()), id: \.offset) { _, app in
                    HStack {
                        Text(app.name).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 8)
                        Text(value(app.value)).monospacedDigit()
                    }.font(.system(size: 11))
                }
            }
        }
    }
}

private struct Meter: View {
    let value: Double
    /// Usage meters leave this nil: accent color, orange past 90%. The battery passes its own state color.
    var tint: Color? = nil
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(tint ?? (value > 0.9 ? Color.orange : Color.accentColor)).frame(width: geometry.size.width * min(1, max(0, value)))
            }
        }.frame(height: 6).padding(.top, 4)
    }
}

/// Battery colors run opposite to the usage meters (full is good), so only this meter uses state colors.
/// The first matching rule wins; the percentage and status text stay so color is never the only signal.
enum BatteryTone: Equatable {
    case green, yellow, orange, red

    /// 20% and 10% follow the iPhone's low-battery alerts; they are this app's choice, not an Apple color rule.
    init(_ s: SystemStats) {
        if s.charging || s.onAC { self = .green }            // Plugged in: nothing to warn about.
        else if Self.percent(s) <= 10 { self = .red }
        else if Self.percent(s) <= 20 { self = .orange }
        else if s.lowPowerMode { self = .yellow }            // Apple's Low Power Mode color.
        else { self = .green }
    }

    var color: Color {
        switch self {
        case .green: return .green
        case .yellow: return .yellow
        case .orange: return .orange
        case .red: return .red
        }
    }

    /// One rounding for the title and the thresholds, so "Battery: 10%" is always red.
    static func percent(_ s: SystemStats) -> Int { Int((min(1, max(0, s.batteryLevel)) * 100).rounded()) }

    /// The badge follows the charge in quarters; charging keeps the bolt.
    static func icon(_ s: SystemStats) -> String {
        if s.charging { return "battery.100.bolt" }
        let level = min(1, max(0, s.batteryLevel))
        return "battery.\([0, 25, 50, 75, 100][Int((level * 4).rounded())])"
    }
}

/// GPU load: the device total in the title and meter, the renderer and tiler beside it when reported.
struct GPUSection: View {
    let gpu: GPULoad
    var divider = true
    var body: some View {
        StatSection(icon: "cube.transparent", title: "GPU: \(percent(gpu.device))", open: openActivityMonitor, divider: divider) {
            if gpu.renderer != nil || gpu.tiler != nil {
                HStack(spacing: 10) {
                    if let renderer = gpu.renderer { Detail("Renderer", percent(renderer)).frame(width: detailColumn, alignment: .leading) }
                    if let tiler = gpu.tiler { Detail("Tiler", percent(tiler)) }
                }
            }
            Meter(value: gpu.device)
        }
    }
}

struct BatterySection: View {
    let stats: SystemStats
    var divider = true
    var body: some View {
        let s = stats
        if s.hasBattery {
            let tone = BatteryTone(s)
            StatSection(icon: BatteryTone.icon(s), title: "Battery: \(BatteryTone.percent(s))%", open: { openSystemSettings("com.apple.Battery-Settings.extension") }, help: "Open Battery settings",
                        titleColor: tone == .red ? .red : .primary, divider: divider) {
                Detail(nil, s.charging ? "Charging" : (s.onAC ? "On power adapter" : (s.lowPowerMode ? "On battery · Low Power Mode" : "On battery")))
                if let power = s.power { Detail("Using", watts(power)) }
                Meter(value: s.batteryLevel, tint: tone.color)
            }
        } else {
            StatSection(icon: "bolt.fill", title: "Power: Adapter", open: { openSystemSettings("com.apple.Battery-Settings.extension") }, help: "Open Energy settings", divider: divider) {
                if let power = s.power { Detail("Using", watts(power)) }
            }
        }
    }
}

private struct Sparkline: View {
    let values: [Double]
    var body: some View {
        GeometryReader { geometry in
            let points = values.enumerated().map { index, value in
                CGPoint(x: geometry.size.width * CGFloat(index) / CGFloat(max(1, 59)) + geometry.size.width * CGFloat(60 - values.count) / 59,
                        y: geometry.size.height * (1 - CGFloat(min(1, value))))
            }
            if let first = points.first, let last = points.last {
                Path { path in
                    path.move(to: CGPoint(x: first.x, y: geometry.size.height))
                    points.forEach { path.addLine(to: $0) }
                    path.addLine(to: CGPoint(x: last.x, y: geometry.size.height))
                }.fill(Color.accentColor.opacity(0.75))
            }
        }
    }
}

/// Hidden menu bar apps, seven to a row and two rows at most; a "+N" menu holds the rest.
private struct PanelAppsGrid: View {
    let apps: [TidyApp]
    let open: (String) -> Void
    var body: some View {
        let (shown, overflow) = PanelGrid.layout(count: apps.count)
        let cells = Array(apps.prefix(shown))
        let rows = (shown + (overflow > 0 ? 1 : 0) + PanelGrid.perRow - 1) / PanelGrid.perRow
        VStack(alignment: .trailing, spacing: 3) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: 3) {
                    ForEach(cells[min(cells.count, row * PanelGrid.perRow)..<min(cells.count, (row + 1) * PanelGrid.perRow)]) { app in
                        PanelAppCell(app: app) { open(app.id) }
                    }
                    if overflow > 0 && row == rows - 1 {
                        Menu {
                            ForEach(apps.dropFirst(shown)) { app in Button(app.name) { open(app.id) } }
                        } label: { Text("+\(overflow)").font(.system(size: 10, weight: .semibold)) }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .frame(width: 24, height: 22).background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)))
                    }
                }
            }
        }
    }
}

private struct PanelAppCell: View {
    let app: TidyApp
    let action: () -> Void
    @StateObject private var hover = Hover()
    var body: some View {
        Button(action: action) {
            Image(nsImage: app.icon).resizable().interpolation(.high).frame(width: 18, height: 18)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(hover.on ? 0.14 : 0)))
                .contentShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain).onHover { hover.on = $0 }.help(app.name)
    }
}

/// A small icon-and-word button; a row of them shares the width.
private struct PanelButton: View {
    let icon: String
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 10, weight: .medium))
                Text(label).font(.system(size: 11)).lineLimit(1)
            }.frame(maxWidth: .infinity).frame(height: 22)
            // A plain button only takes clicks on drawn pixels; the shape makes the whole pill clickable.
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
            .contentShape(RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.plain)
    }
}

// MARK: Settings window
// Settings use toolbar tabs, titled cards of one-line rows, and small text.

struct SettingsPage<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) { content }
                .padding(12).frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .font(.system(size: 12))
        .controlSize(.small)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct SettingsCard<Content: View>: View {
    let title: String
    /// What the whole card is about, behind an ⓘ-style badge beside the title.
    var info: String? = nil
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                if let info { InfoBadge(text: info) }
            }.padding(.horizontal, 2)
            VStack(spacing: 0) { content }
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.07)))
        }
    }
}

struct SettingsRow<Content: View>: View {
    let title: String
    var titleWidth: CGFloat = 96
    /// The setting's explanation, shown when the pointer rests on the badge beside the title.
    var info: String? = nil
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                Text(title).fixedSize(horizontal: false, vertical: true)
                if let info { InfoBadge(text: info) }
            }.frame(width: titleWidth, alignment: .leading)
            HStack(spacing: 6) { content }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .frame(minHeight: 32)
    }
}

/// Hover state for an info badge: the popover waits a moment, so passing over it shows nothing.
private final class InfoHover: ObservableObject {
    @Published var shown = false
    private var pending: DispatchWorkItem?
    func hover(_ inside: Bool) {
        pending?.cancel()
        guard inside else { shown = false; return }
        let show = DispatchWorkItem { [weak self] in self?.shown = true }
        pending = show
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: show)
    }
}

/// A small circled exclamation mark beside a title; resting the pointer on it shows the explanation.
struct InfoBadge: View {
    let text: String
    @StateObject private var hover = InfoHover()
    var body: some View {
        Image(systemName: "exclamationmark.circle")
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(hover.shown ? Color.primary : Color.secondary)
            .contentShape(Rectangle())
            .onHover { hover.hover($0) }
            .popover(isPresented: Binding(get: { hover.shown }, set: { hover.shown = $0 }), arrowEdge: .bottom) {
                Text(text).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                    .frame(width: 240, alignment: .leading).padding(10)
            }
            .accessibilityLabel(text)
    }
}

/// A short gray line under a row for status that changes (a permission, a running check); fixed
/// explanations live in an `info` badge instead.
struct SettingsNote: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 10)).foregroundStyle(.secondary)
            .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.bottom, 7)
    }
}

struct SettingsAction: View {
    let title: String
    var prominent = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).lineLimit(1).frame(maxWidth: .infinity, minHeight: 24)
                .foregroundStyle(prominent ? Color.white : Color.primary)
                .background(RoundedRectangle(cornerRadius: 5).fill(prominent ? Color.accentColor : Color.primary.opacity(0.07)))
                .contentShape(RoundedRectangle(cornerRadius: 5))
        }.buttonStyle(.plain)
    }
}

/// An on/off switch at the right end of its row.
struct SettingsSwitch: View {
    let title: String
    @Binding var isOn: Bool
    var body: some View {
        HStack {
            Spacer(minLength: 0)
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch)
        }
    }
}

struct SettingsSegments<Value: Hashable>: View {
    let options: [(String, Value)]
    @Binding var selection: Value
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { index in
                Button { selection = options[index].1 } label: {
                    Text(options[index].0).lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 22)
                        .foregroundStyle(selection == options[index].1 ? Color.white : Color.primary)
                        .background(RoundedRectangle(cornerRadius: 4).fill(selection == options[index].1 ? Color.accentColor : Color.clear))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
        .padding(2).background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
    }
}

// A popup filling the control column; SwiftUI's Picker sizes itself to its widest item.
struct SettingsMenu<Value: Hashable>: View {
    let options: [(String, Value)]
    @Binding var selection: Value
    var body: some View {
        SettingsPopup(titles: options.map { $0.0 }, selection: Binding(
            get: { options.firstIndex { $0.1 == selection } ?? 0 },
            set: { if options.indices.contains($0) { selection = options[$0].1 } }))
            .frame(maxWidth: .infinity).frame(height: 24)
    }
}

struct SettingsPopup: NSViewRepresentable {
    let titles: [String]
    @Binding var selection: Int
    final class Coordinator: NSObject {
        var parent: SettingsPopup
        init(_ parent: SettingsPopup) { self.parent = parent }
        @objc func select(_ sender: NSPopUpButton) { parent.selection = sender.indexOfSelectedItem }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.controlSize = .small
        button.font = .systemFont(ofSize: 11)
        button.target = context.coordinator
        button.action = #selector(Coordinator.select(_:))
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return button
    }
    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        if button.itemTitles != titles { button.removeAllItems(); button.addItems(withTitles: titles) }
        button.selectItem(at: selection)
        // Exactly one checkmark: a reused popup must not keep the check from the row it showed before.
        for (index, item) in button.itemArray.enumerated() { item.state = index == selection ? .on : .off }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 184, height: 24)
    }
}

/// A status word in the control column: green when things are fine, gray otherwise.
struct SettingsStatus: View {
    let text: String
    var ok = false
    var body: some View {
        Text(text).lineLimit(1).foregroundStyle(ok ? Color.green : Color.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Window state lives in a class: the Command Line Tools toolchain lacks the macro plugin behind SwiftUI's @State.
final class SettingsState: ObservableObject {
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var loginError: String?
}

private let hours = (0..<24).map { (String(format: "%02d:00", $0), $0) }

struct GeneralTab: View {
    @ObservedObject var model: AppModel
    @ObservedObject var state: SettingsState
    @AppStorage(Pref.panelOnHover) private var panelOnHover = true
    var body: some View {
        SettingsPage {
            SettingsCard(title: "App") {
                SettingsRow(title: "Open at login", titleWidth: 118) {
                    SettingsSwitch(title: "Open at login", isOn: Binding(get: { state.launchAtLogin }, set: { enabled in
                        do {
                            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            state.loginError = nil
                        } catch { state.loginError = error.localizedDescription }
                        state.launchAtLogin = SMAppService.mainApp.status == .enabled
                    }))
                }
                if let error = state.loginError { SettingsNote(text: error) }
                Divider()
                SettingsRow(title: "Open on hover", titleWidth: 118,
                            info: "The panel opens when the pointer rests on the menu bar icon, or on a click, and closes when the pointer moves away. Rest on a row for its details. Off: a click opens the panel until you click elsewhere.") {
                    SettingsSwitch(title: "Open on hover", isOn: $panelOnHover)
                }
            }
            UpdatesCard(updater: Updater.shared)
            PermissionsCard(model: model, permissions: Permissions.shared)
            SettingsCard(title: "Folders") {
                SettingsRow(title: "Open", titleWidth: 118) {
                    SettingsAction(title: "App data") { DataFolders.open(Updater.support) }
                        .frame(minWidth: 58)
                        .help("Update copy of the source and update state")
                    SettingsAction(title: "Logs") { DataFolders.reveal(AppModel.logURL) }
                        .help("CatsInMenubar.log")
                    SettingsAction(title: "App") { DataFolders.reveal(Bundle.main.bundleURL) }
                        .help(Bundle.main.bundlePath)
                }
            }
            SettingsCard(title: "About") {
                SettingsRow(title: "Version", titleWidth: 118, info: "No analytics. GitHub updates; Apple tests on request.") {
                    Text(version).foregroundStyle(.secondary).help(versionDetails)
                }
                Divider()
                SettingsRow(title: "Licenses", titleWidth: 118) {
                    SettingsAction(title: "Show") {
                        if let url = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md") { NSWorkspace.shared.open(url) }
                    }
                }
            }
        }
    }
}

/// Every permission in one place. The rows elsewhere stay; the app never turns a permission off
/// itself, so Settings… opens the System Settings page where it is switched on or off.
struct PermissionsCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject var permissions: Permissions
    var body: some View {
        SettingsCard(title: "Permissions", info: "Settings… opens the page in System Settings where each permission is turned on or off. Turned off, the features that use it stop; turned back on, they return without a restart.") {
            ForEach(Array(Permission.allCases.enumerated()), id: \.offset) { index, permission in
                if index > 0 { Divider() }
                row(permission)
            }
            Divider()
            SettingsRow(title: "All permissions", titleWidth: 118) {
                SettingsAction(title: "Open Privacy & Security") { permissions.open(Permissions.everything) }
            }
        }
        .onAppear { permissions.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in permissions.refresh() }
    }
    private func row(_ permission: Permission) -> some View {
        let state = self.state(permission)
        return SettingsRow(title: permission.title, titleWidth: 118, info: permission.info) {
            SettingsStatus(text: state.title, ok: state == .allowed)
            SettingsAction(title: permission.asks(state) ? "Allow…" : "Settings…") { permissions.act(permission, state: state) }
                .frame(width: 84)
                .help(permission.place())
        }
    }
    private func state(_ permission: Permission) -> PermissionState {
        switch permission {
        case .accessibility: model.access ? .allowed : .denied
        case .finder: permissions.finder
        case .location: permissions.location
        }
    }
}

/// Shared Accessibility permission controls for the cats and scroll features.
private struct AccessibilityPermissionRow: View {
    @ObservedObject var model: AppModel
    var info: String? = nil
    var body: some View {
        SettingsRow(title: "Accessibility", info: info) {
            SettingsStatus(text: model.access ? "Allowed" : "Not allowed", ok: model.access)
            if !model.access {
                SettingsAction(title: "Allow…") {
                    MenuBarMonitor.requestAccess()
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(url) }
                }
            }
        }
    }
}

private var version: String {
    let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
    let revision = (Bundle.main.object(forInfoDictionaryKey: "CatsSourceRevision") as? String ?? "").prefix(7)
    let name = UpdateChannel.built == "main" ? short + " Beta" : short   // built from main, not stable
    return revision.isEmpty ? name : "\(name) (\(revision))"
}

private var versionDetails: String {
    let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"
    let revision = Bundle.main.object(forInfoDictionaryKey: "CatsSourceRevision") as? String ?? "–"
    return "Build \(build) · \(revision)"
}

// App storage locations, opened in Finder from Settings.
enum DataFolders {
    static func open(_ folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }
    /// Opens the enclosing folder with the item selected.
    static func reveal(_ item: URL) {
        if FileManager.default.fileExists(atPath: item.path) { NSWorkspace.shared.activateFileViewerSelecting([item]) }
        else { open(item.deletingLastPathComponent()) }
    }
}

/// Update checks run automatically; installation waits for the button.
struct UpdatesCard: View {
    @ObservedObject var updater: Updater
    var body: some View {
        SettingsCard(title: "Updates") {
            if updater.installed {
                SettingsRow(title: "Check automatically", titleWidth: 118, info: "Checks the chosen channel 60 seconds after launch and every 3 hours. Never installs on its own.") {
                    SettingsSwitch(title: "Check automatically", isOn: $updater.enabled)
                }
                Divider()
                SettingsRow(title: "Channel", titleWidth: 118, info: "Stable gets versions that were published after testing. Beta follows main, where new changes arrive first; it may be broken. Going back to Stable updates once stable catches up with the version you run.") {
                    SettingsMenu(options: [("Stable", "stable"), ("Beta (main, for testing)", "main")],
                                 selection: Binding(get: { updater.channel }, set: { updater.setChannel($0) }))
                        .disabled(updater.checking || updater.installing)
                }
                Divider()
                if let progress = updater.progress, !progress.failed {
                    UpdateProgressBar(progress: progress).padding(10)
                } else {
                    SettingsRow(title: "New version", titleWidth: 118) {
                        if updater.available != nil {
                            SettingsAction(title: "Update Now", prominent: true) { updater.install() }.disabled(updater.checking || updater.installing)
                        } else {
                            SettingsAction(title: "Check Now") { updater.check() }.disabled(updater.checking || updater.installing)
                        }
                    }
                }
                if let progress = updater.progress, progress.failed {
                    UpdateProgressBar(progress: progress).padding(10)
                }
            }
            if !updater.installed {
                SettingsNote(text: "This development copy does not update. The copy in /Applications checks the chosen channel (Stable or Beta).")
            } else {
                let beta = updater.channel == "main" ? "Beta: changes may not be tested yet." : ""
                let note = [beta, updater.status].filter { !$0.isEmpty }.joined(separator: "\n")
                if !note.isEmpty { SettingsNote(text: note) }
            }
        }
    }
}

/// The same live update state appears in Settings and the menu bar dashboard.
struct UpdateProgressBar: View {
    let progress: UpdateProgress
    private var tint: Color { progress.failed ? .red : progress.waiting ? .yellow : .accentColor }
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = context.date
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 3) {
                    ForEach(0..<UpdateProgress.count, id: \.self) { step in
                        VStack(alignment: .leading, spacing: 3) {
                            GeometryReader { box in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.1))
                                    Capsule().fill(step == progress.stage ? tint : Color.accentColor)
                                        .opacity(step == progress.stage && !progress.failed && !progress.waiting && progress.fraction(at: now) == nil && Int(now.timeIntervalSince1970) % 2 == 1 ? 0.45 : 1)
                                        .animation(.easeInOut(duration: 0.9), value: Int(now.timeIntervalSince1970) % 2)
                                        .frame(width: box.size.width * (step < progress.stage ? 1 : step == progress.stage ? progress.fraction(at: now) ?? 0.5 : 0))
                                }
                            }.frame(height: 4)
                            Text(UpdateProgress.names[step])
                                .font(.system(size: 10, weight: step == progress.stage ? .semibold : .regular))
                                .foregroundStyle(step == progress.stage ? Color.primary : Color.secondary)
                                .lineLimit(1)
                        }.frame(maxWidth: .infinity)
                    }
                }
                Text(progress.summary(at: now)).font(.system(size: 11))
                    .foregroundStyle(progress.failed || progress.waiting ? tint : Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                let quiet = progress.quiet(at: now).map { "no output for \(UpdateProgress.duration($0))" }
                if !progress.line.isEmpty || quiet != nil {
                    Text("› " + [progress.line, quiet].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).help(progress.line)
                }
            }
        }.accessibilityElement(children: .combine)
    }
}

struct CatsTab: View {
    @AppStorage(Pref.display) private var display = ""
    @AppStorage(Pref.displayName) private var displayName = ""
    /// The main display first, then every connected one; a chosen display that is unplugged stays listed.
    private var displayOptions: [(String, String)] {
        var options = [("Main display", "")] + model.displays.map { ($0.name + ($0.hasMenuBar ? "" : " (no menu bar)"), $0.id) }
        if !display.isEmpty && !model.displays.contains(where: { $0.id == display }) {
            options.append(((displayName.isEmpty ? "Display" : displayName) + " (not connected)", display))
        }
        return options
    }
    private var displayChoice: Binding<String> {
        Binding(get: { display }, set: { id in
            display = id
            displayName = model.displays.first { $0.id == id }?.name ?? ""
        })
    }
    @ObservedObject var model: AppModel
    @AppStorage(Pref.count) private var count = 3
    @AppStorage(Pref.rotate) private var rotate = false
    @AppStorage(Pref.rotatePace) private var rotatePace = 1
    @AppStorage(Pref.paused) private var paused = false
    @AppStorage(Pref.allowDrag) private var allowDrag = true
    @AppStorage(Pref.laser) private var laser = true
    @AppStorage(Pref.activity) private var activity = 1
    @AppStorage(Pref.adaptivePower) private var adaptivePower = true
    @AppStorage(Pref.quiet) private var quiet = false
    @AppStorage(Pref.nightQuiet) private var nightQuiet = false
    @AppStorage(Pref.nightFrom) private var nightFrom = 23
    @AppStorage(Pref.nightTo) private var nightTo = 7
    @AppStorage(Pref.playground) private var playground: Data?
    @AppStorage(Pref.toyColor) private var toyColor = -1
    var body: some View {
        SettingsPage {
            SettingsCard(title: "Menu bar access") {
                AccessibilityPermissionRow(model: model, info: "Required for cats to find available menu bar space. Only reads where menus and icons are. No screen capture, no menu text.")
            }
            SettingsCard(title: "Cats") {
                SettingsRow(title: "Display", info: "Changing the display: the cats run home, then come out on the new menu bar.") {
                    SettingsMenu(options: displayOptions, selection: displayChoice)
                }
                if let move = model.moveStatus { SettingsNote(text: move) }
                Divider()
                SettingsRow(title: "Cats") { SettingsSegments(options: [("1", 1), ("2", 2), ("3", 3)], selection: $count) }
                Divider()
                SettingsRow(title: "At home") {
                    SettingsAction(title: model.catsAway ? "Let them out" : "Call them home") { model.home?() }.disabled(!model.access)
                }
                Divider()
                SettingsRow(title: "Pause") { SettingsSwitch(title: "Pause", isOn: $paused) }
                Divider()
                SettingsRow(title: "Pick up", info: "Drag a cat with the mouse. It stays inside its own empty space.") {
                    SettingsSwitch(title: "Pick up", isOn: $allowDrag)
                }
                Divider()
                SettingsRow(title: "Laser pointer", info: "Press and hold on empty menu bar space: a red dot follows the pointer and the cats chase it.") {
                    SettingsSwitch(title: "Laser pointer", isOn: $laser)
                }
                Divider()
                SettingsRow(title: "Ball color") {
                    SettingsMenu(options: [("Mix it up", -1)] + Toy.colors.enumerated().map { ($0.element, $0.offset) }, selection: $toyColor)
                }
            }
            SettingsCard(title: "Your cats", info: "With the CPU wheel on, one more cat runs in the wheel (up to 4). Picking a color another cat wears swaps the two.") {
                // Bindings read the lineup by row, and the lineup can shrink before SwiftUI drops the row:
                // every access is bounds-checked (an out-of-range read crashed the app).
                ForEach(model.lineup.indices, id: \.self) { i in
                    if i > 0 { Divider() }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            if model.lineup.indices.contains(i) { Image(nsImage: CatDrawing.thumbnail(model.lineup[i])).frame(width: 46, height: 30) }
                            Text("Cat \(i + 1)").font(.system(size: 11, weight: .medium))
                            Spacer()
                        }
                        HStack(spacing: 6) {
                            SettingsMenu(options: CatAppearance.names.enumerated().map { ($0.element, $0.offset) }, selection: Binding(
                                get: { model.lineup.indices.contains(i) ? model.lineup[i].coat : 0 },
                                set: { value in
                                    guard model.lineup.indices.contains(i) else { return }
                                    var appearance = model.lineup[i]; appearance.coat = value; model.configureCat?(i, appearance)
                                }))
                                .accessibilityLabel("Cat \(i + 1) color")
                            SettingsMenu(options: CatSize.allCases.map { ($0.label, $0) }, selection: Binding(
                                get: { model.lineup.indices.contains(i) ? model.lineup[i].size : .adult },
                                set: { value in
                                    guard model.lineup.indices.contains(i) else { return }
                                    var appearance = model.lineup[i]; appearance.size = value; model.configureCat?(i, appearance)
                                }))
                                .frame(width: 91).accessibilityLabel("Cat \(i + 1) size")
                        }.disabled(model.shuffling)
                    }.padding(.horizontal, 10).padding(.vertical, 5)
                }
                // The cat in the CPU wheel, one of the colony; only while the wheel is on.
                if let wheel = model.wheelCat {
                    Divider()
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Image(nsImage: CatDrawing.thumbnail(wheel)).frame(width: 46, height: 30)
                            Text("Wheel cat").font(.system(size: 11, weight: .medium))
                            Image(nsImage: TowerIcon.menuBar(wheel: 0)).renderingMode(.template).resizable().scaledToFit().frame(height: 13)
                                .foregroundStyle(.secondary).accessibilityHidden(true)
                            Spacer()
                        }
                        HStack(spacing: 6) {
                            SettingsMenu(options: CatAppearance.names.enumerated().map { ($0.element, $0.offset) }, selection: Binding(
                                get: { model.wheelCat?.coat ?? 0 },
                                set: { value in
                                    guard var appearance = model.wheelCat else { return }
                                    appearance.coat = value; model.configureWheelCat?(appearance)
                                }))
                                .accessibilityLabel("Wheel cat color")
                            SettingsMenu(options: CatSize.allCases.map { ($0.label, $0) }, selection: Binding(
                                get: { model.wheelCat?.size ?? .adult },
                                set: { value in
                                    guard var appearance = model.wheelCat else { return }
                                    appearance.size = value; model.configureWheelCat?(appearance)
                                }))
                                .frame(width: 91).accessibilityLabel("Wheel cat size")
                        }.disabled(model.shuffling)
                    }.padding(.horizontal, 10).padding(.vertical, 5)
                }
                Divider()
                SettingsRow(title: "Keep my cats", info: "Off: new colors and sizes each launch. On: keep this lineup. Positions are always random.") {
                    SettingsSwitch(title: "Keep my cats at launch", isOn: Binding(get: { model.keepLineup }, set: { model.rememberCats?($0) }))
                }
                SettingsRow(title: "New lineup") {
                    SettingsAction(title: model.shuffling ? "Shuffling…" : "Shuffle cats") { model.shuffleCats?() }.disabled(model.shuffling)
                        .help("Everyone goes into the tower and comes back out as new cats.")
                }
                Divider()
                SettingsRow(title: "Take turns", info: "Now and then one cat goes into the tower and a different cat comes out. One cat at a time swaps, never while you play with it. Changing a cat above stops taking turns.") {
                    SettingsSwitch(title: "Take turns", isOn: $rotate)
                }
                if rotate {
                    Divider()
                    SettingsRow(title: "How often") {
                        SettingsSegments(options: [("Often", 0), ("Normal", 1), ("Rarely", 2)], selection: $rotatePace)
                    }
                    Divider()
                    SettingsRow(title: "This lineup") { SettingsAction(title: "Keep these cats") { model.keepCurrent?() } }
                }
            }
            SettingsCard(title: "Behavior") {
                SettingsRow(title: "Activity") { SettingsSegments(options: [("Calm", 0), ("Normal", 1), ("Playful", 2)], selection: $activity) }
                Divider()
                SettingsRow(title: "Save power", info: "Plenty of CPU headroom: lively cats at full frame rate. As the Mac gets busy, hot or enters Low Power Mode, cats rest more and the app draws and checks less often.") {
                    SettingsSwitch(title: "Save power", isOn: $adaptivePower)
                }
                Divider()
                SettingsRow(title: "Now") { SettingsStatus(text: model.power.label, ok: model.power == .full) }
            }
            SettingsCard(title: "Quiet time") {
                SettingsRow(title: "Sleep now") { SettingsSwitch(title: "Sleep now", isOn: $quiet) }
                Divider()
                SettingsRow(title: "Every night") { SettingsSwitch(title: "Every night", isOn: $nightQuiet) }
                if nightQuiet {
                    Divider()
                    SettingsRow(title: "From") { SettingsMenu(options: hours, selection: $nightFrom) }
                    Divider()
                    SettingsRow(title: "Until") { SettingsMenu(options: hours, selection: $nightTo) }
                }
            }
            SettingsCard(title: "Troubleshooting") {
                SettingsRow(title: "Show available space", info: "Tints the space the cats may use. Drag the area to move it or drag either end to resize it. Drop it back onto the menu bar to use all available space there again. Turn this off to lock the area in place.") {
                    SettingsSwitch(title: "Show available space", isOn: $model.debug)
                }
                if playground != nil {
                    Divider()
                    SettingsRow(title: "Play area", info: "The cats play on the strip you moved instead of the whole menu bar.") {
                        SettingsAction(title: "Back to menu bar") { playground = nil }
                    }
                }
                Divider()
                SettingsRow(title: "Log") {
                    SettingsAction(title: "Open log") { NSWorkspace.shared.open(AppModel.logURL) }
                }
                SettingsNote(text: model.status)
            }
        }
    }
}

struct MonitorTab: View {
    @AppStorage(Pref.interval) private var interval = 2.0
    @AppStorage(Pref.topApps) private var topApps = 2
    @AppStorage(Pref.showCPU) private var showCPU = true
    @AppStorage(Pref.showGPU) private var showGPU = true
    @AppStorage(Pref.showMemory) private var showMemory = true
    @AppStorage(Pref.showDisk) private var showDisk = true
    @AppStorage(Pref.showBattery) private var showBattery = true
    @AppStorage(Pref.showNetwork) private var showNetwork = true
    @AppStorage(Pref.cpuWheel) private var cpuWheel = false
    @AppStorage(Pref.wheelSwapRange) private var wheelSwapRange = WheelShift.defaultRange
    @AppStorage(Pref.wheelBattery) private var wheelBattery = true
    @AppStorage(Pref.wheelBatteryMono) private var wheelBatteryMono = false
    @AppStorage(Pref.faceStream) private var faceStream = false
    @ObservedObject var face = FaceStream.shared
    /// Read once: a Mac either has an internal battery or it does not.
    private let hasBattery = SystemMonitor.hasInternalBattery()
    var body: some View {
        SettingsPage {
            SettingsCard(title: "Menu bar") {
                SettingsRow(title: "CPU wheel", info: "A cat runs in a wheel next to the tower: the busier the Mac, the faster it runs. Under 5 % it naps. Cats take turns at random times, preferring one not out playing.") {
                    SettingsSwitch(title: "CPU wheel", isOn: $cpuWheel)
                }
                if cpuWheel {
                    SettingsRow(title: "Turns (min)") { SettingsSegments(options: [("Off", 0), ("2–6", 1), ("5–15", 2), ("15–30", 3)], selection: $wheelSwapRange) }
                    SettingsRow(title: "Battery ring", info: hasBattery
                        ? "The band fills clockwise with the charge: green, red at 20 % or less. Mono uses the menu bar's color instead of green and keeps red."
                        : "No battery: the ring stays plain.") {
                        SettingsSwitch(title: "Battery ring", isOn: $wheelBattery).disabled(!hasBattery)
                    }
                    SettingsRow(title: "Mono") { SettingsSwitch(title: "Mono", isOn: $wheelBatteryMono) }.disabled(!hasBattery || !wheelBattery)
                }
            }
            SettingsCard(title: "AI Face") {
                SettingsRow(title: "Stream wheel", info: FaceStream.about) {
                    SettingsSwitch(title: "Stream wheel", isOn: $faceStream).disabled(!cpuWheel)
                }
                let note = cpuWheel ? face.note : "Turn on the CPU wheel to stream it to the AI Face board."
                if !note.isEmpty { SettingsNote(text: note) }
            }
            SettingsCard(title: "Update") {
                SettingsRow(title: "Every") { SettingsSegments(options: [("1 s", 1.0), ("2 s", 2.0), ("5 s", 5.0)], selection: $interval) }
            }
            SettingsCard(title: "Top apps") {
                SettingsRow(title: "Show", info: "Apps using the most CPU over the last minute and the most memory now. Helpers count toward their app.") {
                    SettingsSegments(options: [("Off", 0), ("1", 1), ("2", 2), ("3", 3)], selection: $topApps)
                }
            }
            SpeedHistoryCard(test: SpeedTest.shared)
            SettingsCard(title: "Show in the panel", info: "Power shows the battery and how many watts the whole Mac is using. The Wi-Fi name needs Location Services (a macOS rule). Your location is never read.") {
                SettingsRow(title: "CPU") { SettingsSwitch(title: "CPU", isOn: $showCPU) }
                Divider()
                SettingsRow(title: "GPU") { SettingsSwitch(title: "GPU", isOn: $showGPU) }
                Divider()
                SettingsRow(title: "Memory") { SettingsSwitch(title: "Memory", isOn: $showMemory) }
                Divider()
                SettingsRow(title: "Storage") { SettingsSwitch(title: "Storage", isOn: $showDisk) }
                Divider()
                SettingsRow(title: "Power") { SettingsSwitch(title: "Power", isOn: $showBattery) }
                Divider()
                SettingsRow(title: "Network") { SettingsSwitch(title: "Network", isOn: $showNetwork) }
            }
        }
    }
}

/// Scroll Reverser's settings: one switch, then each scrolling source that has been used, with its direction.
struct ScrollCards: View {
    @ObservedObject var reverser: ScrollDirection
    @AppStorage(Pref.scrollReverse) private var enabled = false
    var body: some View {
        Group {
            SettingsCard(title: "Scroll direction") {
                SettingsRow(title: "Reverse", info: "Sets the scrolling direction of each trackpad, mouse and app separately. Based on Scroll Reverser by Nicholas Moore (Apache License 2.0). Details: General → About → Licenses.") {
                    SettingsSwitch(title: "Reverse scrolling", isOn: $enabled)
                }
                SettingsNote(text: note)
                Divider()
                SettingsRow(title: "Sources", info: "Each trackpad, mouse and app that scrolled appears there with its own direction and wheel step. New trackpads start Natural, mice Classic.") {
                    SettingsStatus(text: ScrollSourcesList.summary(reverser.rows.count))
                    SettingsAction(title: "Edit…") { AppPicker.show(.scrollSources) }.frame(width: 76)
                }
            }
        }
    }
    private var note: String {
        if !enabled { return "Off: macOS's own scrolling direction applies everywhere." }
        if reverser.otherAppRunning { return "Paused while Scroll Reverser is running, so scrolling is never reversed twice. Quit it to use this." }
        if !reverser.running { return "Needs Accessibility access. Check the permission above." }
        return "On. Each source follows its own setting."
    }
}

/// Menu bar tidy (macOS 27): picked apps leave the menu bar and show in the panel.
struct MenuBarCards: View {
    @ObservedObject var tidy: MenuBarTidy
    @AppStorage(Pref.tidy) private var enabled = false
    @AppStorage(Pref.tidyLeftmost) private var leftmost = true
    var body: some View {
        Group {
            SettingsCard(title: "Tidy menu bar") {
                SettingsRow(title: "Move to panel", titleWidth: 118, info: "Picked apps leave the menu bar and show at the top right of the panel; click one there to open its menu. macOS hides whole apps: an app with two icons moves both. Its own icons (clock, Wi-Fi, battery) always stay. Everything shows again while a microphone or camera is in use, and when Cats in Menubar quits. Uses a private macOS 27 interface, as Hidden Bar does (MIT License); details in General → About → Licenses.") {
                    SettingsSwitch(title: "Move picked apps to the panel", isOn: $enabled)
                }
                SettingsNote(text: tidy.status)
                Divider()
                SettingsRow(title: "Tower leftmost", titleWidth: 118, info: "Other icons, also one opened from the panel, appear right of the tower, away from the cats. The tower is ⌘-dragged there, so the pointer moves for a moment.") {
                    SettingsSwitch(title: "Keep the tower left of other icons", isOn: $leftmost)
                }
                Divider()
                SettingsRow(title: "Apps", titleWidth: 118) {
                    SettingsStatus(text: AppPicker.summary(tidy.picked.count))
                    SettingsAction(title: "Choose…") { AppPicker.show(.tidy) }.frame(width: 76)
                }
            }
        }
        .onAppear { tidy.refresh(list: true) }
    }
}

/// Everything that works through the Accessibility permission: Finder shortcuts, quitting on close,
/// scroll direction and the menu bar tidy.
struct AccessibilityTab: View {
    @ObservedObject var model: AppModel
    @ObservedObject var finder: FinderShortcuts
    @ObservedObject var quitter: QuitOnClose
    @AppStorage(Pref.finderCutPaste) private var cutPaste = false
    @AppStorage(Pref.finderPasteImages) private var pasteImages = false
    @AppStorage(Pref.finderCutPasteHUD) private var showHUD = true
    @AppStorage(Pref.finderHUDEverywhere) private var showEverywhere = true
    @AppStorage(Pref.finderCutAdds) private var addToCut = true
    @AppStorage(Pref.finderCopyAdds) private var addToCopy = true
    @AppStorage(Pref.finderCollectImages) private var addImages = false
    @AppStorage(Pref.finderImageFormat) private var imageFormat = FinderKeys.ImageFormat.png.rawValue
    @AppStorage(Pref.quitOnClose) private var quitOnClose = false
    var body: some View {
        SettingsPage {
            SettingsCard(title: "Accessibility") {
                AccessibilityPermissionRow(model: model, info: "Everything on this page needs it, as the cats do.")
            }
            SettingsCard(title: "Finder", info: "Renaming, search, and other text fields use the usual ⌘X, ⌘C, and ⌘V. The first time, macOS asks to let this app control Finder.") {
                SettingsRow(title: "File shortcuts", titleWidth: 118, info: "Use ⌘X to collect files or folders to move. With Add to copy on, ⌘C collects them to copy. Open the destination and press ⌘V, in Finder or any other app. After copying something else, use ⌃⌘V for the collected files. Once pasted, a copy list goes out of sight but stays for more pastes until the next copy. Names already taken get a number, like “name 2”.") {
                    SettingsSwitch(title: "File shortcuts in Finder", isOn: $cutPaste)
                }
                if cutPaste {
                    Divider()
                    SettingsRow(title: "Floating panel", titleWidth: 118, info: "Shows the collected items and their paste shortcut. Drag the title or an empty part of the panel to move it. It remembers where you leave it. Double-click either area to put it back at the top of the screen. Choose Move Here or Copy Here to transfer items to the current folder. Drag a file row into Finder or another app. To drag several items together, click their rows (⇧-click for a range), then drag a selected row. A copy list always copies. A cut list behaves like a drag from Finder. Use the × beside an item to remove it, or the top × to clear the list.") {
                        SettingsSwitch(title: "Show floating panel", isOn: $showHUD)
                    }
                    if showHUD {
                        Divider()
                        SettingsRow(title: "In every app", titleWidth: 118, info: "The list stays on screen over any app, not only Finder. In another app, ⌘V (or ⌃⌘V after copying something else, or Paste Here) pastes every item there as files, the way files copied in Finder paste. Nothing is moved. Turned off, the list shows in Finder, and for a moment when an image joins it.") {
                            SettingsSwitch(title: "Show the list in every app", isOn: $showEverywhere)
                        }
                    }
                    Divider()
                    SettingsRow(title: "Add to cut", titleWidth: 118, info: "Another ⌘X adds the selected items from any folder. The list stays available while you copy other things. Turn this off to start a new list with each ⌘X.") {
                        SettingsSwitch(title: "Add to cut items", isOn: $addToCut)
                    }
                    Divider()
                    SettingsRow(title: "Add to copy", titleWidth: 118, info: "Press ⌘C in several folders, then ⌘V to copy the collected items. Repeated pastes reuse the list. The next ⌘C after a successful paste starts a fresh list, as does switching between ⌘C and ⌘X. Turn this off for standard Finder copying.") {
                        SettingsSwitch(title: "Add to copied items", isOn: $addToCopy)
                    }
                    if addToCopy {
                        Divider()
                        SettingsRow(title: "Add images", titleWidth: 118, info: "An image you copy in any app (a picture from a browser, a screenshot copied to the clipboard) joins the copy list. From the second item on, the clipboard holds the whole list as files, so ⌘V pastes all of it in a Finder folder (in the image format below) or in any app; a single image stays as copied. Copies marked private, such as passwords, and copies that carry text or an app's own data, such as a Keynote shape or Excel cells, are skipped. A cut list is left alone. If macOS asks whether this app may paste from other apps, choose Allow.") {
                            SettingsSwitch(title: "Add copied images to the list", isOn: $addImages)
                        }
                    }
                }
                Divider()
                SettingsRow(title: "Paste images", titleWidth: 118, info: "When Finder is in front, ⌘V saves a copied image (a screenshot, a picture from a browser) as a file in the current folder. Copied files paste as usual.") {
                    SettingsSwitch(title: "Paste copied images as files", isOn: $pasteImages)
                }
                if pasteImages || (cutPaste && addToCopy && addImages) {
                    Divider()
                    SettingsRow(title: "Image format", titleWidth: 118, info: "PNG keeps every pixel. JPEG makes smaller files; see-through parts turn white. As copied keeps the format the app put on the clipboard, often JPEG for photos and PNG or TIFF for screenshots. Images already in the list keep the format they were saved in.") {
                        SettingsMenu(options: FinderKeys.ImageFormat.allCases.map { ($0.title, $0.rawValue) }, selection: $imageFormat)
                    }
                }
                if (cutPaste || pasteImages) && !finder.running {
                    SettingsNote(text: "Needs Accessibility access. Check the permission above.")
                }
            }
            SettingsCard(title: "Quit on close") {
                SettingsRow(title: "Quit on close", titleWidth: 118, info: "An app quits about a second after you close its last window (the red button or ⌘W). Unsaved documents still ask first. Minimized windows and windows on other desktops keep it open; a hidden app (⌘H) quits only right after you click a close button. An app that never showed a window is left alone. Some apps keep working with no window, such as a screen recorder: keep those running.") {
                    SettingsSwitch(title: "Quit apps when their last window closes", isOn: $quitOnClose)
                }
                Divider()
                SettingsRow(title: "Quit these", titleWidth: 118, info: "Only the apps you pick quit; every app stays open until you pick it. Apps with a Dock icon can be picked. Finder is never quit.") {
                    SettingsStatus(text: AppPicker.summary(quitter.pickedCount))
                    SettingsAction(title: "Choose…") { AppPicker.show(.quitOnClose) }.frame(width: 76)
                }
            }
            ScrollCards(reverser: ScrollDirection.shared)
            MenuBarCards(tidy: MenuBarTidy.shared)
        }
    }
}

/// App lists open in their own small window from a Choose… button, so the settings page stays short.
enum AppPicker: String {
    case quitOnClose, tidy, scrollSources
    static let size = NSSize(width: 320, height: 440)
    private static var windows: [AppPicker: NSWindow] = [:]

    var title: String {
        switch self {
        case .quitOnClose: "Quit on close apps"
        case .tidy: "Apps in the panel"
        case .scrollSources: "Scroll sources"
        }
    }
    var view: AnyView {
        switch self {
        case .quitOnClose: AnyView(QuitAppsPicker(quitter: QuitOnClose.shared))
        case .tidy: AnyView(TidyAppsPicker(tidy: MenuBarTidy.shared))
        case .scrollSources: AnyView(ScrollSourcesList(reverser: ScrollDirection.shared))
        }
    }
    static func summary(_ count: Int) -> String { count == 0 ? "None" : count == 1 ? "1 app" : "\(count) apps" }

    /// One window per list: a second click brings the open one forward. It opens beside the window clicked in.
    static func show(_ list: AppPicker) {
        NSApp.activate(ignoringOtherApps: true)
        if let window = windows[list] { window.makeKeyAndOrderFront(nil); return }
        let host = NSHostingController(rootView: list.view.frame(width: size.width, height: size.height))
        host.sizingOptions = []
        host.view.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentViewController: host)
        window.title = list.title
        window.styleMask = [.titled, .closable]
        window.setContentSize(size)
        window.isReleasedWhenClosed = false
        window.center()
        if let parent = NSApp.keyWindow, let screen = parent.screen?.visibleFrame {
            let origin = NSPoint(x: parent.frame.maxX + 12, y: parent.frame.maxY - window.frame.height)
            if origin.x + window.frame.width <= screen.maxX && origin.y >= screen.minY { window.setFrameOrigin(origin) }
        }
        windows[list] = window
        window.makeKeyAndOrderFront(nil)
    }
}

/// The search text lives in a class: the Command Line Tools toolchain lacks the macro plugin behind @State.
private final class PickerSearch: ObservableObject { @Published var text = "" }

/// A searchable list of apps with a switch each.
struct AppPickerList: View {
    let apps: [TidyApp]
    let picked: [String]
    let empty: String
    var footer: String? = nil
    let setPicked: (String, Bool) -> Void
    @StateObject private var search = PickerSearch()
    var body: some View {
        let query = search.text.trimmingCharacters(in: .whitespaces)
        let shown = query.isEmpty ? apps : apps.filter { $0.name.localizedCaseInsensitiveContains(query) }
        SettingsPage {
            TextField("Search apps", text: $search.text).textFieldStyle(.roundedBorder)
            SettingsCard(title: AppPicker.summary(apps.filter { picked.contains($0.id) }.count)) {
                if shown.isEmpty {
                    SettingsNote(text: apps.isEmpty ? empty : "No app matches “\(query)”.").padding(.top, 7)
                }
                ForEach(shown) { app in
                    if app.id != shown.first?.id { Divider() }
                    HStack(spacing: 8) {
                        Image(nsImage: app.icon).resizable().frame(width: 16, height: 16)
                        Text(app.name).lineLimit(1)
                        if !app.running { Text("not running").font(.system(size: 10)).foregroundStyle(.secondary) }
                        Spacer(minLength: 0)
                        Toggle(app.name, isOn: Binding(get: { picked.contains(app.id) }, set: { setPicked(app.id, $0) }))
                            .labelsHidden().toggleStyle(.switch)
                    }.padding(.horizontal, 10).padding(.vertical, 4)
                }
            }
            if let footer { SettingsNote(text: footer).padding(.horizontal, -10) }
        }
    }
}

/// Every scrolling source seen so far, each with its direction and wheel step.
struct ScrollSourcesList: View {
    @ObservedObject var reverser: ScrollDirection
    static func summary(_ count: Int) -> String { count == 0 ? "None yet" : count == 1 ? "1 source" : "\(count) sources" }
    var body: some View {
        SettingsPage {
            SettingsCard(title: Self.summary(reverser.rows.count)) {
                if reverser.rows.isEmpty {
                    SettingsNote(text: "Scroll with each trackpad or mouse and it appears here. New trackpads start Natural, mice Classic.").padding(.top, 7)
                }
                ForEach(reverser.rows) { row in
                    if row.id != reverser.rows.first?.id { Divider() }
                    ScrollSourceView(row: row, reverser: reverser)
                }
            }
        }
    }
}

struct QuitAppsPicker: View {
    @ObservedObject var quitter: QuitOnClose
    var body: some View {
        AppPickerList(apps: quitter.apps, picked: quitter.picked, empty: "Open the apps you want here, then pick them.",
                      footer: "Switched on: the app quits when its last window closes. Every app starts off. Open apps with a Dock icon are listed. Finder is never quit.",
                      setPicked: quitter.setPicked)
            .onAppear { quitter.refreshApps() }
    }
}

struct TidyAppsPicker: View {
    @ObservedObject var tidy: MenuBarTidy
    var body: some View {
        AppPickerList(apps: tidy.menuBarApps, picked: tidy.picked, empty: "No menu bar apps found yet.",
                      footer: tidy.unknownToMacOS.isEmpty ? nil
                        : "macOS may hide these too while apps are hidden, as they run from outside Applications: \(tidy.unknownToMacOS.joined(separator: ", ")).",
                      setPicked: tidy.setPicked)
            .onAppear { tidy.refresh(list: true) }
    }
}

private struct ScrollSourceView: View {
    let row: ScrollSourceRow
    let reverser: ScrollDirection
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.title).font(.system(size: 11, weight: .medium)).lineLimit(1)
                    Text(row.subtitle).font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Spacer()
                Button { reverser.forget(row.key) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                    .buttonStyle(.plain).help("Forget this source")
            }
            let verticalModes: [ScrollMode] = row.hasDeviceDirection ? [.natural, .classic, .unchanged] : [.reversed, .unchanged]
            HStack(spacing: 6) {
                Text("Vertical").font(.system(size: 10)).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                SettingsMenu(options: verticalModes.map { ($0.label, $0) }, selection: binding(\.vertical))
            }
            HStack(spacing: 6) {
                Text("Horizontal").font(.system(size: 10)).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                SettingsMenu(options: [ScrollMode.matchVertical, .reversed, .unchanged].map { ($0.label, $0) }, selection: binding(\.horizontal))
            }
            if !row.continuous {
                HStack(spacing: 6) {
                    Text("Wheel step").font(.system(size: 10)).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                    SettingsMenu(options: [("macOS default", 0)] + [1, 2, 3, 4, 5, 6, 8, 10, 15, 20].map { ($0 == 1 ? "1 line" : "\($0) lines", $0) },
                                 selection: Binding(get: { row.stepEnabled ? row.stepSize : 0 },
                                                    set: { var r = row; r.stepEnabled = $0 > 0; if $0 > 0 { r.stepSize = $0 }; reverser.update(r) }))
                }
            }
        }.padding(.horizontal, 10).padding(.vertical, 5)
    }
    private func binding(_ path: WritableKeyPath<ScrollSourceRow, ScrollMode>) -> Binding<ScrollMode> {
        Binding(get: { row[keyPath: path] }, set: { var r = row; r[keyPath: path] = $0; reverser.update(r) })
    }
}

/// Toolbar tabs in a fixed-size settings window.
final class SettingsWindowController: NSObject {
    static let size = NSSize(width: 334, height: 460)
    static let tabs: [(String, String)] = [("General", "gearshape"), ("Cats", "pawprint"), ("Monitor", "gauge.with.dots.needle.33percent"), ("Accessibility", "accessibility")]
    let model: AppModel
    let state = SettingsState()
    private(set) var window: NSWindow?
    init(model: AppModel) { self.model = model }

    func view(for index: Int) -> AnyView {
        // By title, so reordering the tabs never shows one tab's page under another's name.
        switch SettingsWindowController.tabs[index].0 {
        case "General": AnyView(GeneralTab(model: model, state: state))
        case "Cats": AnyView(CatsTab(model: model))
        case "Accessibility": AnyView(AccessibilityTab(model: model, finder: FinderShortcuts.shared, quitter: QuitOnClose.shared))
        default: AnyView(MonitorTab())
        }
    }
    private func tab(_ index: Int) -> NSTabViewItem {
        let size = SettingsWindowController.size
        let (title, symbol) = SettingsWindowController.tabs[index]
        let host = NSHostingController(rootView: view(for: index).frame(width: size.width, height: size.height))
        // A fixed size: otherwise the hosting view sizes itself from its content's ideal width.
        host.sizingOptions = []
        host.view.frame = NSRect(origin: .zero, size: size)
        host.preferredContentSize = size
        host.title = title
        let item = NSTabViewItem(viewController: host)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        return item
    }
    func show() {
        if window == nil {
            let tabs = NSTabViewController()
            tabs.tabStyle = .toolbar
            for index in SettingsWindowController.tabs.indices { tabs.addTabViewItem(tab(index)) }
            let w = NSWindow(contentViewController: tabs)
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.setContentSize(SettingsWindowController.size)
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        Permissions.shared.refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
