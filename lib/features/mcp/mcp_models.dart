import 'dart:convert';
import 'dart:math';

/// Cryptographically secure 32-byte URL-safe Bearer token generator for
/// VynBox's loopback-only MCP server.
String generateSecureMcpToken() {
  final random = Random.secure();
  final bytes = List<int>.generate(32, (_) => random.nextInt(256));
  return base64UrlEncode(bytes).replaceAll('=', '');
}

/// Constant-time string comparison to avoid timing side-channels when
/// verifying Bearer tokens.
bool constantTimeEquals(String a, String b) {
  final aBytes = utf8.encode(a);
  final bBytes = utf8.encode(b);
  var diff = aBytes.length ^ bBytes.length;
  final maxLen = aBytes.length > bBytes.length ? aBytes.length : bBytes.length;
  for (var i = 0; i < maxLen; i++) {
    final x = i < aBytes.length ? aBytes[i] : 0;
    final y = i < bBytes.length ? bBytes[i] : 0;
    diff |= x ^ y;
  }
  return diff == 0 && aBytes.isNotEmpty;
}

/// Masks a sensitive secret for UI display and audit/diagnostic output.
String maskMcpSecret(String secret) {
  final trimmed = secret.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.length <= 8) return '••••••••';
  return '${trimmed.substring(0, 4)}••••••••${trimmed.substring(trimmed.length - 4)}';
}

/// Persisted configuration for VynBox's local Model Context Protocol (MCP) server.
///
/// Security invariants:
/// - Always binds strictly to `127.0.0.1` (loopback only, never LAN/0.0.0.0).
/// - Requires `Authorization: Bearer <token>` on `/mcp`.
/// - Defaults to `readOnly = true` so AI clients cannot mutate cores/nodes
///   unless explicitly authorized by the user.
class McpSettings {
  static const int defaultPort = 19190;
  static const int minPort = 1024;
  static const int maxPort = 65535;
  static const String loopbackHost = '127.0.0.1';
  static const String protocolVersion = '2025-03-26';

  final bool enabled;
  final int port;
  final String bearerToken;
  final bool readOnly;
  final bool autoStart;

  const McpSettings({
    this.enabled = false,
    this.port = defaultPort,
    required this.bearerToken,
    this.readOnly = true,
    this.autoStart = false,
  });

  factory McpSettings.initial() => McpSettings(
    enabled: false,
    port: defaultPort,
    bearerToken: generateSecureMcpToken(),
    readOnly: true,
    autoStart: false,
  );

  String get endpointUrl => 'http://$loopbackHost:$port/mcp';
  String get healthUrl => 'http://$loopbackHost:$port/health';

  bool get isPortValid => port >= minPort && port <= maxPort;

