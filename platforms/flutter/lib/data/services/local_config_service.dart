import 'dart:convert';
import 'dart:io';

import '../../domain/models/ime_models.dart';
import '../../domain/models/mobile_config.dart';

/// Persists `config.json` and `custom_phrases.tsv` inside the shared user directory.
class LocalConfigService {
  static const String _defaultPhrasesTsv =
      '# code\ttext\trank\nyx\tyoudroid@example.com\t1\ndz\t北京市海淀区\t1\nzime\tZhuoInput 卓输入法\t1\n';

  Future<ZhuoMobileConfig> loadConfig(String userDirPath) async {
    final file = File('$userDirPath/config.json');
    if (await file.exists()) {
      try {
        final raw = await file.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          return ZhuoMobileConfig.fromJson(decoded);
        }
      } catch (_) {}
    }
    const defaults = ZhuoMobileConfig();
    await saveConfig(userDirPath, defaults);
    return defaults;
  }

  Future<void> saveConfig(String userDirPath, ZhuoMobileConfig config) async {
    final dir = Directory(userDirPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final tmp = File('$userDirPath/config.json.tmp');
    final target = File('$userDirPath/config.json');
    await tmp.writeAsString(config.toJsonString(), flush: true);
    await tmp.rename(target.path);
  }

  Future<List<CustomPhraseEntry>> loadCustomPhrases(String userDirPath) async {
    final file = File('$userDirPath/custom_phrases.tsv');
    if (!await file.exists()) {
      final dir = Directory(userDirPath);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      await file.writeAsString(_defaultPhrasesTsv, flush: true);
    }
    try {
      final content = await file.readAsString();
      return parsePhrasesTsv(content);
    } catch (_) {
      return parsePhrasesTsv(_defaultPhrasesTsv);
    }
  }

  Future<void> saveCustomPhrases(
    String userDirPath,
    List<CustomPhraseEntry> phrases,
  ) async {
    final dir = Directory(userDirPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final tsv = serializePhrasesTsv(phrases);
    final tmp = File('$userDirPath/custom_phrases.tsv.tmp');
    final target = File('$userDirPath/custom_phrases.tsv');
    await tmp.writeAsString(tsv, flush: true);
    await tmp.rename(target.path);
  }

  List<CustomPhraseEntry> parsePhrasesTsv(String content) {
    final out = <CustomPhraseEntry>[];
    for (final rawLine in const LineSplitter().convert(content)) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final cols = line.split('\t');
      if (cols.length < 2) continue;
      final code = cols[0].trim().toLowerCase();
      final text = cols[1].trim();
      final rank = cols.length >= 3 ? (int.tryParse(cols[2].trim()) ?? 1) : 1;
      if (code.isNotEmpty && text.isNotEmpty) {
        out.add(CustomPhraseEntry(code: code, text: text, rank: rank));
      }
    }
    return out;
  }

  String serializePhrasesTsv(List<CustomPhraseEntry> phrases) {
    final lines = <String>[
      '# ZhuoInput Custom Phrases (code<TAB>text<TAB>rank)',
    ];
    for (final item in phrases) {
      final cleanCode = item.code.trim().toLowerCase();
      final cleanText = item.text.trim();
      if (cleanCode.isNotEmpty && cleanText.isNotEmpty) {
        lines.add('$cleanCode\t$cleanText\t${item.rank}');
      }
    }
    return '${lines.join('\n')}\n';
  }
}
