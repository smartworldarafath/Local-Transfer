import 'package:flutter/material.dart';
import 'package:localsend_app/gen/strings.g.dart';
import 'package:localsend_app/model/state/server/server_state.dart';
import 'package:localsend_app/pages/group/group_receive_page.dart';
import 'package:localsend_app/pages/receive_history_page.dart';
import 'package:localsend_app/pages/web_share_page.dart';
import 'package:localsend_app/provider/animation_provider.dart';
import 'package:localsend_app/provider/local_ip_provider.dart';
import 'package:localsend_app/provider/network/server/server_provider.dart';
import 'package:localsend_app/provider/settings_provider.dart';
import 'package:localsend_app/provider/ui_theme_provider.dart';
import 'package:localsend_app/widget/liquid_glass.dart';
import 'package:localsend_app/util/ip_helper.dart';
import 'package:localsend_app/widget/airdrop_beacon.dart';
import 'package:localsend_app/widget/animations/initial_fade_transition.dart';
import 'package:localsend_app/widget/responsive_list_view.dart';
import 'package:localsend_isolates/util/sleep.dart';
import 'package:refena_flutter/refena_flutter.dart';
import 'package:routerino/routerino.dart';

class ReceiveTab extends StatefulWidget {
  const ReceiveTab();

  @override
  State<ReceiveTab> createState() => _ReceiveTabState();
}

class _ReceiveTabState extends State<ReceiveTab> with SingleTickerProviderStateMixin {
  /// Whether the advanced network info is shown
  bool _showAdvanced = false;

  /// Whether the history button is shown
  bool _showHistoryButton = true;

  late final AnimationController _pulseController;
  late final Animation<double> _pulseAnimation;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..repeat(reverse: true);

