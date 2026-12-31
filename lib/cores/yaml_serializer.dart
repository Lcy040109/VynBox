import 'package:yaml/yaml.dart';

/// Deterministic multi-line YAML 1.2 / Go `gopkg.in/yaml.v3`-safe serializer
/// and structured YAML diagnostic formatter.
///
/// Key safety invariants:
/// - NEVER escapes `/` as `\/` (which Android `org.json.JSONObject.toString()`
///   emits and Go `gopkg.in/yaml.v3` rejects with `yaml: found unknown escape character`).
/// - NEVER emits UTF-16 surrogate escapes (`\uD800..\uDFFF`), keeping UTF-8
///   emoji and CJK node names intact.
/// - Double-quotes all string values so numeric strings like `short-id: "01234567"`,
///   regexes (`policy-priority`), URLs, and CIDRs are never mangled by YAML 1.1 typing.
/// - Outputs multi-line indented YAML so `mihomo -t` reports exact line numbers.
class YamlSafeSerializer {
  static final RegExp _plainKeyPattern = RegExp(r'^[A-Za-z0-9_-]+$');
  static final RegExp _unquotedShortIdPattern = RegExp(
    r'((?:^|[\s,{])short-id\s*:\s*)([0-9a-fA-F]+)([,\s}\r\n]|$)',
    multiLine: true,
  );

  /// Normalizes common real-world Clash YAML quirks before Dart `loadYaml`:
  /// - Strips leading UTF-8 BOM (`\uFEFF`)
  /// - Quotes unquoted hexadecimal `short-id` scalars so leading zeros survive
  static String normalizeYamlSource(String rawYaml) {
    var out = rawYaml;
    if (out.startsWith('\uFEFF')) {
      out = out.substring(1);
    }
    return out.replaceAllMapped(
      _unquotedShortIdPattern,
      (m) => '${m[1]}"${m[2]}"${m[3]}',
    );
  }

  /// Recursively converts `YamlMap` / `YamlList` nodes into plain Dart collections,
  /// expanding YAML 1.1 merge keys (`<<: *anchor` and `<<: [*a, *b]`) cleanly so
  /// downstream serializers never emit broken literal `"<<"` keys.
  static Object? toPlainObject(Object? value) {
    if (value is YamlMap || value is Map) {
      final raw = value as Map;
      final merged = <String, Object?>{};
      final explicitKeys = <String>{};

      // Pass 1: record all explicit non-merge keys so they always override merged keys.
      for (final entry in raw.entries) {
        final key = entry.key.toString();
        if (key == '<<') continue;
        explicitKeys.add(key);
      }

      // Pass 2: expand YAML 1.1 `<<` merge keys in spec precedence order
      // (earlier list entries take precedence over later ones; explicit keys win over all).
      for (final entry in raw.entries) {
        final key = entry.key.toString();
        if (key == '<<') {
          _applyYamlMerge(merged, entry.value, explicitKeys);
          continue;
        }
        merged[key] = toPlainObject(entry.value);
      }
      return merged;
    }
    if (value is Iterable) {
      return value.map(toPlainObject).toList();
    }
    return value;
  }

  static void _applyYamlMerge(
    Map<String, Object?> target,
    Object? mergeValue,
    Set<String> explicitKeys,
  ) {
    final plain = toPlainObject(mergeValue);
    if (plain is Map) {
      for (final entry in plain.entries) {
        final k = entry.key.toString();
        if (!explicitKeys.contains(k) && !target.containsKey(k)) {
          target[k] = entry.value;
        }
      }
    } else if (plain is List) {
      for (final item in plain) {
        if (item is Map) {
          for (final entry in item.entries) {
            final k = entry.key.toString();
            if (!explicitKeys.contains(k) && !target.containsKey(k)) {
              target[k] = entry.value;
            }
          }
        }
      }
    }
  }

  /// Encodes a Dart Map/List/scalar structure into multi-line `yaml.v3`-safe YAML.
  static String encode(Object? value) {
    final plain = toPlainObject(value);
    final sb = StringBuffer();
    _writeNode(sb, plain, 0);
    final out = sb.toString();
    return out.endsWith('\n') ? out : '$out\n';
  }

