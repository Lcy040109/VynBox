import 'dart:io';

import 'package:path/path.dart' as p;

import 'concord_adapter.dart';
import 'core_manager.dart';
import 'core_registry.dart';
import 'core_types.dart';
import 'external_core_runner.dart';

/// Result of validating a Clash YAML profile containing `type: smart` proxy
/// groups without modifying or downgrading the user's original configuration.
class SmartProfileValidationResult {
  final bool valid;
  final List<String> detectedSmartGroups;
  final List<CoreKind> compatibleCores;
  final String notice;
  final String? error;

  const SmartProfileValidationResult({
    required this.valid,
    this.detectedSmartGroups = const [],
    this.compatibleCores = const [],
    this.notice = '',
    this.error,
  });
}

/// Validates profiles that contain `type: smart` proxy groups when ordinary
/// Mihomo rejects them with `unsupported type: smart`.
///
/// Guarantees:
/// - Never converts `type: smart` into `select` / `url-test` / `fallback`.
/// - Never deletes user proxies, proxy-groups, or routing rules.
/// - Performs structural compatibility checks for Mihomo Smart & Concord, and
///   when a desktop Smart/Concord binary is installed, executes real binary
///   pre-flight validation (`-t -f` / `-t -c`) on an unmodified temporary copy.
class SmartProfileValidator {
  static bool isSmartGroupRejection(String message) {
    final lower = message.toLowerCase();
    return lower.contains('unsupported type: smart') ||
        (lower.contains('proxy group') && lower.contains('smart'));
  }

  static Future<SmartProfileValidationResult> validateSmartYaml(
    String rawYaml, {
    CoreManager? coreManager,
  }) async {
    final trimmed = rawYaml.trim();
    if (trimmed.isEmpty) {
      return const SmartProfileValidationResult(
        valid: false,
        error: '配置内容为空。',
      );
    }

    final smartReport = CoreRegistry.adapterFor(CoreKind.mihomoSmart)
        .checkConfigCompatibility(trimmed, configMode: CoreConfigMode.unified);
    final concordReport = ConcordAdapter().checkConfigCompatibility(
      trimmed,
      configMode: CoreConfigMode.unified,
    );

    final smartGroups = <String>{
      ...smartReport.detectedSmartGroups,
      ...concordReport.detectedSmartGroups,
    }.toList();

    if (smartGroups.isEmpty) {
      return const SmartProfileValidationResult(
        valid: false,
        error: '配置中未检测到有效的 type: smart 策略组。',
      );
    }

    final compatibleCores = <CoreKind>[
      if (smartReport.compatible) CoreKind.mihomoSmart,
      if (concordReport.compatible) CoreKind.concord,
    ];

    if (compatibleCores.isEmpty) {
      final combinedErrors = <String>[
        ...smartReport.errors,
        ...concordReport.errors,
      ];
      return SmartProfileValidationResult(
        valid: false,
        detectedSmartGroups: smartGroups,
        error: combinedErrors.isNotEmpty
            ? combinedErrors.first
            : 'Smart 配置结构校验未通过，请检查 YAML 语法与策略组定义。',
      );
    }

    // If a real desktop Smart or Concord binary is installed, also verify with
    // the native pre-flight command on an unmodified temporary file.
    final mgr = coreManager ?? CoreManager.maybeInstance;
    if (mgr != null && !mgr.isAndroid) {
      final runner = ExternalCoreRunner();
      CoreKind? binaryCheckKind;
      String? binaryPath;
      if (mgr.state.activeCore == CoreKind.mihomoSmart &&
          mgr.state.installed[CoreKind.mihomoSmart] != null) {
        binaryCheckKind = CoreKind.mihomoSmart;
        binaryPath = mgr.state.installed[CoreKind.mihomoSmart]!.filePath;
      } else if (mgr.state.activeCore == CoreKind.concord &&
          mgr.state.installed[CoreKind.concord] != null) {
        binaryCheckKind = CoreKind.concord;
        binaryPath = mgr.state.installed[CoreKind.concord]!.filePath;
      } else if (mgr.state.installed[CoreKind.mihomoSmart] != null) {
        binaryCheckKind = CoreKind.mihomoSmart;
        binaryPath = mgr.state.installed[CoreKind.mihomoSmart]!.filePath;
      } else if (mgr.state.installed[CoreKind.concord] != null) {
        binaryCheckKind = CoreKind.concord;
        binaryPath = mgr.state.installed[CoreKind.concord]!.filePath;
      }

      if (binaryCheckKind != null &&
          binaryPath != null &&
          await File(binaryPath).exists()) {
        final tempDir = await Directory.systemTemp.createTemp(
          'vynbox_smart_check_',
        );
        try {
          final tempYaml = File(p.join(tempDir.path, 'profile.yaml'));
          final contentToCheck = binaryCheckKind == CoreKind.concord
              ? (ConcordAdapter.prepareRuntimeYaml(trimmed).outputContent ??
                    trimmed)
              : trimmed;
          await tempYaml.writeAsString(contentToCheck, flush: true);
          final preflight = await runner.validateConfigWithBinary(
            kind: binaryCheckKind,
            binaryPath: binaryPath,
            configPath: tempYaml.path,
            workDir: tempDir.path,
          );
          if (!preflight.valid) {
            final detail = ExternalCoreRunner.extractDiagnosticSummary(
              preflight.output,
            );
            return SmartProfileValidationResult(
              valid: false,
              detectedSmartGroups: smartGroups,
              error:
                  '${binaryCheckKind.displayName} 配置预检未通过（exit ${preflight.exitCode}）'
                  '${detail.isNotEmpty ? '：$detail' : ''}',
            );
          }
        } finally {
          try {
            await tempDir.delete(recursive: true);
          } catch (_) {}
        }
      }
    }

    final coreLabels = compatibleCores.map((c) => c.displayName).join(' / ');
    return SmartProfileValidationResult(
      valid: true,
      detectedSmartGroups: List.unmodifiable(smartGroups),
      compatibleCores: List.unmodifiable(compatibleCores),
      notice:
          '检测到 Smart 策略组（${smartGroups.join('、')}），已完整保留原始配置。普通 Mihomo 不支持 type: smart，请使用 $coreLabels 运行。',
    );
  }
}