    _pulseAnimation = Tween<double>(begin: 0.96, end: 1.04).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOutCubic),
    );
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  Future<void> _toggleAdvanced() async {
    if (_showAdvanced) {
      setState(() => _showAdvanced = false);
      await sleepAsync(200);
      if (mounted) {
        setState(() => _showHistoryButton = true);
      }
    } else {
      setState(() {
        _showAdvanced = true;
        _showHistoryButton = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final alias = context.watch(settingsProvider.select((s) => s.alias));
    final serverState = context.watch(serverProvider);
    final localIps = context.watch(localIpProvider.select((s) => s.localIps));
    final animations = context.watch(animationProvider);

    final textColor = isDark ? Colors.white : Colors.black87;
    final subtextColor = isDark ? Colors.white70 : Colors.black54;

    return Stack(
      children: [
        // Main Content (Centered Radar + Alias + Receive via link)
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: ResponsiveListView.defaultMaxWidth),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final isCompact = constraints.maxHeight < 350;
                        final beaconSize = isCompact ? 120.0 : 195.0;
                        return Center(
                          child: SingleChildScrollView(
                            physics: const BouncingScrollPhysics(),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                // AirDrop Beacon Radar Pulse
                                InitialFadeTransition(
                                  duration: const Duration(milliseconds: 300),
                                  delay: const Duration(milliseconds: 150),
                                  child: AnimatedBuilder(
                                    animation: _pulseAnimation,
                                    builder: (context, child) {
                                      return Transform.scale(
                                        scale: (serverState != null && animations) ? _pulseAnimation.value : 1.0,
                                        child: child,
                                      );
                                    },
                                    child: AirDropBeacon(
                                      size: beaconSize,
                                      color: const Color(0xFF166FFF),
                                    ),
                                  ),
                                ),
                                SizedBox(height: isCompact ? 16 : 32),

                                // Device Alias
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    serverState?.alias ?? alias,
                                    style: TextStyle(
                                      fontSize: isCompact ? 32 : 42,
                                      fontWeight: FontWeight.w700,
                                      color: textColor,
                                      letterSpacing: -0.5,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 8),

                                // Hash / ID
                                InitialFadeTransition(
                                  duration: const Duration(milliseconds: 300),
                                  delay: const Duration(milliseconds: 350),
                                  child: Text(
                                    serverState == null
                                        ? t.general.offline
                                        : (localIps.isNotEmpty ? localIps.map((ip) => '#${ip.visualId}').toSet().join(' ') : '#47'),
                                    style: TextStyle(
                                      fontSize: isCompact ? 18 : 22,
                                      fontWeight: FontWeight.w500,
                                      color: subtextColor,
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),

                  // Bottom Action Buttons: Group Receive & Receive via link
                  Padding(
                    padding: EdgeInsets.only(
                      bottom: (context.ref.watch(uiThemeProvider) == UiTheme.aiUi && MediaQuery.sizeOf(context).width < 700) ? 104 : 24,
                    ),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Group Receive Pill Button
                          context.ref.watch(uiThemeProvider) == UiTheme.aiUi
                              ? LiquidGlassMaterial(
                                  borderRadius: BorderRadius.circular(29),
                                  blurSigma: 16,
                                  tintColor: isDark ? const Color(0xFF1E2430).withOpacity(0.60) : Colors.white.withOpacity(0.65),
                                  border: Border.all(
                                    color: isDark ? Colors.white.withOpacity(0.12) : Colors.white.withOpacity(0.65),
                                    width: 1.0,
                                  ),
                                  child: Material(
                                    color: Colors.transparent,
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(29),
                                      onTap: () async {
                                        await context.push(() => const GroupReceivePage());
                                      },
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(
                                              Icons.groups_rounded,
                                              color: Color(0xFF166FFF),
                                              size: 22,
                                            ),
                                            const SizedBox(width: 12),
                                            Text(
                                              'Group Receive',
                                              style: TextStyle(
                                                color: isDark ? Colors.white : Colors.black87,
                                                fontWeight: FontWeight.w600,
                                                fontSize: 16,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                              : Container(
                                  height: 58,
                                  decoration: BoxDecoration(
                                    color: isDark ? const Color(0xFF1E2430) : const Color(0xFFE9EDF5),
                                    borderRadius: BorderRadius.circular(29),
                                    border: Border.all(
                                      color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06),
                                      width: 1,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withOpacity(isDark ? 0.35 : 0.06),
                                        blurRadius: 16,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: Material(
                                    color: Colors.transparent,
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(29),
                                      onTap: () async {
                                        await context.push(() => const GroupReceivePage());
                                      },
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 28),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(
                                              Icons.groups_rounded,
                                              color: Color(0xFF166FFF),
                                              size: 22,
                                            ),
                                            const SizedBox(width: 12),
                                            Text(
                                              'Group Receive',
                                              style: TextStyle(
                                                color: isDark ? Colors.white : Colors.black87,
                                                fontWeight: FontWeight.w600,
                                                fontSize: 16,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                          const SizedBox(height: 12),

                          // Receive via link Pill Button
                          context.ref.watch(uiThemeProvider) == UiTheme.aiUi
                              ? LiquidGlassMaterial(
                                  borderRadius: BorderRadius.circular(29),
                                  blurSigma: 16,
                                  tintColor: isDark ? const Color(0xFF1E2430).withOpacity(0.60) : Colors.white.withOpacity(0.65),
                                  border: Border.all(
                                    color: isDark ? Colors.white.withOpacity(0.12) : Colors.white.withOpacity(0.65),
                                    width: 1.0,
                                  ),
                                  child: Material(
                                    color: Colors.transparent,
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(29),
                                      onTap: () async {
                                        await context.push(() => const WebSharePage());
                                      },
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.language,
                                              color: isDark ? Colors.white : Colors.black87,
                                              size: 22,
                                            ),
                                            const SizedBox(width: 12),
                                            Text(
                                              t.receiveTab.link,
                                              style: TextStyle(
                                                color: isDark ? Colors.white : Colors.black87,
                                                fontWeight: FontWeight.w600,
                                                fontSize: 16,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                              : Container(
                                  height: 58,
                                  decoration: BoxDecoration(
                                    color: isDark ? const Color(0xFF1E2430) : const Color(0xFFE9EDF5),
                                    borderRadius: BorderRadius.circular(29),
                                    border: Border.all(
                                      color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06),
                                      width: 1,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withOpacity(isDark ? 0.35 : 0.06),
                                        blurRadius: 16,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: Material(
                                    color: Colors.transparent,
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(29),
                                      onTap: () async {
                                        await context.push(() => const WebSharePage());
                                      },
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 28),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.language,
                                              color: isDark ? Colors.white : Colors.black87,
                                              size: 22,
                                            ),
                                            const SizedBox(width: 12),
                                            Text(
                                              t.receiveTab.link,
                                              style: TextStyle(
                                                color: isDark ? Colors.white : Colors.black87,
                                                fontWeight: FontWeight.w600,
                                                fontSize: 16,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),

        // Corner Info Box
        _InfoBox(
          serverState: serverState,
          localIps: localIps,
          showAdvanced: _showAdvanced,
        ),

        // Top-Right Circular Action Buttons (History + Info)
        _CornerButtons(
          showAdvanced: _showAdvanced,
          showHistoryButton: _showHistoryButton,
          toggleAdvanced: _toggleAdvanced,
        ),
      ],
    );
  }
}

class _CornerButtons extends StatelessWidget {
  final bool showAdvanced;
  final bool showHistoryButton;
  final Future<void> Function() toggleAdvanced;

  const _CornerButtons({
    required this.showAdvanced,
    required this.showHistoryButton,
    required this.toggleAdvanced,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isAiUi = context.ref.watch(uiThemeProvider) == UiTheme.aiUi;
    final buttonBg = isDark ? const Color(0xFF1E2430) : const Color(0xFFE9EDF5);
    final iconColor = isDark ? Colors.white : Colors.black87;

    Widget buildButton({required Widget iconBtn, Key? key}) {
      if (isAiUi) {
        return LiquidGlassMaterial(
          key: key,
          borderRadius: BorderRadius.circular(22),
          blurSigma: 16,
          tintColor: isDark ? const Color(0xFF1E2430).withOpacity(0.60) : Colors.white.withOpacity(0.68),
          border: Border.all(
            color: isDark ? Colors.white.withOpacity(0.14) : Colors.white.withOpacity(0.85),
            width: 1.1,
          ),
          child: SizedBox(
            width: 44,
            height: 44,
            child: iconBtn,
          ),
        );
      }
      return Container(
        key: key,
        width: 46,
        height: 46,
        decoration: BoxDecoration(
          color: buttonBg,
          shape: BoxShape.circle,
          border: Border.all(
            color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06),
          ),
        ),
        child: iconBtn,
      );
    }

    return Align(
      alignment: Alignment.topRight,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(top: 14, right: 20),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!showAdvanced)
                AnimatedOpacity(
                  opacity: showHistoryButton ? 1 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: buildButton(
                    iconBtn: IconButton(
                      icon: Icon(Icons.history, color: iconColor, size: 22),
                      tooltip: t.receiveHistoryPage.title,
                      onPressed: () async {
                        await context.push(() => const ReceiveHistoryPage());
                      },
                    ),
                  ),
                ),
              const SizedBox(width: 12),
              buildButton(
                key: const ValueKey('info-btn'),
                iconBtn: IconButton(
                  icon: Icon(Icons.info_outline, color: iconColor, size: 22),
                  onPressed: toggleAdvanced,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InfoBox extends StatelessWidget {
  final ServerState? serverState;
  final List<String> localIps;
  final bool showAdvanced;

  const _InfoBox({
    required this.serverState,
    required this.localIps,
    required this.showAdvanced,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return AnimatedCrossFade(
      crossFadeState: showAdvanced ? CrossFadeState.showSecond : CrossFadeState.showFirst,
      duration: const Duration(milliseconds: 200),
      firstChild: const SizedBox.shrink(),
      secondChild: Align(
        alignment: Alignment.topRight,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.only(top: 70, right: 20),
            child: Material(
              color: isDark ? const Color(0xFF1E2430) : Colors.white,
              borderRadius: BorderRadius.circular(20),
              elevation: 8,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 320),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06),
                  ),
                ),
                padding: const EdgeInsets.all(18),
                child: Table(
                  columnWidths: const {
                    0: IntrinsicColumnWidth(),
                    1: IntrinsicColumnWidth(),
                    2: IntrinsicColumnWidth(),
                  },
                  children: [
                    TableRow(
                      children: [
                        Text(t.receiveTab.infoBox.alias, style: const TextStyle(fontWeight: FontWeight.bold)),
                        const SizedBox(width: 10),
                        Padding(
                          padding: const EdgeInsets.only(right: 15),
                          child: SelectableText(serverState?.alias ?? '-'),
                        ),
                      ],
                    ),
                    TableRow(
                      children: [
                        Text(t.receiveTab.infoBox.ip, style: const TextStyle(fontWeight: FontWeight.bold)),
                        const SizedBox(width: 10),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (localIps.isEmpty) Text(t.general.unknown),
                            ...localIps.map((ip) => SelectableText(ip)),
                          ],
                        ),
                      ],
                    ),
                    TableRow(
                      children: [
                        Text(t.receiveTab.infoBox.port, style: const TextStyle(fontWeight: FontWeight.bold)),
                        const SizedBox(width: 10),
                        SelectableText(serverState?.port.toString() ?? '-'),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
