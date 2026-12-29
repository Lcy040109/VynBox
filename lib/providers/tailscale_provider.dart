import 'dart:async';
import 'dart:convert';

import 'package:bett_box/clash/core.dart';
import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/features/tailscale/tailscale_config.dart';
import 'package:bett_box/features/tailscale/tailscale_service.dart';
import 'package:bett_box/models/node.dart';
import 'package:bett_box/providers/config.dart';
import 'package:bett_box/providers/core_manager.dart';
import 'package:bett_box/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

class TailscaleNotifier extends Notifier<TailscaleState> {
  static const String _prefsKey = 'vynbox_tailscale_config_v1';

  @override
  TailscaleState build() {
    final existingManaged = ref
        .read(nodesProvider)
        .any((n) => n.id == VynBoxTailscaleConfig.managedNodeId);
    unawaited(_loadPersisted());
    return TailscaleState(syncedToNodes: existingManaged);
  }

  Future<void> _loadPersisted() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      VynBoxTailscaleConfig config = const VynBoxTailscaleConfig();
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          config = VynBoxTailscaleConfig.fromJson(
            Map<String, Object?>.from(decoded),
          );
        }
      }
      final synced = ref
          .read(nodesProvider)
          .any((n) => n.id == VynBoxTailscaleConfig.managedNodeId);
      state = state.copyWith(
        config: config,
        initialized: true,
        syncedToNodes: synced,
      );
    } catch (e) {
      state = state.copyWith(initialized: true, lastError: '读取 Tailscale 配置失败：$e');
    }
  }

  Future<void> _persist(VynBoxTailscaleConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(config.toJson()));
  }

  /// Validates, saves, and syncs the managed Tailscale node into VynBox's
  /// `nodesProvider`, then triggers profile apply if proxy is currently running.
  Future<bool> saveAndApply(VynBoxTailscaleConfig nextConfig) async {
    final errors = nextConfig.validate();
    if (errors.isNotEmpty) {
      state = state.copyWith(lastError: errors.first, clearLastMessage: true);
      return false;
    }

    state = state.copyWith(
      isBusy: true,
      clearLastError: true,
      clearLastMessage: true,
    );
    try {
      await _persist(nextConfig);

      final nodesNotifier = ref.read(nodesProvider.notifier);
      if (nextConfig.enabled) {
        final existing = ref
            .read(nodesProvider)
            .where((n) => n.id == VynBoxTailscaleConfig.managedNodeId)
            .firstOrNull;
        final managedNode = (existing ??
                ProxyNode(
                  id: VynBoxTailscaleConfig.managedNodeId,
                  proxy: nextConfig.toMihomoProxyMap(redactAuthKey: false),
                  role: NodeRole.landing,
                  enable: true,
                  autoConnect: nextConfig.autoConnect,
                ))
            .copyWith(
              proxy: nextConfig.toMihomoProxyMap(redactAuthKey: false),
              enable: true,
              autoConnect: nextConfig.autoConnect,
            );
        nodesNotifier.setNode(managedNode);
      } else {
        nodesNotifier.remove(VynBoxTailscaleConfig.managedNodeId);
      }

      if (globalState.isStart) {
        await globalState.appController.applyProfile(silence: true);
      }

      final activeCore = ref.read(coreManagerProvider).activeCore;
      final compat = VynBoxTailscaleConfig.compatibilityFor(activeCore);
      final msg = !nextConfig.enabled
          ? '已关闭 Tailscale 并移除托管节点。'
          : compat.supported
              ? '已保存并同步至节点库（当前内核：${activeCore.displayName}）。'
              : '配置已保存，但当前内核 ${activeCore.displayName} 暂不支持原生 Tailscale，请切换内核后生效。';

      state = state.copyWith(
        config: nextConfig,
        isBusy: false,
        syncedToNodes: nextConfig.enabled,
        lastMessage: msg,
        clearLastError: true,
      );
      await refreshLiveStatus(activate: false);
      return true;
    } catch (e) {
      state = state.copyWith(
        isBusy: false,
        lastError: '应用 Tailscale 配置失败：$e',
      );
      return false;
    }
  }

  /// Refreshes real Tailscale live status from:
  /// 1) VynBox's running core overlay API (`clashCore.getOverlayStatus`), or
  /// 2) Local desktop `tailscale status --json` CLI when available.
  Future<void> refreshLiveStatus({bool activate = false}) async {
    state = state.copyWith(isBusy: true, clearLastError: true);
    try {
      final activeCore = ref.read(coreManagerProvider).activeCore;
      final managedExists = ref
          .read(nodesProvider)
          .any((n) => n.id == VynBoxTailscaleConfig.managedNodeId);

      TailscaleLiveSnapshot? snapshot;
      if (managedExists &&
          globalState.isStart &&
          (activeCore == CoreKind.mihomo ||
              activeCore == CoreKind.mihomoSmart)) {
        try {
          final overlay = await clashCore.getOverlayStatus(
            VynBoxTailscaleConfig.managedNodeId,
            activate: activate,
          );
          snapshot = TailscaleLiveSnapshot.fromOverlayStatus(overlay);
        } catch (_) {
          // Fall through to local CLI probe if overlay endpoint unavailable.
        }
      }

      snapshot ??= await LocalTailscaleCliProbe.probe();

      state = state.copyWith(
        isBusy: false,
        syncedToNodes: managedExists,
        live: snapshot ?? const TailscaleLiveSnapshot(),
      );
    } catch (e) {
      state = state.copyWith(
        isBusy: false,
        lastError: '刷新 Tailscale 实时状态失败：$e',
      );
    }
  }
}

final tailscaleProvider =
    NotifierProvider<TailscaleNotifier, TailscaleState>(TailscaleNotifier.new);
