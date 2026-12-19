import 'package:bett_box/common/common.dart';

import 'node.dart';
import 'profile.dart';

/// The profile contains no endpoints or credentials. Bettbox injects the
/// currently enabled nodes on each load, including after a subscription change.
const localNodesTemplate =
    '''
mode: rule
proxies: []
proxy-groups:
  - name: $managedDefaultGroup
    type: select
    proxies: [$managedManualGroup]
  - name: $managedManualGroup
    type: select
    x-vynbox-local: true
    proxies: [REJECT]
rules:
  - MATCH,$managedDefaultGroup
''';

bool needsLocalProfile(List<Profile> profiles, List<ProxyNode> nodes) =>
    profiles.isEmpty &&
    nodes.any(
      (node) =>
          node.enable &&
          node.managedEnable &&
          node.isSupported &&
          !node.isOverlay,
    );

Profile localNodesProfile() => Profile.normal(
  label: '本地节点',
).copyWith(id: 'local-nodes-${utils.uuidV4}', managed: true, autoUpdate: false);
