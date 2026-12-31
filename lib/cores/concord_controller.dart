import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bett_box/models/models.dart';

import 'smart_profile_validator.dart';

/// Parsed result of running `concord -t -c <file>`.
class ConcordPreflightReport {
  final bool valid;
  final String? error;
  final List<ConcordPreflightEntry> warnings;
  final List<ConcordPreflightEntry> infos;

  const ConcordPreflightReport({
    required this.valid,
    this.error,
    this.warnings = const [],
    this.infos = const [],
  });

  /// Parses JSON stdout from `concord -t -c <file>`.
  /// Returns null when [raw] does not contain a recognizable JSON object.
  static ConcordPreflightReport? tryParse(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    for (final line in trimmed.split('\n').reversed) {
      final candidate = line.trim();
      if (!candidate.startsWith('{') || !candidate.endsWith('}')) continue;
      try {
        final decoded = jsonDecode(candidate);
        if (decoded is! Map) continue;
        final err = decoded['error']?.toString().trim();
        if (err != null && err.isNotEmpty) {
          return ConcordPreflightReport(valid: false, error: err);
        }
        final warnings = <ConcordPreflightEntry>[];
        final infos = <ConcordPreflightEntry>[];
        final rawList = decoded['warnings'];
        if (rawList is List) {
          for (final item in rawList) {
            if (item is! Map) continue;
            final entry = ConcordPreflightEntry(
              level: item['level']?.toString() ?? 'info',
              code: item['code']?.toString() ?? '',
              path: item['path']?.toString() ?? '',
              message: item['message']?.toString() ?? '',
            );
            if (entry.level == 'warning' || entry.level == 'error') {
              warnings.add(entry);
            } else {
              infos.add(entry);
            }
          }
        }
        return ConcordPreflightReport(
          valid: true,
          warnings: List.unmodifiable(warnings),
          infos: List.unmodifiable(infos),
        );
      } catch (_) {
        continue;
      }
    }
    return null;
  }
}

class ConcordPreflightEntry {
  final String level;
  final String code;
  final String path;
  final String message;

  const ConcordPreflightEntry({
    required this.level,
    required this.code,
    required this.path,
    required this.message,
  });

  String format() {
    final prefix = code.isNotEmpty ? '[$code]' : '[$level]';
    final loc = path.isNotEmpty ? ' $path:' : '';
    return '$prefix$loc $message'.trim();
  }
}

/// Real HTTP client for Concord's Clash REST API (`external-controller`).
///
/// Strictly restricts connections to loopback IP addresses when used for
/// VynBox's managed local controller, disables HTTP redirects and system proxy
/// inheritance, and never fabricates responses on error.
class ConcordControllerClient {
  final String host;
  final int port;
  final String secret;
  final Duration timeout;
  final bool requireLoopback;

  ConcordControllerClient({
    required this.host,
    required this.port,
    required this.secret,
    this.timeout = const Duration(seconds: 5),
    this.requireLoopback = true,
  }) {
    if (port < 1 || port > 65535) {
      throw ArgumentError.value(port, 'port', 'Port must be in 1..65535');
    }
    if (requireLoopback && !_isLoopbackHost(host)) {
      throw ArgumentError.value(
        host,
        'host',
        'Managed Concord controller must bind to a loopback address',
      );
    }
  }

  static bool _isLoopbackHost(String raw) {
    final h = raw.trim().toLowerCase();
    if (h == 'localhost' || h == '127.0.0.1' || h == '::1') return true;
    final addr = InternetAddress.tryParse(h);
    return addr != null && addr.isLoopback;
  }

  factory ConcordControllerClient.fromAddress(
    String address, {
    required String secret,
    Duration timeout = const Duration(seconds: 5),
    bool requireLoopback = true,
  }) {
    final trimmed = address.trim();
    final colon = trimmed.lastIndexOf(':');
    if (colon <= 0 || colon >= trimmed.length - 1) {
      throw FormatException('Invalid controller address: $address');
    }
    var host = trimmed.substring(0, colon);
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    final port = int.tryParse(trimmed.substring(colon + 1));
    if (port == null || port < 1 || port > 65535) {
      throw FormatException('Invalid controller port: $address');
    }
    return ConcordControllerClient(
      host: host,
      port: port,
      secret: secret,
      timeout: timeout,
      requireLoopback: requireLoopback,
    );
  }

  Uri _uri(List<String> segments, [Map<String, String>? query]) {
    return Uri(
      scheme: 'http',
      host: host,
      port: port,
      pathSegments: segments,
      queryParameters: query?.isEmpty == true ? null : query,
    );
  }

  HttpClient _newClient() {
    final client = HttpClient()..connectionTimeout = timeout;
    client.findProxy = (_) => 'DIRECT';
    return client;
  }

  void _applyAuth(HttpClientRequest req) {
    if (secret.isNotEmpty) {
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $secret');
    }
    req.followRedirects = false;
  }

