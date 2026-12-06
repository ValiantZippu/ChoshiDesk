import 'dart:async';
import 'dart:convert';

import 'package:auto_size_text_field/auto_size_text_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/choshi_links.dart';
import 'package:flutter_hbb/common/choshi_theme.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/common/widgets/choshi_suite.dart';
import 'package:flutter_hbb/mobile/widgets/choshi_device_sheet.dart';
import 'package:flutter_hbb/common/widgets/connection_page_title.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_hbb/models/peer_model.dart';

import '../../common.dart';
import '../../common/widgets/peer_tab_page.dart';
import '../../common/widgets/autocomplete.dart';
import '../../consts.dart';
import '../../models/model.dart';
import '../../models/platform_model.dart';
import 'home_page.dart';

/// Connection page for connecting to a remote peer.
class ConnectionPage extends StatefulWidget implements PageShape {
  ConnectionPage({Key? key, required this.appBarActions}) : super(key: key);

  @override
  final icon = const Icon(Icons.connected_tv);

  @override
  final title = translate("Connection");

  @override
  final List<Widget> appBarActions;

  @override
  State<ConnectionPage> createState() => _ConnectionPageState();
}

/// State for the connection page.
class _ConnectionPageState extends State<ConnectionPage> {
  /// Controller for the id input bar.
  final _idController = IDTextEditingController();
  final RxBool _idEmpty = true.obs;

  final FocusNode _idFocusNode = FocusNode();
  final TextEditingController _idEditingController = TextEditingController();

  final AllPeersLoader _allPeersLoader = AllPeersLoader();

  StreamSubscription? _uniLinksSubscription;

  // https://github.com/flutter/flutter/issues/157244
  Iterable<Peer> _autocompleteOpts = [];

  Timer? _choshiStatusTimer;
  String _choshiTabletState = 'checking';
  int _choshiTelemetryFrames = 0;
  int _choshiConnections = 0;

  _ConnectionPageState() {
    if (!isWeb) _uniLinksSubscription = listenUniLinks();
    _idController.addListener(() {
      _idEmpty.value = _idController.text.isEmpty;
    });
    Get.put<IDTextEditingController>(_idController);
  }

