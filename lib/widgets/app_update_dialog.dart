import 'package:bett_box/common/common.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/providers/app.dart';
import 'package:bett_box/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'dialog.dart';

/// Explicit user-choice dialog shown whenever a newer VynBox version is
/// detected on any platform (Android, Windows, macOS, iOS/iPadOS, Linux).
class AppUpdatePromptDialog extends StatelessWidget {
  final String currentVersion;
  final String tagName;
  final String? releaseTitle;
  final String? releaseNotes;
  final String? publishedAt;
  final bool canDirectDownload;
  final bool isReadyToInstall;
  final bool allowSkip;
  final VoidCallback? onOpenReleaseNotes;

  const AppUpdatePromptDialog({
    super.key,
    required this.currentVersion,
    required this.tagName,
    this.releaseTitle,
    this.releaseNotes,
    this.publishedAt,
    required this.canDirectDownload,
    this.isReadyToInstall = false,
    this.allowSkip = true,
    this.onOpenReleaseNotes,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final currentTag = normalizeVersionTag(currentVersion);
    final actionLabel = isReadyToInstall
        ? '立即安装'
        : canDirectDownload
        ? '立即更新'
        : '前往下载';
    final hintText = isReadyToInstall
        ? '新版本安装包已下载并校验完成，您可以立即安装，或选择暂不更新。'
        : canDirectDownload
        ? '点击「$actionLabel」将下载并通过 SHA-256 校验后安装；选择「暂不更新」不会自动下载。'
        : '点击「$actionLabel」将打开官方下载页获取新版本；选择「暂不更新」不会下载。';

    return CommonDialog(
      title: '发现新版本',
      actions: [
        if (allowSkip)
          TextButton(
            onPressed: () =>
                Navigator.of(context).pop(AppUpdatePromptAction.skip),
            child: const Text('跳过此版本'),
          ),
        TextButton(
          onPressed: () =>
              Navigator.of(context).pop(AppUpdatePromptAction.later),
          child: const Text('暂不更新'),
        ),
        TextButton(
          onPressed: () =>
              Navigator.of(context).pop(AppUpdatePromptAction.update),
          child: Text(actionLabel),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: colorScheme.primary.opacity12,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '$currentTag  →  $tagName',
                  style: context.textTheme.labelLarge?.copyWith(
                    color: colorScheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (publishedAt != null && publishedAt!.isNotEmpty)
                Text(
                  publishedAt!,
                  style: context.textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
          if (releaseTitle != null &&
              releaseTitle!.isNotEmpty &&
              releaseTitle != tagName) ...[
            const SizedBox(height: 10),
            Text(
              releaseTitle!,
              style: context.textTheme.titleSmall?.copyWith(
                color: colorScheme.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          if (releaseNotes != null && releaseNotes!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                releaseNotes!,
                style: context.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Text(
            hintText,
            style: context.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          if (onOpenReleaseNotes != null) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: onOpenReleaseNotes,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.open_in_new, size: 15),
                label: const Text('查看完整更新说明'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class AppUpdateDialog extends ConsumerWidget {
  const AppUpdateDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final update = ref.watch(appUpdateStateProvider);
    if (update == null) return const SizedBox.shrink();
    final status = update.status;
    final progress = status == AppUpdateStatus.ready ? 1.0 : update.progress;
    return CommonDialog(
      title: appLocalizations.discoverNewVersion,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            status == AppUpdateStatus.downloading
                ? appLocalizations.backgroundDownload
                : appLocalizations.close,
          ),
        ),
        if (status == AppUpdateStatus.ready)
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(appLocalizations.install),
          ),
        if (status == AppUpdateStatus.available)
          TextButton(
            onPressed: globalState.appController.downloadAppUpdate,
            child: Text(appLocalizations.retry),
          ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            update.tagName,
            style: context.textTheme.headlineSmall?.copyWith(
              color: context.colorScheme.onSurface,
            ),
          ),
          const SizedBox(height: 16),
          LinearProgressIndicator(
            value: status == AppUpdateStatus.downloading && progress == 0
                ? null
                : progress,
            minHeight: 6,
            borderRadius: BorderRadius.circular(3),
            backgroundColor: context.colorScheme.primary.opacity12,
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(switch (status) {
                  AppUpdateStatus.available =>
                    appLocalizations.updateDownloadFailed,
                  AppUpdateStatus.downloading =>
                    appLocalizations.updateDownloading,
                  AppUpdateStatus.ready => appLocalizations.updateDownloaded,
                }),
              ),
              if (status != AppUpdateStatus.available)
                Text('${(progress * 100).floor()}%'),
            ],
          ),
        ],
      ),
    );
  }
}
