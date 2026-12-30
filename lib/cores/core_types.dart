import 'package:flutter/foundation.dart';

/// Supported and planned proxy core identifiers in VynBox.
enum CoreKind {
  mihomo('mihomo', 'Mihomo'),
  mihomoSmart('mihomo-smart', 'Mihomo Smart'),
  singBox('sing-box', 'sing-box'),
  xray('xray-core', 'Xray-core'),
  concord('concord', 'Concord');

  final String id;
  final String displayName;

  const CoreKind(this.id, this.displayName);

  bool get isMihomoFamily => this == mihomo || this == mihomoSmart;

  static CoreKind? fromId(String? value) {
    if (value == null) return null;
    for (final kind in values) {
      if (kind.id == value || kind.name == value) {
        return kind;
      }
    }
    return null;
  }
}

/// Release channel preference for core updates.
enum CoreChannel {
  stable('stable'),
  beta('beta');

  final String id;

  const CoreChannel(this.id);

  static CoreChannel fromId(String? value) {
    return value == beta.id ? beta : stable;
  }
}

/// Configuration adaptation strategy for multi-core engines.
enum CoreConfigMode {
  /// Translate unified Clash/Mihomo YAML profiles to target core JSON automatically.
  unified('unified'),

  /// Load target core's native JSON/YAML configuration directly after validation.
  native('native');

  final String id;

  const CoreConfigMode(this.id);

  static CoreConfigMode fromId(String? value) {
    return value == native.id ? native : unified;
  }
}

/// Real integration maturity of each core in the current VynBox build.
enum CoreIntegrationStatus {
  /// Default built-in core (ordinary Mihomo).
  activeBuiltIn,

  /// Supported optional variant in Phase 3 (Mihomo Smart on desktop; Android requires bundled lib).
  optionalReady,

  /// Planned for Phase 4 (sing-box / Xray-core) — read-only in Phase 3.
  plannedPhase4,

  /// Experimental core planned for Phase 6 (Concord) — read-only in Phase 3.
  experimentalPhase6,
}

/// Authoritative capability declaration for a proxy core.
@immutable
class CoreCapability {
  final CoreKind kind;
  final CoreIntegrationStatus status;
  final bool isVariantOfMihomo;
  final String upstreamRepo;
  final String license;
  final String verifiedUpstreamVersion;
  final bool supportsSmartGroup;
  final bool supportsRuleProviders;
  final bool supportsDialerProxy;
  final bool supportsLegacyRelayGroup;
  final bool supportsTun;
  final bool supportsNativeIpc;
  final List<String> protocols;

  const CoreCapability({
    required this.kind,
    required this.status,
    required this.isVariantOfMihomo,
    required this.upstreamRepo,
    required this.license,
    required this.verifiedUpstreamVersion,
    required this.supportsSmartGroup,
    required this.supportsRuleProviders,
    required this.supportsDialerProxy,
    required this.supportsLegacyRelayGroup,
    required this.supportsTun,
    required this.supportsNativeIpc,
    required this.protocols,
  });

  bool get isSelectable =>
      status == CoreIntegrationStatus.activeBuiltIn ||
      status == CoreIntegrationStatus.optionalReady;

  bool get isSelectableInPhase3 => isSelectable;
}

/// A verified core binary record (bundled, imported, or archived in history).
@immutable
class CoreBinaryRecord {
  final String id;
  final CoreKind kind;
  final String version;
  final CoreChannel channel;
  final String filePath;
  final String sha256;
  final int sizeBytes;
  final DateTime installedAt;
  final bool isBundled;
  final String sourceNote;

  const CoreBinaryRecord({
    required this.id,
    required this.kind,
    required this.version,
    required this.channel,
    required this.filePath,
    required this.sha256,
    required this.sizeBytes,
    required this.installedAt,
    this.isBundled = false,
    this.sourceNote = '',
  });

