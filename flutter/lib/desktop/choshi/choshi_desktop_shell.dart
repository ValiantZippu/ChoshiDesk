import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/choshi_links.dart';
import 'package:flutter_hbb/common/choshi_session.dart';
import 'package:flutter_hbb/common/choshi_theme.dart';
import 'package:flutter_hbb/common/widgets/choshi_suite.dart';
import 'package:flutter_hbb/desktop/choshi/choshi_device_panel.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:url_launcher/url_launcher.dart';

enum ChoshiDesktopSection {
  home,
  device,
  displays,
  pen,
  setup,
  remote,
  settings
}

extension ChoshiDesktopSectionInfo on ChoshiDesktopSection {
  String get label {
    switch (this) {
      case ChoshiDesktopSection.home:
        return 'Home';
      case ChoshiDesktopSection.device:
        return 'Device';
      case ChoshiDesktopSection.displays:
        return 'Displays';
      case ChoshiDesktopSection.pen:
        return 'Pen & touch';
      case ChoshiDesktopSection.setup:
        return 'Setup';
      case ChoshiDesktopSection.remote:
        return 'Remote desktop';
      case ChoshiDesktopSection.settings:
        return 'Settings';
    }
  }

  String get caption {
    switch (this) {
      case ChoshiDesktopSection.home:
        return 'Your desk at a glance';
      case ChoshiDesktopSection.device:
        return 'Size, picture and input for one tablet';
      case ChoshiDesktopSection.displays:
        return 'Size, layout and orientation';
      case ChoshiDesktopSection.pen:
        return 'Pressure, tilt and input routing';
      case ChoshiDesktopSection.setup:
        return 'A guided first-time setup';
      case ChoshiDesktopSection.remote:
        return 'Connect to another computer';
      case ChoshiDesktopSection.settings:
        return 'Appearance, identity and service';
    }
  }

  IconData get icon {
    switch (this) {
      case ChoshiDesktopSection.home:
        return Icons.home_outlined;
      case ChoshiDesktopSection.device:
        return Icons.tune;
      case ChoshiDesktopSection.displays:
        return Icons.desktop_windows_outlined;
      case ChoshiDesktopSection.pen:
        return Icons.draw_outlined;
      case ChoshiDesktopSection.setup:
        return Icons.auto_awesome_outlined;
      case ChoshiDesktopSection.remote:
        return Icons.cast_connected_outlined;
      case ChoshiDesktopSection.settings:
        return Icons.settings_outlined;
    }
  }
}

/// Everything the new shell needs from the live Choshi engine. The legacy
/// connection page remains untouched behind [ChoshiDesktopShell.remotePage].
class ChoshiLinkSnapshot {
  const ChoshiLinkSnapshot({
    required this.displaySupported,
    required this.driverInstalled,
    required this.usbConnected,
    required this.adbRunning,
    required this.busy,
    required this.serviceStopped,
    required this.usbBadge,
    required this.laneBadge,
    required this.note,
    required this.laneKbps,
    required this.target,
    required this.presets,
    required this.devices,
    required this.selectedSerial,
    required this.localId,
  });

  final bool displaySupported;
  final bool driverInstalled;
  final bool usbConnected;
  final bool adbRunning;
  final bool busy;
  final bool serviceStopped;
  final String usbBadge;
  final String laneBadge;
  final String note;
  final int laneKbps;
  final Map<String, dynamic>? target;
  final List<Map<String, dynamic>> presets;
  final List<ChoshiDeviceSession> devices;
  final String selectedSerial;
  final String localId;

  bool get displayActive => target != null;

  ChoshiDeviceSession? get selectedDevice {
    for (final device in devices) {
      if (device.serial == selectedSerial) return device;
    }
    return devices.isEmpty ? null : devices.first;
  }

  String get usbSummary {
    if (!usbConnected) return 'Cable not detected';
    final cut = usbBadge.indexOf('  ');
    return cut > 0 ? usbBadge.substring(0, cut) : usbBadge;
  }

  String get resolutionLabel {
    final t = target;
    if (t == null) return 'Not added';
    final w = (t['width'] as num?)?.toInt();
    final h = (t['height'] as num?)?.toInt();
    final hz = (t['refresh_hz'] as num?)?.toInt();
    if (w == null || h == null) return 'Ready';
    return hz == null ? '$w x $h' : '$w x $h at $hz Hz';
  }

  String get linkLabel {
    if (!adbRunning) return 'Idle';
    if (laneKbps > 0) return '${(laneKbps / 1000).toStringAsFixed(1)} Mbps';
    return 'Connected';
  }

  int get completedSteps {
    var ready = 0;
    if (displayActive || driverInstalled) ready++;
    if (usbConnected) ready++;
    if (adbRunning) ready++;
    return ready;
  }
}

class ChoshiDesktopShell extends StatefulWidget {
  const ChoshiDesktopShell({
    Key? key,
    required this.link,
    required this.remotePage,
    required this.onRefresh,
    required this.onFindTablet,
    required this.onStartLink,
    required this.onStopLink,
    required this.onInstallDisplay,
    required this.onApplyPreset,
    required this.onSelectDevice,
    required this.onPen,
    required this.onOpenSettings,
  }) : super(key: key);

  final ChoshiLinkSnapshot link;
  final Widget remotePage;
  final VoidCallback onRefresh;
  final VoidCallback onFindTablet;
  final VoidCallback onStartLink;
  final VoidCallback onStopLink;
  final VoidCallback onInstallDisplay;
  final void Function(String serial, Map<String, dynamic> preset) onApplyPreset;
  final ValueChanged<String> onSelectDevice;
  final void Function(
    double x,
    double y,
    int pressure,
    int tiltX,
    int tiltY,
  ) onPen;
  final VoidCallback onOpenSettings;

  @override
  State<ChoshiDesktopShell> createState() => _ChoshiDesktopShellState();
}

