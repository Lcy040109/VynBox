part of '../controller.dart';

extension AppControllerNavigation on AppController {
  void toPage(PageLabel pageLabel) {
    final context = globalState.navigatorKey.currentState?.context;
    if (context != null && context.mounted) {
      final navigator = Navigator.of(context, rootNavigator: true);
      if (navigator.canPop()) {
        navigator.popUntil((route) => route.isFirst);
      }
    }
    final current = _ref.read(currentPageLabelProvider);
    if (current != pageLabel) {
      final profilesSlide = _ref.read(profilesSlideProvider.notifier);
      if (current == PageLabel.profiles) profilesSlide.leave();
      if (pageLabel == PageLabel.profiles) profilesSlide.enter();
    }
    _ref.read(currentPageLabelProvider.notifier).value = pageLabel;
  }

  void reselectPage(PageLabel pageLabel) {
    if (pageLabel != PageLabel.profiles) return;
    if (system.isAndroid &&
        _ref.read(appSettingProvider).enableNavBarHapticFeedback) {
      HapticFeedback.selectionClick();
    }
    _ref.read(profilesSlideProvider.notifier).toggle();
  }

  void toProfiles() {
    toPage(PageLabel.profiles);
  }

  bool _isRemoteFileUri(Uri uri) {
    if (!uri.isScheme('file')) return false;
    final host = uri.host.toLowerCase();
    final remoteHost =
        host.isNotEmpty &&
        host != 'localhost' &&
        !RegExp(r'^[a-z]$').hasMatch(host);
    return remoteHost ||
        uri.pathSegments.any((segment) => segment.contains('\\'));
  }

  void initLink() {
    linkManager.initAppLinksListen((url) async {
      final uri = Uri.tryParse(url);
      if (uri == null || _isRemoteFileUri(uri)) {
        globalState.showNotifier(
          appLocalizations.profileUrlInvalidValidationDesc,
        );
        return;
      }
      final res = await globalState.showMessage(
        title: appLocalizations.add,
        message: TextSpan(
          children: [
            TextSpan(text: appLocalizations.doYouWantToPass),
            TextSpan(
              text: ' $url ',
              style: TextStyle(
                color: Theme.of(this.context).colorScheme.primary,
                decoration: TextDecoration.underline,
                decorationColor: Theme.of(this.context).colorScheme.primary,
              ),
            ),
            TextSpan(text: appLocalizations.create),
          ],
        ),
      );

      if (res != true) {
        return;
      }
      unawaited(addProfileFormURL(url));
    });
  }

  Future<bool?> showDisclaimer({bool requireAccept = false}) async {
    final mustAccept =
        requireAccept || !_ref.read(appSettingProvider).disclaimerAccepted;
    return await globalState.showCommonDialog<bool>(
      dismissible: !mustAccept,
      child: DisclaimerConfirmDialog(
        title: appLocalizations.disclaimer,
        disclaimerText: appLocalizations.disclaimerDesc,
        mustAccept: mustAccept,
        exitLabel: appLocalizations.exit,
        agreeLabel: appLocalizations.agree,
        closeLabel: appLocalizations.close,
        onRevoke: () {
          _ref
              .read(appSettingProvider.notifier)
              .updateState(
                (state) => state.copyWith(disclaimerAccepted: false),
              );
        },
        onAccept: () {
          _ref
              .read(appSettingProvider.notifier)
              .updateState(
                (state) => state.copyWith(disclaimerAccepted: true),
              );
        },
      ),
    );
  }

  Future<void> openDisclaimer() async {
    final accepted = await showDisclaimer();
    if (accepted == false) {
      await handleExit();
    }
  }

  Future<bool> _handleDisclaimer() async {
    if (_ref.read(appSettingProvider).disclaimerAccepted) {
      return true;
    }
    if (system.isIOS) {
      while (this.context.mounted) {
        if (await showDisclaimer(requireAccept: true) == true) return true;
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      return false;
    }
    if (system.isDesktop) {
      await window?.show();
    }
    final accepted = await showDisclaimer(requireAccept: true) ?? false;
    if (!accepted) {
      await handleExit();
      return false;
    }
    return true;
  }

  void updateViewSize(Size size) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_ref.read(viewSizeProvider) == size) return;
      _ref.read(viewSizeProvider.notifier).value = size;
    });
  }
}
