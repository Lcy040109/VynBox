import 'package:bett_box/views/mcp_center.dart';
import 'package:bett_box/views/tailscale_view.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('McpCenterView renders cleanly without Material errors', (
    tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: McpCenterView()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('MCP'), findsWidgets);
    expect(find.textContaining('127.0.0.1'), findsWidgets);
  });

  testWidgets('TailscaleView renders cleanly with 5-core preview tabs', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: TailscaleView()),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();

    expect(find.textContaining('Tailscale'), findsWidgets);
    expect(find.textContaining('Concord'), findsWidgets);
  });
}
