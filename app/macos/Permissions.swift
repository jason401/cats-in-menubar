import AppKit
import CoreLocation

/// Where a permission stands, read without asking the user.
enum PermissionState: Equatable {
    case allowed, denied, notAsked, unknown

    var title: String {
        switch self {
        case .allowed: "Allowed"
        case .denied: "Not allowed"
        case .notAsked: "Not asked"
        case .unknown: "Unknown"
        }
    }
}

/// The macOS permissions this app uses. The app never turns one off itself: each row opens the
/// System Settings page where the user can.
enum Permission: CaseIterable {
    case accessibility, finder, location

    var title: String {
        switch self {
        case .accessibility: "Accessibility"
        case .finder: "Finder control"
        case .location: "Location"
        }
    }

    /// The Privacy & Security page, by the anchors System Settings has kept since macOS 13.
    var pane: String {
        switch self {
        case .accessibility: Permissions.privacy + "?Privacy_Accessibility"
        case .finder: Permissions.privacy + "?Privacy_Automation"
        case .location: Permissions.privacy + "?Privacy_LocationServices"
        }
    }

    /// The page's name as System Settings shows it.
    func place(macOS major: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion) -> String {
        switch self {
        case .accessibility: "Privacy & Security › " + (major >= 27 ? "Device Control and Data Access" : "Accessibility")
        case .finder: "Privacy & Security › Automation › Cats in Menubar › Finder"
        case .location: "Privacy & Security › Location Services"
        }
    }

    var uses: String {
        switch self {
        case .accessibility: "The cats use it to find free menu bar space, as do Finder shortcuts, Quit on close, Scroll direction and Tidy menu bar."
        case .finder: "Finder shortcuts ask Finder for the selected items and the folder to paste into."
        case .location: "Only to show the Wi-Fi name in the panel (a macOS rule). Your location is never read."
        }
    }

    /// The row's button: a permission nobody has answered yet is asked for here; any other is
    /// turned on or off in System Settings, which the button opens at the right page. Accessibility
    /// reads only as trusted or not, so until it is on, Allow… both asks and opens the page.
    func asks(_ state: PermissionState) -> Bool {
        state == .notAsked || (self == .accessibility && state != .allowed)
    }

    var info: String { uses + "\n\nTurn it on or off in " + place() + "." }
}

/// Live state of the permissions in General settings. Accessibility comes from `AppModel.access`.
final class Permissions: ObservableObject {
    static let shared = Permissions()
    /// The Privacy & Security page; `?Privacy` brings it back to the top even when a subpage is showing.
    static let privacy = "com.apple.preference.security"
    static let everything = privacy + "?Privacy"

    @Published private(set) var finder = PermissionState.unknown
    @Published private(set) var location = PermissionState.unknown
    // Asking Finder waits on Finder, so it never runs on the main thread.
    private let queue = DispatchQueue(label: "Permission checks")
    private var checking = false

    func refresh() {
        location = Self.state(WiFiNamePermission.shared.status)
        guard !checking else { return }
        checking = true
        queue.async {
            let state = Self.state(finder: FinderBridge.finderPermission(ask: false))
            DispatchQueue.main.async { self.checking = false; if self.finder != state { self.finder = state } }
        }
    }

    /// Asks for a permission nobody has answered yet (macOS shows its own dialog), or opens its page.
    func act(_ permission: Permission, state: PermissionState) {
        guard permission.asks(state) else { open(permission.pane); return }
        switch permission {
        case .accessibility:
            MenuBarMonitor.requestAccess()
            open(permission.pane)
        case .finder:
            queue.async {
                let state = Self.state(finder: FinderBridge.finderPermission(ask: true))
                AppModel.log("Finder control: \(state.title)")
                DispatchQueue.main.async { self.finder = state }
            }
        case .location:
            WiFiNamePermission.shared.askIfNeeded()
        }
    }

    func open(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:" + pane) { NSWorkspace.shared.open(url) }
    }

    static func state(finder status: OSStatus) -> PermissionState {
        switch status {
        case noErr: .allowed
        case OSStatus(errAEEventNotPermitted): .denied
        case OSStatus(errAEEventWouldRequireUserConsent): .notAsked
        default: .unknown   // procNotFound (-600): Finder is not running
        }
    }

    static func state(_ status: CLAuthorizationStatus) -> PermissionState {
        switch status {
        case .authorizedAlways, .authorizedWhenInUse: .allowed
        case .denied, .restricted: .denied
        case .notDetermined: .notAsked
        @unknown default: .unknown
        }
    }
}
