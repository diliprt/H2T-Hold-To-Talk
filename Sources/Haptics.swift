import Foundation
import IOKit

/// A tap through the trackpad that works while another app is in front.
///
/// AppKit's haptic call is only honoured for the app in front, and H2T is
/// always in the background. The trackpad's actuator can be driven directly
/// through the system's MultitouchSupport framework, the way key-haptics
/// tools do. That framework is private: if a macOS update changes it, the tap
/// quietly stops and nothing else is affected.
enum TrackpadHaptics {
    private typealias Create = @convention(c) (UInt64) -> Unmanaged<CFTypeRef>?
    private typealias Open = @convention(c) (CFTypeRef) -> Int32
    private typealias Actuate = @convention(c) (CFTypeRef, Int32, UInt32, Float, Float) -> Int32

    private static let handle = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY)
    private static var actuator: CFTypeRef?
    private static var opened = false

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let handle, let pointer = dlsym(handle, name) else { return nil }
        return unsafeBitCast(pointer, to: type)
    }

    /// The first trackpad that can tap.
    private static func deviceID() -> UInt64? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleMultitouchDevice"), &iterator) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            let supported = IORegistryEntryCreateCFProperty(service, "ActuationSupported" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? Bool
            guard supported == true,
                  let id = IORegistryEntryCreateCFProperty(service, "Multitouch ID" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? NSNumber else { continue }
            return id.uint64Value
        }
        return nil
    }

    /// Returns a short word for the log: "ok", or why there was no tap.
    @discardableResult
    static func tap() -> String {
        guard let create = symbol("MTActuatorCreateFromDeviceID", as: Create.self),
              let open = symbol("MTActuatorOpen", as: Open.self),
              let actuate = symbol("MTActuatorActuate", as: Actuate.self) else { return "unavailable" }
        if actuator == nil {
            guard let id = deviceID() else { return "no_trackpad" }
            actuator = create(id)?.takeRetainedValue()
        }
        guard let actuator else { return "no_actuator" }
        if !opened {
            guard open(actuator) == 0 else { return "open_failed" }
            opened = true
        }
        // 6 is the firm click the trackpad itself uses.
        let result = actuate(actuator, 6, 0, 0, 2)
        return result == 0 ? "ok" : "failed_\(result)"
    }
}
