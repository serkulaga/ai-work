import DozebotCore
import CoreGraphics
import Foundation
import IOKit
import IOKit.ps
import IOKit.pwr_mgt

/// Reads the state of the Mac.
enum PowerMonitor {
    static func read() -> PowerState {
        if let mac = TestMode.mac { return PowerState(onBattery: mac.onBattery, batteryPercent: mac.batteryPercent, lidClosed: mac.lidClosed) }
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let onBattery = IOPSGetProvidingPowerSourceType(info).takeUnretainedValue() as String == kIOPSBatteryPowerValue
        var percent: Int?
        for source in IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef] {
            guard let battery = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  battery[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = battery[kIOPSCurrentCapacityKey] as? Int,
                  let full = battery[kIOPSMaxCapacityKey] as? Int, full > 0 else { continue }
            percent = Int((Double(current) / Double(full) * 100).rounded())
        }
        // With an external display the Mac is in use as a desktop, although its lid is closed.
        return PowerState(onBattery: onBattery, batteryPercent: percent, lidClosed: rootDomainFlag("AppleClamshellState") && !hasExternalDisplay())
    }

    static func isSleepDisabled() -> Bool { TestMode.mac?.sleepDisabled ?? rootDomainFlag("SleepDisabled") }

    static func secondsSinceUserInput() -> Double {
        if let mac = TestMode.mac { return mac.idleSeconds }
        guard let anyInput = CGEventType(rawValue: ~0) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
    }

    /// Other apps that keep the Mac or its screen awake, such as a video player or a backup.
    /// - Parameter sessions: Claude's processes. Claude Code can keep the Mac awake by itself, also when it hangs, and
    ///   the rules decide about that.
    static func appsKeepingAwake(except sessions: Set<pid_t>) -> [String] {
        if let mac = TestMode.mac { return mac.otherApps }
        var result: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&result) == kIOReturnSuccess,
              let processes = result?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
        let types: Set<String> = [kIOPMAssertionTypePreventUserIdleSystemSleep, kIOPMAssertionTypePreventUserIdleDisplaySleep,
                                  kIOPMAssertionTypePreventSystemSleep, kIOPMAssertionTypeNoIdleSleep, kIOPMAssertionTypeNoDisplaySleep]
        var names: Set<String> = []
        for (pid, assertions) in processes where pid.int32Value != getpid() {
            for assertion in assertions {
                guard let type = assertion[kIOPMAssertionTypeKey] as? String, types.contains(type),
                      (assertion[kIOPMAssertionLevelKey] as? Int ?? 0) > 0,
                      let name = assertion["Process Name"] as? String,
                      name != "powerd" else { continue }  // powerd always holds one while the screen is on
                let isClaudes = sessions.contains(pid.int32Value)
                    || (name == "caffeinate" && RunningProcess(pid: pid.int32Value).map { sessions.contains($0.parent) } == true)
                if !isClaudes { names.insert(name) }
            }
        }
        return names.sorted()
    }

    private static func rootDomainFlag(_ key: String) -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool ?? false
    }

    private static func hasExternalDisplay() -> Bool {
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(displays.count), &displays, &count) == .success else { return false }
        return displays.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) == 0 }
    }
}
