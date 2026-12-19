import 'dart:io';

import 'package:bett_box/common/common.dart';
import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/providers/providers.dart';
import 'package:bett_box/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'native_core_proxies.dart';

/// External cores do not always have a live Mihomo IPC group list.
class UnifiedProxiesView extends ConsumerWidget {
  final CoreKind activeCore;
  const UnifiedProxiesView({super.key, required this.activeCore});

  Future<NativeCoreProxySnapshot> _load(
    String id,
    Map<String, String> selections,
  ) async {
    try {
      final file = File(await appPath.getProfilePath(id));
      final content = await file.readAsString();
      return NativeCoreProxyAdapter.parseUnified(
        activeCore,
        content,
        selections,
      );
    } catch (_) {
      return NativeCoreProxySnapshot(
        core: activeCore,
        error: '读取当前订阅失败，请检查本地配置。',
      );
    }
  }

  Future<void> _select(
    WidgetRef ref,
    String id,
    String group,
    String node,
  ) async {
    final state = ref.read(coreManagerProvider);
    final profile = ref.read(currentProfileProvider);
    if (profile == null ||
        profile.id != id ||
        state.activeCore != activeCore ||
        state.configMode != CoreConfigMode.unified ||
        state.isBusy) {
      return;
    }
    final profiles = ref.read(profilesProvider.notifier);
    final manager = ref.read(coreManagerProvider.notifier);
    profiles.setProfile(
      profile.copyWith(selectedMap: {...profile.selectedMap, group: node}),
    );
    var success = false;
    try {
      success = await manager.syncActiveCoreAfterProxyChange(
        groupName: group,
        proxyName: node,
      );
    } finally {
      if (!success) {
        profiles.updateProfile(id, (current) {
          if (current.selectedMap[group] != node) return current;
          final restored = {...current.selectedMap}..remove(group);
          if (profile.selectedMap.containsKey(group)) {
            restored[group] = profile.selectedMap[group]!;
          }
          return current.copyWith(selectedMap: restored);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(currentProfileProvider);
    if (profile == null) {
      return NullStatus(label: '请先选择订阅', icon: Icons.description_outlined);
    }
    return FutureBuilder<NativeCoreProxySnapshot>(
      future: _load(profile.id, profile.selectedMap),
      builder: (context, result) {
        if (result.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        return NativeCoreProxiesView(
          activeCore: activeCore,
          unified: result.requireData,
          onUnifiedSelect: (group, node) =>
              _select(ref, profile.id, group, node),
        );
      },
    );
  }
}
