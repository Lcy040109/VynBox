part of '../controller.dart';

extension AppControllerProxies on AppController {
  List<Group> getCurrentGroups() {
    return _ref.read(currentGroupsStateProvider.select((state) => state.value));
  }

  String getRealTestUrl(String? url) {
    return _ref.read(getRealTestUrlProvider(url));
  }

  int getProxiesColumns() {
    return _ref.read(getProxiesColumnsProvider);
  }

  dynamic addSortNum() {
    _ref.read(delayDataSourceProvider.notifier).flush();
    return _ref.read(sortNumProvider.notifier).add();
  }

  String? getCurrentGroupName() {
    final currentGroupName = _ref.read(
      currentProfileProvider.select((state) => state?.currentGroupName),
    );
    return currentGroupName;
  }

  ProxyCardState getProxyCardState(String proxyName) {
    return resolveProxyCardState(
      _ref.read(groupsProvider),
      _ref.read(selectedMapProvider),
      ProxyCardState(proxyName: proxyName),
    );
  }

  String? getSelectedProxyName(String groupName) {
    return _ref.read(getSelectedProxyNameProvider(groupName));
  }

  void updateCurrentGroupName(String groupName) {
    final profile = _ref.read(currentProfileProvider);
    if (profile == null || profile.currentGroupName == groupName) {
      return;
    }
    setProfile(profile.copyWith(currentGroupName: groupName));
  }

  Future<void> updateGroups() {
    return _coreLifecycleLock.synchronized(_updateGroups);
  }

  Future<List<Group>> _retryGetProxiesGroups() async {
    final activeCore = _ref.read(coreManagerProvider).activeCore;
    final currentProfile = _ref.read(currentProfileProvider);
    final selectedMap = currentProfile?.selectedMap ?? const <String, String>{};

    Future<String?> readActiveProfileYaml() async {
      if (currentProfile == null) return null;
      try {
        return await _ref
            .read(coreManagerProvider.notifier)
            .effectiveProfile(currentProfile);
      } catch (_) {
        try {
          final file = File(await appPath.getProfilePath(currentProfile.id));
          if (await file.exists()) return await file.readAsString();
        } catch (_) {}
        return null;
      }
    }

    Future<List<Group>> readMihomoGroups() async {
      for (var attempt = 0; attempt < _kGroupRetryDelays.length; attempt++) {
        if (attempt > 0) {
          await Future.delayed(_kGroupRetryDelays[attempt]);
        }
        try {
          final groups = await clashCore.getProxiesGroups();
          if (groups.isNotEmpty) return groups;
        } catch (_) {}
      }
      return const [];
    }

    if (system.isIOS) {
      return readMihomoGroups();
    }

    return CoreProxyBridge.loadGroups(
      activeCore: activeCore,
      isAndroid: system.isAndroid,
      isDesktop: system.isDesktop,
      coreManager: CoreManager.maybeInstance,
      readProfileYaml: readActiveProfileYaml,
      selectedMap: selectedMap,
      readMihomoGroups: readMihomoGroups,
    );
  }

  void _handleUpdateGroupsError(int generation, dynamic e) {
    if (generation != _coreGeneration) {
      return;
    }
    final currentGroups = _ref.read(groupsProvider);
    final isInitialLoad = currentGroups.isEmpty;
    final maxRetryRounds = isInitialLoad ? 6 : 4;
    final retryDelay = isInitialLoad
        ? const Duration(seconds: 2)
        : const Duration(seconds: 3);
    if (currentGroups.isNotEmpty) {
      commonPrint.warn('Update groups failed: $e');
      return;
    }

    if (_updateGroupsRetryCount >= maxRetryRounds) {
      _updateGroupsRetryCount = 0;
      return;
    }
    _updateGroupsRetryCount++;
    _updateGroupsRetryTimer?.cancel();
    _updateGroupsRetryTimer = Timer(retryDelay, () {
      if (generation != _coreGeneration) return;
      Zone.root.run(() {
        unawaited(updateGroups());
      });
    });
  }

