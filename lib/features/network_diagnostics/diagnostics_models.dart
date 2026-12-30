import 'package:bett_box/cores/cores.dart';

/// Default upstream IP & network diagnostics service configured for VynBox.
const defaultDiagnosticsServiceUrl = 'https://ip.040130.xyz';

/// Preset identifier for diagnostics service selection (default `ip.040130.xyz`
/// or future self-hosted VynIP service).
enum DiagnosticsServicePreset {
  defaultOneIp,
  vynIpCustom;

  String label({required bool isZh}) => switch (this) {
    DiagnosticsServicePreset.defaultOneIp =>
      isZh ? '默认服务 (ip.040130.xyz)' : 'Default (ip.040130.xyz)',
    DiagnosticsServicePreset.vynIpCustom =>
      isZh ? 'VynIP / 自定义服务' : 'VynIP / Custom Service',
  };
}

/// Verified actual egress mode displayed on the Home Exit IP card.
/// Always reflects real network probing — never inferred from UI toggle or
/// selected-but-disconnected node state.
enum ActualEgressMode {
  localDirect,
  verifiedProxy,
  proxyFallbackLocal,
  networkOffline;

  String label({required bool isZh}) => switch (this) {
    ActualEgressMode.localDirect =>
      isZh ? '本地网络实际出口' : 'Local Network Exit',
    ActualEgressMode.verifiedProxy =>
      isZh ? '代理实际出口（已验证）' : 'Verified Proxy Exit',
    ActualEgressMode.proxyFallbackLocal =>
      isZh ? '代理出口异常 · 实测本地出口' : 'Proxy Unverified · Local Exit',
    ActualEgressMode.networkOffline =>
      isZh ? '网络异常 · 无法获取真实出口' : 'Network Offline / Unreachable',
  };

  String shortBadge({required bool isZh}) => switch (this) {
    ActualEgressMode.localDirect => isZh ? '本地出口' : 'Local',
    ActualEgressMode.verifiedProxy => isZh ? '代理出口' : 'Proxy',
    ActualEgressMode.proxyFallbackLocal => isZh ? '回退本地' : 'Fallback',
    ActualEgressMode.networkOffline => isZh ? '网络异常' : 'Offline',
  };
}

/// SharedPreferences keys for diagnostics settings and history.
const diagnosticsSettingsPrefKey = 'vynbox_diag_settings_v1';
const diagnosticsHistoryPrefKey = 'vynbox_diag_history_v1';

/// Network egress path selected by the user for diagnostics.
enum DiagnosticRouteMode {
  localDirect,
  currentProxy,
  specificNode,
  specificGroup,
  chainProxy;

  String label({required bool isZh}) => switch (this) {
    DiagnosticRouteMode.localDirect => isZh ? '本地直连' : 'Local Direct',
    DiagnosticRouteMode.currentProxy => isZh ? '当前代理' : 'Current Proxy',
    DiagnosticRouteMode.specificNode => isZh ? '指定节点' : 'Specific Node',
    DiagnosticRouteMode.specificGroup => isZh ? '指定策略组' : 'Policy Group',
    DiagnosticRouteMode.chainProxy => isZh ? '链式代理' : 'Chain Proxy',
  };
}

/// Transport mechanism used to guarantee true local-direct isolation (bypassing
/// system proxy, VPN, or TUN) without stopping or disrupting the running proxy.
enum DiagnosticDirectTransport {
  standardDirect,
  androidPhysicalBypass,
  coreDirectToolProxy,
  posixPhysicalInterface;
}

/// Native vs. broadcast IP determination based strictly on registry vs. geo.
enum IpBroadcastKind {
  nativeIp,
  broadcastIp,
  unknown;

  String label({required bool isZh}) => switch (this) {
    IpBroadcastKind.nativeIp => isZh ? '原生 IP' : 'Native IP',
    IpBroadcastKind.broadcastIp => isZh ? '广播 IP' : 'Broadcast IP',
    IpBroadcastKind.unknown => isZh ? '未知' : 'Unknown',
  };
}

/// Network usage classification derived strictly from verified API fields.
enum IpNetworkClass {
  residential,
  business,
  mobile,
  datacenter,
  cdn,
  publicService,
  unknown;

  String label({required bool isZh}) => switch (this) {
    IpNetworkClass.residential => isZh ? '家庭宽带' : 'Residential',
    IpNetworkClass.business => isZh ? '商业宽带 / ISP' : 'Business / ISP',
    IpNetworkClass.mobile => isZh ? '移动网络' : 'Mobile',
    IpNetworkClass.datacenter => isZh ? '数据中心' : 'Datacenter',
    IpNetworkClass.cdn => isZh ? 'CDN / 边缘节点' : 'CDN / Edge',
    IpNetworkClass.publicService => isZh ? '公共服务' : 'Public Service',
    IpNetworkClass.unknown => isZh ? '未知' : 'Unknown',
  };
}

/// Risk level bucket for numeric risk score (0–100, lower is cleaner).
enum DiagnosticRiskLevel {
  low,
  medium,
  high,
  veryHigh,
  unknown;