class _ChoshiDesktopShellState extends State<ChoshiDesktopShell> {
  ChoshiDesktopSection _section = ChoshiDesktopSection.home;
  bool _sidebarOpen = true;
  bool _paletteOpen = false;
  bool _penDown = false;
  Offset? _penPoint;
  double _penPressure = 0.72;
  double _tiltX = 12;
  double _tiltY = -8;
  String _version = '';
  final _paletteController = TextEditingController();
  final _paletteFocus = FocusNode();
  final _widthController = TextEditingController();
  final _heightController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadVersion();
    _syncSizeFields();
  }

  @override
  void didUpdateWidget(covariant ChoshiDesktopShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.link.target != widget.link.target) {
      _syncSizeFields(
        force: oldWidget.link.selectedSerial != widget.link.selectedSerial,
      );
    }
  }

  @override
  void dispose() {
    _paletteController.dispose();
    _paletteFocus.dispose();
    _widthController.dispose();
    _heightController.dispose();
    super.dispose();
  }

  Future<void> _loadVersion() async {
    try {
      final value = await bind.mainGetVersion();
      if (mounted && value != _version) {
        setState(() => _version = value);
      }
    } catch (_) {
      // The bridge is not available in every embed target.
    }
  }

  void _syncSizeFields({bool force = false}) {
    final t = widget.link.target;
    if (t == null) return;
    final w = (t['width'] as num?)?.toInt();
    final h = (t['height'] as num?)?.toInt();
    if (w != null && (force || _widthController.text.isEmpty)) {
      _widthController.text = '$w';
    }
    if (h != null && (force || _heightController.text.isEmpty)) {
      _heightController.text = '$h';
    }
  }

  void _go(ChoshiDesktopSection section) {
    if (_section == section) return;
    setState(() => _section = section);
  }

  void _openPalette() {
    if (_paletteOpen) return;
    setState(() => _paletteOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _paletteFocus.requestFocus();
    });
  }

  void _closePalette() {
    if (!_paletteOpen) return;
    setState(() => _paletteOpen = false);
    _paletteController.clear();
  }

  void _cycleTheme() {
    final modes = ChoshiThemeMode.values;
    final next = modes[(MyTheme.choshiMode.index + 1) % modes.length];
    unawaited(MyTheme.changeChoshiMode(next));
  }

  Future<void> _copyId() async {
    final id = widget.link.localId;
    if (id.isEmpty) {
      showToast('This PC does not have an ID yet.');
      return;
    }
    await Clipboard.setData(ClipboardData(text: id));
    showToast(translate('Copied'));
  }

  Future<void> _openUrl(String url) async {
    try {
      final ok = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      if (!ok) showToast('Could not open the link.');
    } catch (_) {
      showToast('Could not open the link.');
    }
  }

  void _openWindowsDisplaySettings() {
    if (!isWindows) return;
    unawaited(
      Process.run('control.exe', ['desk.cpl']).then((_) {}).catchError(
            (Object _) {},
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true):
            _openPalette,
      },
      child: Focus(
        autofocus: true,
        child: ColoredBox(
          color: palette.bg,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final showSidebar = _sidebarOpen && constraints.maxWidth >= 980;
              return Stack(
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildRail(palette),
                      if (showSidebar) _buildSidebar(palette),
                      Expanded(child: _buildCanvas(palette)),
                    ],
                  ),
                  if (_paletteOpen) _buildPalette(palette),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildRail(ChoshiPalette palette) {
    return Container(
      width: 64,
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(right: BorderSide(color: palette.border)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 16),
          const ChoshiBrandMark(size: 30),
          const SizedBox(height: 14),
          Container(
            width: 32,
            height: 1,
            color: palette.border,
          ),
          const SizedBox(height: 10),
          _RailButton(
            icon: Icons.home_outlined,
            label: 'Home',
            selected: _section == ChoshiDesktopSection.home,
            onTap: () => _go(ChoshiDesktopSection.home),
          ),
          _RailButton(
            icon: Icons.tune,
            label: 'Device',
            selected: _section == ChoshiDesktopSection.device,
            onTap: () => _go(ChoshiDesktopSection.device),
          ),
          _RailButton(
            icon: Icons.desktop_windows_outlined,
            label: 'Displays',
            selected: _section == ChoshiDesktopSection.displays,
            onTap: () => _go(ChoshiDesktopSection.displays),
          ),
          _RailButton(
            icon: Icons.draw_outlined,
            label: 'Pen & touch',
            selected: _section == ChoshiDesktopSection.pen,
            onTap: () => _go(ChoshiDesktopSection.pen),
          ),
          _RailButton(
            icon: Icons.auto_awesome_outlined,
            label: 'Setup',
            selected: _section == ChoshiDesktopSection.setup,
            onTap: () => _go(ChoshiDesktopSection.setup),
          ),
          _RailButton(
            icon: Icons.cast_connected_outlined,
            label: 'Remote desktop',
            selected: _section == ChoshiDesktopSection.remote,
            onTap: () => _go(ChoshiDesktopSection.remote),
          ),
          const Spacer(),
          _RailButton(
            icon: Icons.contrast,
            label: 'Theme: ${MyTheme.choshiMode.label}',
            selected: false,
            onTap: _cycleTheme,
          ),
          _RailButton(
            icon: Icons.settings_outlined,
            label: 'Settings',
            selected: _section == ChoshiDesktopSection.settings,
            onTap: () => _go(ChoshiDesktopSection.settings),
          ),
          const SizedBox(height: 10),
          Tooltip(
            message: widget.link.adbRunning
                ? 'Link active'
                : widget.link.usbConnected
                    ? 'Tablet found'
                    : 'No tablet',
            child: ChoshiDot(
              active: widget.link.adbRunning,
              size: 7,
              color: widget.link.adbRunning ? palette.textPrimary : null,
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  Widget _buildSidebar(ChoshiPalette palette) {
    return Container(
      width: 252,
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(right: BorderSide(color: palette.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 15, 8, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'ChoshiDesk',
                        style: TextStyle(
                          fontFamily: ChoshiFonts.ui,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.2,
                          color: palette.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Second screen workspace',
                        style: TextStyle(
                          fontSize: 11,
                          color: palette.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                ChoshiIconButton(
                  icon: Icons.chevron_left,
                  tooltip: 'Hide sidebar',
                  size: 15,
                  onPressed: () => setState(() => _sidebarOpen = false),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: _SearchHint(onTap: _openPalette),
          ),
          const SizedBox(height: 20),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Devices',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.4,
                      color: palette.textMuted,
                    ),
                  ),
                ),
                ChoshiIconButton(
                  icon: Icons.add,
                  tooltip: 'Find a tablet',
                  size: 15,
                  onPressed: widget.onFindTablet,
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          _SidebarDevice(
            icon: Icons.computer_outlined,
            title: Platform.localHostname,
            detail: 'This PC',
            active: true,
          ),
          for (final device in widget.link.devices)
            _SidebarDevice(
              icon: Icons.tablet_android_outlined,
              title: device.title,
              detail: device.detail,
              active: device.serial == widget.link.selectedSerial,
              onTap: () => widget.onSelectDevice(device.serial),
            ),
          if (widget.link.devices.isEmpty && widget.link.usbConnected)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 7, 16, 7),
              child: Text(
                'Tablet detected. Start the link to claim its display slot.',
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.45,
                  color: palette.textMuted,
                ),
              ),
            )
          else if (widget.link.devices.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 7, 16, 7),
              child: Text(
                'No tablet yet. Plug one in with a USB-C data cable.',
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.45,
                  color: palette.textMuted,
                ),
              ),
            ),
          const SizedBox(height: 18),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'Quick actions',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.4,
                color: palette.textMuted,
              ),
            ),
          ),
          const SizedBox(height: 6),
          _SidebarAction(
            icon: Icons.cast_connected_outlined,
            label: 'Remote desktop',
            onTap: () => _go(ChoshiDesktopSection.remote),
          ),
          _SidebarAction(
            icon: Icons.auto_awesome_outlined,
            label: 'Virtual display setup',
            onTap: () => _go(ChoshiDesktopSection.setup),
          ),
          if (isWindows)
            _SidebarAction(
              icon: Icons.open_in_new,
              label: 'Windows display settings',
              onTap: _openWindowsDisplaySettings,
            ),
          const Spacer(),
          Container(
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: palette.border)),
            ),
            padding: const EdgeInsets.fromLTRB(16, 11, 10, 11),
            child: Row(
              children: [
                ChoshiDot(
                  active: !widget.link.serviceStopped,
                  size: 6,
                  color:
                      widget.link.serviceStopped ? null : palette.textPrimary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    widget.link.serviceStopped
                        ? 'Background service is off'
                        : widget.link.adbRunning
                            ? 'Link active'
                            : 'Ready',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: palette.textSecondary,
                    ),
                  ),
                ),
                ChoshiIconButton(
                  icon: Icons.tune,
                  tooltip: 'All settings',
                  size: 15,
                  onPressed: widget.onOpenSettings,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCanvas(ChoshiPalette palette) {
    return Column(
      children: [
        _TopBar(
          section: _section,
          link: widget.link,
          onSearch: _openPalette,
          onSettings: widget.onOpenSettings,
          onRefresh: widget.onRefresh,
        ),
        Expanded(
          child: IndexedStack(
            index: _section.index,
            children: [
              _scroll(_buildHome(palette)),
              _scroll(_buildDevice(palette)),
              _scroll(_buildDisplays(palette)),
              _scroll(_buildPen(palette)),
              _scroll(_buildSetup(palette)),
              widget.remotePage,
              _scroll(_buildSettings(palette)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _scroll(Widget child) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(30, 26, 30, 42),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1180),
          child: child,
        ),
      ),
    );
  }

  Widget _buildHome(ChoshiPalette palette) {
    final link = widget.link;
    final target = link.target;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _PageIntro(
          title: 'Your tablet, on your desk.',
          body: 'Use the tablet as a second Windows display over a cable, or '
              'connect to another computer over your network. Setup takes '
              'three short steps and only has to be done once.',
          trailing: _StatusPill(
            label: link.adbRunning
                ? 'Link active'
                : link.usbConnected
                    ? 'Tablet found'
                    : 'Ready to start',
            active: link.adbRunning,
          ),
        ),
        const SizedBox(height: 20),
        LayoutBuilder(
          builder: (context, constraints) {
            final cards = [
              _StatCard(
                label: 'Virtual display',
                value: link.displayActive
                    ? 'Active'
                    : link.driverInstalled
                        ? 'Installed'
                        : 'Not set up',
                detail: link.displayActive
                    ? link.resolutionLabel
                    : link.driverInstalled
                        ? 'Appears when the link starts'
                        : isWindows
                            ? 'Ready to install'
                            : 'Windows only',
                active: link.displayActive || link.driverInstalled,
                icon: Icons.desktop_windows_outlined,
              ),
              _StatCard(
                label: 'Tablet',
                value: link.usbConnected ? 'Connected' : 'Not connected',
                detail: link.usbConnected
                    ? link.usbSummary
                    : 'Use a USB-C data cable',
                active: link.usbConnected,
                icon: Icons.tablet_android_outlined,
              ),
              _StatCard(
                label: 'Link',
                value: link.adbRunning ? 'Running' : 'Idle',
                detail: link.adbRunning
                    ? link.linkLabel
                    : 'Starts after the tablet is found',
                active: link.adbRunning,
                icon: Icons.link,
              ),
            ];
            if (constraints.maxWidth < 720) {
              return Column(
                children: [
                  for (var i = 0; i < cards.length; i++) ...[
                    if (i > 0) const SizedBox(height: 10),
                    cards[i],
                  ],
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < cards.length; i++) ...[
                  if (i > 0) const SizedBox(width: 12),
                  Expanded(child: cards[i]),
                ],
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, constraints) {
            final setup = _buildSetupSummary(palette);
            final session = _buildSessionSummary(palette, target);
            if (constraints.maxWidth < 880) {
              return Column(
                children: [setup, const SizedBox(height: 16), session],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 3, child: setup),
                const SizedBox(width: 16),
                Expanded(flex: 2, child: session),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, constraints) {
            final display = _buildDisplayShortcut(palette);
            final pen = _buildPenShortcut(palette);
            if (constraints.maxWidth < 880) {
              return Column(
                children: [display, const SizedBox(height: 16), pen],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: display),
                const SizedBox(width: 16),
                Expanded(child: pen),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildSetupSummary(ChoshiPalette palette) {
    final link = widget.link;
    final displayStatus = !link.displaySupported
        ? 'Not available'
        : link.displayActive
            ? 'Active'
            : link.driverInstalled
                ? 'Installed'
                : 'Not installed';
    final needsAdmin = _installNeedsAdmin(link.note);
    final displayDetail = !link.displaySupported
        ? 'The virtual display is available on Windows 10 2004 and newer.'
        : needsAdmin
            ? 'Windows needs admin permission to add a second screen. Click '
                'Install again and approve the prompt.'
            : link.displayActive
                ? link.resolutionLabel
                : link.driverInstalled
                    ? 'The display is installed. Add it when a tablet is '
                        'connected, remove it when you are done.'
                    : 'Adds a private screen for the tablet to Windows.';
    final tabletStatus = link.usbConnected ? 'Tablet found' : 'Waiting';
    final tabletDetail = link.usbConnected
        ? link.usbSummary
        : 'Plug the tablet in with a USB-C cable that supports data.';
    final linkStatus = link.adbRunning
        ? 'Running'
        : link.usbConnected
            ? 'Ready'
            : 'Waiting';
    final linkDetail = link.adbRunning
        ? 'Video, input and telemetry are attached.'
        : 'Start the secure connection once the tablet is found.';

    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PanelHeader(
            title: 'Set up your second screen',
            subtitle: '${link.completedSteps} of 3 steps ready',
            trailing: ChoshiIconButton(
              icon: Icons.refresh,
              tooltip: 'Check again',
              size: 15,
              onPressed: widget.onRefresh,
            ),
          ),
          const SizedBox(height: 14),
          _SetupStep(
            index: 1,
            title: 'Install the second screen',
            status: displayStatus,
            detail: displayDetail,
            active: link.displayActive || link.driverInstalled,
            action: _stepDisplayAction(palette),
          ),
          const SizedBox(height: 10),
          _SetupStep(
            index: 2,
            title: 'Connect your tablet',
            status: tabletStatus,
            detail: tabletDetail,
            active: link.usbConnected,
            action: _ActionButton(
              label: link.usbConnected ? 'Check again' : 'Find tablet',
              compact: true,
              onPressed: widget.onFindTablet,
            ),
          ),
          const SizedBox(height: 10),
          _buildDeviceDiscovery(palette),
          const SizedBox(height: 10),
          _SetupStep(
            index: 3,
            title: 'Start the link',
            status: linkStatus,
            detail: linkDetail,
            active: link.adbRunning,
            action: link.adbRunning
                ? _ActionButton(
                    label: 'Stop',
                    compact: true,
                    onPressed: widget.onStopLink,
                  )
                : _ActionButton(
                    label: 'Start',
                    compact: true,
                    filled: true,
                    onPressed: link.usbConnected && !link.busy
                        ? widget.onStartLink
                        : null,
                  ),
          ),
          if (link.note.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
              decoration: BoxDecoration(
                color: palette.surfaceInteractive,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                link.note,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: ChoshiFonts.mono,
                  fontSize: 10.5,
                  height: 1.4,
                  color: palette.textSecondary,
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: _TextLink(
              label: 'Open the full setup guide',
              onTap: () => _go(ChoshiDesktopSection.setup),
            ),
          ),
        ],
      ),
    );
  }

  Widget? _stepDisplayAction(ChoshiPalette palette) {
    final link = widget.link;
    if (!link.displaySupported) {
      return _ActionButton(
        label: 'Check this PC',
        compact: true,
        onPressed: widget.onRefresh,
      );
    }
    if (link.displayActive) {
      return _ActionButton(
        label: link.busy ? 'Removing...' : 'Remove screen',
        compact: true,
        onPressed: link.busy ? null : widget.onStopLink,
      );
    }
    if (link.driverInstalled) {
      return _ActionButton(
        label: link.busy ? 'Adding...' : 'Add screen',
        compact: true,
        filled: true,
        onPressed: link.usbConnected && !link.busy ? widget.onStartLink : null,
      );
    }
    return _ActionButton(
      label: link.busy ? 'Installing...' : 'Install',
      compact: true,
      filled: true,
      onPressed: link.busy ? null : widget.onInstallDisplay,
    );
  }

  /// The driver install runs elevated; a declined UAC prompt comes back as an
  /// error string, which is the only signal the shell gets.
  bool _installNeedsAdmin(String note) {
    final text = note.toLowerCase();
    return text.contains('cancel') ||
        text.contains('denied') ||
        text.contains('elevat') ||
        text.contains('admin') ||
        text.contains('access is denied');
  }

  Widget _buildDeviceDiscovery(ChoshiPalette palette) {
    final link = widget.link;
    if (link.devices.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: palette.surfaceInteractive,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '1. Plug in a USB-C cable that carries data, not only power.',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.45,
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              '2. Turn on USB debugging on the tablet.',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.45,
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              '3. Open ChoshiDesk on the tablet and leave it on the home '
              'screen.',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.45,
                color: palette.textSecondary,
              ),
            ),
          ],
        ),
      );
    }
    return Column(
      children: link.devices.map((device) {
        return Container(
          margin: const EdgeInsets.only(top: 2),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: palette.surfaceInteractive,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              ChoshiDot(active: true, size: 6),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      device.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      device.panel == null
                          ? 'Connected, screen details on the way'
                          : '${device.panel!.label} · '
                              '${device.panel!.orientation}',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: palette.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              _ActionButton(
                label: 'Controls',
                compact: true,
                onPressed: () {
                  widget.onSelectDevice(device.serial);
                  _go(ChoshiDesktopSection.device);
                },
              ),
            ],
          ),
        );
      }).toList(),
    );
  }

  Widget _buildSessionSummary(
    ChoshiPalette palette,
    Map<String, dynamic>? target,
  ) {
    final link = widget.link;
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PanelHeader(
            title: 'Current session',
            subtitle: link.adbRunning ? 'Live now' : 'Standing by',
            trailing: _StatusPill(
              label: link.adbRunning ? 'On' : 'Off',
              active: link.adbRunning,
            ),
          ),
          const SizedBox(height: 14),
          AspectRatio(
            aspectRatio: 16 / 10,
            child: Container(
              decoration: BoxDecoration(
                color: palette.surfaceInteractive,
                border: Border.all(color: palette.border),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _DotGridPainter(
                        color: palette.border.withOpacity(0.55),
                        spacing: 18,
                      ),
                    ),
                  ),
                  Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          target != null
                              ? Icons.desktop_windows_outlined
                              : Icons.tablet_android_outlined,
                          size: 30,
                          color: target != null
                              ? palette.textSecondary
                              : palette.textMuted,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          target != null
                              ? link.resolutionLabel
                              : 'No display attached',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: palette.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          link.adbRunning
                              ? 'Input is routed to Windows'
                              : 'Start the link to route input',
                          style: TextStyle(
                            fontSize: 11,
                            color: palette.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 13),
          _MetricRow(
              label: 'Tablet',
              value: link.usbConnected ? 'Connected' : 'Not connected'),
          _MetricRow(label: 'Link', value: link.linkLabel),
          _MetricRow(label: 'Input', value: link.adbRunning ? 'Ready' : 'Idle'),
          _MetricRow(
              label: 'Service', value: link.serviceStopped ? 'Off' : 'On'),
          const SizedBox(height: 13),
          _ActionButton(
            label: 'Open remote desktop',
            icon: Icons.cast_connected_outlined,
            expand: true,
            onPressed: () => _go(ChoshiDesktopSection.remote),
          ),
        ],
      ),
    );
  }

  Widget _buildDisplayShortcut(ChoshiPalette palette) {
    final link = widget.link;
    final target = link.target;
    final presets =
        link.presets.isEmpty ? const <Map<String, dynamic>>[] : link.presets;
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PanelHeader(
            title: 'Display',
            subtitle: target == null
                ? 'No virtual display yet'
                : link.resolutionLabel,
            trailing: ChoshiIconButton(
              icon: Icons.chevron_right,
              tooltip: 'Open displays',
              size: 16,
              onPressed: () => _go(ChoshiDesktopSection.displays),
            ),
          ),
          const SizedBox(height: 12),
          if (presets.isEmpty)
            Text(
              link.displaySupported
                  ? 'Choose a size after the virtual display is added.'
                  : 'Display controls are available on Windows.',
              style: TextStyle(
                fontSize: 12,
                height: 1.45,
                color: palette.textMuted,
              ),
            )
          else
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: presets.map((preset) {
                final w = (preset['width'] as num?)?.toInt() ?? 0;
                final h = (preset['height'] as num?)?.toInt() ?? 0;
                final selected = target != null &&
                    (target['width'] as num?)?.toInt() == w &&
                    (target['height'] as num?)?.toInt() == h;
                return _ChoiceChip(
                  label: preset['label']?.toString() ?? '$w x $h',
                  selected: selected,
                  onTap: target == null || link.busy
                      ? null
                      : () => widget.onApplyPreset(
                            widget.link.selectedSerial,
                            preset,
                          ),
                );
              }).toList(),
            ),
          const SizedBox(height: 12),
          Text(
            target == null
                ? 'The tablet is matched automatically once the display is added.'
                : 'Sizes follow the panel the tablet reported.',
            style: TextStyle(fontSize: 11.5, color: palette.textMuted),
          ),
        ],
      ),
    );
  }

  Widget _buildPenShortcut(ChoshiPalette palette) {
    final ready = widget.link.displayActive;
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PanelHeader(
            title: 'Pen & touch',
            subtitle: ready ? 'Ready to test' : 'Waiting for a display',
            trailing: ChoshiIconButton(
              icon: Icons.chevron_right,
              tooltip: 'Open pen controls',
              size: 16,
              onPressed: () => _go(ChoshiDesktopSection.pen),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Draw in the test pad to confirm pressure, tilt and contact reach '
            'the desktop. The tablet keeps using its own pen settings.',
            style: TextStyle(
              fontSize: 12,
              height: 1.5,
              color: palette.textSecondary,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 14,
            runSpacing: 8,
            children: const [
              _FeatureTick('4096 pressure'),
              _FeatureTick('Plus or minus 90 degree tilt'),
              _FeatureTick('10-point touch'),
            ],
          ),
          const SizedBox(height: 14),
          _ActionButton(
            label: 'Open pen test',
            icon: Icons.draw_outlined,
            expand: true,
            onPressed: () => _go(ChoshiDesktopSection.pen),
          ),
        ],
      ),
    );
  }

  Widget _buildDevice(ChoshiPalette palette) {
    final link = widget.link;
    final device = link.selectedDevice;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _PageIntro(
          title: device == null ? 'Pick a tablet' : device.title,
          body: device == null
              ? 'Connect a tablet to unlock its display, picture and input '
                  'controls. Each tablet keeps its own settings.'
              : 'Everything on this page belongs to ${device.title}. Switch '
                  'tablets in the sidebar to give each one its own setup.',
          trailing: _StatusPill(
            label: link.adbRunning ? 'Linked' : 'Idle',
            active: link.adbRunning,
          ),
        ),
        const SizedBox(height: 20),
        ChoshiDevicePanel(
          serial: link.selectedSerial,
          device: device,
          presets: link.presets,
          busy: link.busy,
          onApplyPreset: (preset) =>
              widget.onApplyPreset(link.selectedSerial, preset),
        ),
      ],
    );
  }

  Widget _buildDisplays(ChoshiPalette palette) {
    final displays = _screenLayout();
    final target = widget.link.target;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _PageIntro(
          title: 'Arrange your screens',
          body: 'Windows decides what is extended or duplicated. ChoshiDesk '
              'attaches the tablet to the display you choose here and keeps '
              'the size in step with the tablet panel.',
          trailing: _ActionButton(
            label: 'Refresh',
            icon: Icons.refresh,
            compact: true,
            onPressed: widget.onRefresh,
          ),
        ),
        const SizedBox(height: 20),
        LayoutBuilder(
          builder: (context, constraints) {
            final map = _buildDisplayMap(palette, displays);
            final controls = _buildDisplayControls(palette, target);
            if (constraints.maxWidth < 920) {
              return Column(
                children: [map, const SizedBox(height: 16), controls],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 5, child: map),
                const SizedBox(width: 16),
                SizedBox(width: 360, child: controls),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _PanelHeader(
                title: 'Layout and rotation',
                subtitle: 'Managed by Windows',
              ),
              const SizedBox(height: 10),
              Text(
                'Extend, duplicate, rotate and reposition screens in Windows '
                'display settings. ChoshiDesk follows whatever layout Windows '
                'reports, so the tablet stays on the correct side.',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.5,
                  color: palette.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _ActionButton(
                    label: 'Open Windows display settings',
                    icon: Icons.open_in_new,
                    onPressed: isWindows ? _openWindowsDisplaySettings : null,
                  ),
                  _ActionButton(
                    label: 'Test pen input',
                    icon: Icons.draw_outlined,
                    onPressed: () => _go(ChoshiDesktopSection.pen),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDisplayMap(
    ChoshiPalette palette,
    List<Map<String, dynamic>> displays,
  ) {
    final target = widget.link.target;
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PanelHeader(
            title: 'Screen layout',
            subtitle: displays.isEmpty
                ? 'No displays reported'
                : '${displays.length} screen${displays.length == 1 ? '' : 's'} in Windows',
          ),
          const SizedBox(height: 14),
          Container(
            height: 282,
            decoration: BoxDecoration(
              color: palette.surfaceInteractive,
              border: Border.all(color: palette.border),
              borderRadius: BorderRadius.circular(10),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _DotGridPainter(
                        color: palette.border.withOpacity(0.5),
                        spacing: 20,
                      ),
                    ),
                  ),
                  if (displays.isEmpty)
                    Center(child: _buildNoDisplay(palette))
                  else
                    LayoutBuilder(
                      builder: (context, constraints) {
                        return _positionedDisplays(
                          palette,
                          displays,
                          constraints.biggest,
                          target,
                        );
                      },
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(Icons.info_outline, size: 14, color: palette.textMuted),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  'The layout is read from Windows. Use display settings to move a screen.',
                  style: TextStyle(fontSize: 11.5, color: palette.textMuted),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildNoDisplay(ChoshiPalette palette) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.desktop_windows_outlined,
            size: 28, color: palette.textMuted),
        const SizedBox(height: 8),
        Text(
          'No screen layout yet',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: palette.textSecondary,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          'Add the virtual display or refresh.',
          style: TextStyle(fontSize: 11, color: palette.textMuted),
        ),
      ],
    );
  }

  Widget _positionedDisplays(
    ChoshiPalette palette,
    List<Map<String, dynamic>> displays,
    Size size,
    Map<String, dynamic>? target,
  ) {
    var minX = 1e30;
    var minY = 1e30;
    var maxX = -1e30;
    var maxY = -1e30;
    for (final d in displays) {
      final x = (d['x'] as num?)?.toDouble() ?? 0;
      final y = (d['y'] as num?)?.toDouble() ?? 0;
      final w = (d['w'] as num?)?.toDouble() ?? 1;
      final h = (d['h'] as num?)?.toDouble() ?? 1;
      minX = math.min(minX, x);
      minY = math.min(minY, y);
      maxX = math.max(maxX, x + w);
      maxY = math.max(maxY, y + h);
    }
    final boundsW = math.max(1.0, maxX - minX);
    final boundsH = math.max(1.0, maxY - minY);
    const inset = 26.0;
    final availableW = math.max(1.0, size.width - inset * 2);
    final availableH = math.max(1.0, size.height - inset * 2);
    final scale = math.min(availableW / boundsW, availableH / boundsH);
    final offsetX = (size.width - boundsW * scale) / 2;
    final offsetY = (size.height - boundsH * scale) / 2;
    final targetW = (target?['width'] as num?)?.toInt();
    final targetH = (target?['height'] as num?)?.toInt();

    return Stack(
      children: [
        for (var i = 0; i < displays.length; i++)
          _positionedDisplay(
            palette,
            displays[i],
            i,
            offsetX +
                (((displays[i]['x'] as num?)?.toDouble() ?? 0) - minX) * scale,
            offsetY +
                (((displays[i]['y'] as num?)?.toDouble() ?? 0) - minY) * scale,
            ((displays[i]['w'] as num?)?.toDouble() ?? 1600) * scale,
            ((displays[i]['h'] as num?)?.toDouble() ?? 900) * scale,
            targetW == (displays[i]['w'] as num?)?.toInt() &&
                targetH == (displays[i]['h'] as num?)?.toInt(),
          ),
      ],
    );
  }

  Widget _positionedDisplay(
    ChoshiPalette palette,
    Map<String, dynamic> display,
    int index,
    double left,
    double top,
    double width,
    double height,
    bool isTablet,
  ) {
    final w = (display['w'] as num?)?.toInt() ?? 0;
    final h = (display['h'] as num?)?.toInt() ?? 0;
    return Positioned(
      left: left,
      top: top,
      width: width,
      height: height,
      child: Container(
        decoration: BoxDecoration(
          color: isTablet ? palette.surfaceElevated : palette.surface,
          border: Border.all(
            color: isTablet ? palette.textPrimary : palette.border,
            width: isTablet ? 1.5 : 1,
          ),
          borderRadius: BorderRadius.circular(6),
        ),
        padding: const EdgeInsets.all(9),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              isTablet ? 'Tablet' : 'Display ${index + 1}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: isTablet ? palette.textPrimary : palette.textSecondary,
              ),
            ),
            Text(
              '$w x $h',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: ChoshiFonts.mono,
                fontSize: 9,
                color: palette.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDisplayControls(
    ChoshiPalette palette,
    Map<String, dynamic>? target,
  ) {
    final presets = widget.link.presets;
    final device = widget.link.selectedDevice;
    final panel = device?.panel;
    final subtitle = device == null
        ? (target == null ? 'Not attached' : widget.link.resolutionLabel)
        : '${device.title} · '
            '${target == null ? 'not attached' : widget.link.resolutionLabel}';
    return _Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _PanelHeader(
            title: 'Tablet display',
            subtitle: subtitle,
            trailing: _StatusPill(
              label: target == null ? 'Off' : 'On',
              active: target != null,
            ),
          ),
          if (device != null) ...[
            const SizedBox(height: 8),
            Text(
              'Editing ${device.slotLabel} · ${device.portLabel}',
              style: TextStyle(
                fontFamily: ChoshiFonts.mono,
                fontSize: 10,
                color: palette.textMuted,
              ),
            ),
          ],
          const SizedBox(height: 14),
          Text(
            'Sizes',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.3,
              color: palette.textMuted,
            ),
          ),
          const SizedBox(height: 7),
          if (presets.isEmpty)
            Text(
              'Connect the tablet and start the link to see sizes.',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.45,
                color: palette.textMuted,
              ),
            )
          else
            Column(
              children: presets.map((preset) {
                final w = (preset['width'] as num?)?.toInt() ?? 0;
                final h = (preset['height'] as num?)?.toInt() ?? 0;
                final hz = (preset['refresh_hz'] as num?)?.toInt() ?? 60;
                final selected = target != null &&
                    (target['width'] as num?)?.toInt() == w &&
                    (target['height'] as num?)?.toInt() == h;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: _SizeChoice(
                    label: preset['label']?.toString() ?? '$w x $h',
                    detail: '$w x $h at $hz Hz',
                    selected: selected,
                    enabled: target != null && !widget.link.busy,
                    onTap: () => widget.onApplyPreset(
                      widget.link.selectedSerial,
                      preset,
                    ),
                  ),
                );
              }).toList(),
            ),
          const SizedBox(height: 16),
          Text(
            'Custom size',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.3,
              color: palette.textMuted,
            ),
          ),
          const SizedBox(height: 7),
          Row(
            children: [
              Expanded(
                child: _NumberField(
                  controller: _widthController,
                  label: 'Width',
                  enabled: target != null,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _NumberField(
                  controller: _heightController,
                  label: 'Height',
                  enabled: target != null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          _ActionButton(
            label: 'Apply size',
            expand: true,
            onPressed:
                target == null || widget.link.busy ? null : _applyCustomSize,
          ),
          const SizedBox(height: 10),
          Text(
            panel == null
                ? 'The tablet has not reported its panel yet; the fallback '
                    'mode is listed until it does.'
                : 'The tablet reported ${panel.orientation} ${panel.label}. '
                    'A non-matching size is letterboxed.',
            style: TextStyle(
              fontSize: 11,
              height: 1.45,
              color: palette.textMuted,
            ),
          ),
        ],
      ),
    );
  }

  void _applyCustomSize() {
    final w = int.tryParse(_widthController.text.trim());
    final h = int.tryParse(_heightController.text.trim());
    if (w == null || h == null || w < 320 || h < 200) {
      showToast('Enter a width and height of at least 320 x 200.');
      return;
    }
    final hz = (widget.link.target?['refresh_hz'] as num?)?.toInt() ?? 60;
    widget.onApplyPreset(widget.link.selectedSerial, {
      'width': w,
      'height': h,
      'refresh_hz': hz,
      'label': '$w x $h',
    });
  }

  Widget _buildPen(ChoshiPalette palette) {
    final target = widget.link.target;
    final width = (target?['width'] as num?)?.toDouble() ?? 2560;
    final height = (target?['height'] as num?)?.toDouble() ?? 1600;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _PageIntro(
          title: 'Pen and touch',
          body:
              'Test the tablet pen against the desktop. Pressure and tilt are '
              'sent at the tablet native resolution, so the point under the '
              'pen is the point Windows receives.',
          trailing: _StatusPill(
            label: target == null ? 'Waiting' : 'Ready',
            active: target != null,
          ),
        ),
        const SizedBox(height: 20),
        LayoutBuilder(
          builder: (context, constraints) {
            final pad = _Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _PanelHeader(
                    title: 'Test pad',
                    subtitle: target == null
                        ? 'Add a display to enable input'
                        : widget.link.resolutionLabel,
                  ),
                  const SizedBox(height: 12),
                  AspectRatio(
                    aspectRatio: 16 / 10,
                    child: LayoutBuilder(
                      builder: (context, padConstraints) {
                        final size = padConstraints.biggest;
                        return MouseRegion(
                          cursor: target == null
                              ? SystemMouseCursors.basic
                              : SystemMouseCursors.precise,
                          child: Listener(
                            behavior: HitTestBehavior.opaque,
                            onPointerDown: target == null
                                ? null
                                : (event) {
                                    setState(() {
                                      _penDown = true;
                                      _penPoint = event.localPosition;
                                    });
                                    _sendPen(
                                      event.localPosition,
                                      size,
                                      width,
                                      height,
                                    );
                                  },
                            onPointerMove: target == null
                                ? null
                                : (event) {
                                    if (!_penDown) return;
                                    setState(
                                        () => _penPoint = event.localPosition);
                                    _sendPen(
                                      event.localPosition,
                                      size,
                                      width,
                                      height,
                                    );
                                  },
                            onPointerUp: target == null
                                ? null
                                : (event) {
                                    setState(() => _penDown = false);
                                  },
                            onPointerCancel: target == null
                                ? null
                                : (event) {
                                    setState(() => _penDown = false);
                                  },
                            child: Container(
                              decoration: BoxDecoration(
                                color: palette.surfaceInteractive,
                                border: Border.all(color: palette.border),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: Stack(
                                  children: [
                                    Positioned.fill(
                                      child: CustomPaint(
                                        painter: _DotGridPainter(
                                          color:
                                              palette.border.withOpacity(0.6),
                                          spacing: 22,
                                        ),
                                      ),
                                    ),
                                    if (target == null)
                                      Center(
                                        child: Text(
                                          'No display attached',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: palette.textMuted,
                                          ),
                                        ),
                                      )
                                    else if (_penPoint != null)
                                      Positioned(
                                        left: _penPoint!.dx - 5,
                                        top: _penPoint!.dy - 5,
                                        child: Container(
                                          width: 10,
                                          height: 10,
                                          decoration: BoxDecoration(
                                            color: palette.textPrimary,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                      ),
                                    Positioned(
                                      left: 12,
                                      bottom: 10,
                                      child: Text(
                                        target == null
                                            ? 'Waiting for a display'
                                            : 'Draw here',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          color: palette.textMuted,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 14),
                  _PenSlider(
                    label: 'Pressure',
                    value: _penPressure,
                    display: '${(1 + _penPressure * 4095).round()} / 4096',
                    enabled: target != null,
                    onChanged: (value) => setState(() => _penPressure = value),
                  ),
                  _PenSlider(
                    label: 'Tilt X',
                    value: (_tiltX + 90) / 180,
                    display: '${_tiltX.round()} deg',
                    enabled: target != null,
                    onChanged: (value) => setState(
                      () => _tiltX = value * 180 - 90,
                    ),
                  ),
                  _PenSlider(
                    label: 'Tilt Y',
                    value: (_tiltY + 90) / 180,
                    display: '${_tiltY.round()} deg',
                    enabled: target != null,
                    onChanged: (value) => setState(
                      () => _tiltY = value * 180 - 90,
                    ),
                  ),
                  if (widget.link.note.isNotEmpty) ...[
                    const SizedBox(height: 5),
                    Text(
                      widget.link.note,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: ChoshiFonts.mono,
                        fontSize: 10.5,
                        color: palette.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
            );
            final info = _buildInputInfo(palette);
            if (constraints.maxWidth < 920) {
              return Column(
                children: [pad, const SizedBox(height: 16), info],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 5, child: pad),
                const SizedBox(width: 16),
                SizedBox(width: 340, child: info),
              ],
            );
          },
        ),
      ],
    );
  }

  void _sendPen(
    Offset local,
    Size size,
    double displayWidth,
    double displayHeight,
  ) {
    if (size.width <= 0 || size.height <= 0) return;
    final x = (local.dx / size.width).clamp(0.0, 1.0) * displayWidth;
    final y = (local.dy / size.height).clamp(0.0, 1.0) * displayHeight;
    final pressure = (1 + _penPressure * 4095).round();
    widget.onPen(x, y, pressure, _tiltX.round(), _tiltY.round());
  }

  Widget _buildInputInfo(ChoshiPalette palette) {
    return Column(
      children: [
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _PanelHeader(
                title: 'Input routing',
                subtitle: widget.link.adbRunning ? 'Live' : 'Idle',
              ),
              const SizedBox(height: 12),
              _InfoRow(
                icon: Icons.draw_outlined,
                title: 'Pen and touch',
                detail: widget.link.adbRunning
                    ? 'Sent to the display under the tablet pointer.'
                    : 'Starts with the link.',
              ),
              const SizedBox(height: 12),
              _InfoRow(
                icon: Icons.keyboard_outlined,
                title: 'Keyboard and mouse',
                detail: 'A keyboard or mouse on the tablet is passed through '
                    'to Windows while the link is active.',
              ),
              const SizedBox(height: 12),
              _InfoRow(
                icon: Icons.back_hand_outlined,
                title: 'Palm rejection',
                detail: 'Uses the tablet digitizer settings. Windows sees the '
                    'cleaned pen stream.',
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _PanelHeader(title: 'Watch for'),
              const SizedBox(height: 10),
              Text(
                'If the pen lands on the wrong screen, make sure the tablet is '
                'the highlighted display on the Displays page. If pressure '
                'does not change, check the pen app on the tablet first.',
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.5,
                  color: palette.textMuted,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSetup(ChoshiPalette palette) {
    final link = widget.link;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _PageIntro(
          title: 'Set up once.',
          body:
              'Three steps turn the tablet into a second screen. You can come '
              'back to this page any time to repair a step or check the status.',
          trailing: _StatusPill(
            label: '${link.completedSteps} of 3 ready',
            active: link.completedSteps == 3,
          ),
        ),
        const SizedBox(height: 20),
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _PanelHeader(
                title: '1. Add the virtual display',
                subtitle: 'Windows adds a private screen for the tablet',
                trailing: _StatusPill(
                  label: link.displayActive
                      ? 'Active'
                      : link.driverInstalled
                          ? 'Installed'
                          : 'Not installed',
                  active: link.displayActive || link.driverInstalled,
                ),
              ),
              const SizedBox(height: 11),
              Text(
                link.displaySupported
                    ? 'The display is created by Windows and stays private to '
                        'this PC. It matches the tablet panel and is replaced '
                        'when the link starts.'
                    : 'The virtual display requires Windows 10 version 2004 or '
                        'newer. Remote desktop and file transfer still work on '
                        'this PC.',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.5,
                  color: palette.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (link.displaySupported && !link.displayActive)
                    _ActionButton(
                      label: link.driverInstalled
                          ? 'Start the link'
                          : link.busy
                              ? 'Installing...'
                              : 'Install virtual display',
                      icon: link.driverInstalled ? Icons.play_arrow : Icons.add,
                      filled: !link.driverInstalled,
                      onPressed: link.busy
                          ? null
                          : link.driverInstalled
                              ? (link.usbConnected ? widget.onStartLink : null)
                              : widget.onInstallDisplay,
                    ),
                  _ActionButton(
                    label: 'Check again',
                    icon: Icons.refresh,
                    onPressed: widget.onRefresh,
                  ),
                  if (link.displayActive)
                    _ActionButton(
                      label: 'Choose a size',
                      icon: Icons.desktop_windows_outlined,
                      onPressed: () => _go(ChoshiDesktopSection.displays),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, constraints) {
            final usb = _Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _PanelHeader(
                    title: '2. Connect the tablet',
                    subtitle: 'USB-C data cable',
                    trailing: _StatusPill(
                      label: link.usbConnected ? 'Found' : 'Waiting',
                      active: link.usbConnected,
                    ),
                  ),
                  const SizedBox(height: 11),
                  Text(
                    link.usbConnected
                        ? 'A tablet is connected. Keep the cable in place while '
                            'the link is active.'
                        : 'Plug the tablet into this PC with a USB-C cable that '
                            'supports data. Charge-only cables are not enough.',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      color: palette.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 13),
                  if (link.usbConnected)
                    Text(
                      link.usbSummary,
                      style: TextStyle(
                        fontFamily: ChoshiFonts.mono,
                        fontSize: 10.5,
                        color: palette.textMuted,
                      ),
                    ),
                  const SizedBox(height: 12),
                  _ActionButton(
                    label: 'Find my tablet',
                    icon: Icons.usb,
                    expand: true,
                    onPressed: widget.onFindTablet,
                  ),
                ],
              ),
            );
            final wifi = _Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _PanelHeader(
                    title: 'Or connect over Wi-Fi',
                    subtitle: 'For remote desktop',
                  ),
                  const SizedBox(height: 11),
                  Text(
                    'The second-screen link uses a cable for the lowest delay. '
                    'For a fully wireless session, open Remote desktop and '
                    'enter the ID shown on the other computer.',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      color: palette.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 13),
                  _ActionButton(
                    label: 'Open remote desktop',
                    icon: Icons.wifi,
                    expand: true,
                    onPressed: () => _go(ChoshiDesktopSection.remote),
                  ),
                ],
              ),
            );
            if (constraints.maxWidth < 820) {
              return Column(
                children: [usb, const SizedBox(height: 16), wifi],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: usb),
                const SizedBox(width: 16),
                Expanded(child: wifi),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _PanelHeader(
                title: '3. Start the link',
                subtitle: 'Video, input and telemetry',
                trailing: _StatusPill(
                  label: link.adbRunning ? 'Running' : 'Idle',
                  active: link.adbRunning,
                ),
              ),
              const SizedBox(height: 11),
              Text(
                link.usbConnected
                    ? 'Starting the link attaches the tablet, the virtual '
                        'display and pen input. Stopping it leaves Windows and '
                        'the tablet untouched.'
                    : 'Connect a tablet first. The start button becomes '
                        'available as soon as a cable is detected.',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.5,
                  color: palette.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _ActionButton(
                    label: link.adbRunning ? 'Stop the link' : 'Start the link',
                    icon: link.adbRunning ? Icons.stop : Icons.play_arrow,
                    filled: !link.adbRunning,
                    onPressed:
                        link.busy || (!link.adbRunning && !link.usbConnected)
                            ? null
                            : link.adbRunning
                                ? widget.onStopLink
                                : widget.onStartLink,
                  ),
                  _ActionButton(
                    label: 'Test pen input',
                    icon: Icons.draw_outlined,
                    onPressed: () => _go(ChoshiDesktopSection.pen),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _PanelHeader(title: 'Good to know'),
              const SizedBox(height: 12),
              _InfoRow(
                icon: Icons.lock_outline,
                title: 'Encrypted end to end',
                detail: 'The tablet link uses the same encrypted session '
                    'transport as remote desktop.',
              ),
              const SizedBox(height: 12),
              _InfoRow(
                icon: Icons.usb,
                title: 'MTP still works',
                detail: 'File transfer and charging keep working while the '
                    'screen is shared.',
              ),
              const SizedBox(height: 12),
              _InfoRow(
                icon: Icons.desktop_windows_outlined,
                title: 'One display per tablet',
                detail: 'Each tablet gets its own virtual display and its own '
                    'pen and touch stream.',
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSettings(ChoshiPalette palette) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _PageIntro(
          title: 'Settings',
          body: 'Appearance, the identity other devices use to reach this PC, '
              'and the background service live here.',
          trailing: _ActionButton(
            label: 'All settings',
            icon: Icons.tune,
            compact: true,
            onPressed: widget.onOpenSettings,
          ),
        ),
        const SizedBox(height: 20),
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _PanelHeader(
                title: 'Appearance',
                subtitle: 'Four monochrome palettes',
              ),
              const SizedBox(height: 13),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: ChoshiThemeMode.values
                    .map(
                      (mode) => _ThemeChoice(
                        mode: mode,
                        selected: MyTheme.choshiMode == mode,
                        onTap: () => unawaited(MyTheme.changeChoshiMode(mode)),
                      ),
                    )
                    .toList(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, constraints) {
            final identity = _Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _PanelHeader(
                    title: 'This PC',
                    subtitle: 'Use this ID from another device',
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          widget.link.localId.isEmpty
                              ? 'No ID yet'
                              : widget.link.localId,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: ChoshiFonts.mono,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.4,
                            color: palette.textPrimary,
                          ),
                        ),
                      ),
                      ChoshiIconButton(
                        icon: Icons.content_copy,
                        tooltip: 'Copy ID',
                        size: 15,
                        onPressed: _copyId,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Only share this ID with people you trust.',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: palette.textMuted,
                    ),
                  ),
                ],
              ),
            );
            final service = _Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _PanelHeader(
                    title: 'Background service',
                    subtitle:
                        widget.link.serviceStopped ? 'Stopped' : 'Running',
                    trailing: _StatusPill(
                      label: widget.link.serviceStopped ? 'Off' : 'On',
                      active: !widget.link.serviceStopped,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    widget.link.serviceStopped
                        ? 'Remote access is paused while the service is off.'
                        : 'This PC can accept remote sessions while the service '
                            'is running.',
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.5,
                      color: palette.textMuted,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _ActionButton(
                    label: 'Manage in settings',
                    icon: Icons.tune,
                    expand: true,
                    onPressed: widget.onOpenSettings,
                  ),
                ],
              ),
            );
            if (constraints.maxWidth < 820) {
              return Column(
                children: [identity, const SizedBox(height: 16), service],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: identity),
                const SizedBox(width: 16),
                Expanded(child: service),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _PanelHeader(
                title: 'About ChoshiDesk',
                subtitle:
                    _version.isEmpty ? 'Version 0.2' : 'Version $_version',
              ),
              const SizedBox(height: 12),
              Text(
                'A clean-room, monochrome second-screen and remote desktop '
                'client for Windows and Android. Licensed AGPL-3.0; the '
                'upstream attribution is kept in the source distribution.',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.5,
                  color: palette.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _ActionButton(
                    label: 'Project website',
                    icon: Icons.open_in_new,
                    onPressed: () => _openUrl(ChoshiLinks.website),
                  ),
                  _ActionButton(
                    label: 'Release notes',
                    icon: Icons.notes_outlined,
                    onPressed: () => _openUrl(ChoshiLinks.releases),
                  ),
                  _ActionButton(
                    label: 'Report an issue',
                    icon: Icons.bug_report_outlined,
                    onPressed: () => _openUrl(ChoshiLinks.issues),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<Map<String, dynamic>> _screenLayout() {
    if (!isWindows) return const [];
    try {
      final raw = bind.mainGetDisplays();
      if (raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Widget _buildPalette(ChoshiPalette palette) {
    final commands = _filteredCommands();
    return Positioned.fill(
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _closePalette,
              child: Container(color: Colors.black.withOpacity(0.62)),
            ),
          ),
          Align(
            alignment: const Alignment(0, -0.35),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: Material(
                  color: palette.surfaceElevated,
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border.all(color: palette.border),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
                          child: Row(
                            children: [
                              Icon(Icons.search,
                                  size: 18, color: palette.textMuted),
                              const SizedBox(width: 10),
                              Expanded(
                                child: TextField(
                                  controller: _paletteController,
                                  focusNode: _paletteFocus,
                                  cursorColor: palette.textPrimary,
                                  style: TextStyle(
                                    fontSize: 14,
                                    color: palette.textPrimary,
                                  ),
                                  decoration: InputDecoration(
                                    border: InputBorder.none,
                                    hintText: 'Search actions and pages',
                                    hintStyle: TextStyle(
                                      fontSize: 14,
                                      color: palette.textMuted,
                                    ),
                                  ),
                                  onChanged: (_) => setState(() {}),
                                  onSubmitted: (_) {
                                    if (commands.isNotEmpty) {
                                      _runCommand(commands.first);
                                    }
                                  },
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 3),
                                decoration: BoxDecoration(
                                  border: Border.all(color: palette.border),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: Text(
                                  'Esc',
                                  style: TextStyle(
                                    fontFamily: ChoshiFonts.mono,
                                    fontSize: 9.5,
                                    color: palette.textMuted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Divider(height: 1, color: palette.border),
                        Flexible(
                          child: commands.isEmpty
                              ? Padding(
                                  padding: const EdgeInsets.all(20),
                                  child: Text(
                                    'No matching action',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: palette.textMuted,
                                    ),
                                  ),
                                )
                              : ListView(
                                  shrinkWrap: true,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 6),
                                  children: commands
                                      .map(
                                        (command) => _CommandRow(
                                          command: command,
                                          onTap: () => _runCommand(command),
                                        ),
                                      )
                                      .toList(),
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<_ChoshiCommand> _filteredCommands() {
    final query = _paletteController.text.trim().toLowerCase();
    return _commands
        .where(
          (command) =>
              query.isEmpty ||
              command.label.toLowerCase().contains(query) ||
              command.detail.toLowerCase().contains(query),
        )
        .toList(growable: false);
  }

  List<_ChoshiCommand> get _commands => [
        _ChoshiCommand(
          label: 'Home',
          detail: 'Your desk at a glance',
          icon: Icons.home_outlined,
          action: () => _go(ChoshiDesktopSection.home),
        ),
        _ChoshiCommand(
          label: 'Displays',
          detail: 'Size, layout and orientation',
          icon: Icons.desktop_windows_outlined,
          action: () => _go(ChoshiDesktopSection.displays),
        ),
        _ChoshiCommand(
          label: 'Pen and touch',
          detail: 'Pressure, tilt and test pad',
          icon: Icons.draw_outlined,
          action: () => _go(ChoshiDesktopSection.pen),
        ),
        _ChoshiCommand(
          label: 'Setup',
          detail: 'Guided first-time setup',
          icon: Icons.auto_awesome_outlined,
          action: () => _go(ChoshiDesktopSection.setup),
        ),
        _ChoshiCommand(
          label: 'Remote desktop',
          detail: 'Connect to another computer',
          icon: Icons.cast_connected_outlined,
          action: () => _go(ChoshiDesktopSection.remote),
        ),
        _ChoshiCommand(
          label: 'Settings',
          detail: 'Appearance, identity and service',
          icon: Icons.settings_outlined,
          action: () => _go(ChoshiDesktopSection.settings),
        ),
        _ChoshiCommand(
          label: widget.link.adbRunning ? 'Stop the link' : 'Start the link',
          detail: 'Attach or detach the tablet',
          icon: widget.link.adbRunning ? Icons.stop : Icons.play_arrow,
          action:
              widget.link.adbRunning ? widget.onStopLink : widget.onStartLink,
        ),
        _ChoshiCommand(
          label: 'Find my tablet',
          detail: 'Scan the USB cable again',
          icon: Icons.usb,
          action: widget.onFindTablet,
        ),
        _ChoshiCommand(
          label: 'Install virtual display',
          detail: 'Add a private Windows screen',
          icon: Icons.add,
          action: widget.onInstallDisplay,
        ),
        _ChoshiCommand(
          label: 'Cycle theme',
          detail: 'Black, Gray, Light and Sepia',
          icon: Icons.contrast,
          action: _cycleTheme,
        ),
        _ChoshiCommand(
          label: 'Copy this PC ID',
          detail: 'Put the identity on the clipboard',
          icon: Icons.content_copy,
          action: () => unawaited(_copyId()),
        ),
        if (isWindows)
          _ChoshiCommand(
            label: 'Open Windows display settings',
            detail: 'Extend, duplicate and rotate screens',
            icon: Icons.open_in_new,
            action: _openWindowsDisplaySettings,
          ),
        _ChoshiCommand(
          label: 'Open all settings',
          detail: 'The full settings window',
          icon: Icons.tune,
          action: widget.onOpenSettings,
        ),
      ];

  void _runCommand(_ChoshiCommand command) {
    _closePalette();
    scheduleMicrotask(command.action);
  }
}

class _ChoshiCommand {
  const _ChoshiCommand({
    required this.label,
    required this.detail,
    required this.icon,
    required this.action,
  });

  final String label;
  final String detail;
  final IconData icon;
  final VoidCallback action;
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.section,
    required this.link,
    required this.onSearch,
    required this.onSettings,
    required this.onRefresh,
  });

  final ChoshiDesktopSection section;
  final ChoshiLinkSnapshot link;
  final VoidCallback onSearch;
  final VoidCallback onSettings;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 22),
      decoration: BoxDecoration(
        color: palette.bg,
        border: Border(bottom: BorderSide(color: palette.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  section.label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  section.caption,
                  style: TextStyle(
                    fontSize: 11,
                    color: palette.textMuted,
                  ),
                ),
              ],
            ),
          ),
          _StatusPill(
            label: link.adbRunning
                ? 'Linked'
                : link.usbConnected
                    ? 'Tablet found'
                    : 'Standby',
            active: link.adbRunning || link.usbConnected,
          ),
          const SizedBox(width: 10),
          _SearchHint(onTap: onSearch, compact: true),
          const SizedBox(width: 6),
          ChoshiIconButton(
            icon: Icons.refresh,
            tooltip: 'Refresh',
            onPressed: onRefresh,
          ),
          ChoshiIconButton(
            icon: Icons.settings_outlined,
            tooltip: 'All settings',
            onPressed: onSettings,
          ),
        ],
      ),
    );
  }
}

class _PageIntro extends StatelessWidget {
  const _PageIntro({
    required this.title,
    required this.body,
    this.trailing,
  });

  final String title;
  final String body;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final text = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                fontFamily: ChoshiFonts.ui,
                fontSize: 26,
                height: 1.2,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.6,
                color: palette.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Text(
                body,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.6,
                  color: palette.textSecondary,
                ),
              ),
            ),
          ],
        );
        if (trailing == null) return text;
        if (constraints.maxWidth < 680) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [text, const SizedBox(height: 12), trailing!],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: text),
            const SizedBox(width: 20),
            trailing!,
          ],
        );
      },
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border.all(color: palette.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: child,
    );
  }
}

class _PanelHeader extends StatelessWidget {
  const _PanelHeader({
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: palette.textPrimary,
                ),
              ),
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  style: TextStyle(
                    fontSize: 11,
                    color: palette.textMuted,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) trailing!,
      ],
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label, required this.active});

  final String label;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: active ? palette.surfaceInteractive : Colors.transparent,
        border: Border.all(color: palette.border),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ChoshiDot(
            active: active,
            size: 5,
            color: active ? palette.textPrimary : null,
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
              color: active ? palette.textPrimary : palette.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _SearchHint extends StatelessWidget {
  const _SearchHint({required this.onTap, this.compact = false});

  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return _HoverSurface(
      onTap: onTap,
      radius: 8,
      child: Container(
        width: compact ? 150 : double.infinity,
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 10 : 11,
          vertical: compact ? 7 : 8,
        ),
        decoration: BoxDecoration(
          border: Border.all(color: palette.border),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(Icons.search, size: 14, color: palette.textMuted),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                compact ? 'Search' : 'Search or jump to',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  color: palette.textMuted,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              'Ctrl K',
              style: TextStyle(
                fontFamily: ChoshiFonts.mono,
                fontSize: 9.5,
                color: palette.textFaint,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RailButton extends StatelessWidget {
  const _RailButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return Tooltip(
      message: label,
      waitDuration: const Duration(milliseconds: 450),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            width: 44,
            height: 44,
            margin: const EdgeInsets.symmetric(vertical: 3),
            decoration: BoxDecoration(
              color: selected ? palette.textPrimary : Colors.transparent,
              border: Border.all(
                color: selected ? palette.textPrimary : palette.border,
              ),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(
              icon,
              size: 18,
              color: selected ? palette.onAccent : palette.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _SidebarDevice extends StatelessWidget {
  const _SidebarDevice({
    required this.icon,
    required this.title,
    required this.detail,
    required this.active,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String detail;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return _HoverSurface(
      onTap: onTap,
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
        decoration: BoxDecoration(
          color: active ? palette.surfaceInteractive : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 16,
              color: active ? palette.textSecondary : palette.textMuted,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: active ? palette.textPrimary : palette.textMuted,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: palette.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            ChoshiDot(
              active: active,
              size: 5,
              color: active ? palette.textSecondary : null,
            ),
          ],
        ),
      ),
    );
  }
}

class _SidebarAction extends StatelessWidget {
  const _SidebarAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return _HoverSurface(
      onTap: onTap,
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
        child: Row(
          children: [
            Icon(icon, size: 15, color: palette.textMuted),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  color: palette.textSecondary,
                ),
              ),
            ),
            Icon(Icons.chevron_right, size: 14, color: palette.textFaint),
          ],
        ),
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.label,
    required this.value,
    required this.detail,
    required this.active,
    required this.icon,
  });

  final String label;
  final String value;
  final String detail;
  final bool active;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border.all(color: palette.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: palette.textMuted),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.2,
                  color: palette.textMuted,
                ),
              ),
              const Spacer(),
              ChoshiDot(
                active: active,
                size: 5,
                color: active ? palette.textSecondary : null,
              ),
            ],
          ),
          const SizedBox(height: 9),
          Text(
            value,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            detail,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10.5,
              height: 1.35,
              color: palette.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _SetupStep extends StatelessWidget {
  const _SetupStep({
    required this.index,
    required this.title,
    required this.status,
    required this.detail,
    required this.active,
    this.action,
  });

  final int index;
  final String title;
  final String status;
  final String detail;
  final bool active;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? palette.textPrimary : Colors.transparent,
            border: Border.all(
              color: active ? palette.textPrimary : palette.border,
            ),
            shape: BoxShape.circle,
          ),
          child: active
              ? Icon(Icons.check, size: 14, color: palette.onAccent)
              : Text(
                  '$index',
                  style: TextStyle(
                    fontFamily: ChoshiFonts.mono,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: palette.textMuted,
                  ),
                ),
        ),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    status,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: active ? palette.textSecondary : palette.textMuted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                detail,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.45,
                  color: palette.textMuted,
                ),
              ),
              if (action != null) ...[
                const SizedBox(height: 9),
                action!,
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ActionButton extends StatefulWidget {
  const _ActionButton({
    Key? key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.filled = false,
    this.compact = false,
    this.expand = false,
  }) : super(key: key);

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool filled;
  final bool compact;
  final bool expand;

  @override
  State<_ActionButton> createState() => _ActionButtonState();
}

class _ActionButtonState extends State<_ActionButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    final enabled = widget.onPressed != null;
    final foreground = !enabled
        ? palette.textFaint
        : widget.filled
            ? palette.onAccent
            : palette.textPrimary;
    final background = !enabled
        ? palette.surfaceInteractive
        : widget.filled
            ? (_hover ? palette.textSecondary : palette.textPrimary)
            : (_hover ? palette.surfaceInteractive : Colors.transparent);
    final border = widget.filled ? Colors.transparent : palette.border;
    final button = MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? widget.onPressed : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          padding: EdgeInsets.symmetric(
            horizontal: widget.compact ? 10 : 13,
            vertical: widget.compact ? 6 : 8,
          ),
          decoration: BoxDecoration(
            color: background,
            border: Border.all(color: border),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: widget.expand
                ? MainAxisAlignment.center
                : MainAxisAlignment.start,
            children: [
              if (widget.icon != null) ...[
                Icon(widget.icon,
                    size: widget.compact ? 12 : 14, color: foreground),
                const SizedBox(width: 7),
              ],
              Flexible(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: widget.compact ? 11 : 11.5,
                    fontWeight: FontWeight.w500,
                    color: foreground,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!widget.expand) return button;
    return SizedBox(width: double.infinity, child: button);
  }
}

class _ChoiceChip extends StatelessWidget {
  const _ChoiceChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return _HoverSurface(
      onTap: onTap,
      radius: 999,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? palette.textPrimary : Colors.transparent,
          border: Border.all(
            color: selected ? palette.textPrimary : palette.border,
          ),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w500,
            color: selected ? palette.onAccent : palette.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _SizeChoice extends StatelessWidget {
  const _SizeChoice({
    required this.label,
    required this.detail,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final String detail;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return _HoverSurface(
      onTap: enabled ? onTap : null,
      radius: 8,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? palette.surfaceInteractive : Colors.transparent,
          border: Border.all(
            color: selected ? palette.textPrimary : palette.border,
          ),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: enabled ? palette.textPrimary : palette.textFaint,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    detail,
                    style: TextStyle(
                      fontFamily: ChoshiFonts.mono,
                      fontSize: 9.5,
                      color: palette.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            if (selected)
              Icon(Icons.check, size: 14, color: palette.textPrimary),
          ],
        ),
      ),
    );
  }
}

class _NumberField extends StatelessWidget {
  const _NumberField({
    required this.controller,
    required this.label,
    required this.enabled,
  });

  final TextEditingController controller;
  final String label;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return TextField(
      controller: controller,
      enabled: enabled,
      keyboardType: TextInputType.number,
      style: TextStyle(
        fontFamily: ChoshiFonts.mono,
        fontSize: 12,
        color: palette.textPrimary,
      ),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(
          fontSize: 10.5,
          color: palette.textMuted,
        ),
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: palette.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: palette.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: palette.textSecondary),
        ),
      ),
    );
  }
}

class _MetricRow extends StatelessWidget {
  const _MetricRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(fontSize: 11.5, color: palette.textMuted),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: palette.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.title,
    required this.detail,
  });

  final IconData icon;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 15, color: palette.textMuted),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: palette.textSecondary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                detail,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.45,
                  color: palette.textMuted,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _FeatureTick extends StatelessWidget {
  const _FeatureTick(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.check, size: 12, color: palette.textMuted),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(fontSize: 10.5, color: palette.textMuted),
        ),
      ],
    );
  }
}

