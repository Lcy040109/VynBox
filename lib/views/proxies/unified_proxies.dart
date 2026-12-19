import 'package:bett_box/models/models.dart';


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
    WidgetRef ref, Profile profile,
  ) async {
    try {
      final content = await ref.read(coreManagerProvider.notifier).effectiveProfile(profile);
      return NativeCoreProxyAdapter.parseUnified(
        activeCore,
        content,
        profile.selectedMap,
      );
    } catch (_) {
      return NativeCoreProxySnapshot(
        core: activeCore,
        error: '无法生成配置，请检查本地节点、前置代理及代理组。',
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
      return NullStatus(label: '请添加节点或选择配置', icon: Icons.description_outlined);
    }
    ref.watch(nodesProvider);
    return FutureBuilder<NativeCoreProxySnapshot>(
      future: _load(ref, profile),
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