  String label({required bool isZh}) => switch (this) {
    DiagnosticRiskLevel.low => isZh ? '低风险' : 'Low Risk',
    DiagnosticRiskLevel.medium => isZh ? '中风险' : 'Medium Risk',
    DiagnosticRiskLevel.high => isZh ? '高风险' : 'High Risk',
    DiagnosticRiskLevel.veryHigh => isZh ? '极高风险' : 'Very High Risk',
    DiagnosticRiskLevel.unknown => isZh ? '未知' : 'Unknown',
  };

  static DiagnosticRiskLevel fromScore(int? score) {
    if (score == null) return DiagnosticRiskLevel.unknown;
    if (score >= 80) return DiagnosticRiskLevel.veryHigh;
    if (score >= 55) return DiagnosticRiskLevel.high;
    if (score >= 25) return DiagnosticRiskLevel.medium;
    return DiagnosticRiskLevel.low;
  }
}

/// Sanitizes and validates a user-supplied diagnostics service URL.
String normalizeDiagnosticsBaseUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return defaultDiagnosticsServiceUrl;
  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      (uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.host.isEmpty) {
    return defaultDiagnosticsServiceUrl;
  }
  final cleanPath = uri.path.endsWith('/')
      ? uri.path.substring(0, uri.path.length - 1)
      : uri.path;
  final portPart = uri.hasPort ? ':${uri.port}' : '';
  return '${uri.scheme}://${uri.host}$portPart$cleanPath';
}

/// Masks an IPv4 or IPv6 address for privacy display and safe export.
String maskIpAddress(String ip) {
  final trimmed = ip.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.contains('.')) {
    final parts = trimmed.split('.');
    if (parts.length == 4) {
      return '${parts[0]}.${parts[1]}.*.*';
    }
  }
  if (trimmed.contains(':')) {
    final parts = trimmed.split(':');
    if (parts.length >= 3) {
      return '${parts.first}:${parts[1]}:****:****';
    }
  }
  return '***';
}

/// Persisted user preferences for the Network Diagnostics Center.
class DiagnosticsSettings {
  final String serviceBaseUrl;
  final bool privacyNoticeAccepted;
  final bool maskSensitiveIp;
  final bool autoPeriodicCheck;
  final int periodicIntervalMinutes;

  const DiagnosticsSettings({
    this.serviceBaseUrl = defaultDiagnosticsServiceUrl,
    this.privacyNoticeAccepted = false,
    this.maskSensitiveIp = false,
    this.autoPeriodicCheck = false,
    this.periodicIntervalMinutes = 15,
  });

  DiagnosticsServicePreset get servicePreset =>
      normalizeDiagnosticsBaseUrl(serviceBaseUrl) == defaultDiagnosticsServiceUrl
      ? DiagnosticsServicePreset.defaultOneIp
      : DiagnosticsServicePreset.vynIpCustom;

  DiagnosticsSettings copyWith({
    String? serviceBaseUrl,
    bool? privacyNoticeAccepted,
    bool? maskSensitiveIp,
    bool? autoPeriodicCheck,
    int? periodicIntervalMinutes,
  }) {
    return DiagnosticsSettings(
      serviceBaseUrl: serviceBaseUrl ?? this.serviceBaseUrl,
      privacyNoticeAccepted:
          privacyNoticeAccepted ?? this.privacyNoticeAccepted,
      maskSensitiveIp: maskSensitiveIp ?? this.maskSensitiveIp,
      autoPeriodicCheck: autoPeriodicCheck ?? this.autoPeriodicCheck,
      periodicIntervalMinutes:
          periodicIntervalMinutes ?? this.periodicIntervalMinutes,
    );
  }

  Map<String, dynamic> toJson() => {
    'serviceBaseUrl': serviceBaseUrl,
    'privacyNoticeAccepted': privacyNoticeAccepted,
    'maskSensitiveIp': maskSensitiveIp,
    'autoPeriodicCheck': autoPeriodicCheck,
    'periodicIntervalMinutes': periodicIntervalMinutes,
  };

  factory DiagnosticsSettings.fromJson(Map<String, dynamic> json) {
    final interval = (json['periodicIntervalMinutes'] as num?)?.toInt() ?? 15;
    return DiagnosticsSettings(
      serviceBaseUrl: normalizeDiagnosticsBaseUrl(
        (json['serviceBaseUrl'] ?? defaultDiagnosticsServiceUrl).toString(),
      ),
      privacyNoticeAccepted: json['privacyNoticeAccepted'] == true,
      maskSensitiveIp: json['maskSensitiveIp'] == true,
      autoPeriodicCheck: json['autoPeriodicCheck'] == true,
      periodicIntervalMinutes: interval.clamp(5, 180),
    );
  }
}

/// Scenario suitability score returned by `/api/ip/profile/{ip}`.
class IpScenarioScore {
  final String key;
  final int? score;
  final String verdict;
  final List<String> reasons;

  const IpScenarioScore({
    required this.key,
    this.score,
    this.verdict = '',
    this.reasons = const [],
  });

