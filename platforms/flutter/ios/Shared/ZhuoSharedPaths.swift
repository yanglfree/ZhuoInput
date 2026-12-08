import Foundation

/// Resolves the shared storage directory and `.zdict` dictionary paths across Runner and Extension.
enum ZhuoSharedPaths {
  static let appGroupId = "group.com.youdroid.inputmethod.zhuo"
  static let configNotificationName = "com.youdroid.inputmethod.zhuo.configChanged"

  private static let cacheLock = NSLock()
  private static var cachedBundleDicts: [String: URL] = [:]
  private static var cachedContainingDicts: [String: URL] = [:]
  private static var cachedBundleHandwritingURL: URL?
  private static var cachedContainingHandwritingURL: URL?

  private static let cachedUserDir: URL = {
    if let groupUrl = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: appGroupId
    ) {
      let dir = groupUrl.appendingPathComponent("ZhuoInput", isDirectory: true)
      try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      return dir
    }
    let appSupport = FileManager.default.urls(
      for: .applicationSupportDirectory,
      in: .userDomainMask
    ).first ?? FileManager.default.temporaryDirectory
    let dir = appSupport.appendingPathComponent("ZhuoInput", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }()

  private static let cachedSystemDictURL: URL = cachedUserDir.appendingPathComponent("system.zdict")
  private static let cachedSeedDictURL: URL = cachedUserDir.appendingPathComponent("seed.zdict")
  private static let cachedHandwritingModelURL: URL = cachedUserDir.appendingPathComponent("handwriting.zhand")

  static func sharedUserDir() -> URL {
    cachedUserDir
  }

  static func sharedSystemDictURL() -> URL {
    cachedSystemDictURL
  }

  static func sharedSeedDictURL() -> URL {
    cachedSeedDictURL
  }

  static func sharedHandwritingModelURL() -> URL {
    cachedHandwritingModelURL
  }

  static func isValidDict(at url: URL) -> Bool {
    guard FileManager.default.fileExists(atPath: url.path),
          let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
          let size = attrs[.size] as? NSNumber,
          size.intValue >= 64,
          let handle = try? FileHandle(forReadingFrom: url) else {
      return false
    }
    defer { try? handle.close() }
    let header = handle.readData(ofLength: 8)
    return String(data: header, encoding: .ascii) == "ZHDICT01"
  }

  static func isValidHandwritingModel(at url: URL) -> Bool {
    guard FileManager.default.fileExists(atPath: url.path),
          let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
          let size = attrs[.size] as? NSNumber,
          size.intValue >= 64,
          let handle = try? FileHandle(forReadingFrom: url) else {
      return false
    }
    defer { try? handle.close() }
    let header = handle.readData(ofLength: 8)
    return header == Data("ZHAND01\0".utf8)
  }

  static func bundleAssetHandwritingURL() -> URL? {
    cacheLock.lock()
    if let cached = cachedBundleHandwritingURL {
      cacheLock.unlock()
      return cached
    }
    cacheLock.unlock()

    let candidates: [URL?] = [
      Bundle.main.url(
        forResource: "handwriting",
        withExtension: "zhand",
        subdirectory: "Frameworks/App.framework/flutter_assets/assets/dict"
      ),
      Bundle.main.url(
        forResource: "handwriting",
        withExtension: "zhand",
        subdirectory: "flutter_assets/assets/dict"
      ),
      Bundle.main.url(forResource: "handwriting", withExtension: "zhand"),
    ]
    for item in candidates {
      if let url = item, isValidHandwritingModel(at: url) {
        cacheLock.lock()
        cachedBundleHandwritingURL = url
        cacheLock.unlock()
        return url
      }
    }
    return nil
  }

  static func containingAppHandwritingURL() -> URL? {
    cacheLock.lock()
    if let cached = cachedContainingHandwritingURL {
      cacheLock.unlock()
      return cached
    }
    cacheLock.unlock()

    let bundleURL = Bundle.main.bundleURL
    guard bundleURL.pathExtension == "appex" else {
      return bundleAssetHandwritingURL()
    }
    let appURL = bundleURL.deletingLastPathComponent().deletingLastPathComponent()
    let candidates: [URL] = [
      appURL.appendingPathComponent(
        "Frameworks/App.framework/flutter_assets/assets/dict/handwriting.zhand"
      ),
      appURL.appendingPathComponent("flutter_assets/assets/dict/handwriting.zhand"),
      appURL.appendingPathComponent("handwriting.zhand"),
    ]
    for url in candidates where isValidHandwritingModel(at: url) {
      cacheLock.lock()
      cachedContainingHandwritingURL = url
      cacheLock.unlock()
      return url
    }
    return nil
  }

  static func bundleAssetDictURL(named name: String) -> URL? {
    cacheLock.lock()
    if let cached = cachedBundleDicts[name] {
      cacheLock.unlock()
      return cached
    }
    cacheLock.unlock()

    let candidates: [URL?] = [
      Bundle.main.url(
        forResource: name,
        withExtension: "zdict",
        subdirectory: "Frameworks/App.framework/flutter_assets/assets/dict"
      ),
      Bundle.main.url(
        forResource: name,
        withExtension: "zdict",
        subdirectory: "flutter_assets/assets/dict"
      ),
      Bundle.main.url(forResource: name, withExtension: "zdict"),
    ]
    for item in candidates {
      if let url = item, isValidDict(at: url) {
        cacheLock.lock()
        cachedBundleDicts[name] = url
        cacheLock.unlock()
        return url
      }
    }
    return nil
  }

  /// Resolves a `.zdict` packaged inside the containing `.app` bundle when called from an
  /// `.appex` extension (e.g. `Runner.app/PlugIns/ZhuoKeyboardExtension.appex` -> `Runner.app`).
  static func containingAppDictURL(named name: String) -> URL? {
    cacheLock.lock()
    if let cached = cachedContainingDicts[name] {
      cacheLock.unlock()
      return cached
    }
    cacheLock.unlock()

    let bundleURL = Bundle.main.bundleURL
    guard bundleURL.pathExtension == "appex" else {
      return bundleAssetDictURL(named: name)
    }
    let appURL = bundleURL.deletingLastPathComponent().deletingLastPathComponent()
    let candidates: [URL] = [
      appURL.appendingPathComponent(
        "Frameworks/App.framework/flutter_assets/assets/dict/\(name).zdict"
      ),
      appURL.appendingPathComponent("flutter_assets/assets/dict/\(name).zdict"),
      appURL.appendingPathComponent("\(name).zdict"),
    ]
    for url in candidates where isValidDict(at: url) {
      cacheLock.lock()
      cachedContainingDicts[name] = url
      cacheLock.unlock()
      return url
    }
    return nil
  }

  static func postConfigChangedNotification() {
    let center = CFNotificationCenterGetDarwinNotifyCenter()
    CFNotificationCenterPostNotification(
      center,
      CFNotificationName(configNotificationName as CFString),
      nil,
      nil,
      true
    )
  }
}