  @override
  void initState() {
    super.initState();
    _allPeersLoader.init(setState);
    _idFocusNode.addListener(onFocusChanged);
    if (_idController.text.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final lastRemoteId = await bind.mainGetLastRemoteId();
        if (lastRemoteId != _idController.id) {
          setState(() {
            _idController.id = lastRemoteId;
          });
        }
      });
    }
    Get.put<TextEditingController>(_idEditingController);
    if (isAndroid) {
      _choshiPollTablet();
      _choshiStatusTimer =
          Timer.periodic(const Duration(milliseconds: 1500), (_) {
        _choshiPollTablet();
      });
    }
  }

  void _choshiPollTablet() {
    if (!mounted) return;
    try {
      final data =
          jsonDecode(bind.choshiTabletStatus()) as Map<String, dynamic>;
      final state = data['state'] as String? ?? 'stopped';
      final frames = (data['telemetry_frames'] as num?)?.toInt() ?? 0;
      final connections = (data['connections'] as num?)?.toInt() ?? 0;
      if (state != _choshiTabletState ||
          frames != _choshiTelemetryFrames ||
          connections != _choshiConnections) {
        setState(() {
          _choshiTabletState = state;
          _choshiTelemetryFrames = frames;
          _choshiConnections = connections;
        });
      }
    } catch (e) {
      debugPrint('choshi tablet status: $e');
    }
  }

  void _focusRemoteId() {
    _idFocusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    Provider.of<FfiModel>(context);
    return CustomScrollView(
      slivers: [
        SliverList(
            delegate: SliverChildListDelegate([
          if (isAndroid) _buildChoshiHero(),
          if (!bind.isCustomClient() && !isIOS)
            Obx(() => _buildUpdateUI(stateGlobal.updateUrl.value)),
          _buildRemoteIDTextField(),
          if (isAndroid)
            const Padding(
              padding: EdgeInsets.fromLTRB(4, 16, 4, 8),
              child: ChoshiSectionLabel('REMOTE DESKTOPS'),
            ),
        ])),
        SliverFillRemaining(
          hasScrollBody: true,
          child: PeerTabPage(),
        )
      ],
    ).marginOnly(top: 2, left: 10, right: 10);
  }

  Widget _buildChoshiHero() {
    final palette = ChoshiPalette.of(context);
    final connected = _choshiTabletState == 'connected';
    final linking = _choshiTabletState == 'connecting';
    final status = _ChoshiHeroCard(
      kicker: connected
          ? 'SECOND SCREEN · LIVE'
          : (linking ? 'SECOND SCREEN · LINKING' : 'SECOND SCREEN'),
      title: connected ? 'Connected to your PC' : 'Ready to connect',
      detail: connected
          ? 'Pen, touch and keyboard are going to the PC right now.'
          : 'Plug in a USB-C cable and open ChoshiDesk on the PC.',
      active: connected,
      icon: Icons.desktop_windows_outlined,
      action: ChoshiPillButton(
        label: 'Controls',
        icon: Icons.tune,
        compact: true,
        onPressed: () => showChoshiDeviceSheet(context),
      ),
    );
    final usb = _ChoshiHeroCard(
      kicker: 'USB CABLE',
      title: 'Second screen',
      detail: connected
          ? 'Keep the cable in place while you work.'
          : '1. Plug in a USB-C cable  2. Turn on USB debugging  '
              '3. Open ChoshiDesk on the PC',
      active: connected,
      icon: Icons.usb,
      action: ChoshiPillButton(
        label: 'Check again',
        icon: Icons.refresh,
        compact: true,
        onPressed: _choshiPollTablet,
      ),
    );
    final wifi = _ChoshiHeroCard(
      kicker: 'WI-FI',
      title: 'Remote desktop',
      detail: 'Enter this tablet ID on another ChoshiDesk client.',
      active: false,
      icon: Icons.wifi,
      action: ChoshiPillButton(
        label: 'My ID',
        icon: Icons.keyboard,
        compact: true,
        onPressed: _focusRemoteId,
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 8, 2, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const ChoshiSectionLabel('SECOND SCREEN'),
          const SizedBox(height: 5),
          ChoshiMonoText(
            'One cable · pen pressure · touch',
            size: 9.5,
            color: palette.textMuted,
          ),
          const SizedBox(height: 10),
          status,
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 430) {
                return Column(
                  children: [
                    usb,
                    const SizedBox(height: 8),
                    wifi,
                  ],
                );
              }
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: usb),
                    const SizedBox(width: 8),
                    Expanded(child: wifi),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  /// Callback for the connect button.
  /// Connects to the selected peer.
  void onConnect() {
    var id = _idController.id;
    connect(context, id);
  }

  void onFocusChanged() {
    _idEmpty.value = _idEditingController.text.isEmpty;
    if (_idFocusNode.hasFocus) {
      if (_allPeersLoader.needLoad) {
        _allPeersLoader.getAllPeers();
      }

      final textLength = _idEditingController.value.text.length;
      // Select all to facilitate removing text, just following the behavior of address input of chrome.
      _idEditingController.selection =
          TextSelection(baseOffset: 0, extentOffset: textLength);
    }
  }

  /// UI for software update.
  /// If _updateUrl] is not empty, shows a button to update the software.
  Widget _buildUpdateUI(String updateUrl) {
    final palette = ChoshiPalette.of(context);
    if (updateUrl.isEmpty) return const SizedBox(height: 0);
    return ChoshiCard(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      child: Row(
        children: [
          Icon(Icons.system_update_alt, size: 16, color: palette.textPrimary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              translate('Download new version'),
              style: TextStyle(fontSize: 11, color: palette.textSecondary),
            ),
          ),
          ChoshiPillButton(
            label: 'Download',
            compact: true,
            filled: true,
            onPressed: () async {
              await launchUrl(Uri.parse(ChoshiLinks.releases));
            },
          ),
        ],
      ),
    );
  }

  /// UI for the remote ID TextField.
  /// Search for a peer and connect to it if the id exists.
  Widget _buildRemoteIDTextField() {
    final palette = ChoshiPalette.of(context);
    final w = SizedBox(
      height: 84,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
        child: Container(
          decoration: BoxDecoration(
            color: palette.surface,
            border: Border.all(color: palette.border),
            borderRadius: const BorderRadius.all(Radius.circular(13)),
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Container(
                  padding: const EdgeInsets.only(left: 16, right: 16),
                  child: RawAutocomplete<Peer>(
                    optionsBuilder: (TextEditingValue textEditingValue) {
                      if (textEditingValue.text == '') {
                        _autocompleteOpts = const Iterable<Peer>.empty();
                      } else if (_allPeersLoader.peers.isEmpty &&
                          !_allPeersLoader.isPeersLoaded) {
                        Peer emptyPeer = Peer(
                          id: '',
                          username: '',
                          hostname: '',
                          alias: '',
                          platform: '',
                          tags: [],
                          hash: '',
                          password: '',
                          forceAlwaysRelay: false,
                          rdpPort: '',
                          rdpUsername: '',
                          loginName: '',
                          device_group_name: '',
                          note: '',
                        );
                        _autocompleteOpts = [emptyPeer];
                      } else {
                        String textWithoutSpaces =
                            textEditingValue.text.replaceAll(" ", "");
                        if (int.tryParse(textWithoutSpaces) != null) {
                          textEditingValue = TextEditingValue(
                            text: textWithoutSpaces,
                            selection: textEditingValue.selection,
                          );
                        }
                        String textToFind = textEditingValue.text.toLowerCase();

                        _autocompleteOpts = _allPeersLoader.peers
                            .where((peer) =>
                                peer.id.toLowerCase().contains(textToFind) ||
                                peer.username
                                    .toLowerCase()
                                    .contains(textToFind) ||
                                peer.hostname
                                    .toLowerCase()
                                    .contains(textToFind) ||
                                peer.alias.toLowerCase().contains(textToFind))
                            .toList();
                        _allPeersLoader.queryOnlines(_autocompleteOpts);
                      }
                      return _autocompleteOpts;
                    },
                    focusNode: _idFocusNode,
                    textEditingController: _idEditingController,
                    fieldViewBuilder: (BuildContext context,
                        TextEditingController fieldTextEditingController,
                        FocusNode fieldFocusNode,
                        VoidCallback onFieldSubmitted) {
                      updateTextAndPreserveSelection(
                          fieldTextEditingController, _idController.text);
                      return AutoSizeTextField(
                        controller: fieldTextEditingController,
                        focusNode: fieldFocusNode,
                        minFontSize: 18,
                        autocorrect: false,
                        enableSuggestions: false,
                        keyboardType: TextInputType.visiblePassword,
                        // keyboardType: TextInputType.number,
                        onChanged: (String text) {
                          _idController.id = text;
                        },
                        style: TextStyle(
                          fontFamily: 'Consolas',
                          fontWeight: FontWeight.w600,
                          fontSize: 26,
                          letterSpacing: 1.4,
                          color: palette.textPrimary,
                        ),
                        decoration: InputDecoration(
                          labelText: translate('Remote ID'),
                          border: InputBorder.none,
                          helperStyle: TextStyle(
                            fontSize: 13,
                            color: palette.textMuted,
                          ),
                          labelStyle: TextStyle(
                            fontSize: 12,
                            letterSpacing: 1.2,
                            color: palette.textMuted,
                          ),
                        ),
                        inputFormatters: [IDTextInputFormatter()],
                        onSubmitted: (_) {
                          onConnect();
                        },
                      );
                    },
                    onSelected: (option) {
                      setState(() {
                        _idController.id = option.id;
                        FocusScope.of(context).unfocus();
                      });
                    },
                    optionsViewBuilder: (BuildContext context,
                        AutocompleteOnSelected<Peer> onSelected,
                        Iterable<Peer> options) {
                      options = _autocompleteOpts;
                      double maxHeight = options.length * 50;
                      if (options.length == 1) {
                        maxHeight = 52;
                      } else if (options.length == 3) {
                        maxHeight = 146;
                      } else if (options.length == 4) {
                        maxHeight = 193;
                      }
                      maxHeight = maxHeight.clamp(0, 200);
                      return Align(
                        alignment: Alignment.topLeft,
                        child: Container(
                          constraints: BoxConstraints(
                            maxHeight: maxHeight,
                            maxWidth: 320,
                          ),
                          decoration: BoxDecoration(
                            color: ChoshiPalette.of(context).surface,
                            border: Border.all(
                                color: ChoshiPalette.of(context).border),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: _allPeersLoader.peers.isEmpty &&
                                  !_allPeersLoader.isPeersLoaded
                              ? SizedBox(
                                  height: 80,
                                  child: Center(
                                    child: SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: ChoshiPalette.of(context).accent,
                                      ),
                                    ),
                                  ),
                                )
                              : ListView(
                                  padding: const EdgeInsets.only(top: 5),
                                  children: options
                                      .map((peer) => AutocompletePeerTile(
                                          onSelect: () => onSelected(peer),
                                          peer: peer))
                                      .toList(),
                                ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              Obx(() => Offstage(
                    offstage: _idEmpty.value,
                    child: ChoshiIconButton(
                      icon: Icons.clear,
                      tooltip: translate('Clear'),
                      size: 16,
                      onPressed: () {
                        setState(() {
                          _idController.clear();
                        });
                      },
                    ),
                  )),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoshiPillButton(
                  label: 'CONNECT',
                  icon: Icons.arrow_forward,
                  filled: true,
                  compact: true,
                  onPressed: onConnect,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final child = Column(children: [
      if (isWebDesktop)
        getConnectionPageTitle(context, true)
            .marginOnly(bottom: 10, top: 15, left: 12),
      w
    ]);
    return Align(
        alignment: Alignment.topCenter,
        child: Container(constraints: kMobilePageConstraints, child: child));
  }

  @override
  void dispose() {
    _choshiStatusTimer?.cancel();
    _uniLinksSubscription?.cancel();
    _idController.dispose();
    _idFocusNode.removeListener(onFocusChanged);
    _allPeersLoader.clear();
    _idFocusNode.dispose();
    _idEditingController.dispose();
    if (Get.isRegistered<IDTextEditingController>()) {
      Get.delete<IDTextEditingController>();
    }
    if (Get.isRegistered<TextEditingController>()) {
      Get.delete<TextEditingController>();
    }
    super.dispose();
  }
}

class _ChoshiHeroCard extends StatelessWidget {
  const _ChoshiHeroCard({
    required this.kicker,
    required this.title,
    required this.detail,
    required this.active,
    required this.icon,
    required this.action,
  });

  final String kicker;
  final String title;
  final String detail;
  final bool active;
  final IconData icon;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final palette = ChoshiPalette.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(13, 11, 13, 11),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border.all(color: palette.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.start,
        children: [
          Row(
            children: [
              ChoshiDot(active: active, size: 6),
              const SizedBox(width: 6),
              Expanded(
                child: ChoshiMonoText(kicker,
                    size: 8, letterSpacing: 1.1, maxLines: 1),
              ),
              Icon(icon,
                  size: 14,
                  color: active ? palette.textPrimary : palette.textMuted),
            ],
          ),
          const SizedBox(height: 9),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: ChoshiFonts.ui,
              fontFamilyFallback: ChoshiFonts.fallback,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.1,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            detail,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10,
              height: 1.35,
              color: palette.textSecondary,
            ),
          ),
          const SizedBox(height: 9),
          action,
        ],
      ),
    );
  }
}