  String label({required bool isZh}) => switch (key.toLowerCase()) {
    'tiktok' => 'TikTok',
    'ecommerce' => isZh ? '跨境电商' : 'E-Commerce',
    'social' => isZh ? '社交媒体' : 'Social',
    'payment' => isZh ? '支付风控' : 'Payment',
    'streaming' => isZh ? '流媒体' : 'Streaming',
    'ai' => isZh ? 'AI 服务' : 'AI Services',
    _ => key,
  };
}

/// BGP upstream peer entry from `/api/ip/network/{ip}`.
class BgpUpstreamPeer {
  final String asn;
  final String name;
  final double? sharePercent;
  final bool tier1;

  const BgpUpstreamPeer({
    required this.asn,
    required this.name,
    this.sharePercent,
    this.tier1 = false,
  });
}

/// Multi-source GeoIP record from `/api/ip/lookup/{ip}` or `/api/ip/profile/{ip}`.
class GeoSourceEntry {
  final String source;
  final String country;
  final String countryCode;
  final String region;
  final String city;

  const GeoSourceEntry({
    required this.source,
    this.country = '',
    this.countryCode = '',
    this.region = '',
    this.city = '',
  });
}

/// Complete real IP intelligence snapshot parsed from `one-ip` APIs.
class OneIpProfile {
  final String ip;
  final String country;
  final String countryCode;
  final String? registeredCountryCode;
  final String region;
  final String city;
  final double? latitude;
  final double? longitude;
  final String? timezone;
  final String isp;
  final String asOrganization;
  final int? asn;
  final String? asnDomain;
  final String? asnRegistry;
  final String? cidr;
  final String? rdns;
  final String? rpki;
  final IpBroadcastKind broadcastKind;
  final IpNetworkClass networkClass;
  final bool? isStaticIsp;
  final int? riskScore;
  final int? purityScore;
  final int? trustScore;
  final int? fraudScore;
  final String? fraudLevel;
  final int abuseHitsCount;
  final bool? isProxy;
  final bool? isVpn;
  final bool? isTor;
  final bool? isRelay;
  final bool? isAbuser;
  final bool? isDatacenter;
  final bool? isMobile;
  final bool? isResidential;
  final bool? isResidentialProxy;
  final String? vpnProvider;
  final String? datacenterName;
  final int? aiObservedClaudeScore;
  final int? aiObservedGptScore;
  final List<IpScenarioScore> scenarios;
  final List<GeoSourceEntry> geoSources;
  final List<BgpUpstreamPeer> bgpUpstreams;

  // Execution metadata (mandatory per VynBox multi-core honesty contract)
  final CoreKind? coreKind;
  final DiagnosticRouteMode routeMode;
  final String routeLabel;
  final int? latencyMs;
  final String? ipv4Address;
  final String? ipv6Address;
  final DateTime checkedAt;
  final String dataSource;

  const OneIpProfile({
    required this.ip,
    this.country = '',
    this.countryCode = '',
    this.registeredCountryCode,
    this.region = '',
    this.city = '',
    this.latitude,
    this.longitude,
    this.timezone,
    this.isp = '',
    this.asOrganization = '',
    this.asn,
    this.asnDomain,
    this.asnRegistry,
    this.cidr,
    this.rdns,
    this.rpki,
    this.broadcastKind = IpBroadcastKind.unknown,
    this.networkClass = IpNetworkClass.unknown,
    this.isStaticIsp,
    this.riskScore,
    this.purityScore,
    this.trustScore,
    this.fraudScore,
    this.fraudLevel,
    this.abuseHitsCount = 0,
    this.isProxy,
    this.isVpn,
    this.isTor,
    this.isRelay,
    this.isAbuser,
    this.isDatacenter,
    this.isMobile,
    this.isResidential,
    this.isResidentialProxy,
    this.vpnProvider,
    this.datacenterName,
    this.aiObservedClaudeScore,
    this.aiObservedGptScore,
    this.scenarios = const [],
    this.geoSources = const [],
    this.bgpUpstreams = const [],
    this.coreKind,
    this.routeMode = DiagnosticRouteMode.currentProxy,
    this.routeLabel = '',
    this.latencyMs,
    this.ipv4Address,
    this.ipv6Address,
    required this.checkedAt,
    this.dataSource = defaultDiagnosticsServiceUrl,
  });

  DiagnosticRiskLevel get riskLevel => DiagnosticRiskLevel.fromScore(riskScore);

  String get asnLabel => asn != null ? 'AS$asn' : '';

  String get locationText => [
    country,
    if (region.isNotEmpty && region != country) region,
    if (city.isNotEmpty && city != region && city != country) city,
  ].where((e) => e.trim().isNotEmpty).join(' · ');

  String displayIp({required bool masked}) => masked ? maskIpAddress(ip) : ip;