  Future<void> _updateGroups() async {
    if (_isUpdatingGroups) {
      commonPrint.debug('Update groups busy, skipped');
      return;
    }
    _isUpdatingGroups = true;
    final generation = _coreGeneration;

    try {
      final currentGroups = _ref.read(groupsProvider);

      final newGroups = await _retryGetProxiesGroups();

      if (newGroups.isEmpty) {
        _handleUpdateGroupsError(
          generation,
          'getProxiesGroups returned empty after inner retries',
        );
        return;
      }

      try {
        final activeCore = _ref.read(coreManagerProvider).activeCore;
        final activeMode = system.isIOS
            ? await clashCore.getMode()
            : await CoreProxyBridge.queryLiveMode(
                activeCore: activeCore,
                isAndroid: system.isAndroid,
                isDesktop: system.isDesktop,
                coreManager: CoreManager.maybeInstance,
                readMihomoMode: clashCore.getMode,
              );
        final currentMode = _ref.read(patchClashConfigProvider).mode;
        if (activeMode != null && activeMode != currentMode) {
          if (DateTime.now().difference(_lastModeChangeTime) >
              const Duration(seconds: 2)) {
            _ref
                .read(patchClashConfigProvider.notifier)
                .updateState((state) => state.copyWith(mode: activeMode));
            if (activeMode == Mode.global) {
              updateCurrentGroupName(GroupName.GLOBAL.name);
            }
            addCheckIpNumDebounce();
          }
        }
      } catch (e) {
        commonPrint.warn('Sync mode failed: $e');
      }

      final currentProfile = _ref.read(currentProfileProvider);
      if (currentProfile != null) {
        final selectedMap = Map<String, String>.from(
          currentProfile.selectedMap,
        );
        bool hasChanged = false;

        for (final newGroup in newGroups) {
          final oldGroup = currentGroups.firstWhereOrNull(
            (g) => g.name == newGroup.name,
          );
          if (oldGroup != null &&
              newGroup.type == GroupType.Selector &&
              newGroup.now != oldGroup.now) {
            if (selectedMap[newGroup.name] != newGroup.realNow) {
              selectedMap[newGroup.name] = newGroup.realNow;
              hasChanged = true;
            }
          }
        }

        if (hasChanged) {
          _ref
              .read(profilesProvider.notifier)
              .setProfile(currentProfile.copyWith(selectedMap: selectedMap));
        }
      }

      if (currentGroups.isNotEmpty) {
        bool activeProxyChanged = false;
        for (final newGroup in newGroups) {
          final oldGroup = currentGroups.firstWhereOrNull(
            (g) => g.name == newGroup.name,
          );
          if (oldGroup != null && oldGroup.now != newGroup.now) {
            activeProxyChanged = true;
            break;
          }
        }
        if (activeProxyChanged) {
          addCheckIpNumDebounce();
        }
      }

      _applyManagedProxiesStyle();
      applyListIconStyle(newGroups);

      if (!listEquals(currentGroups, newGroups)) {
        _ref.read(groupsProvider.notifier).value = newGroups;
      }
      _updateGroupsRetryCount = 0;
      _updateGroupsRetryTimer?.cancel();
      _updateGroupsRetryTimer = null;
      return;
    } catch (e) {
      _handleUpdateGroupsError(generation, e);
    } finally {
      _isUpdatingGroups = false;
    }
  }

  void _applyManagedProxiesStyle() {
    final profile = _ref.read(currentProfileProvider);
    if (profile == null || !profile.isManaged || profile.managedStyleApplied) {
      return;
    }
    _ref
        .read(profilesProvider.notifier)
        .updateProfile(
          profile.id,
          (state) => state.copyWith(managedStyleApplied: true),
        );
    _ref.read(proxiesStyleSettingProvider.notifier).updateState((state) {
      return state.copyWith(
        type: ProxiesType.list,
        iconStyle: ProxiesIconStyle.icon,
        hasCustomizedStyle: true,
      );
    });
  }

