import AppKit
import CoreGraphics

/// Thin loaders for the private frameworks this app relies on.
/// Everything is resolved at runtime, so a missing symbol degrades to a disabled control instead of a crash.
enum PrivateAPI {
    static let displayServices = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    static let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
    static let ioKit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW)
    static let coreBrightnessLoaded: Bool =
        Bundle(path: "/System/Library/PrivateFrameworks/CoreBrightness.framework")?.load() ?? false

    static func symbol<T>(_ handle: UnsafeMutableRawPointer?, _ name: String, as type: T.Type) -> T? {
        guard let handle, let pointer = dlsym(handle, name) else { return nil }
        return unsafeBitCast(pointer, to: type)
    }

    /// Instantiates a CoreBrightness class with plain -init.
    static func instance(_ className: String) -> NSObject? {
        guard coreBrightnessLoaded, let cls = NSClassFromString(className) as? NSObject.Type else { return nil }
        return cls.init()
    }

    /// Returns the method implementation cast to a C function type: (self, _cmd, args...) -> ret.
    static func method<T>(_ object: NSObject, _ selector: String, as type: T.Type) -> (sel: Selector, fn: T)? {
        let sel = NSSelectorFromString(selector)
        guard object.responds(to: sel), let imp = object.method(for: sel) else { return nil }
        return (sel, unsafeBitCast(imp, to: type))
    }
}

// MARK: - Built-in display brightness (DisplayServices)

enum BuiltInBrightness {
    private typealias GetFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let getFn = PrivateAPI.symbol(PrivateAPI.displayServices, "DisplayServicesGetBrightness", as: GetFn.self)
    private static let setFn = PrivateAPI.symbol(PrivateAPI.displayServices, "DisplayServicesSetBrightness", as: SetFn.self)

    static func get(_ display: CGDirectDisplayID) -> Double? {
        guard let getFn else { return nil }
        var value: Float = 0
        return getFn(display, &value) == 0 ? Double(value) : nil
    }

    @discardableResult
    static func set(_ display: CGDirectDisplayID, _ value: Double) -> Bool {
        guard let setFn else { return false }
        return setFn(display, Float(max(0, min(1, value)))) == 0
    }
}

// MARK: - Auto-brightness for the built-in display (CoreBrightness BrightnessSystemClient)

enum AutoBrightness {
    private typealias CopyFn = @convention(c) (NSObject, Selector, NSString) -> UnsafeMutableRawPointer?
    private typealias SetFn = @convention(c) (NSObject, Selector, NSObject, NSString) -> Bool

    private static let client = PrivateAPI.instance("BrightnessSystemClient")
    private static let key = "DisplayBrightnessAuto" as NSString

    /// nil when unsupported (no ambient light sensor or API missing).
    static var isOn: Bool? {
        guard let client, let m = PrivateAPI.method(client, "copyPropertyForKey:", as: CopyFn.self),
              let raw = m.fn(client, m.sel, key) else { return nil }
        return (Unmanaged<AnyObject>.fromOpaque(raw).takeRetainedValue() as? NSNumber)?.boolValue
    }

    static func set(_ on: Bool) {
        guard let client, let m = PrivateAPI.method(client, "setProperty:forKey:", as: SetFn.self) else { return }
        _ = m.fn(client, m.sel, NSNumber(value: on), key)
    }
}

// MARK: - Dark Mode (SkyLight, AppleScript fallback)

enum Appearance {
    private typealias GetFn = @convention(c) () -> Bool
    private typealias SetFn = @convention(c) (Bool) -> Void

    private static let getFn = PrivateAPI.symbol(PrivateAPI.skyLight, "SLSGetAppearanceThemeLegacy", as: GetFn.self)
    private static let setFn = PrivateAPI.symbol(PrivateAPI.skyLight, "SLSSetAppearanceThemeLegacy", as: SetFn.self)

    static var isDark: Bool {
        if let getFn { return getFn() }
        let style = CFPreferencesCopyAppValue("AppleInterfaceStyle" as CFString, kCFPreferencesAnyApplication) as? String
        return style == "Dark"
    }

    static func setDark(_ dark: Bool) {
        if let setFn {
            setFn(dark)
            return
        }
        // Fallback: asks once for permission to control System Events.
        let source = "tell application \"System Events\" to tell appearance preferences to set dark mode to \(dark)"
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error { NSLog("ControlDeck: dark mode AppleScript failed: \(error)") }
    }
}

// MARK: - Night Shift (CoreBrightness CBBlueLightClient)

final class NightShift {
    private typealias StatusFn = @convention(c) (NSObject, Selector, UnsafeMutableRawPointer) -> Bool
    private typealias SetEnabledFn = @convention(c) (NSObject, Selector, Bool) -> Bool
    private typealias GetStrengthFn = @convention(c) (NSObject, Selector, UnsafeMutablePointer<Float>) -> Bool
    private typealias SetStrengthFn = @convention(c) (NSObject, Selector, Float, Bool) -> Bool