  Future<({int status, String body})> _request(
    String method,
    List<String> segments, {
    Map<String, String>? query,
    Object? jsonBody,
  }) async {
    final client = _newClient();
    try {
      final req = await client.openUrl(method, _uri(segments, query)).timeout(timeout);
      _applyAuth(req);
      if (jsonBody != null) {
        final bytes = utf8.encode(jsonEncode(jsonBody));
        req.headers.contentType = ContentType.json;
        req.contentLength = bytes.length;
        req.add(bytes);
      }
      final res = await req.close().timeout(timeout);
      final body = await res
          .transform(const Utf8Decoder(allowMalformed: true))
          .join()
          .timeout(timeout);
      return (status: res.statusCode, body: body);
    } finally {
      client.close(force: true);
    }
  }

  /// Reads Concord core version from `GET /version`.
  Future<Map<String, Object?>> getVersion() async {
    final res = await _request('GET', const ['version']);
    if (res.status != 200) {
      throw HttpException('Concord /version returned HTTP ${res.status}');
    }
    return (jsonDecode(res.body) as Map).cast<String, Object?>();
  }

  /// Reads active runtime configuration from `GET /configs`.
  Future<Map<String, Object?>> getConfigs() async {
    final res = await _request('GET', const ['configs']);
    if (res.status != 200) {
      throw HttpException('Concord /configs returned HTTP ${res.status}');
    }
    return (jsonDecode(res.body) as Map).cast<String, Object?>();
  }

  /// Applies runtime setting patches via `PATCH /configs`.
  Future<void> patchConfigs(Map<String, Object?> patch) async {
    final res = await _request('PATCH', const ['configs'], jsonBody: patch);
    if (res.status != 204 && res.status != 200) {
      throw HttpException('Concord PATCH /configs returned HTTP ${res.status}: ${res.body}');
    }
  }

  /// Lists all nodes and proxy groups from `GET /proxies`.
  Future<Map<String, Map<String, Object?>>> getProxies() async {
    final res = await _request('GET', const ['proxies']);
    if (res.status != 200) {
      throw HttpException('Concord /proxies returned HTTP ${res.status}');
    }
    final decoded = jsonDecode(res.body);
    if (decoded is! Map || decoded['proxies'] is! Map) {
      throw const FormatException('Invalid Concord /proxies response');
    }
    final raw = decoded['proxies'] as Map;
    return {
      for (final entry in raw.entries)
        if (entry.value is Map)
          entry.key.toString(): (entry.value as Map).cast<String, Object?>(),
    };
  }

  /// Switches the active member of [groupName] via `PUT /proxies/:group`.
  Future<void> selectProxy(String groupName, String proxyName) async {
    final res = await _request(
      'PUT',
      ['proxies', groupName],
      jsonBody: {'name': proxyName},
    );
    if (res.status != 204 && res.status != 200) {
      throw HttpException(
        'Concord PUT /proxies/$groupName returned HTTP ${res.status}: ${res.body}',
      );
    }
  }

  /// Clears a pinned selection on a Smart/selector group via `DELETE /proxies/:group`.
  Future<void> clearSelection(String groupName) async {
    final res = await _request('DELETE', ['proxies', groupName]);
    if (res.status != 204 && res.status != 200) {
      throw HttpException(
        'Concord DELETE /proxies/$groupName returned HTTP ${res.status}: ${res.body}',
      );
    }
  }

  /// Probes proxy latency via `GET /proxies/:name/delay`, automatically falling
  /// back to `GET /providers/proxies/:provider/:name/healthcheck` when a
  /// provider-supplied node returns HTTP 404 on Mihomo / Mihomo Smart.
  Future<int> testDelay(
    String proxyName, {
    String url = 'https://www.gstatic.com/generate_204',
    int timeoutMs = 5000,
  }) async {
    final res = await _request(
      'GET',
      ['proxies', proxyName, 'delay'],
      query: {'url': url, 'timeout': '$timeoutMs'},
    );
    if (res.status == 200) {
      final decoded = jsonDecode(res.body);
      if (decoded is Map && decoded['delay'] is num) {
        return (decoded['delay'] as num).toInt();
      }
      throw const FormatException('Invalid delay response from controller');
    }
    if (res.status == 404) {
      // Mihomo / Mihomo Smart registers proxy-provider nodes under
      // `/providers/proxies/:provider/:proxy/healthcheck`.
      final providers = await getProxyProviders();
      for (final entry in providers.entries) {
        final rawProxies = entry.value['proxies'];
        if (rawProxies is! List) continue;
        final hasMember = rawProxies.any(
          (item) => item is Map && item['name']?.toString() == proxyName,
        );
        if (!hasMember) continue;
        final pRes = await _request(
          'GET',
          ['providers', 'proxies', entry.key, proxyName, 'healthcheck'],
          query: {'url': url, 'timeout': '$timeoutMs'},
        );
        if (pRes.status == 200) {
          final decoded = jsonDecode(pRes.body);
          if (decoded is Map && decoded['delay'] is num) {
            return (decoded['delay'] as num).toInt();
          }
        }
        throw HttpException(
          'Provider delay check for $proxyName (${entry.key}) failed (HTTP ${pRes.status}): ${pRes.body}',
        );
      }
    }
    throw HttpException(
      'Delay check for $proxyName failed (HTTP ${res.status}): ${res.body}',
    );
  }

