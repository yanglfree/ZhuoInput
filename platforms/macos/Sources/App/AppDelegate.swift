import Cocoa
import InputMethodKit

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    // Hold a strong static reference because NSApplication.delegate is weak.
    private static let sharedDelegate = AppDelegate()
    private var server: IMKServer?

    static func main() {
        if CommandLine.arguments.contains("--register-input-source") {
            let status = InputSourceRegistrar.registerAndEnable(bundleURL: Bundle.main.bundleURL)
            Foundation.exit(status)
        }
        let app = NSApplication.shared
        app.delegate = sharedDelegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            _ = ZhuoEngineBridge.shared
            return
        }
        // Register the IMKServer Mach connection before heavy dictionary loading so IMK never times out.
        let connectionName = Bundle.main.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String
            ?? "com.youdroid.inputmethod.zhuo_Connection"
        let bundleId = Bundle.main.bundleIdentifier ?? "com.youdroid.inputmethod.zhuo"
        server = IMKServer(name: connectionName, bundleIdentifier: bundleId)
        _ = ZhuoEngineBridge.shared
        ScreenshotCoordinator.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        ScreenshotCoordinator.shared.stop()
        ZhuoEngineBridge.shared.flushUserDict()
    }
}
