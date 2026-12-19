import 'dart:convert';
import 'dart:io';

import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/cores/packaged_core.dart';
import 'package:yaml/yaml.dart';

import 'chain_proxy_engine.dart';

enum DiagStatus { pass, warn, fail, skipped }

class DiagCheckItem {
  final String id;
  final String title;
  final DiagStatus status;
  final String summary;
  final String detail;
  final int elapsedMs;

  const DiagCheckItem({
    required this.id,
    required this.title,
    required this.status,
    required this.summary,
    this.detail = '',
    this.elapsedMs = 0,
  });
}

/// Real local & network diagnostics engine (zero mocked/synthetic pass states).
class NetworkDiagnosticsEngine {
  /// Probes whether the local loopback proxy port is actively accepting TCP connections.
  static Future<DiagCheckItem> checkLocalProxyPort(
    int port, {
    Duration timeout = const Duration(seconds: 2),
  }) async {
    final sw = Stopwatch()..start();
    if (port < 1 || port > 65535) {
      return const DiagCheckItem(
        id: 'local_proxy_port',
        title: '本机代理端口监听',
        status: DiagStatus.fail,
        summary: '端口号无效',
      );
    }
    try {
      final sock = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: timeout,
      );
      sw.stop();
      sock.destroy();
      return DiagCheckItem(
        id: 'local_proxy_port',
        title: '本机代理端口监听',
        status: DiagStatus.pass,
        summary: '127.0.0.1:$port 已就绪（${sw.elapsedMilliseconds}ms）',
        elapsedMs: sw.elapsedMilliseconds,
      );
    } catch (e) {
      sw.stop();
      return DiagCheckItem(
        id: 'local_proxy_port',
        title: '本机代理端口监听',
        status: DiagStatus.warn,
        summary: '127.0.0.1:$port 未监听（代理未启动或使用其他端口）',
        detail: e.toString(),
        elapsedMs: sw.elapsedMilliseconds,
      );
    }
  }

  /// Real system DNS resolution check via `InternetAddress.lookup`.
  static Future<DiagCheckItem> checkDnsResolution(
    String host, {
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final sw = Stopwatch()..start();
    try {
      final addrs = await InternetAddress.lookup(host).timeout(timeout);
      sw.stop();
      final v4 = addrs
          .where((a) => a.type == InternetAddressType.IPv4)
          .map((a) => a.address)
          .toList();
      final v6 = addrs
          .where((a) => a.type == InternetAddressType.IPv6)
          .map((a) => a.address)
          .toList();
      if (addrs.isEmpty) {
        return DiagCheckItem(
          id: 'dns_lookup',
          title: '系统 DNS 解析（$host）',
          status: DiagStatus.fail,
          summary: '解析返回空结果',
          elapsedMs: sw.elapsedMilliseconds,
        );
      }
      return DiagCheckItem(
        id: 'dns_lookup',
        title: '系统 DNS 解析（$host）',
        status: DiagStatus.pass,
        summary: '解析成功（IPv4: ${v4.length}, IPv6: ${v6.length}，${sw.elapsedMilliseconds}ms）',
        detail: [...v4.take(3), ...v6.take(2)].join(', '),
        elapsedMs: sw.elapsedMilliseconds,
      );
    } catch (e) {
      sw.stop();
      return DiagCheckItem(
        id: 'dns_lookup',
        title: '系统 DNS 解析（$host）',
        status: DiagStatus.fail,
        summary: 'DNS 解析失败（${sw.elapsedMilliseconds}ms）',
        detail: e.toString(),
        elapsedMs: sw.elapsedMilliseconds,
      );
    }
  }

  /// Real TCP connect latency probe to a target host:port.
  static Future<DiagCheckItem> checkTcpEndpoint(
    String host,
    int port, {
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final ms = await NativeCoreProxyAdapter.probeTcpLatency(
      host,
      port,
      timeout: timeout,
    );
    if (ms < 0) {
      return DiagCheckItem(
        id: 'tcp_probe',
        title: 'TCP 连通性（$host:$port）',
        status: DiagStatus.fail,
        summary: '连接失败或超时',
      );
    }
    return DiagCheckItem(
      id: 'tcp_probe',
      title: 'TCP 连通性（$host:$port）',
      status: DiagStatus.pass,
      summary: 'TCP 握手成功（${ms}ms）',
      elapsedMs: ms,
    );
  }

  /// Real static safety & compatibility audit of the active profile YAML.
  static DiagCheckItem checkProfileSafety(
    String? yamlContent, {
    required CoreKind activeCore,
    CoreConfigMode configMode = CoreConfigMode.unified,
  }) {
    final sw = Stopwatch()..start();
    if (yamlContent == null || yamlContent.trim().isEmpty) {
      return const DiagCheckItem(
        id: 'profile_safety',
        title: '配置安全与环路自检',
        status: DiagStatus.skipped,
        summary: '当前未选中配置文件',
      );
    }
    final normalized = activeCore.isMihomoFamily
        ? PackagedCore.quoteShortIds(yamlContent)
        : yamlContent;
    final report = CoreRegistry.adapterFor(activeCore).checkConfigCompatibility(
      normalized,
      configMode: configMode,
    );
    if (!report.compatible) {
      sw.stop();
      return DiagCheckItem(
        id: 'profile_safety',
        title: '配置安全与环路自检',
        status: DiagStatus.fail,
        summary: '${activeCore.displayName} 兼容性校验未通过',
        detail: report.errors.join(' | '),
        elapsedMs: sw.elapsedMilliseconds,
      );
    }

    if (activeCore.isMihomoFamily) {
      final nodes = ChainProxyEngine.parseProxies(normalized);
      final edges = <String, String>{
        for (final n in nodes)
          if (n.dialerProxy != null && n.dialerProxy!.isNotEmpty)
            n.name: n.dialerProxy!,
      };
      final cycle = ChainProxyEngine.detectCycle(edges);
      if (cycle != null) {
        sw.stop();
        return DiagCheckItem(
          id: 'profile_safety',
          title: '配置安全与环路自检',
          status: DiagStatus.fail,
          summary: '检测到 dialer-proxy 代理环路',
          detail: cycle.join(' -> '),
          elapsedMs: sw.elapsedMilliseconds,
        );
      }

      // Check dns.respect-rules without proxy-server-nameserver.
      final warnings = <String>[...report.warnings];
      try {
        final doc = loadYaml(normalized);
        if (doc is YamlMap && doc['dns'] is YamlMap) {
          final dns = doc['dns'] as YamlMap;
          if (dns['respect-rules'] == true) {
            final psns = dns['proxy-server-nameserver'];
            if (psns is! YamlList || psns.isEmpty) {
              warnings.add('dns.respect-rules 已开启但缺少 proxy-server-nameserver（VynBox 会在启动 Smart 时自动安全补全）');
            }
          }
        }
      } catch (_) {}

      sw.stop();
      return DiagCheckItem(
        id: 'profile_safety',
        title: '配置安全与环路自检',
        status: warnings.isEmpty ? DiagStatus.pass : DiagStatus.warn,
        summary: '通过（${nodes.length} 个节点，${edges.length} 条链式绑定，无环路）',
        detail: warnings.join(' | '),
        elapsedMs: sw.elapsedMilliseconds,
      );
    }

    sw.stop();
    return DiagCheckItem(
      id: 'profile_safety',
      title: '配置安全与环路自检',
      status: report.warnings.isEmpty ? DiagStatus.pass : DiagStatus.warn,
      summary: '${activeCore.displayName} 预检通过',
      detail: report.warnings.join(' | '),
      elapsedMs: sw.elapsedMilliseconds,
    );
  }

  /// Sends a real HTTP GET through the local HTTP/mixed proxy port and reports
  /// actual status code & elapsed latency. Skips honestly if proxy is not running.
  static Future<DiagCheckItem> checkHttpThroughLocalProxy({
    required int proxyPort,
    required Uri targetUri,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final portCheck = await checkLocalProxyPort(proxyPort);
    if (portCheck.status != DiagStatus.pass) {
      return const DiagCheckItem(
        id: 'proxy_http_egress',
        title: '代理链路 HTTP 实测',
        status: DiagStatus.skipped,
        summary: '本机代理端口未监听，已跳过代理出口探测',
      );
    }
    final sw = Stopwatch()..start();
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..findProxy = (_) => 'PROXY 127.0.0.1:$proxyPort';
    try {
      final req = await client.getUrl(targetUri).timeout(timeout);
      req.headers.set(HttpHeaders.userAgentHeader, 'VynBox-Diag/1.1.1');
      final res = await req.close().timeout(timeout);
      final body = await res
          .transform(const Utf8Decoder(allowMalformed: true))
          .take(1)
          .join();
      sw.stop();
      final preview = body.trim().replaceAll(RegExp(r'\s+'), ' ');
      final shortPreview =
          preview.length > 60 ? '${preview.substring(0, 60)}…' : preview;
      return DiagCheckItem(
        id: 'proxy_http_egress',
        title: '代理链路 HTTP 实测',
        status: (res.statusCode >= 200 && res.statusCode < 400)
            ? DiagStatus.pass
            : DiagStatus.warn,
        summary: 'HTTP ${res.statusCode}（${sw.elapsedMilliseconds}ms）',
        detail: shortPreview,
        elapsedMs: sw.elapsedMilliseconds,
      );
    } catch (e) {
      sw.stop();
      return DiagCheckItem(
        id: 'proxy_http_egress',
        title: '代理链路 HTTP 实测',
        status: DiagStatus.fail,
        summary: '经由代理请求失败（${sw.elapsedMilliseconds}ms）',
        detail: e.toString(),
        elapsedMs: sw.elapsedMilliseconds,
      );
    } finally {
      client.close(force: true);
    }
  }
}
