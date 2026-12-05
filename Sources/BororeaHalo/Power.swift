import Foundation
import IOKit.ps

/// How much animation the app runs.
/// - full: everything at full frame rate
/// - reduced: no halo or beat pulse; everything else at lower frame rates and tick rates
/// - minimal: animations wiped (still backgrounds, no halo/bars/pulse/letter fill)
enum PowerLevel { case full, reduced, minimal }

/// The "Battery saver" setting.
enum BatterySaver: String {
    case off, auto, on
    static var current: BatterySaver {
        BatterySaver(rawValue: UserDefaults.standard.string(forKey: "batterySaver") ?? "") ?? .off
    }
}

/// Watches the power source (battery vs charger) and Low Power Mode, and calls `onChange`
/// when either changes. Both arrive as system notifications, so nothing is polled.
final class PowerMonitor {
    static let shared = PowerMonitor()
    var onChange: (() -> Void)?
    private var source: CFRunLoopSource?

    /// Running on battery (not plugged in).
    var onBattery: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return (type as String) == "Battery Power"     // kIOPMBatteryPower (a C macro Swift can't see)
    }

    var lowPowerMode: Bool {
        ProcessInfo.processInfo.isLowPowerModeEnabled
            || devSwitch("debugLowPowerMode")   // debug: -debugLowPowerMode YES
    }

    func start() {
        // Plugged in / unplugged.
        let src = IOPSNotificationCreateRunLoopSource({ _ in
            DispatchQueue.main.async { PowerMonitor.shared.onChange?() }
        }, nil)?.takeRetainedValue()
        if let src {
            CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
            source = src
        }
        // Low Power Mode switched on or off.
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.onChange?()
        }
    }

    /// The level right now. Off: always full. Auto: reduced on battery. On: always reduced.
    /// Low Power Mode (Auto or On) wipes animations entirely.
    var level: PowerLevel {
        let mode = BatterySaver.current
        if mode == .off { return .full }
        if lowPowerMode { return .minimal }
        return mode == .on || onBattery ? .reduced : .full
    }
}
