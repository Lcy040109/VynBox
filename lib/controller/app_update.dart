part of '../controller.dart';

extension AppControllerUpdate on AppController {
  void _scheduleUpdateCheck() {
    _updateCheckTimer?.cancel();
    final delay = Duration(seconds: globalState.isStart ? 3 : 5);
    _updateCheckTimer = Zone.root.run(
      () => Timer(delay, () => unawaited(autoCheckUpdate())),
    );
  }

  Future<void> autoCheckUpdate() async {
    if (_isUpdateChecked) return;
    final prefs = await preferences.sharedPreferencesCompleter.future;
    final lastCheckTime = prefs?.getInt('last_check_update_time') ?? 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    final isAutoCheck = _ref.read(appSettingProvider).autoCheckUpdate;

    final forceCheck =
        (now - lastCheckTime) > const Duration(days: 28).inMilliseconds;

    if (appUpdater.isSupported && !globalState.isPre) {
      unawaited(appUpdater.removeVersion(globalState.packageInfo.version));
    }

    if (!isAutoCheck && !forceCheck) return;

    final Map<String, dynamic>? res;
    try {
      res = await request.checkForUpdate();
    } catch (_) {
      return;
    }
    _isUpdateChecked = true;
    if (res != null && !kDebugMode) {
      unawaited(_handleNewVersion(res));
    }

    await prefs?.setInt('last_check_update_time', now);
  }

  void _setAppUpdate(AppUpdate? update) {
    _ref.read(appUpdateStateProvider.notifier).value = update;
  }

  Future<void> _markAppUpdate(String tagName) async {
    final current = _ref.read(appUpdateStateProvider);
    if (current?.tagName == tagName) {
      final path = current?.filePath;
      if (current?.status != AppUpdateStatus.ready ||
          (path != null && File(path).existsSync())) {
        return;
      }
    }
    final downloaded = appUpdater.isSupported
        ? await appUpdater.findDownloaded(tagName)
        : null;
    final latest = _ref.read(appUpdateStateProvider);
    if (latest?.tagName == tagName &&
        latest?.status == AppUpdateStatus.downloading) {
      return;
    }
    _setAppUpdate(
      downloaded == null
          ? AppUpdate(tagName: tagName)
          : AppUpdate(
              tagName: tagName,
              status: AppUpdateStatus.ready,
              filePath: downloaded.path,
            ),
    );
  }

  Future<void> _handleNewVersion(Map<String, dynamic> data) async {
    final tagName = normalizeVersionTag((data['tag_name'] ?? '').toString());
    if (tagName.isEmpty) return;
    final normalizedData = {...data, 'tag_name': tagName};
    _latestUpdateData = normalizedData;
    await _markAppUpdate(tagName);

    final prefs = await preferences.sharedPreferencesCompleter.future;
    final skippedTag = prefs?.getString(skippedUpdateTagKey);
    if (!shouldAutoPromptUpdate(
      tagName: tagName,
      skippedTag: skippedTag,
      promptedTag: _promptedUpdateTag,
    )) {
      return;
    }
    if (_isUpdateDialogOpen) return;
    _promptedUpdateTag = tagName;

    // Show the explicit user-choice update prompt on every platform so the
    // user always decides whether to update/download or decline.
    await _showUpdateChoiceDialog(normalizedData, allowSkip: true);
  }

  Future<void> _showUpdateChoiceDialog(
    Map<String, dynamic> data, {
    required bool allowSkip,
  }) async {
    final tagName = normalizeVersionTag((data['tag_name'] ?? '').toString());
    if (tagName.isEmpty) return;
    await _markAppUpdate(tagName);
    final status = _ref.read(appUpdateStateProvider)?.status;
    final supported = appUpdater.isSupported;
    if (supported && status == AppUpdateStatus.downloading) {
      return _showUpdateDialog();
    }

    final releaseUrl = (data['html_url'] ?? '').toString().trim().isNotEmpty
        ? (data['html_url'] as String).trim()
        : appUpdater.releaseTagUrl(tagName);
    final releaseTitle = (data['title'] ?? '').toString().trim();
    final releaseNotes = (data['notes'] ?? '').toString().trim();
    final publishedAt = (data['published_at'] ?? '').toString().trim();

    _isUpdateDialogOpen = true;
    final action = await globalState.showCommonDialog<AppUpdatePromptAction>(
      child: AppUpdatePromptDialog(
        currentVersion: globalState.packageInfo.version,
        tagName: tagName,
        releaseTitle: releaseTitle.isNotEmpty ? releaseTitle : null,
        releaseNotes: releaseNotes.isNotEmpty ? releaseNotes : null,
        publishedAt: publishedAt.isNotEmpty ? publishedAt : null,
        canDirectDownload: supported,
        isReadyToInstall: supported && status == AppUpdateStatus.ready,
        allowSkip: allowSkip,
        onOpenReleaseNotes: () => globalState.openUrl(releaseUrl),
      ),
    );
    _isUpdateDialogOpen = false;

    if (action == AppUpdatePromptAction.skip) {
      final prefs = await preferences.sharedPreferencesCompleter.future;
      await prefs?.setString(skippedUpdateTagKey, tagName);
      return;
    }
    if (action != AppUpdatePromptAction.update) {
      return;
    }

    // Clear any previously skipped tag when the user explicitly chooses to update.
    final prefs = await preferences.sharedPreferencesCompleter.future;
    if (prefs?.getString(skippedUpdateTagKey) == tagName) {
      await prefs?.remove(skippedUpdateTagKey);
    }

    if (!supported) {
      return globalState.openUrl(releaseUrl);
    }
    return status == AppUpdateStatus.ready
        ? installAppUpdate()
        : downloadAppUpdate();
  }

