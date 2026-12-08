import Flutter
import UIKit
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, UIDocumentPickerDelegate {
  private static let channelName = "com.youdroid.inputmethod.zhuo/ime_host"
  private static let extensionBundleId = "com.youdroid.inputmethod.zhuo.keyboard"

  private var pendingImportResult: FlutterResult?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    _ = zhuoKeepFfiSymbolsAlive()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ZhuoImeHost") else {
      return
    }
    let channel = FlutterMethodChannel(
      name: Self.channelName,
      binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handleMethodCall(call, result: result)
    }
  }

  private func handleMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "getSharedPaths":
      result(buildSharedPaths())
    case "ensureSystemDictExtracted":
      copySystemDictToSharedGroupAsync(result: result)
    case "getImeStatus":
      result(queryImeStatus())
    case "openImeSettings":
      if let url = URL(string: UIApplication.openSettingsURLString) {
        UIApplication.shared.open(url, options: [:]) { ok in
          result(ok)
        }
      } else {
        result(false)
      }
    case "showImePicker":
      result(false)
    case "notifyConfigUpdated":
      ZhuoSharedPaths.postConfigChangedNotification()
      result(nil)
    case "pickImportFile":
      presentImportPicker(result: result)
    case "exportTextFile":
      let args = call.arguments as? [String: Any]
      let fileName = (args?["fileName"] as? String) ?? "zhuo_user_lexicon.tsv"
      let content = (args?["content"] as? String) ?? ""
      presentExportSheet(fileName: fileName, content: content, result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func buildSharedPaths() -> [String: Any] {
    let userDir = ZhuoSharedPaths.sharedUserDir()
    let bundleSys = ZhuoSharedPaths.bundleAssetDictURL(named: "system")
    let bundleSeed = ZhuoSharedPaths.bundleAssetDictURL(named: "seed")
    let groupSys = ZhuoSharedPaths.sharedSystemDictURL()
    let groupValid = ZhuoSharedPaths.isValidDict(at: groupSys)
    let groupHw = ZhuoSharedPaths.sharedHandwritingModelURL()
    let bundleHw = ZhuoSharedPaths.bundleAssetHandwritingURL()
    let groupHwValid = ZhuoSharedPaths.isValidHandwritingModel(at: groupHw)
    if !groupHwValid, let srcHw = bundleHw {
      DispatchQueue.global(qos: .utility).async {
        let tmpHw = groupHw.appendingPathExtension("tmp")
        try? FileManager.default.removeItem(at: tmpHw)
        do {
          try FileManager.default.copyItem(at: srcHw, to: tmpHw)
          _ = try? FileManager.default.replaceItemAt(groupHw, withItemAt: tmpHw)
        } catch {
          try? FileManager.default.removeItem(at: tmpHw)
        }
      }
    }
    let hwPath = groupHwValid ? groupHw.path : (bundleHw?.path ?? "")
    let hasGroupContainer = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: ZhuoSharedPaths.appGroupId
    ) != nil

    return [
      "userDirPath": userDir.path,
      "systemDictPath": groupValid ? groupSys.path : (bundleSys?.path ?? ""),
      "seedDictPath": bundleSeed?.path ?? "",
      "needsExtract": hasGroupContainer && !groupValid && (bundleSys != nil),
      "handwritingModelPath": hwPath,
    ]
  }

  private func copySystemDictToSharedGroupAsync(result: @escaping FlutterResult) {
    let target = ZhuoSharedPaths.sharedSystemDictURL()
    if ZhuoSharedPaths.isValidDict(at: target) {
      result(target.path)
      return
    }
    guard let src = ZhuoSharedPaths.bundleAssetDictURL(named: "system") else {
      result(nil)
      return
    }
    DispatchQueue.global(qos: .utility).async {
      let tmp = target.appendingPathExtension("tmp")
      try? FileManager.default.removeItem(at: tmp)
      var finalPath: String?
      do {
        try FileManager.default.copyItem(at: src, to: tmp)
        _ = try? FileManager.default.replaceItemAt(target, withItemAt: tmp)
        if ZhuoSharedPaths.isValidDict(at: target) {
          finalPath = target.path
        }
      } catch {
        try? FileManager.default.removeItem(at: tmp)
      }
      DispatchQueue.main.async {
        result(finalPath)
      }
    }
  }

  private func queryImeStatus() -> [String: Any] {
    let appleKeyboards = (UserDefaults.standard.array(forKey: "AppleKeyboards") as? [String]) ?? []
    let enabled = appleKeyboards.contains { $0.contains(Self.extensionBundleId) }
      || UITextInputMode.activeInputModes.contains { mode in
        let desc = String(describing: mode)
        return desc.contains(Self.extensionBundleId)
      }
    let summary = enabled
      ? "卓输入法系统键盘已开启，可在任意应用中通过地球图标切换使用"
      : "请前往「设置 → 通用 → 键盘 → 添加新键盘」启用「卓输入法」"
    return [
      "platformName": "ios",
      "isEnabledInSystem": enabled,
      "isSelectedAsDefault": enabled,
      "supportsDirectImePicker": false,
      "statusSummary": summary,
    ]
  }

  private func activePresenter() -> UIViewController? {
    for scene in UIApplication.shared.connectedScenes {
      if let windowScene = scene as? UIWindowScene,
         let root = windowScene.windows.first(where: { $0.isKeyWindow })?.rootViewController {
        var top = root
        while let presented = top.presentedViewController {
          top = presented
        }
        return top
      }
    }
    return nil
  }

  private func presentImportPicker(result: @escaping FlutterResult) {
    guard let presenter = activePresenter() else {
      result(nil)
      return
    }
    pendingImportResult = result
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data, .plainText])
    picker.delegate = self
    picker.allowsMultipleSelection = false
    presenter.present(picker, animated: true)
  }

  private func presentExportSheet(fileName: String, content: String, result: @escaping FlutterResult) {
    guard let presenter = activePresenter() else {
      result(false)
      return
    }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
    do {
      try content.write(to: url, atomically: true, encoding: .utf8)
      let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
      activity.popoverPresentationController?.sourceView = presenter.view
      presenter.present(activity, animated: true)
      result(true)
    } catch {
      result(false)
    }
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    let res = pendingImportResult
    pendingImportResult = nil
    guard let url = urls.first else {
      res?(nil)
      return
    }
    let accessed = url.startAccessingSecurityScopedResource()
    defer {
      if accessed {
        url.stopAccessingSecurityScopedResource()
      }
    }
    let target = FileManager.default.temporaryDirectory
      .appendingPathComponent("import_\(Int(Date().timeIntervalSince1970))_\(url.lastPathComponent)")
    try? FileManager.default.removeItem(at: target)
    do {
      try FileManager.default.copyItem(at: url, to: target)
      res?(target.path)
    } catch {
      res?(nil)
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    let res = pendingImportResult
    pendingImportResult = nil
    res?(nil)
  }
}