  /// Quotes a string for YAML double-quoted scalar without escaping `/`.
  static String quoteString(String value) {
    final sb = StringBuffer('"');
    for (var i = 0; i < value.length; i++) {
      final code = value.codeUnitAt(i);
      switch (code) {
        case 0x5C: // \
          sb.write(r'\\');
        case 0x22: // "
          sb.write(r'\"');
        case 0x08: // \b
          sb.write(r'\b');
        case 0x0C: // \f
          sb.write(r'\f');
        case 0x0A: // \n
          sb.write(r'\n');
        case 0x0D: // \r
          sb.write(r'\r');
        case 0x09: // \t
          sb.write(r'\t');
        case 0x85: // NEL
          sb.write(r'\N');
        case 0x2028: // LS
          sb.write(r'\L');
        case 0x2029: // PS
          sb.write(r'\P');
        default:
          if (code < 0x20 || code == 0x7F) {
            sb.write(r'\x');
            sb.write(code.toRadixString(16).padLeft(2, '0'));
          } else {
            sb.writeCharCode(code);
          }
      }
    }
    sb.write('"');
    return sb.toString();
  }

  static String _formatKey(String key) {
    if (key.isNotEmpty && _plainKeyPattern.hasMatch(key)) {
      return key;
    }
    return quoteString(key);
  }

  static bool _isInline(Object? value) {
    if (value == null || value is bool || value is num || value is String) {
      return true;
    }
    if (value is List && value.isEmpty) return true;
    if (value is Map && value.isEmpty) return true;
    return false;
  }

  static String _formatInline(Object? value) {
    if (value == null) return 'null';
    if (value is bool) return value ? 'true' : 'false';
    if (value is num) {
      if (value is double && (!value.isFinite)) return 'null';
      return value.toString();
    }
    if (value is String) return quoteString(value);
    if (value is List) return '[]';
    if (value is Map) return '{}';
    return quoteString(value.toString());
  }

  static void _writeNode(StringBuffer sb, Object? value, int indent) {
    final pad = ' ' * indent;
    if (_isInline(value)) {
      sb.writeln('$pad${_formatInline(value)}');
      return;
    }
    if (value is Map) {
      for (final entry in value.entries) {
        final k = _formatKey(entry.key.toString());
        final v = entry.value;
        if (_isInline(v)) {
          sb.writeln('$pad$k: ${_formatInline(v)}');
        } else {
          sb.writeln('$pad$k:');
          _writeNode(sb, v, indent + 2);
        }
      }
      return;
    }
    if (value is List) {
      for (final item in value) {
        if (_isInline(item)) {
          sb.writeln('$pad- ${_formatInline(item)}');
        } else if (item is Map) {
          final entries = item.entries.toList();
          for (var i = 0; i < entries.length; i++) {
            final entry = entries[i];
            final k = _formatKey(entry.key.toString());
            final v = entry.value;
            final prefix = i == 0 ? '$pad- ' : '$pad  ';
            if (_isInline(v)) {
              sb.writeln('$prefix$k: ${_formatInline(v)}');
            } else {
              sb.writeln('$prefix$k:');
              _writeNode(sb, v, indent + 4);
            }
          }
        } else {
          sb.writeln('$pad-');
          _writeNode(sb, item, indent + 2);
        }
      }
    }
  }

  /// Formats a [YamlException] with 1-based line/column and config source label.
  static String formatYamlError(
    Object error, {
    String sourceLabel = '订阅配置 YAML',
  }) {
    if (error is YamlException) {
      final span = error.span;
      final loc = span != null
          ? '第 ${span.start.line + 1} 行第 ${span.start.column + 1} 列'
          : '位置未知';
      final msg = error.message.trim();
      return 'YAML 语法错误（来源：$sourceLabel，$loc）：$msg';
    }
    return 'YAML 解析失败（来源：$sourceLabel）：$error';
  }
}
