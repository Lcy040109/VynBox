import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bett_box/apple/library.dart';
import 'package:bett_box/cores/yaml_serializer.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/features/phase5/proxy_import.dart';
import 'package:bett_box/features/phase5/static_isp_store.dart';
import 'package:bett_box/models/models.dart';
import 'package:yaml/yaml.dart';

import 'interface.dart';

/// Local profile adapter. Only the user-confirmed VPN action starts a tunnel.
class AppleClashHandler extends ClashHandlerInterface {
  static const _error = '无法加载节点，请使用支持的独立节点或静态代理链。';
  static const _maxBytes = 8 * 1024 * 1024;
  AppleLibrary _library = const AppleLibrary();
  bool _ready = false;
  static const _running = '请先断开 VPN，再更换节点或配置。';
  bool tunnelActive = false;
  int _revision = 0;

  @override
  Future<bool> preload() async => true;
  @override
  Future<bool> init(InitParams params) async => _ready = true;
  @override
  Future<bool> get isInit async => _ready;
  @override
  Future<bool> setState(CoreState state) async => _ready;
  @override
  Future<bool> shutdown() async => destroy();
  @override
  Future<bool> destroy() async {
    _revision++;
    _library = const AppleLibrary();
    _ready = false;
    return true;
  }

  @override
  Future<void> reStart() async {
    await destroy();
    _ready = true;
  }

  @override
  Future<bool> startListener() async => false;
  @override
  Future<bool> stopListener() async => false;

  /// No desktop IPC or Android service. Unsupported queries have no live data.
  @override
  Object? sendMessage(String message) =>
      throw const CoreDisconnectedException();

  @override
  Future<T> invoke<T>({
    required ActionMethod method,
    dynamic data,
    Duration? timeout,
    FutureOr<T> Function()? onTimeout,
    T? defaultValue,
  }) async {
    const unavailable = 'iOS 网络扩展暂不支持此操作。';
    if (T == bool) return false as T;
    if (T == Result<dynamic>) return Result<dynamic>.error(unavailable) as T;
    if (T == String) {
      switch (method) {
        case ActionMethod.getExternalProviders:
        case ActionMethod.getExternalProvider:
        case ActionMethod.getConnections:
        case ActionMethod.getConnectionsSummary:
        case ActionMethod.getTrafficSnapshot:
        case ActionMethod.getTraffic:
        case ActionMethod.getRequests:
        case ActionMethod.getLogs:
        case ActionMethod.getCountryCode:
        case ActionMethod.getMemory:
        case ActionMethod.getCoreStatus:
        case ActionMethod.getInterfaces:
          return '' as T;
        case ActionMethod.updateGeoData:
        case ActionMethod.updateExternalProvider:
        case ActionMethod.sideLoadExternalProvider:
          return unavailable as T;
        case ActionMethod.asyncTestDelay:
          if (onTimeout != null) return onTimeout();
        default:
          break;
      }
    }
    throw UnsupportedError(unavailable);
  }

  @override
  Future<String> getMode() async => 'global';

  @override
  Future<String> updateConfig(UpdateParams updateParams) async =>
      'iOS 仅支持所选节点的全局代理。';

  static Map<String, dynamic> _decode(String source) {
    if (source.length > _maxBytes) throw const FormatException(_error);
    final trimmed = source.trimLeft();
    final raw = trimmed.startsWith('{')
        ? jsonDecode(trimmed)
        : YamlSafeSerializer.toPlainObject(
            loadYaml(YamlSafeSerializer.normalizeYamlSource(trimmed)),
          );
    if (raw is! Map || raw['proxies'] is! List) {
      throw const FormatException(_error);
    }
    if (raw is Map<String, dynamic>) return raw;
    return jsonDecode(jsonEncode(raw)) as Map<String, dynamic>;
  }

  static Future<Map<String, dynamic>> _read(String path) async {
    final file = File(path);
    if (await file.length() > _maxBytes) throw const FormatException(_error);
    return _decode(await file.readAsString());
  }

  static AppleLibrary _nodes(Map<String, dynamic> data, SetupParams? params) {
    final nodes = <String, StaticIspEntry>{};
    final links = <String, String>{};
    void add(Map<dynamic, dynamic> raw, String? front) {
      final proxy = Map<String, dynamic>.from(raw);
      final name = proxy['name'] as String;
      final via = proxy.remove('dialer-proxy') as String?;
      if (['GLOBAL', 'DIRECT', 'REJECT'].contains(name) ||
          name.trim().isEmpty ||
          nodes.containsKey(name) ||
          nodes.length >= 1000) {
        throw const FormatException(_error);
      }
      if (front != null && front.isNotEmpty && via != null && front != via) {
        throw const FormatException(_error);
      }
      final entry = ProxyImport.fromMap(proxy);
      if (!AppleLibrary.supported.contains(entry.protocol)) {
        throw const FormatException(_error);
      }
      nodes[name] = entry.copyWith(name: name);
      final hop = via ?? front;
      if (hop != null && hop.isNotEmpty) links[name] = hop;
    }

    for (final proxy in data['proxies'] as List) {
      add(proxy as Map, null);
    }
    for (final patch in params?.patch?['nodes'] as List? ?? const []) {
      final item = patch as Map;
      add(item['proxy'] as Map, item['dialer'] as String?);
    }
    for (final link in links.entries) {
      final front = nodes[link.value];
      if (front == null) throw const FormatException(_error);
      nodes[link.key] = nodes[link.key]!.copyWith(boundFrontNode: front.id);
    }
    final selected = params?.selectedMap['GLOBAL'];
    for (final name in links.keys) {
      String? hop = name;
      final seen = <String>{};
      while (hop != null) {
        if (!seen.add(hop) || seen.length > 8) {
          throw const FormatException(_error);
        }
        hop = links[hop];
      }
    }
    if (selected != null && !nodes.containsKey(selected)) {
      throw const FormatException(_error);
    }
    final library = AppleLibrary(
      entries: nodes.values.toList(),
      selected: selected == null
          ? nodes.values.firstOrNull?.id
          : nodes[selected]?.id,
    );
    library.validate();
    return library;
  }