  void applyListIconStyle([List<Group>? groups]) {
    final style = _ref.read(proxiesStyleSettingProvider);
    if (style.hasCustomizedStyle || style.type != ProxiesType.list) return;
    final List<Group> current = groups ?? _ref.read(groupsProvider);
    if (!current.any((group) => group.icon.trim().isNotEmpty)) return;
    _ref.read(proxiesStyleSettingProvider.notifier).updateState((state) {
      return state.copyWith(
        iconStyle: ProxiesIconStyle.icon,
        hasCustomizedStyle: true,
      );
    });
  }

  Future<bool> changeProxy({
    required String groupName,
    required String proxyName,
  }) async {
    final prev = _pendingProxyRollback.remove(groupName);
    String? proxyType;
    String fallbackNow = '';
    for (final group in _ref.read(groupsProvider)) {
      if (group.name != groupName) continue;
      fallbackNow = group.now ?? '';
      for (final item in group.all) {
        if (item.name == proxyName) {
          proxyType = item.type;
          break;
        }
      }
      break;
    }
    var clashChanged = false;
    Future<void> rollbackSelection() async {
      final currentProfile = _ref.read(currentProfileProvider);
      if (currentProfile != null &&
          prev != null &&
          currentProfile.id == prev.profileId) {
        final restored = Map<String, String>.from(currentProfile.selectedMap);
        if (prev.hadKey && prev.mapValue != null) {
          restored[groupName] = prev.mapValue!;
        } else {
          restored.remove(groupName);
        }
        _ref
            .read(profilesProvider.notifier)
            .setProfile(currentProfile.copyWith(selectedMap: restored));
      }
      if (clashChanged) {
        final target = prev?.effectiveNow ?? fallbackNow;
        try {
          await clashCore.changeProxy(
            ChangeProxyParams(groupName: groupName, proxyName: target),
          );
        } catch (_) {}
        await updateGroups();
      }
    }
    final activeCore = _ref.read(coreManagerProvider).activeCore;
    final useMihomoIpc = system.isIOS ||
        activeCore == CoreKind.mihomo ||
        (system.isDesktop &&
            activeCore == CoreKind.mihomoSmart &&
            CoreManager.maybeInstance?.usesStandaloneSmart != true);
    if (activeCore != CoreKind.mihomo) {
      final unsupported = CoreProxyCompatibility.unifiedUnsupportedReason(
        activeCore,
        proxyType,
      );
      if (unsupported != null) {
        globalState.showNotifier(unsupported);
        await rollbackSelection();
        return false;
      }
    }
    if (useMihomoIpc) {
      final selectionError = await clashCore.changeProxy(
        ChangeProxyParams(groupName: groupName, proxyName: proxyName),
      );
      if (system.isIOS && selectionError.isNotEmpty) {
        await rollbackSelection();
        globalState.showNotifier(selectionError);
        return false;
      }
      clashChanged = true;
      if (_closeConnectionsOnSwitch) {
        await clashCore.closeGroupConnections(groupName);
      }
    }
    if (activeCore != CoreKind.mihomo && !system.isIOS) {
      final ok = await _ref
          .read(coreManagerProvider.notifier)
          .syncActiveCoreAfterProxyChange(
            groupName: groupName,
            proxyName: proxyName,
            proxyType: proxyType,
          );
      if (!ok) {
        await rollbackSelection();
        return false;
      }
    }
    addCheckIp();
    _ref.read(homeExitCardProvider.notifier).onProxyRouteSwitched();
    return true;
  }

  void setDelay(Delay delay) {
    _ref.read(delayDataSourceProvider.notifier).setDelay(delay);
  }

  int? getTrayProxyDelay({required String proxyName, String? testUrl}) {
    return _ref.read(getDelayProvider(proxyName: proxyName, testUrl: testUrl));
  }

