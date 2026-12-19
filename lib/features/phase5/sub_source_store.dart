part of 'sub_aggregator.dart';

/// Atomic local store for multi-subscription sources.
class SubAggregatorStore {
  final String storageDir;

  const SubAggregatorStore(this.storageDir);

  File get _file => File(p.join(storageDir, 'sub_aggregator_sources.json'));

  List<AggregatedSubSource> loadSync() {
    if (!_file.existsSync()) return const [];
    return _decode(ResourceVault.openWindows(_file.readAsStringSync()));
  }

  List<AggregatedSubSource> _decode(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) throw const FormatException();
      return decoded
          .whereType<Map<dynamic, dynamic>>()
          .map((m) => AggregatedSubSource.fromJson(m.cast<String, dynamic>()))
          .where((s) => s.id.isNotEmpty && s.name.isNotEmpty)
          .toList();
    } catch (_) {
      throw const FormatException('订阅源文件损坏。');
    }
  }

  Future<List<AggregatedSubSource>> load() async {
    if (!await _file.exists()) return [];
    final raw = await _file.readAsString();
    if (!raw.trimLeft().startsWith('[')) {
      return _decode(await ResourceVault.open(raw));
    }
    final list = _decode(raw);
    await save(list);
    return list;
  }

  Future<void> save(List<AggregatedSubSource> sources) async {
    await Directory(storageDir).create(recursive: true);
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(
      await ResourceVault.seal(jsonEncode(sources)),
      flush: true,
    );
    await tmp.rename(_file.path);
  }
}