  String get shortSha256 =>
      sha256.length >= 12 ? sha256.substring(0, 12) : sha256;

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.id,
    'version': version,
    'channel': channel.id,
    'filePath': filePath,
    'sha256': sha256,
    'sizeBytes': sizeBytes,
    'installedAt': installedAt.toUtc().toIso8601String(),
    'isBundled': isBundled,
    'sourceNote': sourceNote,
  };

  factory CoreBinaryRecord.fromJson(Map<String, dynamic> json) {
    return CoreBinaryRecord(
      id: json['id'] as String? ?? '',
      kind: CoreKind.fromId(json['kind'] as String?) ?? CoreKind.mihomo,
      version: json['version'] as String? ?? 'unknown',
      channel: CoreChannel.fromId(json['channel'] as String?),
      filePath: json['filePath'] as String? ?? '',
      sha256: (json['sha256'] as String? ?? '').toLowerCase(),
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      installedAt:
          DateTime.tryParse(json['installedAt'] as String? ?? '')?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      isBundled: json['isBundled'] == true,
      sourceNote: json['sourceNote'] as String? ?? '',
    );
  }
}

/// Real structural compatibility analysis result for a profile against a core.
@immutable
class CoreCompatibilityReport {
  final CoreKind targetCore;
  final bool compatible;
  final List<String> errors;
  final List<String> warnings;
  final List<String> detectedSmartGroups;
  final List<String> detectedLegacyRelayGroups;
  final List<String> detectedGroupDialerProxy;

  const CoreCompatibilityReport({
    required this.targetCore,
    required this.compatible,
    this.errors = const [],
    this.warnings = const [],
    this.detectedSmartGroups = const [],
    this.detectedLegacyRelayGroups = const [],
    this.detectedGroupDialerProxy = const [],
  });
}

/// Result of attempting to switch or roll back a core.
@immutable
class CoreSwitchResult {
  final bool success;
  final bool rolledBack;
  final CoreKind activeCore;
  final String message;
  final CoreCompatibilityReport? compatibility;

  const CoreSwitchResult({
    required this.success,
    required this.activeCore,
    required this.message,
    this.rolledBack = false,
    this.compatibility,
  });
}

/// Persistent snapshot of VynBox's Core Manager state.
@immutable
class CoreManagerState {
  final CoreKind activeCore;
  final CoreChannel channel;
  final CoreConfigMode configMode;
  final bool versionLocked;
  final bool isDesktopDynamicSwitchSupported;
  final String platformRestrictionNote;
  final Map<CoreKind, CoreBinaryRecord> installed;
  final Map<CoreKind, String> nativeConfigPaths;
  final List<CoreBinaryRecord> history;
  final CoreCompatibilityReport? lastCompatibilityReport;
  final bool isBusy;
  final String? lastError;

  const CoreManagerState({
    this.activeCore = CoreKind.concord,
    this.channel = CoreChannel.stable,
    this.configMode = CoreConfigMode.unified,
    this.versionLocked = false,
    this.isDesktopDynamicSwitchSupported = false,
    this.platformRestrictionNote = '',
    this.installed = const {},
    this.nativeConfigPaths = const {},
    this.history = const [],
    this.lastCompatibilityReport,
    this.isBusy = false,
    this.lastError,
  });

  CoreBinaryRecord? get activeRecord => installed[activeCore];

  CoreManagerState copyWith({
    CoreKind? activeCore,
    CoreChannel? channel,
    CoreConfigMode? configMode,
    bool? versionLocked,
    bool? isDesktopDynamicSwitchSupported,
    String? platformRestrictionNote,
    Map<CoreKind, CoreBinaryRecord>? installed,
    Map<CoreKind, String>? nativeConfigPaths,
    List<CoreBinaryRecord>? history,
    CoreCompatibilityReport? lastCompatibilityReport,
    bool clearCompatibilityReport = false,
    bool? isBusy,
    String? lastError,
    bool clearLastError = false,
  }) {
    return CoreManagerState(
      activeCore: activeCore ?? this.activeCore,
      channel: channel ?? this.channel,
      configMode: configMode ?? this.configMode,
      versionLocked: versionLocked ?? this.versionLocked,
      isDesktopDynamicSwitchSupported:
          isDesktopDynamicSwitchSupported ??
          this.isDesktopDynamicSwitchSupported,
      platformRestrictionNote:
          platformRestrictionNote ?? this.platformRestrictionNote,
      installed: installed ?? this.installed,
      nativeConfigPaths: nativeConfigPaths ?? this.nativeConfigPaths,
      history: history ?? this.history,
      lastCompatibilityReport: clearCompatibilityReport
          ? null
          : (lastCompatibilityReport ?? this.lastCompatibilityReport),
      isBusy: isBusy ?? this.isBusy,
      lastError: clearLastError ? null : (lastError ?? this.lastError),
    );
  }
}