class _TextLink extends StatelessWidget {
  const _TextLink({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
            color: palette.textSecondary,
            decoration: TextDecoration.underline,
            decorationColor: palette.textFaint,
          ),
        ),
      ),
    );
  }
}

class _PenSlider extends StatelessWidget {
  const _PenSlider({
    required this.label,
    required this.value,
    required this.display,
    required this.enabled,
    required this.onChanged,
  });

  final String label;
  final double value;
  final String display;
  final bool enabled;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          SizedBox(
            width: 70,
            child: Text(
              label,
              style: TextStyle(fontSize: 11, color: palette.textMuted),
            ),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 2,
                activeTrackColor: palette.textPrimary,
                inactiveTrackColor: palette.border,
                thumbColor: palette.textPrimary,
                overlayColor: Colors.transparent,
                thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 5, disabledThumbRadius: 4),
                overlayShape: SliderComponentShape.noOverlay,
              ),
              child: Slider(
                value: value.clamp(0.0, 1.0),
                onChanged: enabled ? onChanged : null,
              ),
            ),
          ),
          SizedBox(
            width: 82,
            child: Text(
              display,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontFamily: ChoshiFonts.mono,
                fontSize: 10,
                color: palette.textMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ThemeChoice extends StatelessWidget {
  const _ThemeChoice({
    required this.mode,
    required this.selected,
    required this.onTap,
  });

  final ChoshiThemeMode mode;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.forMode(mode);
    return _HoverSurface(
      onTap: onTap,
      radius: 8,
      child: Container(
        width: 142,
        padding: const EdgeInsets.all(9),
        decoration: BoxDecoration(
          color: palette.bg,
          border: Border.all(
            color: selected
                ? ChoshiPalette.of(context).textPrimary
                : palette.border,
            width: selected ? 1.5 : 1,
          ),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    color: palette.textPrimary,
                    shape: BoxShape.circle,
                  ),
                ),
                const Spacer(),
                if (selected)
                  Icon(
                    Icons.check,
                    size: 13,
                    color: ChoshiPalette.of(context).textPrimary,
                  ),
              ],
            ),
            const SizedBox(height: 9),
            Text(
              mode.label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: palette.textPrimary,
              ),
            ),
            const SizedBox(height: 3),
            Container(
              height: 3,
              decoration: BoxDecoration(
                color: palette.border,
                borderRadius: BorderRadius.circular(9),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HoverSurface extends StatefulWidget {
  const _HoverSurface({
    required this.child,
    this.onTap,
    this.radius = 8,
    this.margin,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double radius;
  final EdgeInsetsGeometry? margin;

  @override
  State<_HoverSurface> createState() => _HoverSurfaceState();
}

class _HoverSurfaceState extends State<_HoverSurface> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return MouseRegion(
      cursor: widget.onTap == null
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          margin: widget.margin,
          decoration: BoxDecoration(
            color: _hover ? palette.surfaceInteractive : Colors.transparent,
            borderRadius: BorderRadius.circular(widget.radius),
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

class _CommandRow extends StatelessWidget {
  const _CommandRow({required this.command, required this.onTap});

  final _ChoshiCommand command;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return _HoverSurface(
      onTap: onTap,
      margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        child: Row(
          children: [
            Icon(command.icon, size: 16, color: palette.textMuted),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    command.label,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: palette.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    command.detail,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: palette.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.keyboard_return, size: 13, color: palette.textFaint),
          ],
        ),
      ),
    );
  }
}

class _DotGridPainter extends CustomPainter {
  const _DotGridPainter({required this.color, this.spacing = 20});

  final Color color;
  final double spacing;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    for (var x = spacing / 2; x < size.width; x += spacing) {
      for (var y = spacing / 2; y < size.height; y += spacing) {
        canvas.drawCircle(Offset(x, y), 0.7, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DotGridPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.spacing != spacing;
}