    private let client = PrivateAPI.instance("CBBlueLightClient")

    var isAvailable: Bool { client != nil }

    /// True when Night Shift is currently on (manually or by schedule).
    var isOn: Bool {
        guard let client, let m = PrivateAPI.method(client, "getBlueLightStatus:", as: StatusFn.self) else { return false }
        // Status struct layout: BOOL active; BOOL enabled; BOOL sunSchedulePermitted; int mode; ...
        // Oversized buffer so a layout change can't overrun it.
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: 128, alignment: 8)
        defer { buffer.deallocate() }
        buffer.initializeMemory(as: UInt8.self, repeating: 0, count: 128)
        guard m.fn(client, m.sel, buffer) else { return false }
        let active = buffer.load(fromByteOffset: 0, as: UInt8.self) != 0
        let enabled = buffer.load(fromByteOffset: 1, as: UInt8.self) != 0
        return active || enabled
    }

    func setOn(_ on: Bool) {
        guard let client, let m = PrivateAPI.method(client, "setEnabled:", as: SetEnabledFn.self) else { return }
        _ = m.fn(client, m.sel, on)
    }

    /// Warmth, 0...1.
    var strength: Double {
        guard let client, let m = PrivateAPI.method(client, "getStrength:", as: GetStrengthFn.self) else { return 0.5 }
        var value: Float = 0.5
        return m.fn(client, m.sel, &value) ? Double(value) : 0.5
    }

    func setStrength(_ value: Double) {
        guard let client, let m = PrivateAPI.method(client, "setStrength:commit:", as: SetStrengthFn.self) else { return }
        _ = m.fn(client, m.sel, Float(max(0, min(1, value))), true)
    }
}

// MARK: - True Tone (CoreBrightness CBTrueToneClient)

final class TrueTone {
    private typealias BoolGetter = @convention(c) (NSObject, Selector) -> Bool
    private typealias SetEnabledFn = @convention(c) (NSObject, Selector, Bool) -> Bool

    private let client = PrivateAPI.instance("CBTrueToneClient")

    private func flag(_ selector: String) -> Bool {
        guard let client, let m = PrivateAPI.method(client, selector, as: BoolGetter.self) else { return false }
        return m.fn(client, m.sel)
    }

    var isAvailable: Bool { flag("supported") && flag("available") }
    var isOn: Bool { flag("enabled") }

    func setOn(_ on: Bool) {
        guard let client, let m = PrivateAPI.method(client, "setEnabled:", as: SetEnabledFn.self) else { return }
        _ = m.fn(client, m.sel, on)
    }
}

// MARK: - Keyboard backlight (CoreBrightness KeyboardBrightnessClient)

final class KeyboardBacklight {
    private typealias CopyIDsFn = @convention(c) (NSObject, Selector) -> UnsafeMutableRawPointer?
    private typealias GetFn = @convention(c) (NSObject, Selector, UInt64) -> Float
    private typealias SetFn = @convention(c) (NSObject, Selector, Float, UInt64) -> Bool
    private typealias AutoGetFn = @convention(c) (NSObject, Selector, UInt64) -> Bool
    private typealias AutoSetFn = @convention(c) (NSObject, Selector, Bool, UInt64) -> Bool

    private let client = PrivateAPI.instance("KeyboardBrightnessClient")

    /// nil when the client doesn't expose auto-brightness.
    var autoBrightness: Bool? {
        guard let client, let id = keyboardID,
              let m = PrivateAPI.method(client, "isAutoBrightnessEnabledForKeyboard:", as: AutoGetFn.self) else { return nil }
        return m.fn(client, m.sel, id)
    }

    func setAutoBrightness(_ on: Bool) {
        guard let client, let id = keyboardID,
              let m = PrivateAPI.method(client, "enableAutoBrightness:forKeyboard:", as: AutoSetFn.self) else { return }
        _ = m.fn(client, m.sel, on, id)
    }

    /// Built-in keyboard backlight ID (usually 1).
    private lazy var keyboardID: UInt64? = {
        guard let client = self.client else { return nil }
        guard let m = PrivateAPI.method(client, "copyKeyboardBacklightIDs", as: CopyIDsFn.self),
              let raw = m.fn(client, m.sel) else { return 1 }
        let ids = Unmanaged<NSArray>.fromOpaque(raw).takeRetainedValue()
        return (ids.firstObject as? NSNumber)?.uint64Value ?? 1
    }()

    var isAvailable: Bool { client != nil && keyboardID != nil }

    var brightness: Double {
        guard let client, let id = keyboardID,
              let m = PrivateAPI.method(client, "brightnessForKeyboard:", as: GetFn.self) else { return 0 }
        return Double(m.fn(client, m.sel, id))
    }

    func setBrightness(_ value: Double) {
        guard let client, let id = keyboardID,
              let m = PrivateAPI.method(client, "setBrightness:forKeyboard:", as: SetFn.self) else { return }
        _ = m.fn(client, m.sel, Float(max(0, min(1, value))), id)
    }
}
