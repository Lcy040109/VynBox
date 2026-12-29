import 'dart:convert';
import 'dart:io';

import 'package:bett_box/features/mcp/mcp_models.dart';
import 'package:bett_box/features/mcp/mcp_server.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeMcpHostBridge implements McpHostBridge {
  String activeCore = 'concord';
  String outboundMode = 'rule';
  String selectedProxy = 'HK-01';

  @override
  Future<Map<String, Object?>> getStatus() async => {
    'running': true,
    'activeCore': activeCore,
    'outboundMode': outboundMode,
    'mixedPort': 7890,
  };

  @override
  Future<Map<String, Object?>> listCores() async => {
    'activeCore': activeCore,
    'cores': [
      {'id': 'concord', 'active': activeCore == 'concord'},
      {'id': 'mihomo', 'active': activeCore == 'mihomo'},
      {'id': 'mihomoSmart', 'active': activeCore == 'mihomoSmart'},
      {'id': 'singBox', 'active': activeCore == 'singBox'},
      {'id': 'xray', 'active': activeCore == 'xray'},
    ],
  };

  @override
  Future<Map<String, Object?>> switchCore(
    String coreId, {
    bool dryRun = false,
  }) async {
    if (dryRun) {
      return {'dryRun': true, 'currentCore': activeCore, 'targetCore': coreId};
    }
    activeCore = coreId;
    return {'success': true, 'activeCore': activeCore};
  }

  @override
  Future<Map<String, Object?>> listGroups() async => {
    'count': 1,
    'groups': [
      {'name': 'Proxy', 'now': selectedProxy, 'nodeCount': 2},
    ],
  };

  @override
  Future<Map<String, Object?>> selectProxy(
    String groupName,
    String proxyName, {
    bool dryRun = false,
  }) async {
    if (dryRun) {
      return {'dryRun': true, 'group': groupName, 'target': proxyName};
    }
    selectedProxy = proxyName;
    return {'success': true, 'group': groupName, 'proxy': proxyName};
  }

  @override
  Future<Map<String, Object?>> testDelay(
    String proxyName, {
    String? testUrl,
  }) async => {
    'proxy': proxyName,
    'url': testUrl ?? 'https://www.gstatic.com/generate_204',
    'delayMs': 42,
    'reachable': true,
  };

  @override
  Future<Map<String, Object?>> setOutboundMode(
    String mode, {
    bool dryRun = false,
  }) async {
    if (dryRun) {
      return {'dryRun': true, 'currentMode': outboundMode, 'targetMode': mode};
    }
    outboundMode = mode;
    return {'success': true, 'mode': outboundMode};
  }

  @override
  Future<Map<String, Object?>> getConnections() async => {
    'activeConnections': 3,
    'memoryBytes': 12345678,
  };

  @override
  Future<Map<String, Object?>> getLogs({int limit = 50, String? level}) async => {
    'count': 1,
    'logs': [
      {'level': level ?? 'info', 'payload': 'concord core started'},
    ],
  };

  @override
  Future<Map<String, Object?>> getTailscaleStatus() async => {
    'activeCore': activeCore,
    'coreSupported': true,
    'config': {'enabled': true, 'authKeyConfigured': true, 'authKeyPreview': 'tskey-au••••••••1234'},
  };
}