  Future<List<Proxy>> getSortProxies({
    required List<Proxy> proxies,
    required ProxiesSortType sortType,
    required String groupName,
    String? testUrl,
  }) async {
    if (sortType == ProxiesSortType.stability) {
      try {
        final ranking = await clashCore
            .getDelayRanking(_ref.read(delayRankTargetsProvider(groupName)))
            .timeout(const Duration(seconds: 2));
        return sortProxiesByRanking(proxies, ranking);
      } catch (_) {
        return proxies;
      }
    }
    if (sortType != ProxiesSortType.delay) {
      return sortProxies(proxies, sortType);
    }
    final delayOf = createDelayLookup(
      groups: _ref.read(groupsProvider),
      selectedMap: _ref.read(selectedMapProvider),
      delayMap: _ref.read(delayDataSourceProvider),
      defaultTestUrl: _ref.read(appSettingProvider).testUrl,
      overrideTestUrl: _ref.read(appSettingProvider).overrideTestUrl,
    );
    return sortProxies(
      proxies,
      sortType,
      delayOf: (proxyName) => delayOf(proxyName, testUrl),
    );
  }

  void updateCurrentSelectedMap(String groupName, String proxyName) {
    final currentProfile = _ref.read(currentProfileProvider);
    if (currentProfile != null &&
        currentProfile.selectedMap[groupName] != proxyName) {
      _pendingProxyRollback.putIfAbsent(groupName, () {
        var now = currentProfile.selectedMap[groupName] ?? '';
        for (final g in _ref.read(groupsProvider)) {
          if (g.name == groupName && (g.now?.isNotEmpty ?? false)) {
            now = g.now!;
            break;
          }
        }
        return (
          profileId: currentProfile.id,
          hadKey: currentProfile.selectedMap.containsKey(groupName),
          mapValue: currentProfile.selectedMap[groupName],
          effectiveNow: now,
        );
      });
      final SelectedMap selectedMap = Map.from(currentProfile.selectedMap)
        ..[groupName] = proxyName;
      _ref
          .read(profilesProvider.notifier)
          .setProfile(currentProfile.copyWith(selectedMap: selectedMap));
    }
  }

  void updateCurrentUnfoldSet(Set<String> value) {
    final currentProfile = _ref.read(currentProfileProvider);
    if (currentProfile == null) {
      return;
    }
    _ref
        .read(profilesProvider.notifier)
        .setProfile(currentProfile.copyWith(unfoldSet: value));
  }

  void changeMode(Mode mode) {
    if (system.isIOS && mode != Mode.global) {
      globalState.showNotifier('当前 iOS 隧道仅支持全局代理。');
      return;
    }
    _lastModeChangeTime = DateTime.now();
    _ref
        .read(patchClashConfigProvider.notifier)
        .updateState((state) => state.copyWith(mode: mode));
    if (mode == Mode.global) {
      updateCurrentGroupName(GroupName.GLOBAL.name);
    }
    final activeCore = _ref.read(coreManagerProvider).activeCore;
    if (activeCore == CoreKind.concord || activeCore == CoreKind.mihomoSmart) {
      unawaited(
        CoreProxyBridge.patchLiveMode(
          activeCore: activeCore,
          mode: mode,
          isAndroid: system.isAndroid,
          isDesktop: system.isDesktop,
          coreManager: CoreManager.maybeInstance,
        ),
      );
    }
    if (activeCore == CoreKind.mihomo) {
      if (system.isLinux && globalState.backgroundMode.value) {
        unawaited(updateClashConfig());
      } else {
        updateClashConfigDebounce();
      }
    }
    updateGroupsDebounce();
    addCheckIpNumDebounce();
  }

  void updateMode() {
    final mode = _ref.read(patchClashConfigProvider).mode;
    changeMode(Mode.values[(mode.index + 1) % Mode.values.length]);
  }
}
