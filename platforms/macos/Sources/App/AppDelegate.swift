import Cocoa
import InputMethodKit

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var server: IMKServer?

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = ZhuoEngineBridge.shared
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return
        }
        let connectionName = Bundle.main.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String
            ?? "com.youdroid.inputmethod.zhuo_Connection"
        let bundleId = Bundle.main.bundleIdentifier ?? "com.youdroid.inputmethod.zhuo"
        server = IMKServer(name: connectionName, bundleIdentifier: bundleId)
    }

    func applicationWillTerminate(_ notification: Notification) {
        ZhuoEngineBridge.shared.flushUserDict()
    }
}