  /// Parses `/api/me` or `/api/geoip/{ip}` minimal JSON response.
  factory OneIpProfile.fromMeJson(
    Map<String, dynamic> json, {
    CoreKind? coreKind,
    DiagnosticRouteMode routeMode = DiagnosticRouteMode.currentProxy,
    String routeLabel = '',
    int? latencyMs,
    String dataSource = defaultDiagnosticsServiceUrl,
  }) {
    final ip = (json['ip'] ?? '').toString().trim();
    final cc = (json['country_code'] ?? json['countryCode'] ?? '')
        .toString()
        .trim()
        .toUpperCase();
    return OneIpProfile(
      ip: ip,
      country: (json['country'] ?? '').toString().trim(),
      countryCode: cc,
      region: (json['region'] ?? '').toString().trim(),
      city: (json['city'] ?? '').toString().trim(),
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
      isp: (json['isp'] ?? '').toString().trim(),
      asOrganization: (json['isp'] ?? '').toString().trim(),
      asn: _parseInt(json['asn']),
      coreKind: coreKind,
      routeMode: routeMode,
      routeLabel: routeLabel,
      latencyMs: latencyMs,
      ipv4Address: ip.contains('.') ? ip : null,
      ipv6Address: ip.contains(':') ? ip : null,
      checkedAt: DateTime.now(),
      dataSource: dataSource,
    );
  }

