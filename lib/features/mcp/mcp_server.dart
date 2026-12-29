import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'mcp_models.dart';

/// Host-side bridge decoupling the MCP protocol transport from Riverpod,
/// `appController`, `clashCore`, and `CoreManagerNotifier`.
///
/// Production code wires this to live VynBox providers; automated tests inject
/// a deterministic in-memory bridge to exercise the real loopback HTTP server.
abstract class McpHostBridge {
  Future<Map<String, Object?>> getStatus();
  Future<Map<String, Object?>> listCores();
  Future<Map<String, Object?>> switchCore(
    String coreId, {
    bool dryRun = false,
  });
  Future<Map<String, Object?>> listGroups();
  Future<Map<String, Object?>> selectProxy(
    String groupName,
    String proxyName, {
    bool dryRun = false,
  });
  Future<Map<String, Object?>> testDelay(
    String proxyName, {
    String? testUrl,
  });
  Future<Map<String, Object?>> setOutboundMode(
    String mode, {
    bool dryRun = false,
  });
  Future<Map<String, Object?>> getConnections();
  Future<Map<String, Object?>> getLogs({int limit = 50, String? level});
  Future<Map<String, Object?>> getTailscaleStatus();
}

/// Complete catalog of VynBox MCP tools (7 read-only + 3 mutating with dryRun).
const List<McpToolSpec> kVynBoxMcpTools = [
  McpToolSpec(
    name: 'vynbox_get_status',
    title: 'Get Runtime Status',
    description:
        'Returns VynBox proxy running state, active core, outbound mode, active profile name, mixed port, and TUN / system proxy status.',
    mutating: false,
    inputSchema: {
      'type': 'object',
      'properties': <String, Object?>{},
      'additionalProperties': false,
    },
  ),
  McpToolSpec(
    name: 'vynbox_list_cores',
    title: 'List Proxy Cores',
    description:
        'Lists all 5 VynBox proxy cores (Concord, Mihomo, Mihomo Smart, sing-box, Xray-core), active core, installed versions, and capabilities.',
    mutating: false,
    inputSchema: {
      'type': 'object',
      'properties': <String, Object?>{},
      'additionalProperties': false,
    },
  ),
  McpToolSpec(
    name: 'vynbox_switch_core',
    title: 'Switch Active Proxy Core',
    description:
        'Switches VynBox active proxy core (concord, mihomo, mihomoSmart, singBox, xray). Blocked when Read-Only Safe Mode is enabled unless dryRun=true.',
    mutating: true,
    inputSchema: {
      'type': 'object',
      'properties': {
        'core': {
          'type': 'string',
          'enum': ['concord', 'mihomo', 'mihomoSmart', 'singBox', 'xray'],
          'description': 'Target core identifier.',
        },
        'dryRun': {
          'type': 'boolean',
          'description': 'If true, preview the switch without mutating runtime state.',
          'default': false,
        },
      },
      'required': ['core'],
      'additionalProperties': false,
    },
  ),
  McpToolSpec(
    name: 'vynbox_list_groups',
    title: 'List Proxy Groups',
    description:
        'Lists active proxy groups, currently selected node, group type, and node count.',
    mutating: false,
    inputSchema: {
      'type': 'object',
      'properties': <String, Object?>{},
      'additionalProperties': false,
    },
  ),
  McpToolSpec(
    name: 'vynbox_select_proxy',
    title: 'Select Proxy Node',
    description:
        'Selects a specific node inside a Selector proxy group. Blocked when Read-Only Safe Mode is enabled unless dryRun=true.',
    mutating: true,
    inputSchema: {
      'type': 'object',
      'properties': {
        'group': {'type': 'string', 'description': 'Proxy group name.'},
        'proxy': {'type': 'string', 'description': 'Target proxy/node name.'},
        'dryRun': {
          'type': 'boolean',
          'description': 'If true, validate inputs without changing selection.',
          'default': false,
        },
      },
      'required': ['group', 'proxy'],
      'additionalProperties': false,
    },
  ),
  McpToolSpec(
    name: 'vynbox_test_delay',
    title: 'Measure Node Latency',
    description:
        'Runs a real HTTP latency check through the active VynBox core for a named proxy node.',
    mutating: false,
    inputSchema: {
      'type': 'object',
      'properties': {
        'proxy': {'type': 'string', 'description': 'Proxy node name to test.'},
        'url': {
          'type': 'string',
          'description': 'Optional probe URL (defaults to VynBox configured test URL).',
        },
      },
      'required': ['proxy'],
      'additionalProperties': false,
    },
  ),
  McpToolSpec(
    name: 'vynbox_set_mode',
    title: 'Set Outbound Mode',
    description:
        'Changes VynBox outbound routing mode (rule, global, direct). Blocked when Read-Only Safe Mode is enabled unless dryRun=true.',
    mutating: true,
    inputSchema: {
      'type': 'object',
      'properties': {
        'mode': {
          'type': 'string',
          'enum': ['rule', 'global', 'direct'],
          'description': 'Target outbound mode.',
        },
        'dryRun': {
          'type': 'boolean',
          'description': 'If true, validate mode without mutating runtime state.',
          'default': false,
        },
      },
      'required': ['mode'],
      'additionalProperties': false,
    },
  ),
  McpToolSpec(
    name: 'vynbox_get_connections',
    title: 'Get Active Connections Summary',
    description:
        'Returns active connection count, upload/download totals, and core memory usage.',
    mutating: false,
    inputSchema: {
      'type': 'object',
      'properties': <String, Object?>{},
      'additionalProperties': false,
    },
  ),
  McpToolSpec(
    name: 'vynbox_get_logs',
    title: 'Get Recent Core Logs',
    description:
        'Returns recent VynBox runtime log entries with optional count limit and log level filter.',
    mutating: false,
    inputSchema: {
      'type': 'object',
      'properties': {
        'limit': {
          'type': 'integer',
          'minimum': 1,
          'maximum': 200,
          'default': 50,
          'description': 'Maximum number of recent log lines to return.',
        },
        'level': {
          'type': 'string',
          'enum': ['debug', 'info', 'warning', 'error'],
          'description': 'Optional minimum/exact log level filter.',
        },
      },
      'additionalProperties': false,
    },
  ),
  McpToolSpec(
    name: 'vynbox_tailscale_status',
    title: 'Get Tailscale Mesh Status',
    description:
        'Returns VynBox Tailscale mesh configuration (with Auth Key strictly redacted), 5-core compatibility status, and live overlay/peer state.',
    mutating: false,
    inputSchema: {
      'type': 'object',
      'properties': <String, Object?>{},
      'additionalProperties': false,
    },
  ),
];