  static Future<AppleLibrary> _load(SetupParams params) async {
    if (params.ageSecretKey.isNotEmpty || params.scriptedConfig.isNotEmpty) {
      throw const FormatException(_error);
    }
    return _nodes(
      params.profilePath.isEmpty
          ? {'proxies': []}
          : await _read(params.profilePath),
      params,
    );
  }

  @override
  Future<SetupResult> setupConfig(SetupParams setupParams) async {
    if (tunnelActive) return const SetupResult(message: _running);
    final revision = ++_revision;
    _library = const AppleLibrary();
    try {
      final next = await _load(setupParams);
      if (tunnelActive) return const SetupResult(message: _running);
      if (revision != _revision) return const SetupResult(message: '配置已变更');
      _library = next;
      return SetupResult(global: _selected?.name ?? '');
    } catch (_) {
      return const SetupResult(message: _error);
    }
  }

  StaticIspEntry? get _selected =>
      _library.entries.where((e) => e.id == _library.selected).firstOrNull;

  String connectionConfig() => _library.connectionConfig();

  @override
  Future<String> getProxies() async {
    final entries = _library.entries;
    return jsonEncode({
      'names': [for (final e in entries) e.name],
      'types': [for (final e in entries) e.protocol],
      'groups': [
        if (entries.isNotEmpty)
          {
            'name': 'GLOBAL',
            'type': 'Selector',
            'now': _selected?.name,
            'all': List.generate(entries.length, (i) => i),
          },
      ],
    });
  }

  @override
  FutureOr<String> changeProxy(ChangeProxyParams changeProxyParams) {
    if (tunnelActive) return _running;
    if (changeProxyParams.groupName != 'GLOBAL') {
      return _error;
    }
    final node = _library.entries
        .where((e) => e.name == changeProxyParams.proxyName)
        .firstOrNull;
    if (node == null) return _error;
    _library = _library.select(node.id);
    return '';
  }

  @override
  Future<Result<dynamic>> getProxyConfig(
    SetupParams setupParams,
    String name,
  ) async {
    try {
      final library = await _load(setupParams);
      final entry = library.entries.firstWhere((e) => e.name == name);
      if (entry.boundFrontNode != null) return Result.error('无法单独导出带前置依赖的节点。');
      return Result.success(
        jsonEncode({'yaml': jsonEncode(entry.toClashProxyMap())}),
      );
    } catch (_) {
      return Result.error(_error);
    }
  }

  @override
  Future<Result<dynamic>> getRuntimeConfig(SetupParams setupParams) async =>
      Result.error('iOS 网络扩展未提供运行配置读取。');

  @override
  Future<Result<dynamic>> getConfig(
    String path, {
    String? ageSecretKey,
    List<String> disabledGroups = const [],
    bool snippet = false,
    bool count = false,
    String providersPath = '',
  }) async {
    if (ageSecretKey?.isNotEmpty == true || snippet || count) {
      return Result.error(_error);
    }
    try {
      return Result.success(await _read(path));
    } catch (_) {
      return Result.error(_error);
    }
  }

  @override
  Future<String> validateConfig(
    String data, {
    String? ageSecretKey,
    SetupParams? setup,
  }) async {
    if (ageSecretKey?.isNotEmpty == true) return _error;
    try {
      if (data.isEmpty && setup != null) {
        await _load(setup);
      } else {
        _nodes(_decode(data), setup);
      }
      return '';
    } catch (_) {
      return _error;
    }
  }

  @override
  Future<String> importProfile(String params) async {
    File? staged;
    try {
      final request = jsonDecode(params) as Map;
      if (request['age-secret-key'] != '') return _error;
      final data = await _read(request['source'] as String);
      _nodes(data, null);
      final path = request['output'] as String;
      staged = File('$path.apple-${DateTime.now().microsecondsSinceEpoch}');
      await staged.writeAsString(jsonEncode(data), flush: true);
      await staged.rename(path);
      staged = null;
      return '';
    } catch (_) {
      return _error;
    } finally {
      if (staged != null && await staged.exists()) await staged.delete();
    }
  }
}
