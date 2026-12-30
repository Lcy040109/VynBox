import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bett_box/common/common.dart';
import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/models/media_unlock.dart';
import 'package:bett_box/plugins/app.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import 'diagnostics_models.dart';

class _CacheItem<T> {
  final T value;
  final DateTime expiresAt;
  const _CacheItem(this.value, this.expiresAt);
  bool get isValid => DateTime.now().isBefore(expiresAt);
}

/// Clean-room HTTP client for VynBox's Network Diagnostics Center.
///
/// Uses the user-configured diagnostics service (`https://ip.040130.xyz` by
/// default) as primary source with explicit timeouts, retries, TTL caching,
/// concurrency control, and real public-API fallbacks when an upstream route
/// returns 502/HTML/rate-limit. Never uploads credentials, node configs, or
/// subscription URLs, and never fabricates diagnostic results.
/// Validates whether [raw] is a syntactically valid, publicly routable unicast
/// IPv4 or IPv6 address (rejecting loopback, RFC 1918, CGNAT, link-local,
/// multicast, and reserved ranges — without filtering any public ASN/CDN).
bool isPublicRoutableIp(String raw) {
  final s = raw.trim();
  if (s.isEmpty || s.contains('%')) return false;
  final addr = InternetAddress.tryParse(s);
  if (addr == null) return false;
  if (addr.isLoopback || addr.isLinkLocal || addr.isMulticast) return false;
  final bytes = addr.rawAddress;
  if (addr.type == InternetAddressType.IPv4 && bytes.length == 4) {
    final a = bytes[0];
    final b = bytes[1];
    final c = bytes[2];
    if (a == 0 || a == 10 || a == 127 || a >= 224) return false;
    if (a == 169 && b == 254) return false;
    if (a == 172 && b >= 16 && b <= 31) return false;
    if (a == 192 && b == 168) return false;
    if (a == 192 && b == 0 && (c == 0 || c == 2)) return false;
    if (a == 192 && b == 88 && c == 99) return false;
    if (a == 100 && b >= 64 && b <= 127) return false;
    if (a == 198 && (b == 18 || b == 19 || (b == 51 && c == 100))) return false;
    if (a == 203 && b == 0 && c == 113) return false;
    return true;
  }
  if (addr.type == InternetAddressType.IPv6 && bytes.length == 16) {
    // Require global unicast (2000::/3) and reject documentation/teredo/6to4.
    final first = bytes[0];
    if ((first & 0xE0) != 0x20) return false;
    final norm = addr.address.toLowerCase();
    if (norm.startsWith('2002:') ||
        norm.startsWith('2001:db8:') ||
        norm.startsWith('2001:0db8:') ||
        norm.startsWith('2001::')) {
      return false;
    }
    return true;
  }
  return false;
}

/// Parses a Cloudflare edge `/cdn-cgi/trace` key=value payload into fields and
/// extracts the verified public client source IP (or `null` if invalid).
({String ip, String countryCode, String colo})? parseCloudflareTraceEcho(
  String body,
) {
  final map = <String, String>{};
  for (final line in body.split('\n')) {
    final idx = line.indexOf('=');
    if (idx > 0) {
      map[line.substring(0, idx).trim()] = line.substring(idx + 1).trim();
    }
  }
  final ip = (map['ip'] ?? '').trim();
  if (!isPublicRoutableIp(ip)) return null;
  final loc = (map['loc'] ?? '').trim().toUpperCase();
  final colo = (map['colo'] ?? '').trim().toUpperCase();
  return (
    ip: ip,
    countryCode: loc.length == 2 ? loc : '',
    colo: colo,
  );
}

/// Single observation from an independent public IP echo endpoint.
class IpEchoObservation {
  final String ip;
  final String countryCode;
  final String sourceName;
  final int priority;
  final int latencyMs;
  final OneIpProfile? fallbackProfile;

  const IpEchoObservation({
    required this.ip,
    this.countryCode = '',
    required this.sourceName,
    required this.priority,
    this.latencyMs = 0,
    this.fallbackProfile,
  });
}

/// Consensus result selected across multiple independent IP echo observations.
class ConsensusIpEcho {
  final String ip;
  final String countryCode;
  final String sourceSummary;
  final int latencyMs;
  final OneIpProfile? fallbackProfile;
  final int agreedCount;
  final int totalValidCount;

  const ConsensusIpEcho({
    required this.ip,
    this.countryCode = '',
    required this.sourceSummary,
    required this.latencyMs,
    this.fallbackProfile,
    required this.agreedCount,
    required this.totalValidCount,
  });
}

/// Cross-verifies multiple independent IP echo observations and selects the
/// consensus public routable IP (preferring an IP agreed upon by >= 2 distinct
/// echo services, breaking ties by priority order — never hardcoding or
/// filtering any public ASN/Cloudflare IP).
ConsensusIpEcho? selectConsensusPublicIp(
  List<IpEchoObservation> observations,
) {
  final validBySource = <String, IpEchoObservation>{};
  for (final obs in observations) {
    final ip = obs.ip.trim();
    if (!isPublicRoutableIp(ip)) continue;
    validBySource.putIfAbsent(obs.sourceName, () => obs);
  }
  if (validBySource.isEmpty) return null;

  final byIp = <String, List<IpEchoObservation>>{};
  for (final obs in validBySource.values) {
    byIp.putIfAbsent(obs.ip.trim(), () => []).add(obs);
  }

  final sortedGroups = byIp.entries.toList()
    ..sort((a, b) {
      final countCmp = b.value.length.compareTo(a.value.length);
      if (countCmp != 0) return countCmp;
      final minPriA = a.value.map((e) => e.priority).reduce((x, y) => x < y ? x : y);
      final minPriB = b.value.map((e) => e.priority).reduce((x, y) => x < y ? x : y);
      return minPriA.compareTo(minPriB);
    });

  final winner = sortedGroups.first;
  final group = winner.value..sort((a, b) => a.priority.compareTo(b.priority));
  final primary = group.first;
  final cc = group
      .map((e) => e.countryCode.trim().toUpperCase())
      .firstWhere((c) => c.length == 2, orElse: () => '');
  final fb = group.map((e) => e.fallbackProfile).whereType<OneIpProfile>().firstOrNull;
  final sources = group.map((e) => e.sourceName).join(', ');
  final total = validBySource.length;
  final summary = total > 1
      ? '交叉验证 ${group.length}/$total 源一致: $sources'
      : sources;

  return ConsensusIpEcho(
    ip: winner.key,
    countryCode: cc,
    sourceSummary: summary,
    latencyMs: primary.latencyMs,
    fallbackProfile: fb,
    agreedCount: group.length,
    totalValidCount: total,
  );
}

class OneIpDiagnosticsClient {
  static const _defaultTimeout = Duration(seconds: 10);
  static const _cacheTtl = Duration(minutes: 5);

  final Map<String, _CacheItem<OneIpProfile>> _profileCache = {};

  void clearCache() => _profileCache.clear();

