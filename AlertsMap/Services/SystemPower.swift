import Foundation
import IOKit.pwr_mgt

/// The two requests to the power management of macOS. Neither has anything to do with the sound.
final class SystemPower {
    private var awake: IOPMAssertionID?
    private var activity = IOPMAssertionID(0)

    /// Turns the display on, like a touch of the trackpad.
    func wakeDisplay() {
        IOPMAssertionDeclareUserActivity("Red alert" as CFString, kIOPMUserActiveLocal, &activity)
    }

    /// Works only on mains power, macOS itself takes care of that. The display still turns off.
    func setStaysAwake(_ isOn: Bool) {
        if isOn, awake == nil {
            var id = IOPMAssertionID(0)
            let result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Watches for air raid alerts" as CFString, &id)
            if result == kIOReturnSuccess { awake = id }
        } else if !isOn, let id = awake {
            IOPMAssertionRelease(id)
            awake = nil
        }
    }
}