  /// Parses the full `/api/ip/profile/{ip}` JSON response without fabricating
  /// missing fields (absent indicators stay `null` / `unknown`).
  ///
  /// Enforces strict 1:1 IP binding: if [base] carries a detected public IP and
  /// [json] reports a *different* IP address, mismatched quality fields are
  /// rejected so purity/risk/network-type never belong to another IP.
  factory OneIpProfile.fromProfileJson(
    Map<String, dynamic> json, {
    OneIpProfile? base,
    List<BgpUpstreamPeer> bgpUpstreams = const [],
    List<GeoSourceEntry> extraGeoSources = const [],
    CoreKind? coreKind,
    DiagnosticRouteMode? routeMode,
    String? routeLabel,
    int? latencyMs,
    String? ipv4Address,
    String? ipv6Address,
    String? dataSource,
  }) {
    final jsonIp = (json['ip'] ?? '').toString().trim();
    final baseIp = (base?.ip ?? '').trim();
    if (baseIp.isNotEmpty && jsonIp.isNotEmpty && jsonIp != baseIp) {
      // Strict IP-binding guard: reject mismatched quality payload.
      return base!.copyWith(
        coreKind: coreKind ?? base.coreKind,
        routeMode: routeMode ?? base.routeMode,
        routeLabel: routeLabel ?? base.routeLabel,
        latencyMs: latencyMs ?? base.latencyMs,
        ipv4Address: ipv4Address ?? base.ipv4Address,
        ipv6Address: ipv6Address ?? base.ipv6Address,
      );
    }
    final ip = _firstNonEmpty([
      jsonIp,
      baseIp,
    ]);
    final countryCode = _firstNonEmpty([
      json['countryCode']?.toString(),
      json['country_code']?.toString(),
      base?.countryCode,
    ]).toUpperCase();
    final regCcRaw = (json['registered_country_code'] ??
            (json['asn_info'] is Map
                ? (json['asn_info'] as Map)['registry_country']
                : null))
        ?.toString()
        .trim()
        .toUpperCase();
    final registeredCountryCode =
        (regCcRaw != null && regCcRaw.length == 2) ? regCcRaw : null;

    // Determine Native vs. Broadcast IP strictly when both 2-letter codes exist.
    final IpBroadcastKind broadcastKind;
    if (countryCode.length == 2 && registeredCountryCode != null) {
      final normGeo = countryCode == 'UK' ? 'GB' : countryCode;
      final normReg = registeredCountryCode == 'UK' ? 'GB' : registeredCountryCode;
      broadcastKind = normGeo == normReg
          ? IpBroadcastKind.nativeIp
          : IpBroadcastKind.broadcastIp;
    } else {
      broadcastKind = IpBroadcastKind.unknown;
    }

    final isResidential = _asNullableBool(json['isResidential']);
    final isMobile = _asNullableBool(json['is_mobile']);
    final isDatacenter = _asNullableBool(json['is_datacenter']);
    final isPublicService = _asNullableBool(json['is_public_service']);
    final netTypeRaw = (json['network_type'] ?? '').toString().toLowerCase().trim();
    final asnKindRaw = (json['asn_kind'] ?? json['company_type'] ?? '')
        .toString()
        .toLowerCase()
        .trim();

    final IpNetworkClass networkClass;
    if (isMobile == true || netTypeRaw == 'mobile' || asnKindRaw == 'mobile') {
      networkClass = IpNetworkClass.mobile;
    } else if (isResidential == true || netTypeRaw == 'residential') {
      networkClass = IpNetworkClass.residential;
    } else if (asnKindRaw == 'cdn' || netTypeRaw == 'cdn') {
      networkClass = IpNetworkClass.cdn;
    } else if (isPublicService == true || netTypeRaw == 'public') {
      networkClass = IpNetworkClass.publicService;
    } else if (isDatacenter == true ||
        netTypeRaw == 'hosting' ||
        netTypeRaw == 'datacenter' ||
        asnKindRaw == 'hosting') {
      networkClass = IpNetworkClass.datacenter;
    } else if (netTypeRaw == 'business' ||
        netTypeRaw == 'isp' ||
        asnKindRaw == 'isp' ||
        asnKindRaw == 'business' ||
        asnKindRaw == 'transit' ||
        asnKindRaw == 'nsp') {
      networkClass = IpNetworkClass.business;
    } else {
      networkClass = IpNetworkClass.unknown;
    }

    // Static ISP attribute: only mark true/false when there is reliable signal
    // (explicit ISP/business non-mobile non-datacenter); otherwise unknown (null).
    final bool? isStaticIsp;
    if (isDatacenter == true || isMobile == true) {
      isStaticIsp = false;
    } else if (asnKindRaw == 'isp' &&
        (netTypeRaw == 'business' || netTypeRaw == 'isp' || isResidential == true)) {
      isStaticIsp = true;
    } else {
      isStaticIsp = null;
    }

    final riskMap = json['risk'] is Map ? json['risk'] as Map : null;
    final purityMap = json['purity'] is Map ? json['purity'] as Map : null;
    final fraudMap = json['fraud'] is Map ? json['fraud'] as Map : null;
    final asnInfo = json['asn_info'] is Map ? json['asn_info'] as Map : null;
    final routingMap = json['routing'] is Map ? json['routing'] as Map : null;
    final aiMap = json['ai_observed'] is Map ? json['ai_observed'] as Map : null;

    int? parseAiScore(String key) {
      if (aiMap == null || aiMap[key] is! Map) return null;
      final sub = aiMap[key] as Map;
      final ipNode = sub['ip'] is Map ? sub['ip'] as Map : null;
      final asnNode = sub['asn'] is Map ? sub['asn'] as Map : null;
      return _parseInt(ipNode?['score'] ?? asnNode?['score']);
    }

    final scenarios = <IpScenarioScore>[];
    if (json['scenarios'] is List) {
      for (final item in json['scenarios'] as List) {
        if (item is Map) {
          scenarios.add(
            IpScenarioScore(
              key: (item['key'] ?? '').toString(),
              score: _parseInt(item['score']),
              verdict: (item['verdict'] ?? '').toString(),
              reasons: item['reasons'] is List
                  ? (item['reasons'] as List).map((e) => e.toString()).toList()
                  : const [],
            ),
          );
        }
      }
    }

    final geoSources = <GeoSourceEntry>[...extraGeoSources];
    if (geoSources.isEmpty && json['geo_sources'] is List) {
      for (final item in json['geo_sources'] as List) {
        if (item is Map) {
          geoSources.add(
            GeoSourceEntry(
              source: (item['src'] ?? item['source'] ?? '').toString(),
              country: (item['country'] ?? '').toString(),
              countryCode:
                  (item['country_code'] ?? '').toString().toUpperCase(),
              region: (item['region'] ?? '').toString(),
              city: (item['city'] ?? '').toString(),
            ),
          );
        }
      }
    }

    final abuseHits = json['abuse_hits'] is List
        ? (json['abuse_hits'] as List).length
        : (_parseInt(fraudMap?['hits']) ?? 0);

    return OneIpProfile(
      ip: ip,
      country: _firstNonEmpty([json['country']?.toString(), base?.country]),
      countryCode: countryCode,
      registeredCountryCode: registeredCountryCode,
      region: _firstNonEmpty([json['region']?.toString(), base?.region]),
      city: _firstNonEmpty([json['city']?.toString(), base?.city]),
      latitude: (json['latitude'] as num?)?.toDouble() ?? base?.latitude,
      longitude: (json['longitude'] as num?)?.toDouble() ?? base?.longitude,
      timezone: json['timezone']?.toString(),
      isp: _firstNonEmpty([
        json['isp']?.toString(),
        json['asOrganization']?.toString(),
        base?.isp,
      ]),
      asOrganization: _firstNonEmpty([
        json['asOrganization']?.toString(),
        json['company_name']?.toString(),
        json['isp']?.toString(),
        base?.asOrganization,
      ]),
      asn: _parseInt(json['asn']) ?? base?.asn,
      asnDomain: asnInfo?['domain']?.toString(),
      asnRegistry: asnInfo?['registry']?.toString(),
      cidr: (json['cidr'] ?? routingMap?['prefix'])?.toString(),
      rdns: json['rdns']?.toString(),
      rpki: (json['rpki_status'] ?? json['rpki'] ?? routingMap?['rpki'])
          ?.toString(),
      broadcastKind: broadcastKind,
      networkClass: networkClass,
      isStaticIsp: isStaticIsp,
      riskScore: _parseInt(riskMap?['score']),
      purityScore: _parseInt(purityMap?['score']),
      trustScore: _parseInt(json['trust_score']),
      fraudScore: _parseInt(fraudMap?['score']),
      fraudLevel: fraudMap?['level']?.toString(),
      abuseHitsCount: abuseHits,
      isProxy: _asNullableBool(json['is_proxy']),
      isVpn: _asNullableBool(json['is_vpn']),
      isTor: _asNullableBool(json['is_tor']),
      isRelay: _asNullableBool(json['is_relay']),
      isAbuser: _asNullableBool(json['is_abuser']),
      isDatacenter: isDatacenter,
      isMobile: isMobile,
      isResidential: isResidential,
      isResidentialProxy: _asNullableBool(json['is_residential_proxy']),
      vpnProvider: json['vpn_provider']?.toString(),
      datacenterName: json['datacenter_name']?.toString(),
      aiObservedClaudeScore: parseAiScore('claude'),
      aiObservedGptScore: parseAiScore('gpt'),
      scenarios: scenarios,
      geoSources: geoSources,
      bgpUpstreams: bgpUpstreams,
      coreKind: coreKind ?? base?.coreKind,
      routeMode: routeMode ?? base?.routeMode ?? DiagnosticRouteMode.currentProxy,
      routeLabel: routeLabel ?? base?.routeLabel ?? '',
      latencyMs: latencyMs ?? base?.latencyMs,
      ipv4Address: ipv4Address ?? base?.ipv4Address ?? (ip.contains('.') ? ip : null),
      ipv6Address: ipv6Address ?? base?.ipv6Address ?? (ip.contains(':') ? ip : null),
      checkedAt: DateTime.now(),
      dataSource: dataSource ?? base?.dataSource ?? defaultDiagnosticsServiceUrl,
    );
  }