Future<({int statusCode, String body})> _postMcp({
  required int port,
  String? token,
  required Map<String, Object?> payload,
}) async {
  final client = HttpClient();
  try {
    final req = await client.postUrl(Uri.parse('http://127.0.0.1:$port/mcp'));
    req.headers.contentType = ContentType.json;
    if (token != null) {
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
    req.write(jsonEncode(payload));
    final res = await req.close();
    final body = await utf8.decodeStream(res);
    return (statusCode: res.statusCode, body: body);
  } finally {
    client.close(force: true);
  }
}

void main() {
  group('VynBoxMcpServer real loopback HTTP & security tests', () {
    late _FakeMcpHostBridge bridge;
    late List<McpAuditEntry> audit;
    late VynBoxMcpServer server;
    late int port;
    const initialToken = 'vynbox-test-secret-token-0123456789abcdef';

    setUp(() async {
      bridge = _FakeMcpHostBridge();
      audit = <McpAuditEntry>[];
      server = VynBoxMcpServer(bridge: bridge, onAudit: audit.add);
      port = await server.start(
        port: 0,
        bearerToken: initialToken,
        readOnly: true,
      );
    });

    tearDown(() async {
      await server.stop();
    });

    test('GET /health responds on 127.0.0.1 without leaking token', () async {
      final client = HttpClient();
      try {
        final req = await client.getUrl(
          Uri.parse('http://127.0.0.1:$port/health'),
        );
        final res = await req.close();
        final body = await utf8.decodeStream(res);
        expect(res.statusCode, HttpStatus.ok);
        expect(body.contains(initialToken), isFalse);
        final json = jsonDecode(body) as Map<String, dynamic>;
        expect(json['ok'], isTrue);
        expect(json['host'], '127.0.0.1');
        expect(json['readOnly'], isTrue);
      } finally {
        client.close(force: true);
      }
    });

    test('rejects missing or invalid Bearer token with 401 and audits denial', () async {
      final resNoAuth = await _postMcp(
        port: port,
        payload: {'jsonrpc': '2.0', 'id': 1, 'method': 'ping'},
      );
      expect(resNoAuth.statusCode, HttpStatus.unauthorized);

      final resWrongAuth = await _postMcp(
        port: port,
        token: 'wrong-token',
        payload: {'jsonrpc': '2.0', 'id': 2, 'method': 'ping'},
      );
      expect(resWrongAuth.statusCode, HttpStatus.unauthorized);
      expect(audit.any((e) => !e.allowed && e.method == 'auth'), isTrue);
      // Ensure audit summaries never contain raw bearer token.
      for (final entry in audit) {
        expect(entry.summary.contains(initialToken), isFalse);
      }
    });

    test('supports initialize, notifications/initialized (202), and tools/list (10 tools)', () async {
      final initRes = await _postMcp(
        port: port,
        token: initialToken,
        payload: {'jsonrpc': '2.0', 'id': 1, 'method': 'initialize', 'params': {}},
      );
      expect(initRes.statusCode, HttpStatus.ok);
      final initJson = jsonDecode(initRes.body) as Map<String, dynamic>;
      final initResult = initJson['result'] as Map<String, dynamic>;
      expect(initResult['protocolVersion'], McpSettings.protocolVersion);

      final notifRes = await _postMcp(
        port: port,
        token: initialToken,
        payload: {'jsonrpc': '2.0', 'method': 'notifications/initialized'},
      );
      expect(notifRes.statusCode, HttpStatus.accepted);

      final listRes = await _postMcp(
        port: port,
        token: initialToken,
        payload: {'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list'},
      );
      expect(listRes.statusCode, HttpStatus.ok);
      final listBody = jsonDecode(listRes.body) as Map<String, dynamic>;
      final listResult = listBody['result'] as Map<String, dynamic>;
      final tools = (listResult['tools'] as List).cast<Map<String, dynamic>>();
      expect(tools.length, 10);
      expect(
        tools.map((t) => t['name']),
        containsAll(['vynbox_get_status', 'vynbox_list_cores', 'vynbox_tailscale_status']),
      );
    });

    test('read-only safe mode allows read tools & dryRun, blocks writes until unlocked', () async {
      // Read tool works in read-only mode.
      final statusRes = await _postMcp(
        port: port,
        token: initialToken,
        payload: {
          'jsonrpc': '2.0',
          'id': 10,
          'method': 'tools/call',
          'params': {'name': 'vynbox_get_status', 'arguments': {}},
        },
      );
      final statusJson = jsonDecode(statusRes.body) as Map<String, dynamic>;
      final statusResult = statusJson['result'] as Map<String, dynamic>;
      final statusContent =
          statusResult['structuredContent'] as Map<String, dynamic>;
      expect(statusResult['isError'], isFalse);
      expect(statusContent['activeCore'], 'concord');

      // Mutating tool without dryRun is blocked in read-only mode.
      final blockedRes = await _postMcp(
        port: port,
        token: initialToken,
        payload: {
          'jsonrpc': '2.0',
          'id': 11,
          'method': 'tools/call',
          'params': {
            'name': 'vynbox_switch_core',
            'arguments': {'core': 'mihomo'},
          },
        },
      );
      final blockedJson = jsonDecode(blockedRes.body) as Map<String, dynamic>;
      final blockedResult = blockedJson['result'] as Map<String, dynamic>;
      expect(blockedResult['isError'], isTrue);
      expect(bridge.activeCore, 'concord');
      expect(audit.last.readOnlyBlocked, isTrue);

      // Mutating tool WITH dryRun=true succeeds as preview without mutating.
      final dryRes = await _postMcp(
        port: port,
        token: initialToken,
        payload: {
          'jsonrpc': '2.0',
          'id': 12,
          'method': 'tools/call',
          'params': {
            'name': 'vynbox_switch_core',
            'arguments': {'core': 'mihomo', 'dryRun': true},
          },
        },
      );
      final dryJson = jsonDecode(dryRes.body) as Map<String, dynamic>;
      final dryResult = dryJson['result'] as Map<String, dynamic>;
      final dryContent = dryResult['structuredContent'] as Map<String, dynamic>;
      expect(dryResult['isError'], isFalse);
      expect(dryContent['dryRun'], isTrue);
      expect(bridge.activeCore, 'concord');

      // Unlock Read-Write mode -> write succeeds.
      server.updateSecurity(readOnly: false);
      final writeRes = await _postMcp(
        port: port,
        token: initialToken,
        payload: {
          'jsonrpc': '2.0',
          'id': 13,
          'method': 'tools/call',
          'params': {
            'name': 'vynbox_switch_core',
            'arguments': {'core': 'mihomo'},
          },
        },
      );
      final writeJson = jsonDecode(writeRes.body) as Map<String, dynamic>;
      final writeResult = writeJson['result'] as Map<String, dynamic>;
      expect(writeResult['isError'], isFalse);
      expect(bridge.activeCore, 'mihomo');
    });

    test('token rotation immediately invalidates old token and accepts new token', () async {
      const nextToken = 'vynbox-rotated-token-fedcba9876543210';
      server.updateSecurity(bearerToken: nextToken);

      final oldRes = await _postMcp(
        port: port,
        token: initialToken,
        payload: {'jsonrpc': '2.0', 'id': 20, 'method': 'ping'},
      );
      expect(oldRes.statusCode, HttpStatus.unauthorized);

      final newRes = await _postMcp(
        port: port,
        token: nextToken,
        payload: {'jsonrpc': '2.0', 'id': 21, 'method': 'ping'},
      );
      expect(newRes.statusCode, HttpStatus.ok);
    });

    test('client snippet builders redact token when includeToken=false', () {
      final settings = McpSettings(port: 19190, bearerToken: initialToken);
      expect(
        settings.buildStreamableHttpConfigJson(includeToken: false),
        isNot(contains(initialToken)),
      );
      expect(
        settings.buildClaudeDesktopConfigJson(includeToken: true),
        contains(initialToken),
      );
      expect(
        settings.buildCodexTomlSnippet(includeToken: true),
        contains('http://127.0.0.1:19190/mcp'),
      );
    });
  });
}
