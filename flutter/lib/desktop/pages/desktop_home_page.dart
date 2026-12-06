import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:auto_size_text/auto_size_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/choshi_links.dart';
import 'package:flutter_hbb/common/choshi_session.dart';
import 'package:flutter_hbb/common/choshi_theme.dart';
import 'package:flutter_hbb/common/widgets/choshi_suite.dart';
import 'package:flutter_hbb/common/widgets/custom_password.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/choshi/choshi_desktop_shell.dart';
import 'package:flutter_hbb/desktop/pages/connection_page.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';
import 'package:flutter_hbb/desktop/pages/desktop_tab_page.dart';
import 'package:flutter_hbb/desktop/widgets/update_progress.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:flutter_hbb/utils/multi_window_manager.dart';
import 'package:flutter_hbb/utils/platform_channel.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:window_manager/window_manager.dart';
import 'package:window_size/window_size.dart' as window_size;

class DesktopHomePage extends StatefulWidget {
  const DesktopHomePage({Key? key}) : super(key: key);

  @override
  State<DesktopHomePage> createState() => _DesktopHomePageState();
}

class _DesktopHomePageState extends State<DesktopHomePage>
    with AutomaticKeepAliveClientMixin, WidgetsBindingObserver {
  final _leftPaneScrollController = ScrollController();

  @override
  bool get wantKeepAlive => true;
  var systemError = '';
  StreamSubscription? _uniLinksSubscription;
  var svcStopped = false.obs;
  var watchIsCanScreenRecording = false;
  var watchIsProcessTrust = false;
  var watchIsInputMonitoring = false;
  var watchIsCanRecordAudio = false;
  Timer? _updateTimer;
  bool isCardClosed = false;

  bool _choshiSidebarCollapsed = false;
  bool _choshiCommandExpanded = true;
  bool _choshiWired = true;
  String _choshiUsbBadge = 'detecting';
  String _choshiLaneBadge = 'idle';
  String _choshiNote = '';
  bool _choshiAdbRunning = false;
  bool _choshiBusy = false;
  bool _choshiDisplaySupported = false;
  bool _choshiDriverInstalled = false;
  int _choshiLaneKbps = 0;
  int _choshiPollTick = 0;
  List<Map<String, dynamic>> _choshiPresets = [];
  Map<String, dynamic>? _choshiTarget;
  List<ChoshiDeviceSession> _choshiDevices = const [];
  String _choshiSelectedSerial = '';
  String _choshiDeviceSignature = '';
  Map<String, Map<String, dynamic>?> _choshiDeviceTargets = const {};

  final RxBool _block = false.obs;

  final GlobalKey _childKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final isIncomingOnly = bind.isIncomingOnly();
    if (isIncomingOnly) {
      return _buildBlock(
          child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          buildLeftPane(context),
          const VerticalDivider(width: 1),
          Expanded(child: buildRightPane(context)),
        ],
      ));
    }
    return _buildBlock(
      child: ChoshiDesktopShell(
        link: ChoshiLinkSnapshot(
          displaySupported: _choshiDisplaySupported,
          driverInstalled: _choshiDriverInstalled,
          usbConnected: _choshiUsbConnected,
          adbRunning: _choshiAdbRunning,
          busy: _choshiBusy,
          serviceStopped: svcStopped.value,
          usbBadge: _choshiUsbBadge,
          laneBadge: _choshiLaneBadge,
          note: _choshiNote,
          laneKbps: _choshiLaneKbps,
          target: _choshiTarget,
          presets: _choshiPresets,
          devices: _choshiDevices,
          selectedSerial: _choshiSelectedSerial,
          localId: gFFI.serverModel.serverId.text,
        ),
        remotePage: buildRightPane(context),
        onRefresh: _choshiRefreshAll,
        onFindTablet: _choshiDetectUsb,
        onStartLink: _choshiStartAdb,
        onStopLink: _choshiStopAdb,
        onInstallDisplay: _choshiInstallDisplay,
        onApplyPreset: _choshiApplyPreset,
        onSelectDevice: _choshiSelectDevice,
        onPen: _choshiPenAt,
        onOpenSettings: () => DesktopTabPage.onAddSetting(),
      ),
    );
  }

  Widget _buildBlock({required Widget child}) {
    return buildRemoteBlock(
        block: _block, mask: true, use: canBeBlocked, child: child);
  }

  Widget buildChoshiRail(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return Container(
      width: 60,
      color: palette.bg,
      child: Column(
        children: [
          const SizedBox(height: 12),
          const ChoshiBrandMark(size: 30),
          const SizedBox(height: 10),
          const ChoshiHairline(indent: 12),
          const SizedBox(height: 8),
          ChoshiRailItem(
            icon: Icons.link,
            tooltip: 'LINK',
            selected: !_choshiSidebarCollapsed,
            onTap: () => setState(
                () => _choshiSidebarCollapsed = !_choshiSidebarCollapsed),
          ),
          ChoshiRailItem(
            icon: Icons.refresh,
            tooltip: 'Rescan link',
            selected: false,
            onTap: _choshiRefreshAll,
          ),
          const Spacer(),
          ChoshiRailItem(
            icon: Icons.contrast,
            tooltip: 'Theme: ${MyTheme.choshiMode.label}',
            selected: false,
            onTap: _choshiCycleTheme,
          ),
          ChoshiRailItem(
            icon: Icons.settings_outlined,
            tooltip: 'Settings',
            selected: false,
            onTap: () => DesktopTabPage.onAddSetting(),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: ChoshiDot(active: _choshiAdbRunning, size: 7),
          ),
        ],
      ),
    );
  }

  Widget buildChoshiSidebar(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    final isOutgoingOnly = bind.isOutgoingOnly();
    final children = <Widget>[
      if (!isOutgoingOnly) buildPresetPasswordWarning(),
      buildTip(context),
      if (!isOutgoingOnly) buildIDBoard(context),
      if (!isOutgoingOnly) buildPasswordBoard(context),
      FutureBuilder<Widget>(
        future: Future.value(
            Obx(() => buildHelpCards(stateGlobal.updateUrl.value))),
        builder: (_, data) {
          if (data.hasData) return data.data!;
          return const Offstage();
        },
      ),
    ];
    return Container(
      width: 286,
      color: palette.surface,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 6, 10),
            child: Row(
              children: [
                const Expanded(child: ChoshiBrandLockup(compact: true)),
                ChoshiIconButton(
                  icon: Icons.chevron_left,
                  tooltip: 'Collapse sidebar',
                  onPressed: () =>
                      setState(() => _choshiSidebarCollapsed = true),
                ),
              ],
            ),
          ),
          const ChoshiHairline(),
          Expanded(
            child: SingleChildScrollView(
              controller: _leftPaneScrollController,
              child: Column(key: _childKey, children: children),
            ),
          ),
          const ChoshiHairline(),
          Obx(
            () => Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
              child: Row(
                children: [
                  ChoshiDot(
                      active: !svcStopped.value,
                      color: svcStopped.value ? null : palette.textPrimary),
                  const SizedBox(width: 7),
                  ChoshiMonoText(
                    svcStopped.value
                        ? 'SERVICE STOPPED'
                        : 'SERVICE ${stateGlobal.svcStatus.value.name.toUpperCase()}',
                    size: 9,
                  ),
                  const Spacer(),
                  ChoshiIconButton(
                    icon: Icons.tune,
                    tooltip: 'Settings',
                    onPressed: () => DesktopTabPage.onAddSetting(),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget buildChoshiWorkspace(BuildContext context) {
    return Column(
      children: [
        if (isWindows) buildChoshiCommandCard(context),
        Expanded(child: buildRightPane(context)),
      ],
    );
  }

  Widget buildChoshiCommandCard(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    final target = _choshiTarget;
    final locked = _choshiTargetIsLocked(target);
    final panelState = !_choshiDisplaySupported
        ? 'WINDOWS ONLY'
        : locked
            ? 'LOCKED'
            : target != null
                ? 'FALLBACK'
                : 'NOT FOUND';
    return ChoshiCard(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SizedBox(
                width: 92,
                child: ChoshiSectionLabel('澄視 LINK'),
              ),
              const SizedBox(width: 9),
              ChoshiDot(active: _choshiAdbRunning, size: 6),
              const SizedBox(width: 6),
              Expanded(
                child: ChoshiMonoText(
                  panelState,
                  size: 9,
                  color: locked ? palette.textPrimary : palette.textMuted,
                ),
              ),
              ChoshiSegment(
                left: 'WIRED',
                right: 'WI-FI',
                leftSelected: _choshiWired,
                leftIcon: Icons.usb,
                rightIcon: Icons.wifi,
                onChanged: (wired) => setState(() => _choshiWired = wired),
              ),
              const SizedBox(width: 6),
              ChoshiIconButton(
                icon: _choshiCommandExpanded
                    ? Icons.expand_less
                    : Icons.expand_more,
                tooltip: 'Link card',
                onPressed: () => setState(
                    () => _choshiCommandExpanded = !_choshiCommandExpanded),
              ),
            ],
          ),
          if (_choshiCommandExpanded) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _choshiMetric(
                    context,
                    'USB LINK',
                    _choshiUsbBadge,
                    active: _choshiUsbConnected,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _choshiMetric(
                    context,
                    'EXPRESS',
                    _choshiLaneBadge,
                    active: _choshiAdbRunning && _choshiLaneKbps > 0,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _choshiMetric(
                    context,
                    'PANEL',
                    panelState,
                    active: locked,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (_choshiWired)
              _buildChoshiWiredBody(context, palette, target, locked)
            else
              _buildChoshiWifiBody(context, palette),
            if (_choshiNote.isNotEmpty) ...[
              const SizedBox(height: 8),
              ChoshiMonoText(_choshiNote, size: 10, maxLines: 3),
            ],
          ],
        ],
      ),
    );
  }

  Widget _choshiMetric(
    BuildContext context,
    String label,
    String value, {
    bool active = false,
  }) {
    final palette = ChoshiPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        border: Border.all(color: palette.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ChoshiDot(active: active, size: 5),
              const SizedBox(width: 5),
              ChoshiMonoText(label, size: 8, letterSpacing: 1.1),
            ],
          ),
          const SizedBox(height: 4),
          ChoshiMonoText(
            value,
            size: 11,
            color: active ? palette.textPrimary : palette.textSecondary,
          ),
        ],
      ),
    );
  }

  Widget _buildChoshiWiredBody(
    BuildContext context,
    ChoshiPalette palette,
    Map<String, dynamic>? target,
    bool locked,
  ) {
    final targetName = target?['device_string']?.toString() ?? 'no panel';
    final targetMode = target == null
        ? ''
        : '${target['width']}×${target['height']} @${target['refresh_hz']} Hz';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ChoshiPillButton(
              label: _choshiAdbRunning ? 'Stop ADB' : 'Start ADB',
              icon: _choshiAdbRunning ? Icons.stop : Icons.play_arrow,
              compact: true,
              enabled: !_choshiBusy,
              onPressed: _choshiAdbRunning ? _choshiStopAdb : _choshiStartAdb,
            ),
            ChoshiPillButton(
              label: 'Rescan USB',
              icon: Icons.usb,
              compact: true,
              enabled: !_choshiBusy,
              onPressed: _choshiDetectUsb,
            ),
            ChoshiPillButton(
              label: 'Pen test',
              icon: Icons.edit,
              compact: true,
              enabled: !_choshiBusy,
              onPressed: _choshiPenTest,
            ),
            ChoshiPillButton(
              label: 'Relock panel',
              icon: Icons.push_pin_outlined,
              compact: true,
              enabled: !_choshiBusy,
              onPressed: _choshiLockPanel,
            ),
          ],
        ),
        const SizedBox(height: 9),
        ChoshiMonoText(
          locked
              ? 'CHOSHI_VDD_01 · $targetName · $targetMode'
              : 'CHOSHI_VDD_01 not enumerated · $targetName',
          size: 9.5,
          color: locked ? palette.textPrimary : palette.textMuted,
          maxLines: 2,
        ),
        if (_choshiPresets.isNotEmpty) ...[
          const SizedBox(height: 7),
          Wrap(
            spacing: 5,
            runSpacing: 5,
            children: _choshiPresets.map((preset) {
              final width = (preset['width'] as num?)?.toInt() ?? 0;
              final height = (preset['height'] as num?)?.toInt() ?? 0;
              final selected = target != null &&
                  (target['width'] as num?)?.toInt() == width &&
                  (target['height'] as num?)?.toInt() == height;
              return ChoshiPillButton(
                label: preset['label']?.toString() ?? '$width×$height',
                compact: true,
                filled: selected,
                enabled: !_choshiBusy && target != null,
                onPressed: () =>
                    _choshiApplyPreset(_choshiSelectedSerial, preset),
              );
            }).toList(),
          ),
        ],
      ],
    );
  }

  Widget _buildChoshiWifiBody(
    BuildContext context,
    ChoshiPalette palette,
  ) {
    return Row(
      children: [
        Expanded(
          child: ChoshiMonoText(
            'Remote desktop over LAN · use this PC ID from another device',
            size: 10,
            color: palette.textSecondary,
            maxLines: 2,
          ),
        ),
        const SizedBox(width: 10),
        ChoshiPillButton(
          label: 'Copy ID',
          icon: Icons.copy,
          compact: true,
          onPressed: () {
            Clipboard.setData(
                ClipboardData(text: gFFI.serverModel.serverId.text));
            showToast(translate('Copied'));
          },
        ),
      ],
    );
  }

  bool get _choshiUsbConnected =>
      _choshiUsbBadge != 'detecting' &&
      _choshiUsbBadge != 'no android device' &&
      !_choshiUsbBadge.startsWith('no ');

  bool _choshiTargetIsLocked(Map<String, dynamic>? target) {
    final hardware = target?['hardware_id']?.toString().toLowerCase() ?? '';
    return hardware.contains('choshi_vdd_01');
  }

  void _choshiCycleTheme() {
    final modes = ChoshiThemeMode.values;
    final next = modes[(MyTheme.choshiMode.index + 1) % modes.length];
    unawaited(MyTheme.changeChoshiMode(next));
  }

  Widget buildLeftPane(BuildContext context) {
    final isIncomingOnly = bind.isIncomingOnly();
    final isOutgoingOnly = bind.isOutgoingOnly();
    final children = <Widget>[
      if (!isOutgoingOnly) buildPresetPasswordWarning(),
      if (bind.isCustomClient())
        Align(
          alignment: Alignment.center,
          child: loadPowered(context),
        ),
      Align(
        alignment: Alignment.center,
        child: loadLogo(),
      ),
      buildTip(context),
      if (!isOutgoingOnly) buildIDBoard(context),
      if (!isOutgoingOnly) buildPasswordBoard(context),
      FutureBuilder<Widget>(
        future: Future.value(
            Obx(() => buildHelpCards(stateGlobal.updateUrl.value))),
        builder: (_, data) {
          if (data.hasData) {
            if (isIncomingOnly) {
              if (isInHomePage()) {
                Future.delayed(Duration(milliseconds: 300), () {
                  _updateWindowSize();
                });
              }
            }
            return data.data!;
          } else {
            return const Offstage();
          }
        },
      ),
    ];
    if (isIncomingOnly) {
      children.addAll([
        Divider(),
        OnlineStatusWidget(
          onSvcStatusChanged: () {
            if (isInHomePage()) {
              Future.delayed(Duration(milliseconds: 300), () {
                _updateWindowSize();
              });
            }
          },
        ).marginOnly(bottom: 6, right: 6)
      ]);
    }
    return ChangeNotifierProvider.value(
      value: gFFI.serverModel,
      child: Container(
        width: isIncomingOnly ? 280.0 : 200.0,
        color: Theme.of(context).colorScheme.background,
        child: Stack(
          children: [
            Column(
              children: [
                SingleChildScrollView(
                  controller: _leftPaneScrollController,
                  child: Column(
                    key: _childKey,
                    children: children,
                  ),
                ),
                Expanded(child: Container())
              ],
            ),
            if (isOutgoingOnly)
              Positioned(
                bottom: 6,
                left: 12,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ChoshiIconButton(
                    icon: Icons.settings,
                    tooltip: translate('Settings'),
                    size: 17,
                    onPressed: () {
                      if (DesktopSettingPage.tabKeys.isNotEmpty) {
                        DesktopSettingPage.switch2page(
                            DesktopSettingPage.tabKeys[0]);
                      }
                    },
                  ),
                ),
              )
          ],
        ),
      ),
    );
  }

  buildRightPane(BuildContext context) {
    return Container(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: ConnectionPage(),
    );
  }

  buildIDBoard(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    final model = gFFI.serverModel;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 8, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(width: 2, color: palette.textPrimary),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(left: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      ChoshiMonoText(translate("ID"),
                          size: 9, letterSpacing: 1.2),
                      const Spacer(),
                      buildPopupMenu(context),
                    ],
                  ),
                  GestureDetector(
                    onDoubleTap: () {
                      Clipboard.setData(
                          ClipboardData(text: model.serverId.text));
                      showToast(translate("Copied"));
                    },
                    child: TextFormField(
                      controller: model.serverId,
                      readOnly: true,
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        contentPadding: EdgeInsets.only(top: 4, bottom: 8),
                      ),
                      style: TextStyle(
                        fontFamily: 'Consolas',
                        fontSize: 19,
                        letterSpacing: 0.8,
                        color: palette.textPrimary,
                      ),
                    ).workaroundFreezeLinuxMint(),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget buildPopupMenu(BuildContext context) {
    return ChoshiIconButton(
      icon: Icons.more_vert_outlined,
      tooltip: translate('Settings'),
      size: 15,
      onPressed: DesktopTabPage.onAddSetting,
    );
  }

  buildPasswordBoard(BuildContext context) {
    return ChangeNotifierProvider.value(
        value: gFFI.serverModel,
        child: Consumer<ServerModel>(
          builder: (context, model, child) {
            return buildPasswordBoard2(context, model);
          },
        ));
  }

  buildPasswordBoard2(BuildContext context, ServerModel model) {
    final palette = ChoshiPalette.of(context);
    final showOneTime = model.approveMode != 'click' &&
        model.verificationMethod != kUsePermanentPassword;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(width: 2, color: palette.border),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(left: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AutoSizeText(
                    translate("One-time Password"),
                    style: TextStyle(fontSize: 10, color: palette.textMuted),
                    maxLines: 1,
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          onDoubleTap: () {
                            if (showOneTime) {
                              Clipboard.setData(
                                  ClipboardData(text: model.serverPasswd.text));
                              showToast(translate("Copied"));
                            }
                          },
                          child: TextFormField(
                            controller: model.serverPasswd,
                            readOnly: true,
                            decoration: const InputDecoration(
                              border: InputBorder.none,
                              contentPadding:
                                  EdgeInsets.only(top: 8, bottom: 4),
                            ),
                            style: TextStyle(
                              fontFamily: 'Consolas',
                              fontSize: 14,
                              letterSpacing: 0.6,
                              color: palette.textPrimary,
                            ),
                          ).workaroundFreezeLinuxMint(),
                        ),
                      ),
                      if (showOneTime)
                        ChoshiIconButton(
                          icon: Icons.refresh,
                          tooltip: translate('Refresh Password'),
                          size: 15,
                          onPressed: () => bind.mainUpdateTemporaryPassword(),
                        ),
                      if (!bind.isDisableSettings())
                        ChoshiIconButton(
                          icon: Icons.edit,
                          tooltip: translate('Change Password'),
                          size: 15,
                          onPressed: () => DesktopSettingPage.switch2page(
                              SettingsTabKey.safety),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  buildTip(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    final isOutgoingOnly = bind.isOutgoingOnly();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ChoshiSectionLabel(
            translate(isOutgoingOnly ? "Remote Desktops" : "Your Desktop"),
          ),
          const SizedBox(height: 8),
          Text(
            translate(isOutgoingOnly ? "outgoing_only_desk_tip" : "desk_tip"),
            style: TextStyle(
              fontSize: 11,
              height: 1.45,
              color: palette.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  void _choshiRun(void Function() body) {
    if (_choshiBusy) return;
    setState(() => _choshiBusy = true);
    try {
      body();
    } catch (e) {
      if (mounted) setState(() => _choshiNote = 'error: $e');
    } finally {
      if (mounted) setState(() => _choshiBusy = false);
    }
  }

  void _choshiRefreshAll() {
    _choshiPollUsb();
    _choshiPollAdb();
    _choshiPollSessions();
    _choshiPollLane();
    _choshiPollMonitors();
  }

  void _choshiPollUsb({bool updateNote = false}) {
    if (!mounted) return;
    try {
      final data = jsonDecode(bind.choshiUsbInspect()) as Map<String, dynamic>;
      final android = data['android'];
      String badge;
      if (android is Map<String, dynamic>) {
        final speed = android['speed'] as String? ?? 'unknown';
        final vendor = (android['vendor_id'] as num?)?.toInt() ?? 0;
        final product = (android['product_id'] as num?)?.toInt() ?? 0;
        badge = '${_choshiSpeedLabel(speed)}  '
            '${vendor.toRadixString(16).toUpperCase().padLeft(4, '0')}:'
            '${product.toRadixString(16).toUpperCase().padLeft(4, '0')}';
      } else {
        badge = 'no android device';
      }
      final note = data['note'] as String? ?? '';
      if (badge != _choshiUsbBadge || (updateNote && note != _choshiNote)) {
        setState(() {
          _choshiUsbBadge = badge;
          if (updateNote) _choshiNote = note;
        });
      }
    } catch (e) {
      debugPrint('choshi usb poll: $e');
    }
  }

  void _choshiDetectUsb() {
    _choshiPollUsb(updateNote: true);
  }

  void _choshiPollAdb() {
    if (!mounted) return;
    try {
      final data = jsonDecode(bind.choshiAdbStatus()) as Map<String, dynamic>;
      _applyChoshiAdb(data, updateNote: false);
    } catch (e) {
      debugPrint('choshi adb poll: $e');
    }
  }

  void _choshiPollSessions() {
    if (!mounted) return;
    try {
      final data = jsonDecode(bind.choshiSessions()) as Map<String, dynamic>;
      final devices = (data['devices'] as List?)
              ?.whereType<Map>()
              .map((e) => ChoshiDeviceSession.fromJson(
                    Map<String, dynamic>.from(e),
                  ))
              .toList() ??
          const <ChoshiDeviceSession>[];
      var selected = _choshiSelectedSerial;
      if (!devices.any((device) => device.serial == selected)) {
        selected = devices.isEmpty ? '' : devices.first.serial;
      }
      final signature = devices
          .map((device) => '${device.serial}:${device.slot}:'
              '${device.videoPort}:${device.inputPort}:'
              '${device.panel?.widthPx}:${device.panel?.heightPx}:'
              '${device.panel?.rotation}:${device.panel?.foldState}')
          .join('|');
      final selectionChanged = selected != _choshiSelectedSerial;
      if (signature == _choshiDeviceSignature && !selectionChanged) return;
      setState(() {
        _choshiDevices = devices;
        _choshiSelectedSerial = selected;
        _choshiDeviceSignature = signature;
      });
      if (selectionChanged) _choshiPollMonitors();
    } catch (e) {
      debugPrint('choshi session poll: $e');
    }
  }

  void _choshiSelectDevice(String serial) {
    if (serial == _choshiSelectedSerial) return;
    setState(() => _choshiSelectedSerial = serial);
    _choshiPollMonitors();
  }

  void _choshiPollLane() {
    if (!mounted) return;
    if (!_choshiAdbRunning) {
      if (_choshiLaneKbps != 0 || _choshiLaneBadge != 'idle') {
        setState(() {
          _choshiLaneKbps = 0;
          _choshiLaneBadge = 'idle';
        });
      }
      return;
    }
    try {
      final data = jsonDecode(bind.choshiLaneStatus()) as Map<String, dynamic>;
      final state = data['state'] as String? ?? 'stopped';
      final kbps = (data['target_kbps'] as num?)?.toInt() ?? 0;
      final badge = kbps > 0
          ? '${(kbps / 1000).toStringAsFixed(1)} Mbps'
          : state == 'connected'
              ? 'awaiting telemetry'
              : state.replaceAll('_', ' ');
      if (kbps != _choshiLaneKbps || badge != _choshiLaneBadge) {
        setState(() {
          _choshiLaneKbps = kbps;
          _choshiLaneBadge = badge;
        });
      }
    } catch (e) {
      debugPrint('choshi lane poll: $e');
    }
  }

  List<Map<String, dynamic>> _choshiPresetList(dynamic raw) {
    return (raw as List?)
            ?.whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList() ??
        const <Map<String, dynamic>>[];
  }

  void _choshiPollMonitors() {
    if (!mounted) return;
    try {
      final data =
          jsonDecode(bind.choshiDisplayMonitors()) as Map<String, dynamic>;
      final fallbackTarget = data['target'];
      final fallbackPresets = _choshiPresetList(data['presets']);
      final targets = <String, Map<String, dynamic>?>{};
      var selectedTarget = fallbackTarget is Map
          ? Map<String, dynamic>.from(fallbackTarget)
          : null;
      var selectedPresets = fallbackPresets;
      var selectedFound = false;
      for (final raw
          in (data['devices'] as List?)?.whereType<Map>() ?? const <Map>[]) {
        final serial = raw['serial']?.toString() ?? '';
        final rawTarget = raw['target'];
        final target =
            rawTarget is Map ? Map<String, dynamic>.from(rawTarget) : null;
        targets[serial] = target;
        if (serial == _choshiSelectedSerial) {
          selectedFound = true;
          selectedTarget = target;
          selectedPresets = _choshiPresetList(raw['presets']);
        }
      }
      if (_choshiSelectedSerial.isEmpty || !selectedFound) {
        selectedTarget = fallbackTarget is Map
            ? Map<String, dynamic>.from(fallbackTarget)
            : null;
        selectedPresets = fallbackPresets;
      }
      final supported = data['supported'] == true;
      final driverInstalled = data['driver_installed'] == true;
      setState(() {
        _choshiTarget = selectedTarget;
        _choshiPresets = selectedPresets;
        _choshiDeviceTargets = targets;
        _choshiDisplaySupported = supported;
        _choshiDriverInstalled = driverInstalled;
      });
    } catch (e) {
      debugPrint('choshi display poll: $e');
    }
  }

  void _choshiApplyPreset(String serial, Map<String, dynamic> preset) {
    final selected = serial.isEmpty ? _choshiSelectedSerial : serial;
    final target =
        selected.isNotEmpty && _choshiDeviceTargets.containsKey(selected)
            ? _choshiDeviceTargets[selected]
            : _choshiTarget;
    final device = target?['device_name']?.toString() ?? '';
    if (device.isEmpty) {
      setState(() => _choshiNote = 'no locked panel to resize');
      return;
    }
    final width = (preset['width'] as num?)?.toInt() ?? 0;
    final height = (preset['height'] as num?)?.toInt() ?? 0;
    final refresh = (preset['refresh_hz'] as num?)?.toInt() ?? 60;
    _choshiRun(() {
      final data = jsonDecode(bind.choshiDisplaySetResolution(
        deviceName: device,
        width: width,
        height: height,
        refreshHz: refresh,
      )) as Map<String, dynamic>;
      final where = selected.isEmpty ? '' : ' on $selected';
      setState(() {
        _choshiNote = data['ok'] == true
            ? 'mode applied$where · $width×$height @$refresh Hz'
            : 'mode failed: ${data['error'] ?? 'unknown'}';
      });
      _choshiPollMonitors();
    });
  }

  void _choshiLockPanel() {
    _choshiRun(() {
      final data =
          jsonDecode(bind.choshiDisplayLock(preferredId: 'CHOSHI_VDD_01'))
              as Map<String, dynamic>;
      final target = data['target'];
      final device =
          target is Map ? target['device_string']?.toString() ?? 'panel' : null;
      setState(() {
        _choshiNote = device == null
            ? 'CHOSHI_VDD_01 not enumerated'
            : 'locked to $device';
      });
      _choshiPollMonitors();
    });
  }

  String _choshiSpeedLabel(String speed) {
    switch (speed) {
      case 'high':
        return 'USB 2.0 · 480 Mbps';
      case 'super_speed':
        return 'USB 3.1 · 5 Gbps';
      case 'super_speed_plus':
        return 'USB 3.1 · 10 Gbps';
      case 'full':
        return 'USB 1.1 · 12 Mbps';
      case 'low':
        return 'USB 1.1 · 1.5 Mbps';
      default:
        return 'link unknown';
    }
  }

  void _choshiStartAdb() {
    final serial = _choshiSelectedSerial;
    _choshiRun(() {
      final data = jsonDecode(bind.choshiAdbStart(serial: serial))
          as Map<String, dynamic>;
      _applyChoshiAdb(data);
      _choshiPollSessions();
      _choshiPollLane();
      _choshiPollMonitors();
    });
  }

  void _choshiStopAdb() {
    final serial = _choshiSelectedSerial;
    _choshiRun(() {
      final data = jsonDecode(bind.choshiAdbStop(serial: serial))
          as Map<String, dynamic>;
      _applyChoshiAdb(data);
      _choshiPollSessions();
      _choshiPollLane();
      _choshiPollMonitors();
    });
  }

  void _choshiInstallDisplay() {
    _choshiRun(() {
      final data = jsonDecode(bind.choshiVirtualDisplayInstall())
          as Map<String, dynamic>;
      setState(() {
        _choshiNote = data['ok'] == true
            ? (data['started'] == true
                ? 'installing the virtual display'
                : 'the virtual display is already installed')
            : 'install failed: ${data['error'] ?? 'unknown'}';
      });
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted) _choshiPollMonitors();
      });
    });
  }

  void _choshiPenAt(
    double x,
    double y,
    int pressure,
    int tiltX,
    int tiltY,
  ) {
    try {
      final data = jsonDecode(bind.choshiPenTest(
        x: x,
        y: y,
        pressure: pressure,
        tiltX: tiltX,
        tiltY: tiltY,
      )) as Map<String, dynamic>;
      if (data['ok'] != true && mounted) {
        setState(() => _choshiNote = 'pen injection failed');
      }
    } catch (e) {
      if (mounted) setState(() => _choshiNote = 'pen injection failed: $e');
    }
  }

  void _choshiPenTest() {
    _choshiRun(() {
      final data = jsonDecode(bind.choshiPenTest(
          x: -1.0,
          y: -1.0,
          pressure: 2048,
          tiltX: 12,
          tiltY: -8)) as Map<String, dynamic>;
      setState(() {
        _choshiNote = data['ok'] == true
            ? 'pen injected at ${(data['x'] as num?)?.round()}×'
                '${(data['y'] as num?)?.round()}'
            : 'pen injection failed: ${data['error'] ?? 'unknown'}';
      });
    });
  }

  void _applyChoshiAdb(Map<String, dynamic> data, {bool updateNote = true}) {
    final state = data['state'] as String? ?? 'stopped';
    final running = state == 'forwarded' || state == 'waiting_for_device';
    final note = data['last_error'] as String? ?? _choshiAdbNote(data);
    if (!mounted ||
        (running == _choshiAdbRunning &&
            (!updateNote || note == _choshiNote))) {
      return;
    }
    setState(() {
      _choshiAdbRunning = running;
      if (updateNote) _choshiNote = note;
    });
  }

  String _choshiAdbNote(Map<String, dynamic> data) {
    final serial = data['serial'] as String?;
    if (serial == null || serial.isEmpty) {
      return data['state'] == 'waiting_for_device'
          ? 'waiting for an authorised USB device'
          : '';
    }
    return 'attached $serial · tcp:${data['video_port']} / tcp:${data['input_port']}';
  }

  Widget buildHelpCards(String updateUrl) {
    if (isWindows &&
        !bind.isDisableInstallation() &&
        bind.mainIsInstalled() &&
        !bind.isOutgoingOnly() &&
        !mainGetBoolOptionSync(kOptionStopService) &&
        !bind.mainIsInstalledDaemon(prompt: false)) {
      return buildInstallCard("", "install_daemon_tip", "Install", () async {
        await rustDeskWinManager.closeAllSubWindows();
        await start_service(true);
      });
    }
    if (!bind.isCustomClient() &&
        updateUrl.isNotEmpty &&
        !isCardClosed &&
        bind.mainUriPrefixSync().contains('rustdesk')) {
      final isToUpdate = (isWindows || isMacOS) && bind.mainIsInstalled();
      String btnText = isToUpdate ? 'Update' : 'Download';
      GestureTapCallback onPressed = () async {
        await launchUrl(Uri.parse(ChoshiLinks.releases));
      };
      if (isToUpdate) {
        onPressed = () {
          handleUpdate(updateUrl);
        };
      }
      return buildInstallCard(
          "Status",
          "${translate("new-version-of-{${bind.mainGetAppNameSync()}}-tip")} (${bind.mainGetNewVersion()}).",
          btnText,
          onPressed,
          closeButton: true,
          help: isToUpdate ? 'Changelog' : null,
          link: isToUpdate
              ? '${ChoshiLinks.releases}/tag/${bind.mainGetNewVersion()}'
              : null);
    }
    if (systemError.isNotEmpty) {
      return buildInstallCard("", systemError, "", () {});
    }

    if (isWindows && !bind.isDisableInstallation()) {
      if (!bind.mainIsInstalled()) {
        return buildInstallCard(
            "", bind.isOutgoingOnly() ? "" : "install_tip", "Install",
            () async {
          await rustDeskWinManager.closeAllSubWindows();
          bind.mainGotoInstall();
        });
      } else if (bind.mainIsInstalledLowerVersion()) {
        return buildInstallCard(
            "Status", "Your installation is lower version.", "Click to upgrade",
            () async {
          await rustDeskWinManager.closeAllSubWindows();
          bind.mainUpdateMe();
        });
      }
    } else if (isMacOS) {
      final isOutgoingOnly = bind.isOutgoingOnly();
      if (!(isOutgoingOnly || bind.mainIsCanScreenRecording(prompt: false))) {
        return buildInstallCard("Permissions", "config_screen", "Configure",
            () async {
          bind.mainIsCanScreenRecording(prompt: true);
          // macOS shows the request prompt only once per app, so later
          // presses would do nothing without opening the settings pane.
          launchUrl(Uri.parse(
              'x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture'));
          watchIsCanScreenRecording = true;
        }, help: 'Help', link: translate("doc_mac_permission"));
      } else if (!isOutgoingOnly && !bind.mainIsProcessTrusted(prompt: false)) {
        return buildInstallCard("Permissions", "config_acc", "Configure",
            () async {
          bind.mainIsProcessTrusted(prompt: true);
          watchIsProcessTrust = true;
        }, help: 'Help', link: translate("doc_mac_permission"));
      } else if (!bind.mainIsCanInputMonitoring(prompt: false)) {
        return buildInstallCard("Permissions", "config_input", "Configure",
            () async {
          bind.mainIsCanInputMonitoring(prompt: true);
          watchIsInputMonitoring = true;
        }, help: 'Help', link: translate("doc_mac_permission"));
      } else if (!isOutgoingOnly &&
          !svcStopped.value &&
          bind.mainIsInstalled() &&
          !bind.mainIsInstalledDaemon(prompt: false)) {
        return buildInstallCard("", "install_daemon_tip", "Install", () async {
          bind.mainIsInstalledDaemon(prompt: true);
        });
      }
      //// Disable microphone configuration for macOS. We will request the permission when needed.
      // else if ((await osxCanRecordAudio() !=
      //     PermissionAuthorizeType.authorized)) {
      //   return buildInstallCard("Permissions", "config_microphone", "Configure",
      //       () async {
      //     osxRequestAudio();
      //     watchIsCanRecordAudio = true;
      //   });
      // }
    } else if (isLinux) {
      if (bind.isOutgoingOnly()) {
        return Container();
      }
      final LinuxCards = <Widget>[];
      final drmSupported = bind.mainIsInstalled() &&
          bind.mainGetCommonSync(key: 'is-drm-capture-supported') == 'true';
      if (drmSupported && mainGetBoolOptionSync(kOptionAllowDrmCapture)) {
        // DRM capture reaches the session and the login screen: no warning.
      } else if (drmSupported &&
          !isOptionFixed(kOptionAllowDrmCapture) &&
          !bind.isDisableSettings()) {
        final currentIsWayland = bind.mainCurrentIsWayland();
        if (currentIsWayland || bind.mainIsLoginWayland()) {
          LinuxCards.add(buildInstallCard(
              "Warning",
              currentIsWayland ? "wayland-drm-tip" : "login-wayland-drm-tip",
              "Enable", () async {
            await mainSetBoolOption(kOptionAllowDrmCapture, true);
            setState(() {});
          },
              marginTop: LinuxCards.isEmpty ? 20.0 : 5.0,
              help: 'Help',
              link: ChoshiLinks.docs));
        }
      } else if (bind.mainCurrentIsWayland()) {
        LinuxCards.add(buildInstallCard(
            "Warning", "wayland_experiment_tip", "", () async {},
            marginTop: LinuxCards.isEmpty ? 20.0 : 5.0,
            help: 'Help',
            link: ChoshiLinks.docs));
      } else if (bind.mainIsLoginWayland()) {
        LinuxCards.add(buildInstallCard("Warning",
            "Login screen using Wayland is not supported", "", () async {},
            marginTop: LinuxCards.isEmpty ? 20.0 : 5.0,
            help: 'Help',
            link: ChoshiLinks.docs));
      }
      if (LinuxCards.isNotEmpty) {
        return Column(
          children: LinuxCards,
        );
      }
    }
    if (bind.isIncomingOnly()) {
      final quitButtonText =
          bind.mainGetBuildinOption(key: kOptionQuitButtonText).trim();
      return Align(
        alignment: Alignment.centerRight,
        child: OutlinedButton(
          onPressed: () {
            SystemNavigator.pop(); // Close the application
            // https://github.com/flutter/flutter/issues/66631
            if (isWindows) {
              exit(0);
            }
          },
          child:
              Text(quitButtonText.isEmpty ? translate('Quit') : quitButtonText),
        ),
      ).marginAll(14);
    }
    return Container();
  }

  Widget buildInstallCard(String title, String content, String btnText,
      GestureTapCallback onPressed,
      {double marginTop = 20.0,
      String? help,
      String? link,
      bool? closeButton,
      String? closeOption}) {
    if (bind.mainGetBuildinOption(key: kOptionHideHelpCards) == 'Y' &&
        content != 'install_daemon_tip') {
      return const SizedBox();
    }
    void closeCard() async {
      if (closeOption != null) {
        await bind.mainSetLocalOption(key: closeOption, value: 'N');
        if (bind.mainGetLocalOption(key: closeOption) == 'N') {
          setState(() {
            isCardClosed = true;
          });
        }
      } else {
        setState(() {
          isCardClosed = true;
        });
      }
    }

    final palette = ChoshiPalette.of(context);
    return ChoshiCard(
      margin: EdgeInsets.fromLTRB(
          16, marginTop, 16, bind.isIncomingOnly() ? marginTop : 0),
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      child: Stack(
        children: [
          Padding(
            padding: EdgeInsets.only(right: closeButton == true ? 26 : 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title.isNotEmpty) ...[
                  ChoshiMonoText(translate(title), size: 9, letterSpacing: 1.2),
                  const SizedBox(height: 6),
                ],
                if (content.isNotEmpty) ...[
                  Text(
                    translate(content),
                    style: TextStyle(
                      height: 1.45,
                      color: palette.textSecondary,
                      fontSize: 11.5,
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                if (btnText.isNotEmpty)
                  ChoshiPillButton(
                    label: translate(btnText),
                    compact: true,
                    filled: true,
                    onPressed: onPressed,
                  ),
                if (help != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: GestureDetector(
                      onTap: () async => await launchUrl(Uri.parse(link!)),
                      child: Text(
                        translate(help),
                        style: TextStyle(
                          decoration: TextDecoration.underline,
                          color: palette.textMuted,
                          fontSize: 10,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (closeButton == true)
            Positioned(
              top: -8,
              right: -4,
              child: ChoshiIconButton(
                icon: Icons.close,
                tooltip: translate('Close'),
                size: 14,
                onPressed: closeCard,
              ),
            ),
        ],
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _updateTimer = periodic_immediate(const Duration(seconds: 1), () async {
      await gFFI.serverModel.fetchID();
      final error = await bind.mainGetError();
      if (systemError != error) {
        systemError = error;
        setState(() {});
      }
      final v = await mainGetBoolOption(kOptionStopService);
      if (v != svcStopped.value) {
        svcStopped.value = v;
        setState(() {});
      }
      if (isWindows) {
        _choshiPollTick++;
        if (_choshiPollTick % 2 == 0) _choshiPollUsb();
        if (_choshiPollTick % 3 == 0) _choshiPollAdb();
        if (_choshiPollTick % 5 == 0) {
          _choshiPollSessions();
          _choshiPollLane();
        }
        if (_choshiPollTick % 10 == 0) _choshiPollMonitors();
      }
      if (watchIsCanScreenRecording) {
        if (bind.mainIsCanScreenRecording(prompt: false)) {
          watchIsCanScreenRecording = false;
          setState(() {});
        }
      }
      if (watchIsProcessTrust) {
        if (bind.mainIsProcessTrusted(prompt: false)) {
          watchIsProcessTrust = false;
          setState(() {});
        }
      }
      if (watchIsInputMonitoring) {
        if (bind.mainIsCanInputMonitoring(prompt: false)) {
          watchIsInputMonitoring = false;
          // Do not notify for now.
          // Monitoring may not take effect until the process is restarted.
          // rustDeskWinManager.call(
          //     WindowType.RemoteDesktop, kWindowDisableGrabKeyboard, '');
          setState(() {});
        }
      }
      if (watchIsCanRecordAudio) {
        if (isMacOS) {
          Future.microtask(() async {
            if ((await osxCanRecordAudio() ==
                PermissionAuthorizeType.authorized)) {
              watchIsCanRecordAudio = false;
              setState(() {});
            }
          });
        } else {
          watchIsCanRecordAudio = false;
          setState(() {});
        }
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && isWindows) _choshiRefreshAll();
    });
    Get.put<RxBool>(svcStopped, tag: 'stop-service');
    rustDeskWinManager.registerActiveWindowListener(onActiveWindowChanged);

    screenToMap(window_size.Screen screen) => {
          'frame': {
            'l': screen.frame.left,
            't': screen.frame.top,
            'r': screen.frame.right,
            'b': screen.frame.bottom,
          },
          'visibleFrame': {
            'l': screen.visibleFrame.left,
            't': screen.visibleFrame.top,
            'r': screen.visibleFrame.right,
            'b': screen.visibleFrame.bottom,
          },
          'scaleFactor': screen.scaleFactor,
        };

    bool isChattyMethod(String methodName) {
      switch (methodName) {
        case kWindowBumpMouse:
          return true;
      }

      return false;
    }

    rustDeskWinManager.setMethodHandler((call, fromWindowId) async {
      if (!isChattyMethod(call.method)) {
        debugPrint(
            "[Main] call ${call.method} with args ${call.arguments} from window $fromWindowId");
      }
      if (call.method == kWindowMainWindowOnTop) {
        windowOnTop(null);
      } else if (call.method == kWindowRefreshCurrentUser) {
        gFFI.userModel.refreshCurrentUser();
      } else if (call.method == kWindowGetScreenList) {
        return jsonEncode(
            (await window_size.getScreenList()).map(screenToMap).toList());
      } else if (call.method == kWindowActionRebuild) {
        reloadCurrentWindow();
      } else if (call.method == kWindowEventShow) {
        await rustDeskWinManager.registerActiveWindow(call.arguments["id"]);
      } else if (call.method == kWindowEventHide) {
        await rustDeskWinManager.unregisterActiveWindow(call.arguments['id']);
      } else if (call.method == kWindowConnect) {
        await connectMainDesktop(
          call.arguments['id'],
          isFileTransfer: call.arguments['isFileTransfer'],
          isViewCamera: call.arguments['isViewCamera'],
          isTerminal: call.arguments['isTerminal'],
          isTcpTunneling: call.arguments['isTcpTunneling'],
          isRDP: call.arguments['isRDP'],
          password: call.arguments['password'],
          forceRelay: call.arguments['forceRelay'],
          connToken: call.arguments['connToken'],
          loginMethod: call.arguments['loginMethod'] ?? '',
        );
      } else if (call.method == kWindowBumpMouse) {
        return RdPlatformChannel.instance
            .bumpMouse(dx: call.arguments['dx'], dy: call.arguments['dy']);
      } else if (call.method == kWindowEventMoveTabToNewWindow) {
        final args = call.arguments.split(',');
        int? windowId;
        try {
          windowId = int.parse(args[0]);
        } catch (e) {
          debugPrint("Failed to parse window id '${call.arguments}': $e");
        }
        WindowType? windowType;
        try {
          windowType = WindowType.values.byName(args[3]);
        } catch (e) {
          debugPrint("Failed to parse window type '${call.arguments}': $e");
        }
        if (windowId != null && windowType != null) {
          await rustDeskWinManager.moveTabToNewWindow(
              windowId, args[1], args[2], windowType);
        }
      } else if (call.method == kWindowEventOpenMonitorSession) {
        final args = jsonDecode(call.arguments);
        final windowId = args['window_id'] as int;
        final peerId = args['peer_id'] as String;
        final display = args['display'] as int;
        final displayCount = args['display_count'] as int;
        final windowType = args['window_type'] as int;
        final screenRect = parseParamScreenRect(args);
        await rustDeskWinManager.openMonitorSession(
            windowId, peerId, display, displayCount, screenRect, windowType);
      } else if (call.method == kWindowEventRemoteWindowCoords) {
        final windowId = int.tryParse(call.arguments);
        if (windowId != null) {
          return jsonEncode(
              await rustDeskWinManager.getOtherRemoteWindowCoords(windowId));
        }
      }
    });
    _uniLinksSubscription = listenUniLinks();

    if (bind.isIncomingOnly()) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _updateWindowSize();
      });
    }
    WidgetsBinding.instance.addObserver(this);
  }

  _updateWindowSize() {
    RenderObject? renderObject = _childKey.currentContext?.findRenderObject();
    if (renderObject == null) {
      return;
    }
    if (renderObject is RenderBox) {
      final size = renderObject.size;
      if (size != imcomingOnlyHomeSize) {
        imcomingOnlyHomeSize = size;
        windowManager.setSize(getIncomingOnlyHomeSize());
      }
    }
  }

  @override
  void dispose() {
    _uniLinksSubscription?.cancel();
    Get.delete<RxBool>(tag: 'stop-service');
    _updateTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      shouldBeBlocked(_block, canBeBlocked);
    }
  }
}

void setPasswordDialog({VoidCallback? notEmptyCallback}) async {
  final p0 = TextEditingController(text: "");
  final p1 = TextEditingController(text: "");
  var errMsg0 = "";
  var errMsg1 = "";
  final localPasswordSet =
      (await bind.mainGetCommon(key: "local-permanent-password-set")) == "true";
  final permanentPasswordSet =
      (await bind.mainGetCommon(key: "permanent-password-set")) == "true";
  final presetPassword = permanentPasswordSet && !localPasswordSet;
  var canSubmit = false;
  final RxString rxPass = "".obs;
  final rules = [
    DigitValidationRule(),
    UppercaseValidationRule(),
    LowercaseValidationRule(),
    // SpecialCharacterValidationRule(),
    MinCharactersValidationRule(8),
  ];
  final maxLength = bind.mainMaxEncryptLen();
  final statusTip = localPasswordSet
      ? translate('password-hidden-tip')
      : (presetPassword ? translate('preset-password-in-use-tip') : '');
  final showStatusTipOnMobile =
      statusTip.isNotEmpty && !isDesktop && !isWebDesktop;

  gFFI.dialogManager.show((setState, close, context) {
    updateCanSubmit() {
      canSubmit = p0.text.trim().isNotEmpty || p1.text.trim().isNotEmpty;
    }

    submit() async {
      if (!canSubmit) {
        return;
      }
      setState(() {
        errMsg0 = "";
        errMsg1 = "";
      });
      final pass = p0.text.trim();
      if (pass.isNotEmpty) {
        final Iterable violations = rules.where((r) => !r.validate(pass));
        if (violations.isNotEmpty) {
          setState(() {
            errMsg0 =
                '${translate('Prompt')}: ${violations.map((r) => r.name).join(', ')}';
          });
          return;
        }
      }
      if (p1.text.trim() != pass) {
        setState(() {
          errMsg1 =
              '${translate('Prompt')}: ${translate("The confirmation is not identical.")}';
        });
        return;
      }
      final ok = await bind.mainSetPermanentPasswordWithResult(password: pass);
      if (!ok) {
        setState(() {
          errMsg0 = '${translate('Prompt')}: ${translate("Failed")}';
        });
        return;
      }
      if (pass.isNotEmpty) {
        notEmptyCallback?.call();
      }
      close();
    }

    return CustomAlertDialog(
      title: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.key, color: ChoshiPalette.of(context).textPrimary),
          Text(translate("Set Password")).paddingOnly(left: 10),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 500),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: showStatusTipOnMobile ? 0.0 : 6.0,
            ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    obscureText: true,
                    decoration: InputDecoration(
                        labelText: translate('Password'),
                        errorText: errMsg0.isNotEmpty ? errMsg0 : null),
                    controller: p0,
                    autofocus: true,
                    onChanged: (value) {
                      rxPass.value = value.trim();
                      setState(() {
                        errMsg0 = '';
                        updateCanSubmit();
                      });
                    },
                    maxLength: maxLength,
                  ).workaroundFreezeLinuxMint(),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(child: PasswordStrengthIndicator(password: rxPass)),
              ],
            ).marginOnly(top: 2, bottom: showStatusTipOnMobile ? 2 : 8),
            SizedBox(
              height: showStatusTipOnMobile ? 0.0 : 8.0,
            ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    obscureText: true,
                    decoration: InputDecoration(
                        labelText: translate('Confirmation'),
                        errorText: errMsg1.isNotEmpty ? errMsg1 : null),
                    controller: p1,
                    onChanged: (value) {
                      setState(() {
                        errMsg1 = '';
                        updateCanSubmit();
                      });
                    },
                    maxLength: maxLength,
                  ).workaroundFreezeLinuxMint(),
                ),
              ],
            ),
            if (statusTip.isNotEmpty)
              Row(
                children: [
                  Icon(Icons.info, color: Colors.amber, size: 18)
                      .marginOnly(right: 6),
                  Expanded(
                      child: Text(
                    statusTip,
                    style: const TextStyle(fontSize: 13, height: 1.1),
                  ))
                ],
              ).marginOnly(top: 6, bottom: 2),
            SizedBox(
              height: showStatusTipOnMobile ? 0.0 : 8.0,
            ),
            Obx(() => Wrap(
                  runSpacing: showStatusTipOnMobile ? 2.0 : 8.0,
                  spacing: 4,
                  children: rules.map((e) {
                    var checked = e.validate(rxPass.value.trim());
                    return Chip(
                        label: Text(
                          e.name,
                          style: TextStyle(
                              color: checked
                                  ? const Color(0xFF0A9471)
                                  : Color.fromARGB(255, 198, 86, 157)),
                        ),
                        backgroundColor: checked
                            ? const Color(0xFFD0F7ED)
                            : Color.fromARGB(255, 247, 205, 232));
                  }).toList(),
                ))
          ],
        ),
      ),
      actions: (() {
        final cancelButton = dialogButton(
          "Cancel",
          icon: Icon(Icons.close_rounded),
          onPressed: close,
          isOutline: true,
        );
        final removeButton = dialogButton(
          "Remove",
          icon: Icon(Icons.delete_outline_rounded),
          onPressed: () async {
            setState(() {
              errMsg0 = "";
              errMsg1 = "";
            });
            final ok =
                await bind.mainSetPermanentPasswordWithResult(password: "");
            if (!ok) {
              setState(() {
                errMsg0 = '${translate('Prompt')}: ${translate("Failed")}';
              });
              return;
            }
            close();
          },
          buttonStyle: ButtonStyle(
              backgroundColor: MaterialStatePropertyAll(Colors.red)),
        );
        final okButton = dialogButton(
          "OK",
          icon: Icon(Icons.done_rounded),
          onPressed: canSubmit ? submit : null,
        );
        if (!isDesktop && !isWebDesktop && localPasswordSet) {
          return [
            Align(
              alignment: Alignment.centerRight,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    cancelButton,
                    const SizedBox(width: 4),
                    removeButton,
                    const SizedBox(width: 4),
                    okButton,
                  ],
                ),
              ),
            ),
          ];
        }
        return [
          cancelButton,
          if (localPasswordSet) removeButton,
          okButton,
        ];
      })(),
      onSubmit: canSubmit ? submit : null,
      onCancel: close,
    );
  });
}