  bool _isUpdateTag(String tagName) =>
      _ref.read(appUpdateStateProvider)?.tagName == tagName;

  Future<void> _showUpdateDialog() async {
    _downloadWatched = true;
    _isUpdateDialogOpen = true;
    final res = await globalState.showCommonDialog<bool>(
      child: const AppUpdateDialog(),
    );
    _isUpdateDialogOpen = false;
    if (res == true) await installAppUpdate();
  }

  Future<void> downloadAppUpdate({bool silent = false}) async {
    final update = _ref.read(appUpdateStateProvider);
    if (update == null || update.status != AppUpdateStatus.available) return;
    final tagName = update.tagName;
    _downloadWatched = !silent;
    _setAppUpdate(update.copyWith(status: AppUpdateStatus.downloading));
    if (!silent && !_isUpdateDialogOpen) unawaited(_showUpdateDialog());
    try {
      var percent = 0;
      final file = await appUpdater.download(tagName, (progress) {
        final next = (progress * 100).floor();
        if (next == percent || !_isUpdateTag(tagName)) return;
        percent = next;
        _setAppUpdate(
          AppUpdate(
            tagName: tagName,
            status: AppUpdateStatus.downloading,
            progress: progress,
          ),
        );
      });
      if (!_isUpdateTag(tagName)) return;
      _setAppUpdate(
        AppUpdate(
          tagName: tagName,
          status: AppUpdateStatus.ready,
          filePath: file.path,
        ),
      );
      if (_downloadWatched && !_isUpdateDialogOpen) {
        globalState.showNotifier(
          appLocalizations.updateDownloaded,
          onAction: () => unawaited(installAppUpdate()),
          actionLabel: appLocalizations.install,
          showCountdown: true,
        );
      }
    } catch (e) {
      if (!_isUpdateTag(tagName)) return;
      commonPrint.warn(
        'Download failed: ${e.formatErrorLog}',
        module: 'Update',
      );
      _setAppUpdate(AppUpdate(tagName: tagName));
      if (_downloadWatched && !_isUpdateDialogOpen) {
        globalState.showNotifier(appLocalizations.updateDownloadFailed);
      }
    }
  }

  Future<void> installAppUpdate() async {
    final update = _ref.read(appUpdateStateProvider);
    final path = update?.filePath;
    if (update == null || path == null) return;
    final file = File(path);
    if (!file.existsSync()) {
      _setAppUpdate(AppUpdate(tagName: update.tagName));
      return downloadAppUpdate();
    }
    if (globalState.isStart) {
      final res = await globalState.showMessage(
        title: appLocalizations.updateTip,
        message: TextSpan(
          text: appLocalizations.updateReadyAppTip(AppIdentity.displayName),
        ),
      );
      if (res != true) return;
      if (system.isAndroid || system.isLinux) {
        await updateStatus(false);
        _resumeAfterInstall = true;
      }
    }
    var installed = false;
    try {
      installed = await appUpdater.install(file);
    } catch (e) {
      commonPrint.warn('Install failed: ${e.formatErrorLog}', module: 'Update');
    }
    if (!installed) {
      globalState.showNotifier(appLocalizations.updateInstallFailed);
    }
    if (!installed || (system.isLinux && _exitLock == null)) {
      await resumeAfterInstall();
    }
  }

  Future<void> resumeAfterInstall() async {
    if (!_resumeAfterInstall) return;
    _resumeAfterInstall = false;
    await updateStatus(true);
  }

  Future<void> handleAppUpdate() async {
    final update = _ref.read(appUpdateStateProvider);
    if (update == null) return;
    final data = _latestUpdateData != null &&
            normalizeVersionTag((_latestUpdateData!['tag_name'] ?? '').toString()) ==
                normalizeVersionTag(update.tagName)
        ? _latestUpdateData!
        : {'tag_name': update.tagName};
    if (!appUpdater.isSupported) return checkUpdateResultHandle(data: data);
    switch (update.status) {
      case AppUpdateStatus.available:
        return checkUpdateResultHandle(data: data);
      case AppUpdateStatus.downloading:
        return _showUpdateDialog();
      case AppUpdateStatus.ready:
        return _showUpdateChoiceDialog(data, allowSkip: false);
    }
  }

  Future<void> checkUpdateResultHandle({
    Map<String, dynamic>? data,
    bool handleError = false,
  }) async {
    if (data == null) {
      if (handleError) {
        unawaited(
          globalState.showMessage(
            title: appLocalizations.checkUpdate,
            message: TextSpan(text: appLocalizations.checkUpdateError),
            cancelable: false,
          ),
        );
      }
      return;
    }
    final mergedData = {
      if (_latestUpdateData != null &&
          normalizeVersionTag((_latestUpdateData!['tag_name'] ?? '').toString()) ==
              normalizeVersionTag((data['tag_name'] ?? '').toString()))
        ..._latestUpdateData!,
      ...data,
    };
    _latestUpdateData = mergedData;
    await _showUpdateChoiceDialog(mergedData, allowSkip: false);
  }
}