  OneIpProfile copyWith({
    CoreKind? coreKind,
    DiagnosticRouteMode? routeMode,
    String? routeLabel,
    int? latencyMs,
    String? ipv4Address,
    String? ipv6Address,
    List<BgpUpstreamPeer>? bgpUpstreams,
    List<GeoSourceEntry>? geoSources,
  }) {
    return OneIpProfile(
      ip: ip,
      country: country,
      countryCode: countryCode,
      registeredCountryCode: registeredCountryCode,
      region: region,
      city: city,
      latitude: latitude,
      longitude: longitude,
      timezone: timezone,
      isp: isp,
      asOrganization: asOrganization,
      asn: asn,
      asnDomain: asnDomain,
      asnRegistry: asnRegistry,
      cidr: cidr,
      rdns: rdns,
      rpki: rpki,
      broadcastKind: broadcastKind,
      networkClass: networkClass,
      isStaticIsp: isStaticIsp,
      riskScore: riskScore,
      purityScore: purityScore,
      trustScore: trustScore,
      fraudScore: fraudScore,
      fraudLevel: fraudLevel,
      abuseHitsCount: abuseHitsCount,
      isProxy: isProxy,
      isVpn: isVpn,
      isTor: isTor,
      isRelay: isRelay,
      isAbuser: isAbuser,
      isDatacenter: isDatacenter,
      isMobile: isMobile,
      isResidential: isResidential,
      isResidentialProxy: isResidentialProxy,
      vpnProvider: vpnProvider,
      datacenterName: datacenterName,
      aiObservedClaudeScore: aiObservedClaudeScore,
      aiObservedGptScore: aiObservedGptScore,
      scenarios: scenarios,
      geoSources: geoSources ?? this.geoSources,
      bgpUpstreams: bgpUpstreams ?? this.bgpUpstreams,
      coreKind: coreKind ?? this.coreKind,
      routeMode: routeMode ?? this.routeMode,
      routeLabel: routeLabel ?? this.routeLabel,
      latencyMs: latencyMs ?? this.latencyMs,
      ipv4Address: ipv4Address ?? this.ipv4Address,
      ipv6Address: ipv6Address ?? this.ipv6Address,
      checkedAt: checkedAt,
      dataSource: dataSource,
    );
  }

  Map<String, dynamic> toSummaryJson({bool maskIp = false}) => {
    'ip': displayIp(masked: maskIp),
    'country': country,
    'countryCode': countryCode,
    'region': region,
    'city': city,
    'isp': isp,
    'asn': asnLabel,
    'broadcastKind': broadcastKind.name,
    'networkClass': networkClass.name,
    'riskScore': riskScore,
    'purityScore': purityScore,
    'core': coreKind?.displayName ?? '',
    'routeMode': routeMode.name,
    'routeLabel': routeLabel,
    'latencyMs': latencyMs,
    'checkedAt': checkedAt.toIso8601String(),
    'dataSource': dataSource,
  };
}

/// One hop in a chain-proxy visualization.
class ChainHopNode {
  final String role;
  final String name;
  final String protocol;
  final String server;
  final bool isConfiguredPathOnly;
  final String? verifiedExitIp;
  final String? countryCode;
  final String? isp;
  final int? latencyMs;
  final String note;

  const ChainHopNode({
    required this.role,
    required this.name,
    this.protocol = '',
    this.server = '',
    this.isConfiguredPathOnly = true,
    this.verifiedExitIp,
    this.countryCode,
    this.isp,
    this.latencyMs,
    this.note = '',
  });
}

/// Result of inspecting a proxy chain (configured hops + real final exit check).
class ChainProxyInspectionReport {
  final List<ChainHopNode> hops;
  final OneIpProfile? finalLandingProfile;
  final CoreKind activeCore;
  final DateTime checkedAt;
  final String? warning;
  final String? error;

  const ChainProxyInspectionReport({
    required this.hops,
    this.finalLandingProfile,
    required this.activeCore,
    required this.checkedAt,
    this.warning,
    this.error,
  });

  bool get hasMultiHop => hops.length >= 4; // Local -> Relay -> Landing -> Target
}

/// Real accessibility check result for an AI or Streaming service.
class ServiceReachabilityItem {
  final String id;
  final String name;
  final String category; // 'ai' | 'streaming' | 'site'
  final bool? accessible; // null = unknown / inconclusive
  final String statusText;
  final String region;
  final int? latencyMs;
  final String? egressIp;
  final String detail;

