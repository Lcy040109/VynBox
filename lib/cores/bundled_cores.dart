import 'dart:io';

import 'package:path/path.dart' as p;

import 'core_types.dart';

/// One optional CLI core shipped inside the desktop installer.
///
/// Only files whose SHA-256 is in [sha256] are ever registered. The hashes are
/// the unmodified upstream release binaries, so a replaced or corrupted file in
/// the install directory is ignored instead of being executed.
class BundledCorePin {
  const BundledCorePin({
    required this.kind,
    required this.fileName,
    required this.version,
    required this.sha256,
  });

  final CoreKind kind;
  final String fileName;
  final String version;
  final Set<String> sha256;
}

class BundledCores {
  BundledCores._();

  /// Directory name used next to the Windows executable, and under
  /// `Contents/Resources` on macOS (kept out of the signed code locations so
  /// the upstream binaries stay byte-identical to their published hashes).
  static const dirName = 'cores';

  /// Windows x64 official release binaries (same pins as the cross-core tests).
  static const windows = <BundledCorePin>[
    BundledCorePin(
      kind: CoreKind.mihomoSmart,
      fileName: 'mihomo-smart.exe',
      version: 'alpha-smart-1348c4d',
      sha256: {
        '25a9078b1fb792c37885ecae1641f04eca6d77a5ea5beba1aabdfa7f97fdc29c',
      },
    ),
    BundledCorePin(
      kind: CoreKind.singBox,
      fileName: 'sing-box.exe',
      version: 'v1.14.9',
      sha256: {
        '3b05bed4dcbfcaf2cea3de786486d8bcc0354582b104a31db67c3a7c27ff9b2c',
      },
    ),
    BundledCorePin(
      kind: CoreKind.xray,
      fileName: 'xray.exe',
      version: 'v26.11.9',
      sha256: {
        '1ca7a2cf61ba2c5d20b21a80d405b57933939751081cb289f07bd8ddf7cc3185',
      },
    ),
    BundledCorePin(
      kind: CoreKind.concord,
      fileName: 'concord.exe',
      version: 'v0.1.1+3',
      sha256: {
        'f1f4bdc92fa0b06cf4cd639998fe8493a400c2288c431529c981d642d58d674b',
      },
    ),
  ];

  /// macOS official release binaries (arm64 and x86_64 per-architecture DMGs).
  static const macos = <BundledCorePin>[
    BundledCorePin(
      kind: CoreKind.mihomoSmart,
      fileName: 'mihomo-smart',
      version: 'alpha-smart-1348c4d',
      sha256: {
        '09c79cfbe6e1d77b4da0b203391f179e4219b747588207bbdb0df692724550b4',
        'd38898b60713487bdf8c27f142332f494d90209aaa8633fade9b3e6405229b28',
      },
    ),
    BundledCorePin(
      kind: CoreKind.singBox,
      fileName: 'sing-box',
      version: 'v1.14.10',
      sha256: {
        '133114ae2b87a7a6b71f62b098c4b5f6d91c3e12bf57d65b5e8e7db4f898eaed',
        'bc15eddc1b26b4da89474d2e4001472778673d33d8f96936513d9fc0d47f4529',
      },
    ),
    BundledCorePin(
      kind: CoreKind.xray,
      fileName: 'xray',
      version: 'v26.11.9',
      sha256: {
        '1b2d5ebe3a4c332203db24b81a052c6d6688a7f80705090f031b7416013ee1b2',
        'e0421c5877c4819f672b5bc56e553502a4e14efcc17ec88691240a5d7f52cc31',
      },
    ),
    BundledCorePin(
      kind: CoreKind.concord,
      fileName: 'concord',
      version: 'v0.1.1+3',
      sha256: {
        '63ce5f73edd5478e2ff8ca7e78c97e0e240a9b616a718733059dbdf00830b794',
        'c5d2b139020c708194d396a6fe09dbe576999c4ad122b89bb4a5cdf856fd9fb8',
      },
    ),
  ];

  /// Official standalone Smart CLI builds. They do not speak Bettbox IPC and
  /// must run through the external runner instead of ClashService.
  static final Set<String> standaloneSmartDigests = {
    for (final pin in [...windows, ...macos])
      if (pin.kind == CoreKind.mihomoSmart) ...pin.sha256,
  };

  static List<BundledCorePin> pinsFor({required bool isWindows, required bool isMacOS}) {
    if (isWindows) return windows;
    if (isMacOS) return macos;
    return const [];
  }

  /// Windows: `<exe dir>\cores`. macOS: `VynBox.app/Contents/Resources/cores`.
  static String defaultDir(String bundledMihomoPath, {required bool isMacOS}) {
    final exeDir = p.dirname(bundledMihomoPath);
    if (isMacOS && p.basename(exeDir) == 'MacOS') {
      return p.normalize(p.join(exeDir, '..', 'Resources', dirName));
    }
    return p.join(exeDir, dirName);
  }

  static bool isInside(String dir, String filePath) =>
      p.isWithin(p.normalize(dir), p.normalize(filePath));

  static Future<FileStat?> statIfFile(String path) async {
    final stat = await FileStat.stat(path);
    return stat.type == FileSystemEntityType.file ? stat : null;
  }
}