  McpSettings copyWith({
    bool? enabled,
    int? port,
    String? bearerToken,
    bool? readOnly,
    bool? autoStart,
  }) {
    return McpSettings(
      enabled: enabled ?? this.enabled,
      port: port ?? this.port,
      bearerToken: bearerToken ?? this.bearerToken,
      readOnly: readOnly ?? this.readOnly,
      autoStart: autoStart ?? this.autoStart,
    );
  }

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'port': port,
    'bearerToken': bearerToken,
    'readOnly': readOnly,
    'autoStart': autoStart,
  };

  factory McpSettings.fromJson(Map<String, Object?> json) {
    final rawPort = json['port'];
    final parsedPort = rawPort is int
        ? rawPort
        : int.tryParse(rawPort?.toString() ?? '') ?? defaultPort;
    final safePort = (parsedPort >= minPort && parsedPort <= maxPort)
        ? parsedPort
        : defaultPort;
    final rawToken = json['bearerToken']?.toString().trim() ?? '';
    return McpSettings(
      enabled: json['enabled'] == true,
      port: safePort,
      bearerToken: rawToken.isNotEmpty ? rawToken : generateSecureMcpToken(),
      readOnly: json['readOnly'] != false,
      autoStart: json['autoStart'] == true,
    );
  }

  /// Generates ready-to-paste JSON config for Cursor / VS Code / generic
  /// Streamable HTTP MCP clients.
  String buildStreamableHttpConfigJson({bool includeToken = true}) {
    final tokenValue = includeToken ? bearerToken : '<VYNBOX_MCP_TOKEN>';
    final payload = {
      'mcpServers': {
        'vynbox': {
          'url': endpointUrl,
          'headers': {'Authorization': 'Bearer $tokenValue'},
        },
      },
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// Generates Claude Desktop / `mcp-remote` bridge config snippet.
  String buildClaudeDesktopConfigJson({bool includeToken = true}) {
    final tokenValue = includeToken ? bearerToken : '<VYNBOX_MCP_TOKEN>';
    final payload = {
      'mcpServers': {
        'vynbox': {
          'command': 'npx',
          'args': [
            '-y',
            'mcp-remote',
            endpointUrl,
            '--header',
            'Authorization:Bearer $tokenValue',
          ],
        },
      },
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// Generates Codex / OpenAI CLI TOML snippet for `~/.codex/config.toml`.
  String buildCodexTomlSnippet({bool includeToken = true}) {
    final tokenValue = includeToken ? bearerToken : '<VYNBOX_MCP_TOKEN>';
    return '[mcp_servers.vynbox]\n'
        'url = "$endpointUrl"\n'
        'http_headers = { Authorization = "Bearer $tokenValue" }';
  }
}

/// Specification of an exposed MCP tool.
class McpToolSpec {
  final String name;
  final String title;
  final String description;
  final bool mutating;
  final Map<String, Object?> inputSchema;

  const McpToolSpec({
    required this.name,
    required this.title,
    required this.description,
    required this.mutating,
    required this.inputSchema,
  });

  Map<String, Object?> toProtocolMap() => {
    'name': name,
    'description': description,
    'inputSchema': inputSchema,
    'annotations': {
      'title': title,
      'readOnlyHint': !mutating,
      'destructiveHint': false,
      'idempotentHint': !mutating,
      'openWorldHint': false,
    },
  };
}

/// Sanitized audit entry recorded for every MCP call.
/// Never stores Bearer tokens, Tailscale auth keys, or subscription secrets.
class McpAuditEntry {
  final DateTime timestamp;
  final String method;
  final String? toolName;
  final bool allowed;
  final bool readOnlyBlocked;
  final bool dryRun;
  final int durationMs;
  final String summary;

  const McpAuditEntry({
    required this.timestamp,
    required this.method,
    this.toolName,
    required this.allowed,
    this.readOnlyBlocked = false,
    this.dryRun = false,
    this.durationMs = 0,
    required this.summary,
  });
}

/// Runtime state exposed to the VynBox AI / MCP Center UI.
class McpServerState {
  static const int maxAuditEntries = 100;

  final McpSettings settings;
  final bool initialized;
  final bool running;
  final bool isBusy;
  final int? boundPort;
  final String? lastError;
  final int requestCount;
  final List<McpAuditEntry> auditLog;

  const McpServerState({
    required this.settings,
    this.initialized = false,
    this.running = false,
    this.isBusy = false,
    this.boundPort,
    this.lastError,
    this.requestCount = 0,
    this.auditLog = const [],
  });

  String get activeEndpointUrl =>
      'http://${McpSettings.loopbackHost}:${boundPort ?? settings.port}/mcp';

  McpServerState copyWith({
    McpSettings? settings,
    bool? initialized,
    bool? running,
    bool? isBusy,
    int? boundPort,
    bool clearBoundPort = false,
    String? lastError,
    bool clearLastError = false,
    int? requestCount,
    List<McpAuditEntry>? auditLog,
  }) {
    return McpServerState(
      settings: settings ?? this.settings,
      initialized: initialized ?? this.initialized,
      running: running ?? this.running,
      isBusy: isBusy ?? this.isBusy,
      boundPort: clearBoundPort ? null : (boundPort ?? this.boundPort),
      lastError: clearLastError ? null : (lastError ?? this.lastError),
      requestCount: requestCount ?? this.requestCount,
      auditLog: auditLog ?? this.auditLog,
    );
  }
}
