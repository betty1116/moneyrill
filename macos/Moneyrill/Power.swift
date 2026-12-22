import AppKit
import IOKit.pwr_mgt
import ServiceManagement

/// Keeping the Mac awake (so the phone can reach it) and starting the app at login.
final class Power {
    static let shared = Power()
    static let keepAwakeKey = "keepAwake"
    private var assertion: IOPMAssertionID = 0
    private var held = false

    static var keepAwakeWanted: Bool {
        get { UserDefaults.standard.object(forKey: keepAwakeKey) as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: keepAwakeKey) }
    }

    /// Stops idle sleep (the screen may still turn off). A closed laptop lid still sleeps.
    func apply(_ on: Bool) {
        if on && !held {
            held = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Moneyrill serves your phone" as CFString, &assertion) == kIOReturnSuccess
        } else if !on && held {
            IOPMAssertionRelease(assertion)
            held = false
        }
    }

    static var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set { try? newValue ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() }
    }
}
