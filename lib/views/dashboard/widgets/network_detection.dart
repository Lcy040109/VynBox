import 'package:bett_box/common/common.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/features/network_diagnostics/network_diagnostics.dart';
import 'package:bett_box/models/models.dart';
import 'package:bett_box/providers/config.dart';
import 'package:bett_box/state.dart';
import 'package:bett_box/views/network_diagnostics.dart';
import 'package:bett_box/widgets/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_spinkit/flutter_spinkit.dart';

import 'tile.dart';

class NetworkDetection extends ConsumerStatefulWidget {
  final DashboardTileSize? size;

  const NetworkDetection({super.key, this.size});

  @override
  ConsumerState<NetworkDetection> createState() => _NetworkDetectionState();
}

class _NetworkDetectionState extends ConsumerState<NetworkDetection> {
  String _countryCodeToEmoji(String countryCode) {
    final String code = countryCode.toUpperCase();
    if (code.length != 2) {
      return countryCode;
    }
    final int firstLetter = code.codeUnitAt(0) - 0x41 + 0x1F1E6;
    final int secondLetter = code.codeUnitAt(1) - 0x41 + 0x1F1E6;
    return String.fromCharCode(firstLetter) + String.fromCharCode(secondLetter);
  }

  Widget _buildSettingsButton(BuildContext context) {
    final ipRiskAlert = ref.watch(
      appSettingProvider.select((state) => state.ipRiskAlert),
    );
    return CommonPopupBox(
      targetBuilder: (open) => IconButton(
        padding: EdgeInsets.zero,
        onPressed: () => open(offset: const Offset(0, 20)),
        icon: AppIcon(
          size: 16.ap,
          Icons.settings_outlined,
          color: context.colorScheme.onSurfaceVariant,
        ),
      ),
      popup: CommonPopupMenu(
        items: [
          PopupMenuItemData(
            icon: Icons.sync,
            label: appLocalizations.manualRefreshIp,
            onPressed: () {
              ref.read(homeExitCardProvider.notifier).refresh(force: true);
              detectionState.manualRefresh();
            },
          ),
          PopupMenuItemData(
            icon: ref.read(diagnosticsSettingsProvider).maskSensitiveIp
                ? Icons.check_circle_rounded
                : Icons.security,
            checked: ref.read(diagnosticsSettingsProvider).maskSensitiveIp,
            label: appLocalizations.ipPrivacyProtection,
            onPressed: () {
              ref.read(diagnosticsSettingsProvider.notifier).toggleMaskIp();
              detectionState.toggleIpPrivacy();
            },
          ),
          PopupMenuItemData(
            icon: ipRiskAlert
                ? Icons.check_circle_rounded
                : Icons.circle_outlined,
            checked: ipRiskAlert,
            label: appLocalizations.ipRiskAlert,
            onPressed: () {
              ref
                  .read(appSettingProvider.notifier)
                  .updateState(
                    (state) => state.copyWith(ipRiskAlert: !ipRiskAlert),
                  );
              detectionState.refreshRiskCheck();
            },
          ),
        ],
      ),
    );
  }