  const ServiceReachabilityItem({
    required this.id,
    required this.name,
    required this.category,
    this.accessible,
    required this.statusText,
    this.region = '',
    this.latencyMs,
    this.egressIp,
    this.detail = '',
  });
}

/// Complete quality report for a single proxy node (Entry Point #2).
class NodeQualityReport {
  final String nodeName;
  final String nodeType;
  final CoreKind activeCore;
  final DiagnosticRouteMode routeMode;
  final OneIpProfile? profile;
  final List<ServiceReachabilityItem> aiChecks;
  final List<ServiceReachabilityItem> streamingChecks;
  final int? avgLatencyMs;
  final double? packetLossPercent;
  final ChainProxyInspectionReport? chainReport;
  final DateTime checkedAt;
  final String? error;
  final String? limitationNote;

  const NodeQualityReport({
    required this.nodeName,
    this.nodeType = '',
    required this.activeCore,
    required this.routeMode,
    this.profile,
    this.aiChecks = const [],
    this.streamingChecks = const [],
    this.avgLatencyMs,
    this.packetLossPercent,
    this.chainReport,
    required this.checkedAt,
    this.error,
    this.limitationNote,
  });

  bool get isOk => error == null && profile != null;
}

/// Direct vs. Proxy dual-egress comparison.
class DualEgressComparison {
  final OneIpProfile? directExit;
  final OneIpProfile? proxyExit;
  final String? directError;
  final String? proxyError;
  final bool proxyEnabled;
  final DateTime checkedAt;

  const DualEgressComparison({
    this.directExit,
    this.proxyExit,
    this.directError,
    this.proxyError,
    this.proxyEnabled = true,
    required this.checkedAt,
  });

  bool get isSplitExit =>
      proxyEnabled &&
      directExit != null &&
      proxyExit != null &&
      directExit!.ip.isNotEmpty &&
      proxyExit!.ip.isNotEmpty &&
      directExit!.ip != proxyExit!.ip;

  /// Honest comparison conclusion: NEVER reports "出口相同" when proxy is not
  /// enabled or when only one path produced a result.
  String conclusionLabel({required bool isZh}) {
    if (!proxyEnabled) {
      if (directExit != null) {
        return isZh ? '代理未启用' : 'Proxy Not Enabled';
      }
      return isZh ? '代理未启用 · 本地直连不可达' : 'Proxy Off · Direct Unreachable';
    }
    if (proxyExit == null && directExit != null) {
      return isZh ? '代理出口不可达（仅本地直连可用）' : 'Proxy Unreachable (Direct Only)';
    }
    if (directExit == null && proxyExit != null) {
      return isZh ? '本地直连不可达（仅代理出口可用）' : 'Direct Unreachable (Proxy Only)';
    }
    if (directExit == null && proxyExit == null) {
      return isZh ? '直连与代理均不可达' : 'Both Paths Unreachable';
    }
    if (isSplitExit) {
      return isZh ? '已生效（直连与代理出口已隔离）' : 'Active (Direct & Proxy Isolated)';
    }
    return isZh ? '出口相同（代理未分流或直连未绕过）' : 'Same Exit IP';
  }
}

/// DNS leak & resolver probe result.
class DnsLeakReport {
  final List<String> systemResolvedIps;
  final String? directExitIp;
  final String? proxyExitIp;
  final String? cloudflareColoDirect;
  final String? cloudflareColoProxy;
  final bool? potentialLeak;
  final String summary;
  final String detail;
  final DateTime checkedAt;

  const DnsLeakReport({
    this.systemResolvedIps = const [],
    this.directExitIp,
    this.proxyExitIp,
    this.cloudflareColoDirect,
    this.cloudflareColoProxy,
    this.potentialLeak,
    required this.summary,
    this.detail = '',
    required this.checkedAt,
  });
}

/// IPv4 / IPv6 dual-stack test result.
class Ipv6CheckReport {
  final bool ipv4Reachable;
  final String? ipv4Address;
  final int? ipv4LatencyMs;
  final bool ipv6Reachable;
  final String? ipv6Address;
  final int? ipv6LatencyMs;
  final DateTime checkedAt;

  const Ipv6CheckReport({
    required this.ipv4Reachable,
    this.ipv4Address,
    this.ipv4LatencyMs,
    required this.ipv6Reachable,
    this.ipv6Address,
    this.ipv6LatencyMs,
    required this.checkedAt,
  });
}

/// Global Ping probe item from `one-ip` / Globalping.
class GlobalPingProbeResult {
  final String country;
  final String city;
  final String network;
  final double? avgMs;
  final double? minMs;
  final double? maxMs;
  final double? lossPercent;
  final String status;

  const GlobalPingProbeResult({
    required this.country,
    required this.city,
    this.network = '',
    this.avgMs,
    this.minMs,
    this.maxMs,
    this.lossPercent,
    this.status = 'finished',
  });
}

/// Global Ping aggregate report.
class GlobalPingReport {
  final String target;
  final List<GlobalPingProbeResult> probes;
  final String dataSource;
  final String? error;
  final DateTime checkedAt;

