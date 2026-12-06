import 'dart:io';

import 'package:flutter/services.dart';

import '../../domain/models/ime_models.dart';

/// Bridges Flutter to Android (`InputMethodService`) and iOS (`UIInputViewController`) hosts.
class PlatformImeService {
  static const MethodChannel _channel = MethodChannel(
    'com.youdroid.inputmethod.zhuo/ime_host',
  );

  Future<SharedDictPaths> getSharedPaths() async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'getSharedPaths',
      );
      if (res != null) {
        return SharedDictPaths(
          userDirPath:
              (res['userDirPath'] as String?) ?? Directory.systemTemp.path,
          systemDictPath: (res['systemDictPath'] as String?) ?? '',
          seedDictPath: (res['seedDictPath'] as String?) ?? '',
          needsExtract: (res['needsExtract'] as bool?) ?? false,
          handwritingModelPath: (res['handwritingModelPath'] as String?) ?? '',
        );
      }
    } on MissingPluginException {
      // Desktop/unit-test fallback handled below.
    } catch (_) {}

    final tempDir = Directory('${Directory.systemTemp.path}/zhuo_flutter_test');
    if (!await tempDir.exists()) {
      await tempDir.create(recursive: true);
    }
    return SharedDictPaths(
      userDirPath: tempDir.path,
      systemDictPath: '${Directory.current.path}/assets/dict/system.zdict',
      seedDictPath: '${Directory.current.path}/assets/dict/seed.zdict',
      needsExtract: false,
      handwritingModelPath:
          '${Directory.current.path}/assets/dict/handwriting.zhand',
    );
  }

  Future<String?> ensureSystemDictExtracted() async {
    try {
      return await _channel.invokeMethod<String>('ensureSystemDictExtracted');
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<ImeSystemStatus> getImeStatus() async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'getImeStatus',
      );
      if (res != null) {
        return ImeSystemStatus(
          platformName:
              (res['platformName'] as String?) ?? Platform.operatingSystem,
          isEnabledInSystem: (res['isEnabledInSystem'] as bool?) ?? false,
          isSelectedAsDefault: (res['isSelectedAsDefault'] as bool?) ?? false,
          supportsDirectImePicker:
              (res['supportsDirectImePicker'] as bool?) ?? false,
          statusSummary: (res['statusSummary'] as String?) ?? '',
        );
      }
    } on MissingPluginException {
      // Fallback for widget/unit tests.
    } catch (_) {}
    return ImeSystemStatus(
      platformName: Platform.operatingSystem,
      isEnabledInSystem: false,
      isSelectedAsDefault: false,
      supportsDirectImePicker: false,
      statusSummary: '请前往系统键盘设置添加「卓输入法」后即可在任意应用中使用',
    );
  }

  Future<bool> openImeSettings() async {
    try {
      return (await _channel.invokeMethod<bool>('openImeSettings')) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> showImePicker() async {
    try {
      return (await _channel.invokeMethod<bool>('showImePicker')) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> notifyConfigUpdated() async {
    try {
      await _channel.invokeMethod<void>('notifyConfigUpdated');
    } catch (_) {}
  }

  Future<String?> pickImportFile() async {
    try {
      return await _channel.invokeMethod<String>('pickImportFile');
    } catch (_) {
      return null;
    }
  }

  Future<bool> exportTextFile({
    required String fileName,
    required String content,
  }) async {
    try {
      final ok = await _channel.invokeMethod<bool>(
        'exportTextFile',
        <String, dynamic>{'fileName': fileName, 'content': content},
      );
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }
}