  void _showMoreIpInfoDialog() {
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    showExtend(
      context,
      props: const ExtendProps(forceFull: true),
      builder: (_, type) => AdaptiveSheetScaffold(
        type: type,
        title: isZh ? '网络检测中心' : 'Network Diagnostics Center',
        body: const NetworkDiagnosticsView(),
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    IpInfo? ipInfo, [
    String trailing = '',
  ]) {
    return Container(
      height: globalState.measure.titleMediumHeight + 14,
      padding: baseInfoEdgeInsets.copyWith(
        top: 14.ap,
        bottom: 0,
        right: trailing.isEmpty ? null : 0,
      ),
      child: Row(
        children: [
          ipInfo != null
              ? Text(
                  _countryCodeToEmoji(ipInfo.countryCode),
                  style: Theme.of(context).textTheme.titleMedium?.toLight
                      .copyWith(
                        fontFamily: FontFamily.twEmoji.value,
                        fontFamilyFallback: [FontFamily.twEmoji.value],
                      ),
                )
              : AppIcon(
                  Icons.network_check,
                  color: context.colorScheme.onSurfaceVariant,
                ),
          const SizedBox(width: 8),
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: TooltipText(
                    text: Text(
                      appLocalizations.networkDetection,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.textTheme.titleSmall?.copyWith(
                        color: context.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 2),
                AspectRatio(
                  aspectRatio: 1,
                  child: _buildSettingsButton(context),
                ),
              ],
            ),
          ),
          if (trailing.isNotEmpty) ...[
            const SizedBox(width: 12),
            DashboardMarkPadding(
              padding: EdgeInsets.only(right: 16.ap),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: Text(
                  trailing,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.textTheme.bodySmall?.copyWith(
                    letterSpacing: 0,
                    color: context.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDetail(
    BuildContext context,
    String label,
    String value, {
    int maxLines = 1,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: context.textTheme.labelSmall?.copyWith(
            color: context.colorScheme.onSurfaceVariant,
          ),
        ),
        Text(
          value,
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
          style: context.textTheme.bodyMedium?.toLight.copyWith(
            height: 1.25,
            letterSpacing: 0,
          ),
        ),
      ],
    );
  }

  Widget _buildTile(BuildContext context, DashboardTileSize size) {
    final isTall = size == DashboardTileSize.tall;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final exitState = ref.watch(homeExitCardProvider);
    final masked = ref.watch(diagnosticsSettingsProvider).maskSensitiveIp;
    final profile = exitState.profile;
    final ipInfo = profile == null
        ? null
        : IpInfo(
            ip: profile.displayIp(masked: masked),
            countryCode: profile.countryCode,
            country: profile.country,
            city: profile.city,
            isp: profile.isp,
            asn: profile.asnLabel,
          );
    final location = profile == null
        ? exitState.actualMode.shortBadge(isZh: isZh)
        : [
            exitState.actualMode.shortBadge(isZh: isZh),
            if (profile.locationText.isNotEmpty) profile.locationText,
          ].join(' · ');
    final operator = profile == null
        ? ''
        : [
            if (profile.asnLabel.isNotEmpty) profile.asnLabel,
            if (profile.isp.isNotEmpty) profile.isp,
            '${isZh ? '纯净度' : 'Purity'} ${profile.purityScore?.toString() ?? (isZh ? '未知' : 'Unknown')}',
            '${isZh ? '风险' : 'Risk'} ${profile.riskScore?.toString() ?? (isZh ? '未知' : 'Unknown')}',
          ].join(' · ');
    final countryCode = profile?.countryCode ?? '';
    final isIpv6 = profile?.ip.contains(':') ?? false;
    final ipText = ipInfo != null
        ? Text(
            ipInfo.ip,
            style:
                (isIpv6
                        ? context.textTheme.bodySmall
                        : context.textTheme.titleMedium)
                    ?.copyWith(
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                      letterSpacing: isIpv6 ? 0 : null,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
            maxLines: isIpv6 && isTall ? 2 : 1,
            overflow: TextOverflow.ellipsis,
          )
        : !exitState.isLoading
        ? Text(
            exitState.error ?? (isZh ? '点击检测' : 'Tap to probe'),
            style: context.textTheme.bodyMedium
                ?.copyWith(color: context.colorScheme.error)
                .adjustSize(1),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          )
        : Align(
            alignment: AlignmentDirectional.centerStart,
            widthFactor: 1,
            child: SpinKitThreeBounce(
              color: context.colorScheme.primary,
              size: 16,
            ),
          );
    return SizedBox(
      height: getWidgetHeight(context, size.rows),
      child: CommonCard(
        onPressed: _showMoreIpInfoDialog,
        child: DashboardDecor(
          mark: countryCode.length == 2
              ? DashboardDecor.flag(countryCode, 80)
              : DashboardDecor.icon(context, Icons.public, 80),
          angle: isTall ? 0.18 : -0.18,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: isTall
                ? MainAxisAlignment.start
                : MainAxisAlignment.spaceBetween,
            children: [
              _buildHeader(context, ipInfo, isTall ? '' : location),
              if (isTall)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 12, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        ipText,
                        if (location.isNotEmpty)
                          _buildDetail(
                            context,
                            appLocalizations.countryOrRegion,
                            location,
                          ),
                        if (operator.isNotEmpty)
                          _buildDetail(
                            context,
                            appLocalizations.operatorOrAsn,
                            operator,
                            maxLines: isIpv6 ? 1 : 2,
                          ),
                      ],
                    ),
                  ),
                )
              else
                Padding(
                  padding: baseInfoEdgeInsets.copyWith(top: 0),
                  child: SizedBox(
                    height: globalState.measure.titleMediumHeight + 2,
                    child: LayoutBuilder(
                      builder: (_, box) => Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: ipInfo == null
                                  ? box.maxWidth
                                  : box.maxWidth * 0.62,
                            ),
                            child: ipText,
                          ),
                          if (ipInfo != null) ...[
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                operator,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.textTheme.bodySmall?.copyWith(
                                  letterSpacing: 0,
                                  color: context.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.size case final size?) return _buildTile(context, size);
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final exitState = ref.watch(homeExitCardProvider);
    final masked = ref.watch(diagnosticsSettingsProvider).maskSensitiveIp;
    final profile = exitState.profile;
    final ipInfo = profile == null
        ? null
        : IpInfo(
            ip: profile.displayIp(masked: masked),
            countryCode: profile.countryCode,
          );
    return SizedBox(
      height: getWidgetHeight(context, 1),
      child: CommonCard(
        onPressed: _showMoreIpInfoDialog,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Container(
              height: globalState.measure.titleMediumHeight + 14,
              padding: baseInfoEdgeInsets.copyWith(top: 14.ap, bottom: 0),
              child: Row(
                mainAxisSize: MainAxisSize.max,
                children: [
                  ipInfo != null
                      ? Text(
                          _countryCodeToEmoji(ipInfo.countryCode),
                          style: Theme.of(context).textTheme.titleMedium?.toLight
                              .copyWith(
                                fontFamily: FontFamily.twEmoji.value,
                                fontFamilyFallback: [FontFamily.twEmoji.value],
                              ),
                        )
                      : AppIcon(
                          Icons.network_check,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  const SizedBox(width: 8),
                  Flexible(
                    flex: 1,
                    child: TooltipText(
                      text: Text(
                        '${appLocalizations.networkDetection} · ${exitState.actualMode.shortBadge(isZh: isZh)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: context.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 2),
                  AspectRatio(
                    aspectRatio: 1,
                    child: _buildSettingsButton(context),
                  ),
                ],
              ),
            ),
            Container(
              padding: baseInfoEdgeInsets.copyWith(top: 0),
              child: SizedBox(
                height: globalState.measure.bodyMediumHeight + 2,
                child: FadeThroughBox(
                  child: ipInfo != null
                      ? TooltipText(
                          text: Text(
                            ipInfo.ip,
                            style: context.textTheme.bodyMedium?.toLight
                                .adjustSize(1),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        )
                      : FadeThroughBox(
                          child: !exitState.isLoading && ipInfo == null
                              ? Text(
                                  exitState.error ?? (isZh ? '点击检测' : 'Tap to probe'),
                                  style: context.textTheme.bodyMedium
                                      ?.copyWith(color: context.colorScheme.error)
                                      .adjustSize(1),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                )
                              : Container(
                                  padding: const EdgeInsets.all(2),
                                  child: Center(
                                    child: OverflowBox(
                                      maxWidth: 30,
                                      maxHeight: 16,
                                      child: SpinKitThreeBounce(
                                        color: context.colorScheme.primary,
                                        size: 16,
                                      ),
                                    ),
                                  ),
                                ),
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
