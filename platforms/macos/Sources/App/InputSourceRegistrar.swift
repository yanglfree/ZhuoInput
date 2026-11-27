import AppKit
import Carbon
import Darwin
import Foundation

/// Registers and enables ZhuoInput in Text Input Sources (TIS) without external developer tools.
/// Used by `.pkg` postinstall scripts and `.dmg` one-click install helpers on consumer Macs.
enum InputSourceRegistrar {
    static let bundleIdentifier = "com.youdroid.inputmethod.zhuo"
    static let primaryModeID = "com.youdroid.inputmethod.zhuo.pinyin"

    private typealias CopyUIOrderFn = @convention(c) () -> Unmanaged<CFArray>?

    static func registerAndEnable(bundleURL: URL) -> Int32 {
        let regErr = TISRegisterInputSource(bundleURL as CFURL)
        if regErr != noErr {
            writeStderr("TISRegisterInputSource failed for \(bundleURL.path) with OSStatus \(regErr)\n")
            return 1
        }

        let bundleQuery = [kTISPropertyBundleID as String: bundleIdentifier] as CFDictionary
        if let list = TISCreateInputSourceList(bundleQuery, true)?.takeRetainedValue() as? [TISInputSource] {
            let parentFirst = list.sorted { lhs, rhs in
                let lMode = stringProperty(lhs, kTISPropertyInputModeID)
                let rMode = stringProperty(rhs, kTISPropertyInputModeID)
                return lMode.isEmpty && !rMode.isEmpty
            }
            for src in parentFirst where !boolProperty(src, kTISPropertyInputSourceIsEnabled) {
                let sid = stringProperty(src, kTISPropertyInputSourceID)
                let enableErr = TISEnableInputSource(src)
                if enableErr != noErr {
                    writeStderr("warn: TISEnableInputSource(\(sid)) returned OSStatus \(enableErr)\n")
                }
            }
        }

        // Clear ONLY HIToolbox's dedicated UI-order cache pasteboard (never touch NSPasteboard.general).
        let uiOrderPB = NSPasteboard(name: NSPasteboard.Name("AppleInputSourcesInUIOrderPasteboard"))
        _ = uiOrderPB.clearContents()

        let hitoolboxPath = "/System/Library/Frameworks/Carbon.framework/Versions/A/Frameworks/HIToolbox.framework/Versions/A/HIToolbox"
        if let hitoolbox = dlopen(hitoolboxPath, RTLD_NOW),
           let uiOrderSym = dlsym(hitoolbox, "_TSMCopySelectableInputSourcesInUIOrder")
            ?? dlsym(hitoolbox, "TSMCopySelectableInputSourcesInUIOrder")
        {
            let copyUIOrder = unsafeBitCast(uiOrderSym, to: CopyUIOrderFn.self)
            let rebuilt = (copyUIOrder()?.takeRetainedValue() as? [TISInputSource]) ?? []
            let ids = rebuilt.map { stringProperty($0, kTISPropertyInputSourceID) }
            if !ids.contains(primaryModeID) {
                writeStderr("warn: \(primaryModeID) not yet visible in UI order cache\n")
            }
        }

        return 0
    }

    static func stringProperty(_ src: TISInputSource, _ key: CFString) -> String {
        guard let ptr = TISGetInputSourceProperty(src, key) else { return "" }
        return (Unmanaged<AnyObject>.fromOpaque(ptr).takeUnretainedValue() as? String) ?? ""
    }

    static func boolProperty(_ src: TISInputSource, _ key: CFString) -> Bool {
        guard let ptr = TISGetInputSourceProperty(src, key) else { return false }
        return (Unmanaged<AnyObject>.fromOpaque(ptr).takeUnretainedValue() as? Bool) ?? false
    }

    private static func writeStderr(_ message: String) {
        if let data = message.data(using: .utf8) {
            FileHandle.standardError.write(data)
        }
    }
}