  /// Lists all proxy providers from `GET /providers/proxies`.
  Future<Map<String, Map<String, Object?>>> getProxyProviders() async {
    final res = await _request('GET', const ['providers', 'proxies']);
    if (res.status != 200) {
      throw HttpException('GET /providers/proxies returned HTTP ${res.status}');
    }
    final decoded = jsonDecode(res.body);
    if (decoded is! Map || decoded['providers'] is! Map) {
      return const {};
    }
    final raw = decoded['providers'] as Map;
    return {
      for (final entry in raw.entries)
        if (entry.value is Map)
          entry.key.toString(): (entry.value as Map).cast<String, Object?>(),
    };
  }

  /// Lists all rule providers from `GET /providers/rules`.
  Future<Map<String, Map<String, Object?>>> getRuleProviders() async {
    final res = await _request('GET', const ['providers', 'rules']);
    if (res.status != 200) {
      throw HttpException('GET /providers/rules returned HTTP ${res.status}');
    }
    final decoded = jsonDecode(res.body);
    if (decoded is! Map || decoded['providers'] is! Map) {
      return const {};
    }
    final raw = decoded['providers'] as Map;
    return {
      for (final entry in raw.entries)
        if (entry.value is Map)
          entry.key.toString(): (entry.value as Map).cast<String, Object?>(),
    };
  }

  /// Returns combined [ExternalProvider] list from live Clash REST endpoints.
  Future<List<ExternalProvider>> getExternalProviders() async {
    Map<String, Map<String, Object?>> pp = const {};
    Map<String, Map<String, Object?>> rp = const {};
    try {
      pp = await getProxyProviders();
    } catch (_) {}
    try {
      rp = await getRuleProviders();
    } catch (_) {}
    return SmartProfileValidator.providersFromClashRest(
      proxyProviders: pp,
      ruleProviders: rp,
    );
  }

  /// Refreshes one remote proxy provider via `PUT /providers/proxies/:name`.
  Future<void> updateProxyProvider(String name) async {
    final res = await _request('PUT', ['providers', 'proxies', name]);
    if (res.status != 204 && res.status != 200) {
      throw HttpException(
        'PUT /providers/proxies/$name returned HTTP ${res.status}: ${res.body}',
      );
    }
  }

  /// Refreshes one remote rule provider via `PUT /providers/rules/:name`.
  Future<void> updateRuleProvider(String name) async {
    final res = await _request('PUT', ['providers', 'rules', name]);
    if (res.status != 204 && res.status != 200) {
      throw HttpException(
        'PUT /providers/rules/$name returned HTTP ${res.status}: ${res.body}',
      );
    }
  }

  /// Lists active connections and aggregate totals from `GET /connections`.
  Future<Map<String, Object?>> getConnections() async {
    final res = await _request('GET', const ['connections']);
    if (res.status != 200) {
      throw HttpException('Concord /connections returned HTTP ${res.status}');
    }
    return (jsonDecode(res.body) as Map).cast<String, Object?>();
  }

  /// Closes one active connection via `DELETE /connections/:id`.
  Future<void> closeConnection(String id) async {
    final res = await _request('DELETE', ['connections', id]);
    if (res.status != 204 && res.status != 200) {
      throw HttpException('Concord DELETE /connections/$id returned HTTP ${res.status}');
    }
  }

  /// Closes all active connections via `DELETE /connections`.
  Future<void> closeAllConnections() async {
    final res = await _request('DELETE', const ['connections']);
    if (res.status != 204 && res.status != 200) {
      throw HttpException('Concord DELETE /connections returned HTTP ${res.status}');
    }
  }

  /// Reads one JSON sample from the streaming `GET /traffic` endpoint.
  Future<({int up, int down})> sampleTraffic() async {
    final client = _newClient();
    try {
      final req = await client.openUrl('GET', _uri(const ['traffic'])).timeout(timeout);
      _applyAuth(req);
      final res = await req.close().timeout(timeout);
      if (res.statusCode != 200) {
        throw HttpException('Concord /traffic returned HTTP ${res.statusCode}');
      }
      final line = await res
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .first
          .timeout(timeout);
      final decoded = jsonDecode(line) as Map;
      return (
        up: (decoded['up'] as num?)?.toInt() ?? 0,
        down: (decoded['down'] as num?)?.toInt() ?? 0,
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Streams live log records from `GET /logs`.
  Stream<Map<String, Object?>> watchLogs({String level = 'info'}) async* {
    final client = _newClient();
    try {
      final req = await client
          .openUrl('GET', _uri(const ['logs'], {'level': level}))
          .timeout(timeout);
      _applyAuth(req);
      final res = await req.close().timeout(timeout);
      if (res.statusCode != 200) {
        throw HttpException('Concord /logs returned HTTP ${res.statusCode}');
      }
      await for (final line in res
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())) {
        if (line.trim().isEmpty) continue;
        try {
          final decoded = jsonDecode(line);
          if (decoded is Map) {
            yield decoded.cast<String, Object?>();
          }
        } catch (_) {}
      }
    } finally {
      client.close(force: true);
    }
  }
}