  Dio _buildDio({
    required String proxyDirective,
    Duration timeout = _defaultTimeout,
  }) {
    final dio = Dio(
      BaseOptions(
        connectTimeout: timeout,
        sendTimeout: timeout,
        receiveTimeout: timeout,
        headers: {
          'User-Agent': browserUa,
          'Accept': 'application/json, text/plain, */*',
        },
        validateStatus: (status) => status != null && status < 600,
      ),
    );
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        final client = HttpClient();
        client.connectionTimeout = timeout;
        client.findProxy = (_) => proxyDirective;
        return client;
      },
    );
    return dio;
  }

  Future<Map<String, dynamic>?> _getJsonMap(
    Dio dio,
    String url, {
    CancelToken? cancelToken,
    int retries = 1,
  }) async {
    Object? lastErr;
    for (var attempt = 0; attempt <= retries; attempt++) {
      if (cancelToken?.isCancelled == true) {
        throw DioException(
          requestOptions: RequestOptions(path: url),
          type: DioExceptionType.cancel,
        );
      }
      try {
        final res = await dio.get<dynamic>(
          url,
          cancelToken: cancelToken,
          options: Options(responseType: ResponseType.plain),
        );
        if (res.statusCode == 200 && res.data != null) {
          final text = res.data.toString().trim();
          if (text.startsWith('{')) {
            final decoded = jsonDecode(text);
            if (decoded is Map<String, dynamic>) {
              if (decoded.containsKey('error') && decoded.length <= 2) {
                return null;
              }
              return decoded;
            }
          }
        }
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel) rethrow;
        lastErr = e;
      } catch (e) {
        lastErr = e;
      }
      if (attempt < retries) {
        await Future<void>.delayed(const Duration(milliseconds: 350));
      }
    }
    if (lastErr != null) {
      commonPrint.warn('Diagnostics GET failed ($url): $lastErr', module: 'Diag');
    }
    return null;
  }

  Future<String?> _getTextViaTransport({
    required Dio dio,
    required String url,
    required DiagnosticDirectTransport directTransport,
    String? physicalInterfaceName,
    CancelToken? cancelToken,
    bool failClosedOnDirectBypass = false,
  }) async {
    if (cancelToken?.isCancelled ?? false) {
      throw DioException(
        requestOptions: RequestOptions(path: url),
        type: DioExceptionType.cancel,
      );
    }
    if (directTransport == DiagnosticDirectTransport.androidPhysicalBypass) {
      final res = await app.directHttpGet(url, timeoutMs: 9000);
      if (res == null || res['ok'] != true) {
        final err = (res?['error'] ?? 'Android 物理网络直连绕过不可用').toString();
        if (failClosedOnDirectBypass) {
          throw Exception(err);
        }
        return null;
      }
      final code = (res['statusCode'] as num?)?.toInt() ?? 0;
      if (code < 200 || code >= 300) return null;
      return res['body']?.toString();
    }
    if (directTransport == DiagnosticDirectTransport.posixPhysicalInterface &&
        physicalInterfaceName != null &&
        physicalInterfaceName.isNotEmpty) {
      try {
        final proc = await Process.run(
          'curl',
          [
            '-4',
            '-fsS',
            '--noproxy',
            '*',
            '--interface',
            physicalInterfaceName,
            '--connect-timeout',
            '5',
            '--max-time',
            '9',
            '-A',
            'VynBox-Diagnostics/2.2.2',
            url,
          ],
        ).timeout(const Duration(seconds: 10));
        if (proc.exitCode == 0) {
          return proc.stdout.toString();
        }
        if (failClosedOnDirectBypass) {
          throw Exception(
            '物理网卡 $physicalInterfaceName 直连探测失败: ${proc.stderr.toString().trim()}',
          );
        }
        return null;
      } catch (e) {
        if (failClosedOnDirectBypass) rethrow;
        return null;
      }
    }
    try {
      final res = await dio.get<String>(
        url,
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.plain,
          headers: const {'Cache-Control': 'no-cache'},
        ),
      );
      if (res.statusCode == 200) return res.data;
      return null;
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) rethrow;
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _getJsonMapViaTransport({
    required Dio dio,
    required String url,
    required DiagnosticDirectTransport directTransport,
    String? physicalInterfaceName,
    CancelToken? cancelToken,
    int retries = 0,
  }) async {
    if (directTransport == DiagnosticDirectTransport.standardDirect ||
        directTransport == DiagnosticDirectTransport.coreDirectToolProxy) {
      return _getJsonMap(
        dio,
        url,
        cancelToken: cancelToken,
        retries: retries,
      );
    }
    final raw = await _getTextViaTransport(
      dio: dio,
      url: url,
      directTransport: directTransport,
      physicalInterfaceName: physicalInterfaceName,
      cancelToken: cancelToken,
    );
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return null;
  }

  /// Fetches the current public exit IP & full quality profile through
  /// [proxyDirective] (`DIRECT` or `PROXY ...`) and [directTransport], using
  /// multi-source independent IP echo cross-verification before enriching
  /// purity, risk score, ASN, ISP, and network type via `$base/api/ip/profile/{ip}`.
  Future<OneIpProfile> fetchCurrentExit({
    String baseUrl = defaultDiagnosticsServiceUrl,
    required String proxyDirective,
    DiagnosticDirectTransport directTransport =
        DiagnosticDirectTransport.standardDirect,
    String? physicalInterfaceName,
    required CoreKind coreKind,
    required DiagnosticRouteMode routeMode,
    required String routeLabel,
    bool includeNetworkBgp = false,
    bool includeDualStack = false,
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) async {
    final base = normalizeDiagnosticsBaseUrl(baseUrl);
    final dio = _buildDio(proxyDirective: proxyDirective);
    try {
      final echo = await _resolveRealClientSourceIp(
        dio: dio,
        base: base,
        directTransport: directTransport,
        physicalInterfaceName: physicalInterfaceName,
        coreKind: coreKind,
        routeMode: routeMode,
        routeLabel: routeLabel,
        cancelToken: cancelToken,
      );
      if (echo == null || !isPublicRoutableIp(echo.ip)) {
        if (directTransport == DiagnosticDirectTransport.androidPhysicalBypass) {
          throw Exception('Android VPN 运行期间无法通过物理网络或 VpnService.protect() 获取本地直连公网 IP');
        }
        if (directTransport == DiagnosticDirectTransport.posixPhysicalInterface) {
          throw Exception('无法通过物理网卡 ${physicalInterfaceName ?? ''} 绕过 TUN 获取本地直连公网 IP');
        }
        throw Exception('无法通过真实 IP 回显接口获取公网出口 IP（$base）');
      }

      final baseProfile =
          echo.fallbackProfile ??
          OneIpProfile(
            ip: echo.ip,
            countryCode: echo.countryCode,
            coreKind: coreKind,
            routeMode: routeMode,
            routeLabel: routeLabel,
            latencyMs: echo.latencyMs,
            ipv4Address: echo.ip.contains('.') ? echo.ip : null,
            ipv6Address: echo.ip.contains(':') ? echo.ip : null,
            checkedAt: DateTime.now(),
            dataSource: '$base (${echo.sourceSummary})',
          );

      final enriched = await _enrichIpProfile(
        dio: dio,
        base: base,
        ip: echo.ip,
        proxyDirective: proxyDirective,
        directTransport: directTransport,
        physicalInterfaceName: physicalInterfaceName,
        baseProfile: baseProfile,
        includeNetworkBgp: includeNetworkBgp,
        forceRefresh: forceRefresh,
        cancelToken: cancelToken,
      );

      if (!includeDualStack) return enriched;
      final dual = await checkIpv6(
        baseUrl: base,
        proxyDirective: proxyDirective,
        directTransport: directTransport,
        physicalInterfaceName: physicalInterfaceName,
        cancelToken: cancelToken,
      );
      return enriched.copyWith(
        ipv4Address: dual.ipv4Address ?? enriched.ipv4Address,
        ipv6Address: dual.ipv6Address ?? enriched.ipv6Address,
      );
    } finally {
      dio.close(force: true);
    }
  }

  /// Cross-verifies the true request source IP across multiple independent IP
  /// echo services over the exact same isolated transport:
  /// - For default `ip.040130.xyz`: runs `$base/cdn-cgi/trace`,
  ///   `https://api4.ipbot.net/api/me`, `https://api.ip.sb/geoip`, and
  ///   `https://ipwho.is/` in parallel and picks the consensus public IP.
  /// - For custom hosts: prefers `$base/cdn-cgi/trace` when behind Cloudflare,
  ///   otherwise queries `$base/api/me` directly so private/direct-origin VynIP
  ///   instances stay self-contained.
  Future<ConsensusIpEcho?> _resolveRealClientSourceIp({
    required Dio dio,
    required String base,
    required DiagnosticDirectTransport directTransport,
    String? physicalInterfaceName,
    required CoreKind coreKind,
    required DiagnosticRouteMode routeMode,
    required String routeLabel,
    CancelToken? cancelToken,
  }) async {
    final isDefaultService = base == defaultDiagnosticsServiceUrl;

    Future<IpEchoObservation?> probeTrace() async {
      final sw = Stopwatch()..start();
      final text = await _getTextViaTransport(
        dio: dio,
        url: '$base/cdn-cgi/trace',
        directTransport: directTransport,
        physicalInterfaceName: physicalInterfaceName,
        cancelToken: cancelToken,
      );
      sw.stop();
      if (text == null) return null;
      final parsed = parseCloudflareTraceEcho(text);
      if (parsed == null) return null;
      return IpEchoObservation(
        ip: parsed.ip,
        countryCode: parsed.countryCode,
        sourceName: 'cdn-cgi/trace',
        priority: 0,
        latencyMs: sw.elapsedMilliseconds,
      );
    }

    if (!isDefaultService) {
      final traceObs = await probeTrace();
      if (traceObs != null) {
        return selectConsensusPublicIp([traceObs]);
      }
      final swMe = Stopwatch()..start();
      final me = await _getJsonMapViaTransport(
        dio: dio,
        url: '$base/api/me',
        directTransport: directTransport,
        physicalInterfaceName: physicalInterfaceName,
        cancelToken: cancelToken,
        retries: 1,
      );
      swMe.stop();
      final ip = (me?['ip'] ?? '').toString().trim();
      if (me != null && isPublicRoutableIp(ip)) {
        return selectConsensusPublicIp([
          IpEchoObservation(
            ip: ip,
            countryCode: (me['country_code'] ?? me['countryCode'] ?? '')
                .toString()
                .trim()
                .toUpperCase(),
            sourceName: 'api/me',
            priority: 1,
            latencyMs: swMe.elapsedMilliseconds,
            fallbackProfile: OneIpProfile.fromMeJson(
              me,
              coreKind: coreKind,
              routeMode: routeMode,
              routeLabel: routeLabel,
              latencyMs: swMe.elapsedMilliseconds,
              dataSource: base,
            ),
          ),
        ]);
      }
      return null;
    }

    // Default service (ip.040130.xyz): cross-verify across 4 independent IP
    // echo services in parallel over the exact same route/transport.
    Future<IpEchoObservation?> probeIpbot4() async {
      final sw = Stopwatch()..start();
      final data = await _getJsonMapViaTransport(
        dio: dio,
        url: 'https://api4.ipbot.net/api/me',
        directTransport: directTransport,
        physicalInterfaceName: physicalInterfaceName,
        cancelToken: cancelToken,
      );
      sw.stop();
      final ip = (data?['ip'] ?? '').toString().trim();
      if (!isPublicRoutableIp(ip)) return null;
      return IpEchoObservation(
        ip: ip,
        sourceName: 'api4.ipbot.net',
        priority: 1,
        latencyMs: sw.elapsedMilliseconds,
      );
    }

    Future<IpEchoObservation?> probeIpSb() async {
      final sw = Stopwatch()..start();
      final data = await _getJsonMapViaTransport(
        dio: dio,
        url: 'https://api.ip.sb/geoip',
        directTransport: directTransport,
        physicalInterfaceName: physicalInterfaceName,
        cancelToken: cancelToken,
      );
      sw.stop();
      final ip = (data?['ip'] ?? '').toString().trim();
      if (data == null || !isPublicRoutableIp(ip)) return null;
      final profile = OneIpProfile(
        ip: ip,
        country: (data['country'] ?? '').toString().trim(),
        countryCode: (data['country_code'] ?? '').toString().trim().toUpperCase(),
        region: (data['region'] ?? '').toString().trim(),
        city: (data['city'] ?? '').toString().trim(),
        latitude: (data['latitude'] as num?)?.toDouble(),
        longitude: (data['longitude'] as num?)?.toDouble(),
        timezone: data['timezone']?.toString(),
        isp: (data['isp'] ?? data['organization'] ?? '').toString().trim(),
        asOrganization:
            (data['asn_organization'] ?? data['organization'] ?? '').toString().trim(),
        asn: (data['asn'] as num?)?.toInt(),
        coreKind: coreKind,
        routeMode: routeMode,
        routeLabel: routeLabel,
        latencyMs: sw.elapsedMilliseconds,
        ipv4Address: ip.contains('.') ? ip : null,
        ipv6Address: ip.contains(':') ? ip : null,
        checkedAt: DateTime.now(),
        dataSource: 'api.ip.sb',
      );
      return IpEchoObservation(
        ip: ip,
        countryCode: profile.countryCode,
        sourceName: 'api.ip.sb',
        priority: 2,
        latencyMs: sw.elapsedMilliseconds,
        fallbackProfile: profile,
      );
    }

    Future<IpEchoObservation?> probeIpWho() async {
      final sw = Stopwatch()..start();
      final data = await _getJsonMapViaTransport(
        dio: dio,
        url: 'https://ipwho.is/',
        directTransport: directTransport,
        physicalInterfaceName: physicalInterfaceName,
        cancelToken: cancelToken,
      );
      sw.stop();
      if (data == null || data['success'] == false) return null;
      final ip = (data['ip'] ?? '').toString().trim();
      if (!isPublicRoutableIp(ip)) return null;
      final conn = data['connection'] is Map ? data['connection'] as Map : const {};
      final tz = data['timezone'] is Map ? data['timezone'] as Map : const {};
      final profile = OneIpProfile(
        ip: ip,
        country: (data['country'] ?? '').toString().trim(),
        countryCode: (data['country_code'] ?? '').toString().trim().toUpperCase(),
        region: (data['region'] ?? '').toString().trim(),
        city: (data['city'] ?? '').toString().trim(),
        latitude: (data['latitude'] as num?)?.toDouble(),
        longitude: (data['longitude'] as num?)?.toDouble(),
        timezone: tz['id']?.toString(),
        isp: (conn['isp'] ?? conn['org'] ?? '').toString().trim(),
        asOrganization: (conn['org'] ?? conn['isp'] ?? '').toString().trim(),
        asn: (conn['asn'] as num?)?.toInt(),
        asnDomain: conn['domain']?.toString(),
        coreKind: coreKind,
        routeMode: routeMode,
        routeLabel: routeLabel,
        latencyMs: sw.elapsedMilliseconds,
        ipv4Address: ip.contains('.') ? ip : null,
        ipv6Address: ip.contains(':') ? ip : null,
        checkedAt: DateTime.now(),
        dataSource: 'ipwho.is',
      );
      return IpEchoObservation(
        ip: ip,
        countryCode: profile.countryCode,
        sourceName: 'ipwho.is',
        priority: 3,
        latencyMs: sw.elapsedMilliseconds,
        fallbackProfile: profile,
      );
    }

    final batch = await Future.wait([
      probeTrace(),
      probeIpbot4(),
      probeIpSb(),
      probeIpWho(),
    ]);
    final consensus = selectConsensusPublicIp(
      batch.whereType<IpEchoObservation>().toList(),
    );
    if (consensus != null) return consensus;

    final swIpify = Stopwatch()..start();
    final ipify = await _getJsonMapViaTransport(
      dio: dio,
      url: 'https://api.ipify.org?format=json',
      directTransport: directTransport,
      physicalInterfaceName: physicalInterfaceName,
      cancelToken: cancelToken,
    );
    swIpify.stop();
    final ipifyIp = (ipify?['ip'] ?? '').toString().trim();
    if (isPublicRoutableIp(ipifyIp)) {
      return selectConsensusPublicIp([
        IpEchoObservation(
          ip: ipifyIp,
          sourceName: 'api.ipify.org',
          priority: 4,
          latencyMs: swIpify.elapsedMilliseconds,
        ),
      ]);
    }
    return null;
  }

  /// Queries IP intelligence, multi-source GeoIP, and BGP routing for any IP.
  Future<OneIpProfile> lookupIp(
    String ip, {
    String baseUrl = defaultDiagnosticsServiceUrl,
    String proxyDirective = 'DIRECT',
    CoreKind? coreKind,
    DiagnosticRouteMode routeMode = DiagnosticRouteMode.currentProxy,
    String routeLabel = '',
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) async {
    final cleanIp = ip.trim();
    if (cleanIp.isEmpty) {
      throw ArgumentError('IP 不能为空');
    }
    final base = normalizeDiagnosticsBaseUrl(baseUrl);
    final dio = _buildDio(proxyDirective: proxyDirective);
    try {
      final sw = Stopwatch()..start();
      final result = await _enrichIpProfile(
        dio: dio,
        base: base,
        ip: cleanIp,
        proxyDirective: proxyDirective,
        directTransport: DiagnosticDirectTransport.standardDirect,
        baseProfile: OneIpProfile(
          ip: cleanIp,
          coreKind: coreKind,
          routeMode: routeMode,
          routeLabel: routeLabel,
          checkedAt: DateTime.now(),
          dataSource: base,
        ),
        includeNetworkBgp: true,
        includeMultiGeo: true,
        forceRefresh: forceRefresh,
        cancelToken: cancelToken,
      );
      sw.stop();
      return result.copyWith(latencyMs: sw.elapsedMilliseconds);
    } finally {
      dio.close(force: true);
    }
  }

  Future<OneIpProfile> _enrichIpProfile({
    required Dio dio,
    required String base,
    required String ip,
    required String proxyDirective,
    DiagnosticDirectTransport directTransport =
        DiagnosticDirectTransport.standardDirect,
    String? physicalInterfaceName,
    required OneIpProfile baseProfile,
    bool includeNetworkBgp = false,
    bool includeMultiGeo = false,
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) async {
    final cacheKey =
        '$base|$ip|${baseProfile.routeMode.name}|$proxyDirective|${directTransport.name}|$includeNetworkBgp|$includeMultiGeo';
    if (!forceRefresh) {
      final cached = _profileCache[cacheKey];
      if (cached != null && cached.isValid) {
        return cached.value.copyWith(
          coreKind: baseProfile.coreKind,
          routeMode: baseProfile.routeMode,
          routeLabel: baseProfile.routeLabel,
          latencyMs: baseProfile.latencyMs,
        );
      }
    }

    final encodedIp = Uri.encodeComponent(ip);
    final futures = <Future<Map<String, dynamic>?>>[
      _getJsonMapViaTransport(
        dio: dio,
        url: '$base/api/ip/profile/$encodedIp',
        directTransport: directTransport,
        physicalInterfaceName: physicalInterfaceName,
        cancelToken: cancelToken,
        retries: 1,
      ),
      if (includeNetworkBgp)
        _getJsonMapViaTransport(
          dio: dio,
          url: '$base/api/ip/network/$encodedIp',
          directTransport: directTransport,
          physicalInterfaceName: physicalInterfaceName,
          cancelToken: cancelToken,
          retries: 0,
        )
      else
        Future.value(null),
      if (includeMultiGeo)
        _getJsonMapViaTransport(
          dio: dio,
          url: '$base/api/ip/lookup/$encodedIp',
          directTransport: directTransport,
          physicalInterfaceName: physicalInterfaceName,
          cancelToken: cancelToken,
          retries: 0,
        )
      else
        Future.value(null),
    ];

    final results = await Future.wait(futures);
    final profileJson = results[0];
    final networkJson = results[1];
    final lookupJson = results[2];

    final bgpPeers = _parseBgpUpstreams(networkJson);
    final extraGeo = _parseLookupGeoSources(lookupJson);

    final profileIp = (profileJson?['ip'] ?? '').toString().trim();
    final profileMatchesIp =
        profileJson != null && (profileIp.isEmpty || profileIp == ip);

    final OneIpProfile merged;
    if (profileMatchesIp) {
      merged = OneIpProfile.fromProfileJson(
        profileJson,
        base: baseProfile,
        bgpUpstreams: bgpPeers,
        extraGeoSources: extraGeo,
        coreKind: baseProfile.coreKind,
        routeMode: baseProfile.routeMode,
        routeLabel: baseProfile.routeLabel,
        latencyMs: baseProfile.latencyMs,
        dataSource: base,
      );
    } else if (base == defaultDiagnosticsServiceUrl) {
      final fb = await _fetchFallbackIpLookup(
        dio: dio,
        ip: ip,
        baseProfile: baseProfile,
        bgpPeers: bgpPeers,
        extraGeo: extraGeo,
        cancelToken: cancelToken,
      );
      merged = fb ?? baseProfile.copyWith(
        bgpUpstreams: bgpPeers,
        geoSources: extraGeo,
      );
    } else {
      merged = baseProfile.copyWith(
        bgpUpstreams: bgpPeers,
        geoSources: extraGeo,
      );
    }
    _profileCache[cacheKey] = _CacheItem(
      merged,
      DateTime.now().add(_cacheTtl),
    );
    return merged;
  }

  Future<OneIpProfile?> _fetchFallbackIpLookup({
    required Dio dio,
    required String ip,
    required OneIpProfile baseProfile,
    required List<BgpUpstreamPeer> bgpPeers,
    required List<GeoSourceEntry> extraGeo,
    CancelToken? cancelToken,
  }) async {
    final ipwho = await _getJsonMap(
      dio,
      'https://ipwho.is/${Uri.encodeComponent(ip)}',
      cancelToken: cancelToken,
      retries: 0,
    );
    if (ipwho == null || ipwho['success'] == false || ipwho['ip'] == null) {
      return null;
    }
    final conn = ipwho['connection'] is Map ? ipwho['connection'] as Map : const {};
    final tz = ipwho['timezone'] is Map ? ipwho['timezone'] as Map : const {};
    return OneIpProfile(
      ip: ipwho['ip'].toString().trim(),
      country: (ipwho['country'] ?? '').toString().trim(),
      countryCode: (ipwho['country_code'] ?? '').toString().trim().toUpperCase(),
      region: (ipwho['region'] ?? '').toString().trim(),
      city: (ipwho['city'] ?? '').toString().trim(),
      latitude: (ipwho['latitude'] as num?)?.toDouble(),
      longitude: (ipwho['longitude'] as num?)?.toDouble(),
      timezone: tz['id']?.toString(),
      isp: (conn['isp'] ?? conn['org'] ?? '').toString().trim(),
      asOrganization: (conn['org'] ?? conn['isp'] ?? '').toString().trim(),
      asn: (conn['asn'] as num?)?.toInt(),
      asnDomain: conn['domain']?.toString(),
      bgpUpstreams: bgpPeers,
      geoSources: extraGeo,
      coreKind: baseProfile.coreKind,
      routeMode: baseProfile.routeMode,
      routeLabel: baseProfile.routeLabel,
      latencyMs: baseProfile.latencyMs,
      checkedAt: DateTime.now(),
      dataSource: 'ipwho.is (fallback)',
    );
  }

  List<BgpUpstreamPeer> _parseBgpUpstreams(Map<String, dynamic>? json) {
    if (json == null || json['topology'] is! Map) return const [];
    final topo = json['topology'] as Map;
    final direct = topo['direct'];
    if (direct is! List) return const [];
    final peers = <BgpUpstreamPeer>[];
    for (final item in direct) {
      if (item is Map) {
        peers.add(
          BgpUpstreamPeer(
            asn: (item['asn'] ?? '').toString(),
            name: (item['name'] ?? '').toString(),
            sharePercent: (item['share'] as num?)?.toDouble(),
            tier1: item['tier1'] == true,
          ),
        );
      }
    }
    return peers;
  }

  List<GeoSourceEntry> _parseLookupGeoSources(Map<String, dynamic>? json) {
    if (json == null || json['sources'] is! List) return const [];
    final out = <GeoSourceEntry>[];
    for (final item in json['sources'] as List) {
      if (item is Map) {
        out.add(
          GeoSourceEntry(
            source: (item['source'] ?? '').toString(),
            country: (item['country'] ?? '').toString(),
            countryCode:
                (item['country_code'] ?? '').toString().toUpperCase(),
            region: (item['region'] ?? '').toString(),
            city: (item['city'] ?? '').toString(),
          ),
        );
      }
    }
    return out;
  }

  /// Compares Local Direct exit vs. Active/Selected Proxy exit simultaneously,
  /// using true OS/core direct-bypass transport for the DIRECT branch and
  /// reporting "代理未启用" when [proxyEnabled] is false (never "出口相同").
  Future<DualEgressComparison> compareDirectVsProxy({
    String baseUrl = defaultDiagnosticsServiceUrl,
    required String proxyDirective,
    bool proxyEnabled = true,
    String directProxyDirective = 'DIRECT',
    DiagnosticDirectTransport directTransport =
        DiagnosticDirectTransport.standardDirect,
    String? directPhysicalInterface,
    String? directUnavailableReason,
    required CoreKind coreKind,
    required String routeLabel,
    CancelToken? cancelToken,
  }) async {
    OneIpProfile? directExit;
    OneIpProfile? proxyExit;
    String? directError;
    String? proxyError;
    final effectiveProxyEnabled = proxyEnabled && proxyDirective != 'DIRECT';

    await Future.wait([
      () async {
        if (directUnavailableReason != null &&
            directUnavailableReason.isNotEmpty) {
          directError = directUnavailableReason;
          return;
        }
        try {
          directExit = await fetchCurrentExit(
            baseUrl: baseUrl,
            proxyDirective: directProxyDirective,
            directTransport: directTransport,
            physicalInterfaceName: directPhysicalInterface,
            coreKind: coreKind,
            routeMode: DiagnosticRouteMode.localDirect,
            routeLabel: '本地直连',
            forceRefresh: true,
            cancelToken: cancelToken,
          );
        } catch (e) {
          directError = e.toString();
        }
      }(),
      () async {
        if (!effectiveProxyEnabled) {
          proxyError = '代理未启用';
          return;
        }
        try {
          proxyExit = await fetchCurrentExit(
            baseUrl: baseUrl,
            proxyDirective: proxyDirective,
            coreKind: coreKind,
            routeMode: DiagnosticRouteMode.currentProxy,
            routeLabel: routeLabel,
            forceRefresh: true,
            cancelToken: cancelToken,
          );
        } catch (e) {
          proxyError = e.toString();
        }
      }(),
    ]);

    return DualEgressComparison(
      directExit: directExit,
      proxyExit: proxyExit,
      directError: directError,
      proxyError: proxyError,
      proxyEnabled: effectiveProxyEnabled,
      checkedAt: DateTime.now(),
    );
  }

  /// Real IPv4 & IPv6 reachability probe through [proxyDirective] / [directTransport].
  Future<Ipv6CheckReport> checkIpv6({
    String baseUrl = defaultDiagnosticsServiceUrl,
    required String proxyDirective,
    DiagnosticDirectTransport directTransport =
        DiagnosticDirectTransport.standardDirect,
    String? physicalInterfaceName,
    CancelToken? cancelToken,
  }) async {
    final dio = _buildDio(
      proxyDirective: proxyDirective,
      timeout: const Duration(seconds: 6),
    );
    String? v4;
    int? v4Ms;
    String? v6;
    int? v6Ms;
    try {
      await Future.wait([
        () async {
          final sw = Stopwatch()..start();
          final ipbot4 = await _getJsonMapViaTransport(
            dio: dio,
            url: 'https://api4.ipbot.net/api/me',
            directTransport: directTransport,
            physicalInterfaceName: physicalInterfaceName,
            cancelToken: cancelToken,
          );
          sw.stop();
          final ip4Text = (ipbot4?['ip'] ?? '').toString().trim();
          if (isPublicRoutableIp(ip4Text) &&
              InternetAddress.tryParse(ip4Text)?.type ==
                  InternetAddressType.IPv4) {
            v4 = ip4Text;
            v4Ms = sw.elapsedMilliseconds;
            return;
          }
          final sw2 = Stopwatch()..start();
          final text = await _getTextViaTransport(
            dio: dio,
            url: 'https://api4.ipify.org?format=text',
            directTransport: directTransport,
            physicalInterfaceName: physicalInterfaceName,
            cancelToken: cancelToken,
          );
          sw2.stop();
          final clean = text?.trim() ?? '';
          if (isPublicRoutableIp(clean) &&
              InternetAddress.tryParse(clean)?.type ==
                  InternetAddressType.IPv4) {
            v4 = clean;
            v4Ms = sw2.elapsedMilliseconds;
          }
        }(),
        () async {
          final sw = Stopwatch()..start();
          final ipbot6 = await _getJsonMapViaTransport(
            dio: dio,
            url: 'https://api.ipbot.net/api/me',
            directTransport: directTransport,
            physicalInterfaceName: physicalInterfaceName,
            cancelToken: cancelToken,
          );
          sw.stop();
          final ip6Text = (ipbot6?['ip'] ?? '').toString().trim();
          if (isPublicRoutableIp(ip6Text) &&
              InternetAddress.tryParse(ip6Text)?.type ==
                  InternetAddressType.IPv6) {
            v6 = ip6Text;
            v6Ms = sw.elapsedMilliseconds;
            return;
          }
          final sw2 = Stopwatch()..start();
          final text = await _getTextViaTransport(
            dio: dio,
            url: 'https://api6.ipify.org?format=text',
            directTransport: directTransport,
            physicalInterfaceName: physicalInterfaceName,
            cancelToken: cancelToken,
          );
          sw2.stop();
          final clean = text?.trim() ?? '';
          if (isPublicRoutableIp(clean) &&
              InternetAddress.tryParse(clean)?.type ==
                  InternetAddressType.IPv6) {
            v6 = clean;
            v6Ms = sw2.elapsedMilliseconds;
          }
        }(),
      ]);
    } finally {
      dio.close(force: true);
    }
    return Ipv6CheckReport(
      ipv4Reachable: v4 != null,
      ipv4Address: v4,
      ipv4LatencyMs: v4Ms,
      ipv6Reachable: v6 != null,
      ipv6Address: v6,
      ipv6LatencyMs: v6Ms,
      checkedAt: DateTime.now(),
    );
  }

  /// Real DNS leak probe: compares system DNS lookup, direct Cloudflare trace,
  /// and proxied Cloudflare trace to identify DNS/egress mismatch.
  Future<DnsLeakReport> checkDnsLeak({
    required String proxyDirective,
    CancelToken? cancelToken,
  }) async {
    final systemIps = <String>[];
    try {
      final addrs = await InternetAddress.lookup(
        'cloudflare.com',
      ).timeout(const Duration(seconds: 4));
      for (final a in addrs.take(4)) {
        systemIps.add(a.address);
      }
    } catch (_) {}

    Future<Map<String, String>> cfTrace(String directive) async {
      final dio = _buildDio(
        proxyDirective: directive,
        timeout: const Duration(seconds: 6),
      );
      try {
        final res = await dio.get<String>(
          'https://1.1.1.1/cdn-cgi/trace',
          cancelToken: cancelToken,
          options: Options(responseType: ResponseType.plain),
        );
        if (res.statusCode != 200 || res.data == null) return const {};
        final map = <String, String>{};
        for (final line in res.data!.split('\n')) {
          final idx = line.indexOf('=');
          if (idx > 0) {
            map[line.substring(0, idx).trim()] =
                line.substring(idx + 1).trim();
          }
        }
        return map;
      } catch (_) {
        return const {};
      } finally {
        dio.close(force: true);
      }
    }

    final traces = await Future.wait([
      cfTrace('DIRECT'),
      proxyDirective == 'DIRECT'
          ? Future.value(const <String, String>{})
          : cfTrace(proxyDirective),
    ]);
    final direct = traces[0];
    final proxied = traces[1];
    final directIp = direct['ip'];
    final proxyIp = proxied['ip'];
    final directColo = direct['colo'];
    final proxyColo = proxied['colo'];

    bool? potentialLeak;
    String summary;
    if (proxyDirective == 'DIRECT') {
      potentialLeak = null;
      summary = '当前为本地直连模式，仅完成系统 DNS 与直连节点探测';
    } else if (proxyIp == null || proxyIp.isEmpty) {
      potentialLeak = null;
      summary = '代理路径未连通 Cloudflare 探测端点，结果未知';
    } else if (directIp != null && directIp == proxyIp) {
      potentialLeak = true;
      summary = '疑似存在分流/出口未接管（代理出口 IP 与本地直连一致）';
    } else {
      final hasFakeIp = systemIps.any((ip) => ip.startsWith('198.18.'));
      potentialLeak = false;
      summary = hasFakeIp
          ? '检测到 Fake-IP 接管且代理出口与直连已隔离，未发现明显泄漏'
          : '代理出口（${proxyColo ?? '-'}）与本地直连（${directColo ?? '-'}）已隔离';
    }

    return DnsLeakReport(
      systemResolvedIps: systemIps,
      directExitIp: directIp,
      proxyExitIp: proxyIp,
      cloudflareColoDirect: directColo,
      cloudflareColoProxy: proxyColo,
      potentialLeak: potentialLeak,
      summary: summary,
      detail:
          '系统解析: ${systemIps.isEmpty ? '无' : systemIps.join(', ')} | 直连边缘: ${directColo ?? '未知'} | 代理边缘: ${proxyColo ?? '未知'}',
      checkedAt: DateTime.now(),
    );
  }

  /// Real AI service accessibility probe (HTTP reachability + geo/CF check).
  Future<List<ServiceReachabilityItem>> checkAiServices({
    required String proxyDirective,
    OneIpProfile? profile,
    CancelToken? cancelToken,
  }) async {
    const targets = [
      (id: 'chatgpt', name: 'ChatGPT / OpenAI', url: 'https://chatgpt.com/cdn-cgi/trace'),
      (id: 'claude', name: 'Claude (Anthropic)', url: 'https://claude.ai/login'),
      (id: 'gemini', name: 'Google Gemini', url: 'https://gemini.google.com/'),
      (id: 'perplexity', name: 'Perplexity', url: 'https://www.perplexity.ai/'),
      (id: 'copilot', name: 'Microsoft Copilot', url: 'https://copilot.microsoft.com/'),
    ];
    final dio = _buildDio(
      proxyDirective: proxyDirective,
      timeout: const Duration(seconds: 7),
    );
    try {
      return await Future.wait(
        targets.map((t) async {
          final sw = Stopwatch()..start();
          try {
            final res = await dio.get<String>(
              t.url,
              cancelToken: cancelToken,
              options: Options(
                responseType: ResponseType.plain,
                followRedirects: true,
                maxRedirects: 3,
              ),
            );
            sw.stop();
            final code = res.statusCode ?? 0;
            final body = (res.data ?? '').toLowerCase();
            final cfMitigated =
                res.headers.value('cf-mitigated')?.toLowerCase() == 'challenge';
            String region = '';
            if (t.id == 'chatgpt' && body.contains('loc=')) {
              final m = RegExp(r'loc=([a-z]{2})').firstMatch(body);
              if (m != null) region = m.group(1)!.toUpperCase();
            }
            final geoBlocked = body.contains('not available in your country') ||
                body.contains('unsupported_country') ||
                body.contains('region not supported');
            bool? ok;
            String statusText;
            if (geoBlocked) {
              ok = false;
              statusText = '地区受限';
            } else if (cfMitigated || code == 403) {
              ok = false;
              statusText = '风控拦截 / CF 挑战 (HTTP $code)';
            } else if (code >= 200 && code < 400) {
              ok = true;
              statusText = '可访问 (HTTP $code)';
            } else {
              ok = null;
              statusText = '状态未知 (HTTP $code)';
            }
            var extra = '';
            if (t.id == 'chatgpt' && profile?.aiObservedGptScore != null) {
              extra = 'one-ip ASN 实测分: ${profile!.aiObservedGptScore}';
            } else if (t.id == 'claude' &&
                profile?.aiObservedClaudeScore != null) {
              extra = 'one-ip ASN 实测分: ${profile!.aiObservedClaudeScore}';
            }
            return ServiceReachabilityItem(
              id: t.id,
              name: t.name,
              category: 'ai',
              accessible: ok,
              statusText: statusText,
              region: region,
              latencyMs: sw.elapsedMilliseconds,
              detail: extra,
            );
          } on DioException catch (e) {
            if (e.type == DioExceptionType.cancel) rethrow;
            sw.stop();
            return ServiceReachabilityItem(
              id: t.id,
              name: t.name,
              category: 'ai',
              accessible: false,
              statusText: '连接超时或不可达',
              latencyMs: sw.elapsedMilliseconds,
              detail: e.message ?? '',
            );
          }
        }),
      );
    } finally {
      dio.close(force: true);
    }
  }

  /// Real streaming accessibility check reusing VynBox's `MediaUnlockChecker`.
  Future<List<ServiceReachabilityItem>> checkStreamingServices({
    required String proxyDirective,
    CancelToken? cancelToken,
  }) async {
    final checker = MediaUnlockChecker(
      proxy: proxyDirective == 'DIRECT' ? null : proxyDirective,
    );
    if (cancelToken != null) {
      unawaited(cancelToken.whenCancel.then((_) => checker.cancel()));
    }
    const platforms = [
      MediaPlatform.netflix,
      MediaPlatform.youtube,
      MediaPlatform.disney,
      MediaPlatform.tiktok,
      MediaPlatform.spotify,
    ];
    return Future.wait(
      platforms.map((p) async {
        try {
          final res = await checker.checkPlatform(p);
          final accessible = switch (res.status) {
            MediaUnlockStatus.unlocked => true,
            MediaUnlockStatus.limited ||
            MediaUnlockStatus.flagged ||
            MediaUnlockStatus.blocked => false,
            MediaUnlockStatus.failed ||
            MediaUnlockStatus.testing ||
            MediaUnlockStatus.unknown => null,
          };
          final label = switch (res.status) {
            MediaUnlockStatus.unlocked => '已解锁',
            MediaUnlockStatus.limited => '受限 / 仅自制',
            MediaUnlockStatus.flagged => '风控标记',
            MediaUnlockStatus.blocked => '不可用 / 封锁',
            MediaUnlockStatus.failed => '检测失败 / 未知',
            MediaUnlockStatus.testing || MediaUnlockStatus.unknown => '未知',
          };
          return ServiceReachabilityItem(
            id: p.name,
            name: p.name.toUpperCase(),
            category: 'streaming',
            accessible: accessible,
            statusText: label,
            region: res.region ?? '',
            latencyMs: res.latency,
            egressIp: res.ip,
            detail: res.colo != null ? '边缘节点: ${res.colo}' : '',
          );
        } catch (e) {
          return ServiceReachabilityItem(
            id: p.name,
            name: p.name.toUpperCase(),
            category: 'streaming',
            accessible: null,
            statusText: '检测异常 / 未知',
            detail: e.toString(),
          );
        }
      }),
    );
  }

  /// Website connectivity & per-site egress route check (real HTTP GET + CF trace).
  Future<List<ServiceReachabilityItem>> checkWebsiteConnectivity({
    required String proxyDirective,
    CancelToken? cancelToken,
  }) async {
    const sites = [
      (id: 'baidu', name: '百度 (国内)', url: 'https://www.baidu.com/'),
      (id: 'bilibili', name: 'Bilibili (国内)', url: 'https://www.bilibili.com/'),
      (id: 'cloudflare', name: 'Cloudflare (出口探测)', url: 'https://www.cloudflare.com/cdn-cgi/trace'),
      (id: 'google', name: 'Google', url: 'https://www.google.com/generate_204'),
      (id: 'github', name: 'GitHub', url: 'https://github.com/'),
      (id: 'youtube', name: 'YouTube', url: 'https://www.youtube.com/generate_204'),
      (id: 'telegram', name: 'Telegram', url: 'https://telegram.org/'),
      (id: 'openai', name: 'OpenAI', url: 'https://openai.com/cdn-cgi/trace'),
    ];
    final dio = _buildDio(
      proxyDirective: proxyDirective,
      timeout: const Duration(seconds: 7),
    );
    try {
      return await Future.wait(
        sites.map((s) async {
          final sw = Stopwatch()..start();
          try {
            final res = await dio.get<String>(
              s.url,
              cancelToken: cancelToken,
              options: Options(
                responseType: ResponseType.plain,
                followRedirects: true,
                maxRedirects: 2,
              ),
            );
            sw.stop();
            final code = res.statusCode ?? 0;
            String? egressIp;
            String region = '';
            if (s.url.endsWith('/cdn-cgi/trace') && res.data != null) {
              for (final line in res.data!.split('\n')) {
                if (line.startsWith('ip=')) egressIp = line.substring(3).trim();
                if (line.startsWith('loc=')) {
                  region = line.substring(4).trim().toUpperCase();
                }
              }
            }
            return ServiceReachabilityItem(
              id: s.id,
              name: s.name,
              category: 'site',
              accessible: code >= 200 && code < 400,
              statusText: 'HTTP $code',
              region: region,
              egressIp: egressIp,
              latencyMs: sw.elapsedMilliseconds,
              detail: egressIp != null ? '实测出口: $egressIp' : '',
            );
          } on DioException catch (e) {
            if (e.type == DioExceptionType.cancel) rethrow;
            sw.stop();
            return ServiceReachabilityItem(
              id: s.id,
              name: s.name,
              category: 'site',
              accessible: false,
              statusText: '不可达 / 超时',
              latencyMs: sw.elapsedMilliseconds,
            );
          }
        }),
      );
    } finally {
      dio.close(force: true);
    }
  }

  /// Measures real latency & packet loss over [attempts] HTTP probes.
  Future<({int? avgMs, int? jitterMs, double lossPercent})> measureLatencyLoss({
    required String proxyDirective,
    int attempts = 4,
    CancelToken? cancelToken,
  }) async {
    final dio = _buildDio(
      proxyDirective: proxyDirective,
      timeout: const Duration(seconds: 4),
    );
    final samples = <int>[];
    try {
      for (var i = 0; i < attempts; i++) {
        if (cancelToken?.isCancelled == true) break;
        final sw = Stopwatch()..start();
        try {
          final res = await dio.get<void>(
            'http://www.gstatic.com/generate_204',
            cancelToken: cancelToken,
          );
          sw.stop();
          if ((res.statusCode ?? 0) >= 200 && (res.statusCode ?? 0) < 400) {
            samples.add(sw.elapsedMilliseconds);
          }
        } on DioException catch (e) {
          if (e.type == DioExceptionType.cancel) rethrow;
        } catch (_) {}
      }
    } finally {
      dio.close(force: true);
    }
    final loss = ((attempts - samples.length) / attempts) * 100.0;
    if (samples.isEmpty) {
      return (avgMs: null, jitterMs: null, lossPercent: 100.0);
    }
    final avg = (samples.reduce((a, b) => a + b) / samples.length).round();
    int jitter = 0;
    if (samples.length >= 2) {
      var diffSum = 0;
      for (var i = 1; i < samples.length; i++) {
        diffSum += (samples[i] - samples[i - 1]).abs();
      }
      jitter = (diffSum / (samples.length - 1)).round();
    }
    return (avgMs: avg, jitterMs: jitter, lossPercent: loss);
  }

  /// Timed real download + jitter/loss speed probe through [proxyDirective].
  Future<SpeedProbeReport> runSpeedProbe({
    required String proxyDirective,
    int sampleBytes = 2000000,
    CancelToken? cancelToken,
  }) async {
    const endpoint = 'https://speed.cloudflare.com/__down';
    final lat = await measureLatencyLoss(
      proxyDirective: proxyDirective,
      attempts: 3,
      cancelToken: cancelToken,
    );
    final dio = _buildDio(
      proxyDirective: proxyDirective,
      timeout: const Duration(seconds: 15),
    );
    try {
      final sw = Stopwatch()..start();
      final res = await dio.get<List<int>>(
        '$endpoint?bytes=$sampleBytes',
        cancelToken: cancelToken,
        options: Options(responseType: ResponseType.bytes),
      );
      sw.stop();
      final bytes = res.data?.length ?? 0;
      if (res.statusCode != 200 || bytes == 0 || sw.elapsedMilliseconds <= 0) {
        return SpeedProbeReport(
          avgLatencyMs: lat.avgMs,
          jitterMs: lat.jitterMs,
          lossPercent: lat.lossPercent,
          endpoint: endpoint,
          error: '下载测速返回 HTTP ${res.statusCode}',
          checkedAt: DateTime.now(),
        );
      }
      final mbps = (bytes * 8.0) / (sw.elapsedMilliseconds * 1000.0);
      return SpeedProbeReport(
        downloadMbps: mbps,
        bytesTransferred: bytes,
        avgLatencyMs: lat.avgMs,
        jitterMs: lat.jitterMs,
        lossPercent: lat.lossPercent,
        endpoint: endpoint,
        checkedAt: DateTime.now(),
      );
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) rethrow;
      return SpeedProbeReport(
        avgLatencyMs: lat.avgMs,
        jitterMs: lat.jitterMs,
        lossPercent: lat.lossPercent,
        endpoint: endpoint,
        error: e.message ?? e.toString(),
        checkedAt: DateTime.now(),
      );
    } finally {
      dio.close(force: true);
    }
  }

  /// Queries WHOIS/RDAP and ASN/BGP routing for an IP, domain, or AS number.
  Future<WhoisAsnReport> queryWhoisOrAsn(
    String rawQuery, {
    String baseUrl = defaultDiagnosticsServiceUrl,
    String proxyDirective = 'DIRECT',
    CancelToken? cancelToken,
  }) async {
    final query = rawQuery.trim();
    if (query.isEmpty) {
      return WhoisAsnReport(
        query: '',
        kind: 'unknown',
        dataSource: baseUrl,
        error: '请输入域名、IP 或 AS 编号（如 AS13335）',
        checkedAt: DateTime.now(),
      );
    }
    final base = normalizeDiagnosticsBaseUrl(baseUrl);
    final isAsn = RegExp(r'^AS\d+$', caseSensitive: false).hasMatch(query);
    final isIp = InternetAddress.tryParse(query) != null;
    final kind = isAsn ? 'asn' : (isIp ? 'ip' : 'domain');

    final dio = _buildDio(proxyDirective: proxyDirective);
    try {
      Map<String, dynamic>? rdap;
      String sourceUsed = base;
      List<BgpUpstreamPeer> bgpPeers = const [];
      String? cidr;
      String? rpki;

      if (isIp) {
        final netJson = await _getJsonMap(
          dio,
          '$base/api/ip/network/${Uri.encodeComponent(query)}',
          cancelToken: cancelToken,
          retries: 0,
        );
        bgpPeers = _parseBgpUpstreams(netJson);
        cidr = netJson?['prefix']?.toString();
      }

      if (!isAsn) {
        final w = await _getJsonMap(
          dio,
          '$base/api/whois/lookup/${Uri.encodeComponent(query)}',
          cancelToken: cancelToken,
          retries: 0,
        );
        if (w != null && w['data'] is Map<String, dynamic>) {
          rdap = w['data'] as Map<String, dynamic>;
        } else if (w != null && w.containsKey('objectClassName')) {
          rdap = w;
        }
      }

      // Real RDAP fallback when upstream WHOIS returns 502 or ASN lookup requested.
      if (rdap == null) {
        final rdapUrl = isAsn
            ? 'https://rdap.org/autnum/${query.toUpperCase().replaceFirst('AS', '')}'
            : isIp
            ? 'https://rdap.org/ip/${Uri.encodeComponent(query)}'
            : 'https://rdap.org/domain/${Uri.encodeComponent(query)}';
        rdap = await _getJsonMap(dio, rdapUrl, cancelToken: cancelToken, retries: 0);
        if (rdap != null) sourceUsed = 'rdap.org';
      }

      if (rdap == null && bgpPeers.isEmpty) {
        return WhoisAsnReport(
          query: query,
          kind: kind,
          dataSource: sourceUsed,
          error: '未获取到 WHOIS / RDAP 数据（上游服务暂不可用或目标不存在）',
          checkedAt: DateTime.now(),
        );
      }

      final nameservers = <String>[];
      if (rdap?['nameservers'] is List) {
        for (final ns in rdap!['nameservers'] as List) {
          if (ns is Map && ns['ldhName'] != null) {
            nameservers.add(ns['ldhName'].toString());
          }
        }
      }
      final events = <String>[];
      if (rdap?['events'] is List) {
        for (final ev in rdap!['events'] as List) {
          if (ev is Map) {
            final act = (ev['eventAction'] ?? '').toString();
            final dt = (ev['eventDate'] ?? '').toString();
            if (act.isNotEmpty && dt.isNotEmpty) events.add('$act: $dt');
          }
        }
      }

      String? registrar;
      if (rdap?['entities'] is List) {
        for (final ent in rdap!['entities'] as List) {
          if (ent is Map && ent['vcardArray'] is List) {
            final vcard = ent['vcardArray'] as List;
            if (vcard.length >= 2 && vcard[1] is List) {
              for (final row in vcard[1] as List) {
                if (row is List && row.length >= 4 && row[0] == 'fn') {
                  final fn = row[3]?.toString().trim() ?? '';
                  if (fn.isNotEmpty) {
                    registrar ??= fn;
                  }
                }
              }
            }
          }
        }
      }

      return WhoisAsnReport(
        query: query,
        kind: kind,
        handle: rdap?['handle']?.toString(),
        name: (rdap?['name'] ?? rdap?['ldhName'])?.toString(),
        registrarOrRegistry: registrar,
        country: rdap?['country']?.toString(),
        cidr: cidr ?? rdap?['startAddress']?.toString(),
        rpki: rpki,
        nameservers: nameservers,
        events: events.take(6).toList(),
        bgpUpstreams: bgpPeers,
        rawSnippet: rdap != null
            ? const JsonEncoder.withIndent('  ').convert(rdap).substring(
                0,
                const JsonEncoder.withIndent('  ')
                    .convert(rdap)
                    .length
                    .clamp(0, 900),
              )
            : '',
        dataSource: sourceUsed,
        checkedAt: DateTime.now(),
      );
    } finally {
      dio.close(force: true);
    }
  }

  /// Runs a real Global Ping test via `{baseUrl}/api/ping/start` &
  /// `/api/ping/result/{id}`, falling back automatically to Globalping API.
  Future<GlobalPingReport> runGlobalPing(
    String target, {
    String baseUrl = defaultDiagnosticsServiceUrl,
    String proxyDirective = 'DIRECT',
    List<String> countries = const ['US', 'JP', 'SG', 'DE', 'GB'],
    CancelToken? cancelToken,
  }) async {
    final cleanTarget = target.trim();
    if (cleanTarget.isEmpty) {
      return GlobalPingReport(
        target: '',
        dataSource: baseUrl,
        error: '请输入目标 IP 或域名',
        checkedAt: DateTime.now(),
      );
    }
    final base = normalizeDiagnosticsBaseUrl(baseUrl);
    final dio = _buildDio(
      proxyDirective: proxyDirective,
      timeout: const Duration(seconds: 12),
    );
    try {
      String? measurementId;
      var useGlobalpingFallback = false;

      // Try configured service first (`one-ip` /api/ping/start)
      try {
        final startRes = await dio.post<String>(
          '$base/api/ping/start',
          data: jsonEncode({
            'target': cleanTarget,
            'locations': [
              for (final cc in countries) {'country': cc},
            ],
          }),
          cancelToken: cancelToken,
          options: Options(
            responseType: ResponseType.plain,
            headers: const {'Content-Type': 'application/json'},
          ),
        );
        if (startRes.statusCode != null &&
            startRes.statusCode! >= 200 &&
            startRes.statusCode! < 300 &&
            (startRes.data?.trim().startsWith('{') ?? false)) {
          final parsed = jsonDecode(startRes.data!) as Map<String, dynamic>;
          measurementId = parsed['id']?.toString();
        }
      } catch (_) {}

      // Real fallback to Globalping public API if upstream returns HTML/502
      if (measurementId == null || measurementId.isEmpty) {
        useGlobalpingFallback = true;
        final gpStart = await dio.post<String>(
          'https://api.globalping.io/v1/measurements',
          data: jsonEncode({
            'type': 'ping',
            'target': cleanTarget,
            'locations': [
              for (final cc in countries) {'country': cc, 'limit': 1},
            ],
            'measurementOptions': {'packets': 3},
          }),
          cancelToken: cancelToken,
          options: Options(
            responseType: ResponseType.plain,
            headers: const {'Content-Type': 'application/json'},
          ),
        );
        if (gpStart.statusCode != null &&
            gpStart.statusCode! >= 200 &&
            gpStart.statusCode! < 300 &&
            (gpStart.data?.trim().startsWith('{') ?? false)) {
          final parsed = jsonDecode(gpStart.data!) as Map<String, dynamic>;
          measurementId = parsed['id']?.toString();
        } else {
          return GlobalPingReport(
            target: cleanTarget,
            dataSource: 'api.globalping.io',
            error: '全球 Ping 服务暂不可用或限流 (HTTP ${gpStart.statusCode})',
            checkedAt: DateTime.now(),
          );
        }
      }

      if (measurementId == null || measurementId.isEmpty) {
        return GlobalPingReport(
          target: cleanTarget,
          dataSource: useGlobalpingFallback ? 'api.globalping.io' : base,
          error: '未获取到全球 Ping 任务 ID',
          checkedAt: DateTime.now(),
        );
      }

      final pollUrl = useGlobalpingFallback
          ? 'https://api.globalping.io/v1/measurements/$measurementId'
          : '$base/api/ping/result/$measurementId';

      Map<String, dynamic>? resultMap;
      for (var i = 0; i < 6; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        resultMap = await _getJsonMap(
          dio,
          pollUrl,
          cancelToken: cancelToken,
          retries: 0,
        );
        if (resultMap != null && resultMap['status'] == 'finished') break;
      }

      final probes = <GlobalPingProbeResult>[];
      if (resultMap != null && resultMap['results'] is List) {
        for (final entry in resultMap['results'] as List) {
          if (entry is! Map) continue;
          final probe = entry['probe'] is Map ? entry['probe'] as Map : const {};
          final res = entry['result'] is Map ? entry['result'] as Map : const {};
          final stats = res['stats'] is Map ? res['stats'] as Map : const {};
          probes.add(
            GlobalPingProbeResult(
              country: (probe['country'] ?? '').toString(),
              city: (probe['city'] ?? '').toString(),
              network: (probe['network'] ?? '').toString(),
              avgMs: (stats['avg'] as num?)?.toDouble(),
              minMs: (stats['min'] as num?)?.toDouble(),
              maxMs: (stats['max'] as num?)?.toDouble(),
              lossPercent: (stats['loss'] as num?)?.toDouble(),
              status: (res['status'] ?? 'finished').toString(),
            ),
          );
        }
      }
      return GlobalPingReport(
        target: cleanTarget,
        probes: probes,
        dataSource: useGlobalpingFallback ? 'api.globalping.io' : base,
        error: probes.isEmpty ? '全球 Ping 暂未返回探针结果' : null,
        checkedAt: DateTime.now(),
      );
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) rethrow;
      return GlobalPingReport(
        target: cleanTarget,
        dataSource: base,
        error: e.message ?? e.toString(),
        checkedAt: DateTime.now(),
      );
    } finally {
      dio.close(force: true);
    }
  }

  /// Queries third-party service operational statuses via `{base}/api/status/{id}`
  /// with automatic fallback to official public Statuspage `/api/v2/summary.json`.
  Future<List<ThirdPartyServiceStatus>> checkThirdPartyStatuses({
    String baseUrl = defaultDiagnosticsServiceUrl,
    required String proxyDirective,
    CancelToken? cancelToken,
  }) async {
    const catalog = [
      (
        id: '9',
        name: 'OpenAI',
        group: 'AI',
        summaryUrl: 'https://status.openai.com/api/v2/summary.json',
        pageUrl: 'https://status.openai.com/',
      ),
      (
        id: '4',
        name: 'Claude (Anthropic)',
        group: 'AI',
        summaryUrl: 'https://status.claude.com/api/v2/summary.json',
        pageUrl: 'https://status.claude.com/',
      ),
      (
        id: '5',
        name: 'Cursor',
        group: 'AI',
        summaryUrl: 'https://status.cursor.com/api/v2/summary.json',
        pageUrl: 'https://status.cursor.com/',
      ),
      (
        id: '0',
        name: 'Cloudflare',
        group: '云服务',
        summaryUrl: 'https://www.cloudflarestatus.com/api/v2/summary.json',
        pageUrl: 'https://www.cloudflarestatus.com/',
      ),
      (
        id: '19',
        name: 'GitHub',
        group: '开发',
        summaryUrl: 'https://www.githubstatus.com/api/v2/summary.json',
        pageUrl: 'https://www.githubstatus.com/',
      ),
      (
        id: '15',
        name: 'Vercel',
        group: '云服务',
        summaryUrl: 'https://www.vercel-status.com/api/v2/summary.json',
        pageUrl: 'https://www.vercel-status.com/',
      ),
      (
        id: '26',
        name: 'Discord',
        group: '社区',
        summaryUrl: 'https://discordstatus.com/api/v2/summary.json',
        pageUrl: 'https://discordstatus.com/',
      ),
      (
        id: '12',
        name: 'DigitalOcean',
        group: '云服务',
        summaryUrl: 'https://status.digitalocean.com/api/v2/summary.json',
        pageUrl: 'https://status.digitalocean.com/',
      ),
    ];

    final base = normalizeDiagnosticsBaseUrl(baseUrl);
    final dio = _buildDio(
      proxyDirective: proxyDirective,
      timeout: const Duration(seconds: 6),
    );
    try {
      return await Future.wait(
        catalog.map((svc) async {
          Map<String, dynamic>? payload = await _getJsonMap(
            dio,
            '$base/api/status/${svc.id}',
            cancelToken: cancelToken,
            retries: 0,
          );
          var source = base;
          if (payload == null) {
            payload = await _getJsonMap(
              dio,
              svc.summaryUrl,
              cancelToken: cancelToken,
              retries: 0,
            );
            source = Uri.parse(svc.summaryUrl).host;
          }
          if (payload == null) {
            return ThirdPartyServiceStatus(
              id: svc.id,
              name: svc.name,
              group: svc.group,
              indicator: 'unknown',
              description: '查询超时或不可达',
              pageUrl: svc.pageUrl,
              dataSource: source,
            );
          }
          final statusObj = payload['status'] is Map
              ? payload['status'] as Map
              : payload;
          return ThirdPartyServiceStatus(
            id: svc.id,
            name: svc.name,
            group: svc.group,
            indicator: (statusObj['indicator'] ?? 'unknown').toString(),
            description: (statusObj['description'] ?? '状态未知').toString(),
            pageUrl: svc.pageUrl,
            dataSource: source,
          );
        }),
      );
    } finally {
      dio.close(force: true);
    }
  }

  /// Checks TLS fingerprint endpoint on configured diagnostics service + local
  /// timezone/locale consistency against real detected exit geo.
  Future<EnvironmentConsistencyReport> checkEnvironmentConsistency({
    String baseUrl = defaultDiagnosticsServiceUrl,
    required String proxyDirective,
    OneIpProfile? exitProfile,
    required String deviceLocale,
    CancelToken? cancelToken,
  }) async {
    final now = DateTime.now();
    final base = normalizeDiagnosticsBaseUrl(baseUrl);
    final dio = _buildDio(
      proxyDirective: proxyDirective,
      timeout: const Duration(seconds: 6),
    );
    Map<String, dynamic>? tls;
    try {
      tls = await _getJsonMap(
        dio,
        '$base/api/browser/tls-fingerprint',
        cancelToken: cancelToken,
        retries: 0,
      );
    } finally {
      dio.close(force: true);
    }

    final notes = <String>[];
    final exitCc = exitProfile?.countryCode.toUpperCase();
    final localeLower = deviceLocale.toLowerCase();
    if (exitCc != null && exitCc.length == 2) {
      final isZhLocale = localeLower.startsWith('zh');
      if (isZhLocale && !{'CN', 'HK', 'TW', 'MO', 'SG'}.contains(exitCc)) {
        notes.add('本机语言为中文 ($deviceLocale)，而实测出口地区为 $exitCc（浏览器访问风控敏感站点时可能触发语言/时区差异提示）');
      } else {
        notes.add('语言与出口地区 ($exitCc) 无明显冲突');
      }
    } else {
      notes.add('尚未获取到出口地区，请先运行出口 IP 检测后再比对一致性');
    }
    notes.add('本机时区: ${now.timeZoneName} (UTC${now.timeZoneOffset.isNegative ? '' : '+'}${now.timeZoneOffset.inHours})');
    notes.add('WebRTC / Canvas / WebGL 浏览器级指纹依赖浏览器引擎，可点击下方按钮在浏览器检测模块完成完整验证');

    return EnvironmentConsistencyReport(
      deviceLocale: deviceLocale,
      deviceTimeZoneName: now.timeZoneName,
      deviceUtcOffset: now.timeZoneOffset,
      exitCountryCode: exitCc,
      exitTimezone: exitProfile?.timezone,
      tlsVersion: tls?['tlsVersion']?.toString(),
      tlsCipher: tls?['tlsCipher']?.toString(),
      ja3: tls?['ja3']?.toString(),
      ja4: tls?['ja4']?.toString(),
      notes: notes,
      checkedAt: now,
    );
  }
}

final oneIpDiagnosticsClient = OneIpDiagnosticsClient();
