import 'dart:convert';
import 'dart:io';

import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/models/node.dart';

import 'tailscale_config.dart';

/// Source of live Tailscale telemetry shown in VynBox's Tailscale Mesh Console.
enum TailscaleLiveSource {
  none,
  coreOverlay,
  localDaemonCli,
}

/// Unified live Tailscale status model built from either VynBox's embedded core
/// (`clashCore.getOverlayStatus`) or an optional local `tailscale status --json` CLI.
class TailscaleLiveSnapshot {
  final TailscaleLiveSource source;
  final OverlayPhase phase;
  final String authUrl;
  final String networkName;
  final String selfNodeName;
  final List<String> ips;
  final List<String> routes;
  final List<OverlayPeer> peers;
  final String error;
  final DateTime? updatedAt;

  const TailscaleLiveSnapshot({
    this.source = TailscaleLiveSource.none,
    this.phase = OverlayPhase.unloaded,
    this.authUrl = '',
    this.networkName = '',
    this.selfNodeName = '',
    this.ips = const [],
    this.routes = const [],
    this.peers = const [],
    this.error = '',
    this.updatedAt,
  });

  factory TailscaleLiveSnapshot.fromOverlayStatus(OverlayStatus status) {
    return TailscaleLiveSnapshot(
      source: TailscaleLiveSource.coreOverlay,
      phase: status.state,
      authUrl: status.authUrl,
      networkName: status.network,
      selfNodeName: status.node,
      ips: status.ips,
      routes: status.routes,
      peers: status.peers,
      error: status.error,
      updatedAt: DateTime.now(),
    );
  }

  /// Parses JSON output from `tailscale status --json` on desktop machines where
  /// the official Tailscale CLI is installed alongside VynBox.
  static TailscaleLiveSnapshot? tryParseCliJson(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return null;
      final backendState = decoded['BackendState']?.toString() ?? '';
      final phase = switch (backendState) {
        'Running' => OverlayPhase.connected,
        'NeedsLogin' => OverlayPhase.needsLogin,
        'Starting' => OverlayPhase.starting,
        'Stopped' => OverlayPhase.idle,
        _ => OverlayPhase.error,
      };
      final authUrl = decoded['AuthURL']?.toString() ?? '';
      final tailnet = decoded['CurrentTailnet'] is Map
          ? (decoded['CurrentTailnet'] as Map)['Name']?.toString() ?? ''
          : '';
      final selfMap = decoded['Self'] is Map
          ? Map<String, dynamic>.from(decoded['Self'] as Map)
          : const <String, dynamic>{};
      final selfName = selfMap['HostName']?.toString() ??
          selfMap['DNSName']?.toString() ??
          '';
      final ips = <String>[
        if (selfMap['TailscaleIPs'] is List)
          for (final ip in selfMap['TailscaleIPs'] as List)
            if (ip != null && ip.toString().isNotEmpty) ip.toString(),
      ];

      final peers = <OverlayPeer>[];
      final rawPeers = decoded['Peer'];
      if (rawPeers is Map) {
        for (final entry in rawPeers.values) {
          if (entry is! Map) continue;
          final name = entry['HostName']?.toString() ??
              entry['DNSName']?.toString() ??
              '';
          final peerIps = entry['TailscaleIPs'];
          final ip = (peerIps is List && peerIps.isNotEmpty)
              ? peerIps.first.toString()
              : '';
          final online = entry['Online'] == true;
          final curAddr = entry['CurAddr']?.toString() ?? '';
          final relay = entry['Relay']?.toString() ?? '';
          peers.add(
            OverlayPeer(
              name: name,
              ip: ip,
              online: online,
              direct: curAddr.isNotEmpty,
              relay: curAddr.isEmpty && relay.isNotEmpty,
            ),
          );
        }
      }

      return TailscaleLiveSnapshot(
        source: TailscaleLiveSource.localDaemonCli,
        phase: phase,
        authUrl: authUrl,
        networkName: tailnet,
        selfNodeName: selfName,
        ips: ips,
        peers: peers,
        updatedAt: DateTime.now(),
      );
    } catch (_) {
      return null;
    }
  }

  Map<String, Object?> toSafePublicMap() => {
    'source': source.name,
    'phase': phase.name,
    'networkName': networkName,
    'selfNodeName': selfNodeName,
    'ips': ips,
    'routes': routes,
    'peerCount': peers.length,
    'onlinePeerCount': peers.where((p) => p.online).length,
    'needsAuth': authUrl.isNotEmpty,
    if (error.isNotEmpty) 'error': error,
    if (updatedAt != null) 'updatedAt': updatedAt!.toIso8601String(),
  };
}

/// Optional desktop probe for a locally installed `tailscale` CLI.
/// Fails silently and returns `null` when CLI is absent or times out.
class LocalTailscaleCliProbe {
  static Future<TailscaleLiveSnapshot?> probe({
    Duration timeout = const Duration(seconds: 3),
  }) async {
    if (!(Platform.isWindows || Platform.isMacOS || Platform.isLinux)) {
      return null;
    }
    try {
      final result = await Process.run(
        Platform.isWindows ? 'tailscale.exe' : 'tailscale',
        const ['status', '--json'],
        runInShell: false,
      ).timeout(timeout);
      if (result.exitCode != 0) return null;
      final out = result.stdout?.toString() ?? '';
      if (out.trim().isEmpty) return null;
      return TailscaleLiveSnapshot.tryParseCliJson(out);
    } catch (_) {
      return null;
    }
  }
}

/// Riverpod state for VynBox's Tailscale Mesh Console.
class TailscaleState {
  final VynBoxTailscaleConfig config;
  final bool initialized;
  final bool isBusy;
  final bool syncedToNodes;
  final TailscaleLiveSnapshot live;
  final String? lastMessage;
  final String? lastError;

  const TailscaleState({
    this.config = const VynBoxTailscaleConfig(),
    this.initialized = false,
    this.isBusy = false,
    this.syncedToNodes = false,
    this.live = const TailscaleLiveSnapshot(),
    this.lastMessage,
    this.lastError,
  });

  TailscaleState copyWith({
    VynBoxTailscaleConfig? config,
    bool? initialized,
    bool? isBusy,
    bool? syncedToNodes,
    TailscaleLiveSnapshot? live,
    String? lastMessage,
    bool clearLastMessage = false,
    String? lastError,
    bool clearLastError = false,
  }) {
    return TailscaleState(
      config: config ?? this.config,
      initialized: initialized ?? this.initialized,
      isBusy: isBusy ?? this.isBusy,
      syncedToNodes: syncedToNodes ?? this.syncedToNodes,
      live: live ?? this.live,
      lastMessage: clearLastMessage ? null : (lastMessage ?? this.lastMessage),
      lastError: clearLastError ? null : (lastError ?? this.lastError),
    );
  }
}