  const GlobalPingReport({
    required this.target,
    this.probes = const [],
    required this.dataSource,
    this.error,
    required this.checkedAt,
  });
}

/// WHOIS / RDAP + ASN lookup report.
class WhoisAsnReport {
  final String query;
  final String kind; // 'ip' | 'domain' | 'asn'
  final String? handle;
  final String? name;
  final String? registrarOrRegistry;
  final String? country;
  final String? cidr;
  final String? rpki;
  final List<String> nameservers;
  final List<String> events;
  final List<BgpUpstreamPeer> bgpUpstreams;
  final String rawSnippet;
  final String dataSource;
  final String? error;
  final DateTime checkedAt;

  const WhoisAsnReport({
    required this.query,
    required this.kind,
    this.handle,
    this.name,
    this.registrarOrRegistry,
    this.country,
    this.cidr,
    this.rpki,
    this.nameservers = const [],
    this.events = const [],
    this.bgpUpstreams = const [],
    this.rawSnippet = '',
    required this.dataSource,
    this.error,
    required this.checkedAt,
  });
}

/// Third-party service status item (`/api/status/{id}` + official Statuspage fallback).
class ThirdPartyServiceStatus {
  final String id;
  final String name;
  final String group;
  final String indicator; // 'none' | 'minor' | 'major' | 'critical' | 'unknown'
  final String description;
  final String pageUrl;
  final String dataSource;

  const ThirdPartyServiceStatus({
    required this.id,
    required this.name,
    required this.group,
    required this.indicator,
    required this.description,
    required this.pageUrl,
    required this.dataSource,
  });
}

/// Real timed speed & jitter probe result.
class SpeedProbeReport {
  final double? downloadMbps;
  final int bytesTransferred;
  final int? avgLatencyMs;
  final int? jitterMs;
  final double? lossPercent;
  final String endpoint;
  final String? error;
  final DateTime checkedAt;

  const SpeedProbeReport({
    this.downloadMbps,
    this.bytesTransferred = 0,
    this.avgLatencyMs,
    this.jitterMs,
    this.lossPercent,
    this.endpoint = '',
    this.error,
    required this.checkedAt,
  });
}

/// Browser environment & TLS fingerprint consistency report.
class EnvironmentConsistencyReport {
  final String deviceLocale;
  final String deviceTimeZoneName;
  final Duration deviceUtcOffset;
  final String? exitCountryCode;
  final String? exitTimezone;
  final String? tlsVersion;
  final String? tlsCipher;
  final String? ja3;
  final String? ja4;
  final List<String> notes;
  final DateTime checkedAt;

  const EnvironmentConsistencyReport({
    required this.deviceLocale,
    required this.deviceTimeZoneName,
    required this.deviceUtcOffset,
    this.exitCountryCode,
    this.exitTimezone,
    this.tlsVersion,
    this.tlsCipher,
    this.ja3,
    this.ja4,
    this.notes = const [],
    required this.checkedAt,
  });
}

/// Serializable diagnostic history entry persisted locally (never uploads secrets).
class DiagnosticHistoryEntry {
  final String id;
  final String kind;
  final String title;
  final String exitIp;
  final String region;
  final String coreName;
  final String routeLabel;
  final String summary;
  final DateTime timestamp;

  const DiagnosticHistoryEntry({
    required this.id,
    required this.kind,
    required this.title,
    required this.exitIp,
    required this.region,
    required this.coreName,
    required this.routeLabel,
    required this.summary,
    required this.timestamp,
  });

  Map<String, dynamic> toJson({bool maskIp = false}) => {
    'id': id,
    'kind': kind,
    'title': title,
    'exitIp': maskIp ? maskIpAddress(exitIp) : exitIp,
    'region': region,
    'coreName': coreName,
    'routeLabel': routeLabel,
    'summary': summary,
    'timestamp': timestamp.toIso8601String(),
  };

  factory DiagnosticHistoryEntry.fromJson(Map<String, dynamic> json) {
    return DiagnosticHistoryEntry(
      id: (json['id'] ?? '').toString(),
      kind: (json['kind'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      exitIp: (json['exitIp'] ?? '').toString(),
      region: (json['region'] ?? '').toString(),
      coreName: (json['coreName'] ?? '').toString(),
      routeLabel: (json['routeLabel'] ?? '').toString(),
      summary: (json['summary'] ?? '').toString(),
      timestamp:
          DateTime.tryParse((json['timestamp'] ?? '').toString()) ??
          DateTime.now(),
    );
  }
}

String _firstNonEmpty(List<String?> candidates) {
  for (final c in candidates) {
    final s = c?.trim() ?? '';
    if (s.isNotEmpty) return s;
  }
  return '';
}

int? _parseInt(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.round();
  if (v is String) {
    final cleaned = v.trim().replaceFirst(RegExp(r'^AS', caseSensitive: false), '');
    return int.tryParse(cleaned);
  }
  return null;
}

bool? _asNullableBool(dynamic v) {
  if (v is bool) return v;
  if (v is String) {
    final l = v.trim().toLowerCase();
    if (l == 'true') return true;
    if (l == 'false') return false;
  }
  return null;
}