/// Real loopback-only (`127.0.0.1`) Streamable HTTP JSON-RPC 2.0 MCP Server.
class VynBoxMcpServer {
  static const int maxRequestBytes = 256 * 1024;
  static const String serverName = 'vynbox-mcp';
  static const String serverVersion = '2.1.0';

  final McpHostBridge bridge;
  final void Function(McpAuditEntry entry)? onAudit;

  HttpServer? _server;
  String _bearerToken = '';
  bool _readOnly = true;

  VynBoxMcpServer({required this.bridge, this.onAudit});

  bool get isRunning => _server != null;
  int? get boundPort => _server?.port;
  bool get readOnly => _readOnly;

  void updateSecurity({String? bearerToken, bool? readOnly}) {
    if (bearerToken != null && bearerToken.trim().isNotEmpty) {
      _bearerToken = bearerToken.trim();
    }
    if (readOnly != null) {
      _readOnly = readOnly;
    }
  }

  /// Starts listening strictly on `127.0.0.1:<port>`.
  /// Pass `port: 0` in tests to let the OS assign an ephemeral loopback port.
  Future<int> start({
    required int port,
    required String bearerToken,
    required bool readOnly,
  }) async {
    await stop();
    if (bearerToken.trim().isEmpty) {
      throw const FormatException('MCP Bearer token cannot be empty.');
    }
    _bearerToken = bearerToken.trim();
    _readOnly = readOnly;

    final server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      port,
      shared: false,
    );
    _server = server;
    unawaited(_serveLoop(server));
    return server.port;
  }

  Future<void> stop() async {
    final current = _server;
    _server = null;
    if (current != null) {
      await current.close(force: true);
    }
  }

  Future<void> _serveLoop(HttpServer server) async {
    await for (final request in server) {
      unawaited(_handleRequest(request));
    }
  }

  Future<void> _handleRequest(HttpRequest request) async {
    try {
      final path = request.uri.path;
      if (path == '/health') {
        if (request.method != 'GET') {
          await _writeJson(request.response, HttpStatus.methodNotAllowed, {
            'error': 'Method not allowed',
          });
          return;
        }
        await _writeJson(request.response, HttpStatus.ok, {
          'ok': true,
          'service': serverName,
          'version': serverVersion,
          'protocolVersion': McpSettings.protocolVersion,
          'host': McpSettings.loopbackHost,
          'port': _server?.port ?? 0,
          'readOnly': _readOnly,
        });
        return;
      }

      if (path != '/mcp') {
        await _writeJson(request.response, HttpStatus.notFound, {
          'error': 'Not found. Use POST /mcp or GET /health.',
        });
        return;
      }

      if (request.method != 'POST') {
        request.response.headers.set(HttpHeaders.allowHeader, 'POST');
        await _writeJson(request.response, HttpStatus.methodNotAllowed, {
          'error': 'Method not allowed. MCP Streamable HTTP requires POST /mcp.',
        });
        return;
      }

      if (!_isAuthorized(request)) {
        _emitAudit(
          McpAuditEntry(
            timestamp: DateTime.now(),
            method: 'auth',
            allowed: false,
            summary: 'Rejected unauthorized request (invalid or missing Bearer token)',
          ),
        );
        request.response.headers.set(
          HttpHeaders.wwwAuthenticateHeader,
          'Bearer realm="vynbox-mcp"',
        );
        await _writeJson(request.response, HttpStatus.unauthorized, {
          'jsonrpc': '2.0',
          'id': null,
          'error': {
            'code': -32001,
            'message': 'Unauthorized: valid Authorization: Bearer <token> header required.',
          },
        });
        return;
      }

      final bodyBytes = await _readBoundedBody(request);
      if (bodyBytes == null) {
        await _writeJson(
          request.response,
          HttpStatus.requestEntityTooLarge,
          _rpcError(null, -32600, 'Request body exceeds 256 KB limit.'),
        );
        return;
      }

      final Object? decoded;
      try {
        decoded = jsonDecode(utf8.decode(bodyBytes));
      } catch (_) {
        await _writeJson(
          request.response,
          HttpStatus.badRequest,
          _rpcError(null, -32700, 'Parse error: invalid JSON body.'),
        );
        return;
      }

      if (decoded is! Map<String, dynamic>) {
        await _writeJson(
          request.response,
          HttpStatus.badRequest,
          _rpcError(null, -32600, 'Invalid Request: expected JSON-RPC 2.0 object.'),
        );
        return;
      }

      final responsePayload = await _dispatchJsonRpc(decoded);
      if (responsePayload == null) {
        // JSON-RPC notification (no id): HTTP 202 Accepted per MCP Streamable HTTP.
        request.response.statusCode = HttpStatus.accepted;
        await request.response.close();
        return;
      }
      await _writeJson(request.response, HttpStatus.ok, responsePayload);
    } catch (e) {
      try {
        await _writeJson(
          request.response,
          HttpStatus.internalServerError,
          _rpcError(null, -32603, 'Internal MCP server error: $e'),
        );
      } catch (_) {
        // Connection already closed.
      }
    }
  }

  bool _isAuthorized(HttpRequest request) {
    final header = request.headers.value(HttpHeaders.authorizationHeader);
    if (header == null) return false;
    const prefix = 'Bearer ';
    if (!header.startsWith(prefix)) return false;
    final token = header.substring(prefix.length).trim();
    return constantTimeEquals(token, _bearerToken);
  }

  Future<List<int>?> _readBoundedBody(HttpRequest request) async {
    final builder = BytesBuilder(copy: false);
    var total = 0;
    await for (final chunk in request) {
      total += chunk.length;
      if (total > maxRequestBytes) {
        return null;
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  Future<Map<String, Object?>?> _dispatchJsonRpc(
    Map<String, dynamic> rpc,
  ) async {
    final id = rpc['id'];
    final method = rpc['method']?.toString() ?? '';
    final params = rpc['params'] is Map
        ? Map<String, Object?>.from(rpc['params'] as Map)
        : const <String, Object?>{};

    if (method.isEmpty) {
      return _rpcError(id, -32600, 'Invalid Request: missing method.');
    }

    final sw = Stopwatch()..start();

    switch (method) {
      case 'initialize':
        _emitAudit(
          McpAuditEntry(
            timestamp: DateTime.now(),
            method: method,
            allowed: true,
            durationMs: sw.elapsedMilliseconds,
            summary: 'Client initialized MCP session',
          ),
        );
        return _rpcResult(id, {
          'protocolVersion': McpSettings.protocolVersion,
          'capabilities': {
            'tools': {'listChanged': false},
          },
          'serverInfo': {'name': serverName, 'version': serverVersion},
          'instructions':
              'VynBox local multi-core proxy MCP server (loopback 127.0.0.1). '
              '${_readOnly ? "Read-Only Safe Mode is active: mutating tools require dryRun=true or user unlock." : "Read-Write mode enabled by user."}',
        });

      case 'notifications/initialized':
      case 'notifications/cancelled':
        return null;

      case 'ping':
        return _rpcResult(id, <String, Object?>{});

      case 'tools/list':
        _emitAudit(
          McpAuditEntry(
            timestamp: DateTime.now(),
            method: method,
            allowed: true,
            durationMs: sw.elapsedMilliseconds,
            summary: 'Listed ${kVynBoxMcpTools.length} tools',
          ),
        );
        return _rpcResult(id, {
          'tools': [for (final t in kVynBoxMcpTools) t.toProtocolMap()],
        });

      case 'tools/call':
        return _handleToolCall(id, params, sw);

      default:
        return _rpcError(id, -32601, 'Method not found: $method');
    }
  }

  Future<Map<String, Object?>> _handleToolCall(
    Object? id,
    Map<String, Object?> params,
    Stopwatch sw,
  ) async {
    final toolName = params['name']?.toString().trim() ?? '';
    final args = params['arguments'] is Map
        ? Map<String, Object?>.from(params['arguments'] as Map)
        : const <String, Object?>{};

    McpToolSpec? spec;
    for (final t in kVynBoxMcpTools) {
      if (t.name == toolName) {
        spec = t;
        break;
      }
    }
    if (spec == null) {
      return _rpcError(id, -32602, 'Unknown tool: $toolName');
    }

    final dryRun = args['dryRun'] == true;
    if (spec.mutating && _readOnly && !dryRun) {
      _emitAudit(
        McpAuditEntry(
          timestamp: DateTime.now(),
          method: 'tools/call',
          toolName: toolName,
          allowed: false,
          readOnlyBlocked: true,
          dryRun: false,
          durationMs: sw.elapsedMilliseconds,
          summary: 'Blocked by Read-Only Safe Mode',
        ),
      );
      return _rpcResult(id, {
        'isError': true,
        'content': [
          {
            'type': 'text',
            'text': jsonEncode({
              'error': 'read_only_safe_mode',
              'message':
                  'VynBox Read-Only Safe Mode is enabled. Disable Read-Only Safe Mode in VynBox AI / MCP Center to execute "$toolName", or pass {"dryRun": true} to preview.',
            }),
          },
        ],
      });
    }

    try {
      final result = await _invokeTool(toolName, args, dryRun: dryRun);
      _emitAudit(
        McpAuditEntry(
          timestamp: DateTime.now(),
          method: 'tools/call',
          toolName: toolName,
          allowed: true,
          dryRun: dryRun,
          durationMs: sw.elapsedMilliseconds,
          summary: dryRun ? 'Dry-run preview succeeded' : 'Executed successfully',
        ),
      );
      return _rpcResult(id, {
        'isError': false,
        'structuredContent': result,
        'content': [
          {'type': 'text', 'text': jsonEncode(result)},
        ],
      });
    } on FormatException catch (e) {
      _emitAudit(
        McpAuditEntry(
          timestamp: DateTime.now(),
          method: 'tools/call',
          toolName: toolName,
          allowed: false,
          dryRun: dryRun,
          durationMs: sw.elapsedMilliseconds,
          summary: 'Invalid argument: ${e.message}',
        ),
      );
      return _rpcResult(id, {
        'isError': true,
        'content': [
          {
            'type': 'text',
            'text': jsonEncode({'error': 'invalid_arguments', 'message': e.message}),
          },
        ],
      });
    } catch (e) {
      _emitAudit(
        McpAuditEntry(
          timestamp: DateTime.now(),
          method: 'tools/call',
          toolName: toolName,
          allowed: false,
          dryRun: dryRun,
          durationMs: sw.elapsedMilliseconds,
          summary: 'Tool execution failed: $e',
        ),
      );
      return _rpcResult(id, {
        'isError': true,
        'content': [
          {
            'type': 'text',
            'text': jsonEncode({'error': 'execution_failed', 'message': '$e'}),
          },
        ],
      });
    }
  }

  Future<Map<String, Object?>> _invokeTool(
    String toolName,
    Map<String, Object?> args, {
    required bool dryRun,
  }) async {
    switch (toolName) {
      case 'vynbox_get_status':
        return bridge.getStatus();
      case 'vynbox_list_cores':
        return bridge.listCores();
      case 'vynbox_switch_core':
        final core = args['core']?.toString().trim() ?? '';
        if (core.isEmpty) {
          throw const FormatException('Missing required argument: core');
        }
        return bridge.switchCore(core, dryRun: dryRun);
      case 'vynbox_list_groups':
        return bridge.listGroups();
      case 'vynbox_select_proxy':
        final group = args['group']?.toString().trim() ?? '';
        final proxy = args['proxy']?.toString().trim() ?? '';
        if (group.isEmpty || proxy.isEmpty) {
          throw const FormatException('Missing required arguments: group and proxy');
        }
        return bridge.selectProxy(group, proxy, dryRun: dryRun);
      case 'vynbox_test_delay':
        final proxy = args['proxy']?.toString().trim() ?? '';
        if (proxy.isEmpty) {
          throw const FormatException('Missing required argument: proxy');
        }
        final url = args['url']?.toString().trim();
        return bridge.testDelay(
          proxy,
          testUrl: (url == null || url.isEmpty) ? null : url,
        );
      case 'vynbox_set_mode':
        final mode = args['mode']?.toString().trim().toLowerCase() ?? '';
        if (!const {'rule', 'global', 'direct'}.contains(mode)) {
          throw FormatException('Unsupported mode "$mode". Expected rule, global, or direct.');
        }
        return bridge.setOutboundMode(mode, dryRun: dryRun);
      case 'vynbox_get_connections':
        return bridge.getConnections();
      case 'vynbox_get_logs':
        final rawLimit = args['limit'];
        final parsed = rawLimit is int
            ? rawLimit
            : int.tryParse(rawLimit?.toString() ?? '') ?? 50;
        final limit = parsed.clamp(1, 200);
        final level = args['level']?.toString().trim().toLowerCase();
        return bridge.getLogs(
          limit: limit,
          level: (level == null || level.isEmpty) ? null : level,
        );
      case 'vynbox_tailscale_status':
        return bridge.getTailscaleStatus();
      default:
        throw FormatException('Unknown tool: $toolName');
    }
  }

  void _emitAudit(McpAuditEntry raw) {
    final cb = onAudit;
    if (cb == null) return;
    cb(
      McpAuditEntry(
        timestamp: DateTime.now(),
        method: raw.method,
        toolName: raw.toolName,
        allowed: raw.allowed,
        readOnlyBlocked: raw.readOnlyBlocked,
        dryRun: raw.dryRun,
        durationMs: raw.durationMs,
        summary: raw.summary,
      ),
    );
  }

  Map<String, Object?> _rpcResult(Object? id, Map<String, Object?> result) => {
    'jsonrpc': '2.0',
    'id': id,
    'result': result,
  };

  Map<String, Object?> _rpcError(Object? id, int code, String message) => {
    'jsonrpc': '2.0',
    'id': id,
    'error': {'code': code, 'message': message},
  };

  Future<void> _writeJson(
    HttpResponse response,
    int statusCode,
    Map<String, Object?> payload,
  ) async {
    response.statusCode = statusCode;
    response.headers.contentType = ContentType.json;
    response.headers.set('Cache-Control', 'no-store');
    response.write(jsonEncode(payload));
    await response.close();
  }
}
