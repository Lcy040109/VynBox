import 'package:bett_box/apple_macos/system_proxy.dart';
import 'package:bett_box/common/system.dart';
import 'package:proxy/proxy.dart';

final Proxy? proxy = _desktopProxy();

Proxy? _desktopProxy() {
  if (!system.isDesktop) return null;
  return system.isMacOS ? MacSystemProxy() : Proxy();
}
