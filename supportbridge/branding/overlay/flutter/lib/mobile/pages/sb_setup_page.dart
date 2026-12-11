// SupportBridge: one-screen phone setup.
//
// Copied into the RustDesk tree by client/rebrand.py. Android cannot grant
// these permissions at install time, so this page puts every one of them on a
// single screen with one button each, a green tick when it is done, and the
// "Restricted setting" fix for phones that block Input control.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../common.dart';
import '../../consts.dart';
import '../../models/platform_model.dart';
import '../../models/server_model.dart';
import '../widgets/android_file_transfer_setup.dart';
import 'server_page.dart';

const kSbSetupDoneOption = 'sb-setup-done';
const _kFolderSetupOption = 'android-file-transfer-folder-setup';
const _kNavy = Color(0xFF14213D);

bool get _sbSetupApplies => isAndroid && !bind.isOutgoingOnly();

/// Opens the setup page once, the first time the app starts after install.
void sbMaybeShowSetup(BuildContext context) {
  if (!_sbSetupApplies) return;
  if (bind.getLocalFlutterOption(k: kSbSetupDoneOption) == 'Y') return;
  sbOpenSetup(context);
}

Future<void> sbOpenSetup(BuildContext context) {
  return Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => const SbSetupPage(), fullscreenDialog: true));
}

/// Entry card on the "Share screen" tab, so the page can be reopened.
class SbSetupCard extends StatelessWidget {
  const SbSetupCard({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    if (!_sbSetupApplies) return const SizedBox.shrink();
    return PaddingCard(
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.fact_check_outlined, size: 30),
        title: const Text('Phone setup',
            style: TextStyle(fontWeight: FontWeight.w600)),
        subtitle: const Text('Turn on everything your technician needs'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => sbOpenSetup(context),
      ),
    );
  }
}

class SbSetupPage extends StatefulWidget {
  const SbSetupPage({Key? key}) : super(key: key);

  @override
  State<SbSetupPage> createState() => _SbSetupPageState();
}

class _SbSetupPageState extends State<SbSetupPage> with WidgetsBindingObserver {
  bool _notify = false;
  bool _overlay = false;
  bool _battery = false;
  bool _mic = false;
  bool _files = false;
  bool _showRestrictedHelp = false;

  bool get _micSupported => androidVersion >= 30;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    gFFI.serverModel.checkAndroidPermission();
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Coming back from Android's settings pages: re-check everything.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refresh();
    }
  }

  Future<void> _refresh() async {
    gFFI.invokeMethod("check_service");
    final notify = androidVersion < 33 ||
        await AndroidPermissionManager.check(kAndroid13Notification);
    final overlay = await AndroidPermissionManager.check(kSystemAlertWindow);
    final battery = await AndroidPermissionManager.check(
        kRequestIgnoreBatteryOptimizations);
    final mic =
        _micSupported && await AndroidPermissionManager.check(kRecordAudio);
    if (!mounted) return;
    setState(() {
      _notify = notify;
      _overlay = overlay;
      _battery = battery;
      _mic = mic;
      _files =
          _files || bind.getLocalFlutterOption(k: _kFolderSetupOption) == 'Y';
    });
  }

  Future<void> _request(String permission) async {
    await AndroidPermissionManager.request(permission);
    await _refresh();
  }

  Future<void> _setUpFiles() async {
    final ok = await showAndroidFileTransferSetup(gFFI);
    if (ok && mounted) {
      setState(() => _files = true);
    }
    await _refresh();
  }

  Future<void> _turnOnMic(ServerModel serverModel) async {
    if (!serverModel.audioOk) {
      await serverModel.toggleAudio();
    }
    await _refresh();
  }

  void _openInputSettings() {
    AndroidPermissionManager.startAction(kActionAccessibilitySettings);
  }

  void _startSharing(ServerModel serverModel) {
    if (gFFI.userModel.userName.value.isEmpty &&
        bind.mainGetLocalOption(key: "show-scam-warning") != "N") {
      showScamWarning(context, serverModel);
    } else {
      serverModel.toggleService();
    }
  }

  Future<void> _finish() async {
    await bind.setLocalFlutterOption(k: kSbSetupDoneOption, v: 'Y');
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: gFFI.serverModel,
      child: Consumer<ServerModel>(
        builder: (context, serverModel, child) {
          final screen = serverModel.mediaOk;
          final input = serverModel.inputOk;
          final micDone = _mic && serverModel.audioOk;
          final steps = <bool>[
            _notify,
            _overlay,
            _battery,
            input,
            _files,
            if (_micSupported) micDone,
            screen,
          ];
          final done = steps.where((s) => s).length;
          return WillPopScope(
            onWillPop: () async {
              await bind.setLocalFlutterOption(k: kSbSetupDoneOption, v: 'Y');
              return true;
            },
            child: Scaffold(
              appBar: AppBar(
                title: const Text('Phone setup'),
                leading: IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: 'Close',
                  onPressed: _finish,
                ),
              ),
              body: ListView(
                padding: const EdgeInsets.only(bottom: 24),
                children: [
                  _header(done, steps.length),
                  _step(
                    icon: Icons.notifications_active_outlined,
                    title: 'Notifications',
                    body: 'Shows a notice while your screen is being shared, '
                        'so you always know when a technician is connected.',
                    done: _notify,
                    action: 'Allow notifications',
                    onTap: () => _request(kAndroid13Notification),
                  ),
                  _step(
                    icon: Icons.picture_in_picture_alt_outlined,
                    title: 'Show on top',
                    body: 'Keeps a small SupportBridge button on screen during '
                        'a session, so you can stop it at any time.',
                    done: _overlay,
                    action: 'Allow display over other apps',
                    onTap: () => _request(kSystemAlertWindow),
                  ),
                  _step(
                    icon: Icons.battery_charging_full_outlined,
                    title: 'Stay connected',
                    body: 'Stops Android from closing SupportBridge in the '
                        'background in the middle of a session.',
                    done: _battery,
                    action: 'Allow background use',
                    onTap: () => _request(kRequestIgnoreBatteryOptimizations),
                  ),
                  _step(
                    icon: Icons.touch_app_outlined,
                    title: 'Input control',
                    body: 'SupportBridge uses Android\'s Accessibility service '
                        'only so that a technician you have connected with can '
                        'tap, swipe and type on this phone for you. It does not '
                        'read your messages or collect any data, and it works '
                        'only while you are sharing your screen. You can turn it '
                        'off at any time.\n\n'
                        'On the next screen tap "Installed apps" (or '
                        '"Downloaded apps") → SupportBridge Input → turn it on.',
                    done: input,
                    action: 'Agree and open settings',
                    onTap: _openInputSettings,
                    extra: input ? null : _restrictedHelp(),
                  ),
                  _step(
                    icon: Icons.folder_shared_outlined,
                    title: 'Files',
                    body: 'Choose the folder your technician can send files to '
                        'and copy files from. Nothing outside it is shared.',
                    done: _files,
                    action: 'Choose folder',
                    onTap: _setUpFiles,
                  ),
                  if (_micSupported)
                    _step(
                      icon: Icons.mic_none_outlined,
                      title: 'Sound',
                      body: 'Lets your technician hear the phone\'s sound '
                          'during a session.',
                      done: micDone,
                      action: 'Allow sound',
                      onTap: () => _turnOnMic(serverModel),
                      optional: true,
                    ),
                  _step(
                    icon: Icons.mobile_screen_share_outlined,
                    title: 'Screen sharing',
                    body: 'Do this when your technician is ready. Android will '
                        'ask you to tap "Start now". It asks again every time '
                        'sharing starts. That is normal and keeps you in '
                        'control.',
                    done: screen,
                    action: 'Start sharing',
                    onTap: () => _startSharing(serverModel),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        onPressed: _finish,
                        child: Text(
                            done == steps.length ? 'All done' : 'Finish later'),
                      ),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 10, 16, 0),
                    child: Text(
                      'You can open this page again from the "Share screen" tab.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: MyTheme.darkGray),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _header(int done, int total) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Let\'s get your phone ready',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          const Text(
            'Tap each button, allow it on the next screen, then come back. '
            'A green tick shows it is done.',
            style: TextStyle(fontSize: 14, height: 1.35),
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: total == 0 ? 0 : done / total,
              minHeight: 8,
              backgroundColor: Colors.grey.withOpacity(0.25),
              valueColor: const AlwaysStoppedAnimation<Color>(Colors.green),
            ),
          ),
          const SizedBox(height: 6),
          Text('$done of $total done',
              style: const TextStyle(fontSize: 13, color: MyTheme.darkGray)),
        ],
      ),
    );
  }

  Widget _step({
    required IconData icon,
    required String title,
    required String body,
    required bool done,
    required String action,
    required VoidCallback onTap,
    bool optional = false,
    Widget? extra,
  }) {
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 17,
                  backgroundColor: done ? Colors.green : _kNavy,
                  child: Icon(done ? Icons.check : icon,
                      color: Colors.white, size: 19),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(title,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w600)),
                ),
                if (optional && !done)
                  const Text('Optional',
                      style: TextStyle(fontSize: 12, color: MyTheme.darkGray)),
              ],
            ),
            const SizedBox(height: 8),
            Text(body, style: const TextStyle(fontSize: 13.5, height: 1.35)),
            const SizedBox(height: 10),
            if (done)
              Row(
                children: const [
                  Icon(Icons.check_circle, color: Colors.green, size: 18),
                  SizedBox(width: 6),
                  Text('Done',
                      style: TextStyle(
                          color: Colors.green, fontWeight: FontWeight.w600)),
                ],
              )
            else
              SizedBox(
                width: double.infinity,
                height: 44,
                child: ElevatedButton(onPressed: onTap, child: Text(action)),
              ),
            if (extra != null) extra,
          ],
        ),
      ),
    );
  }

  Widget _restrictedHelp() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 4),
        TextButton.icon(
          onPressed: () =>
              setState(() => _showRestrictedHelp = !_showRestrictedHelp),
          icon: Icon(
              _showRestrictedHelp ? Icons.expand_less : Icons.help_outline),
          label: const Text('Phone says "Restricted setting"?'),
        ),
        if (_showRestrictedHelp) ...[
          const Text(
            'Android blocks this switch for apps installed from a website '
            'until you allow it once:\n'
            '1. Tap "Open App info" below.\n'
            '2. Tap ⋮ (top right) → "Allow restricted settings", then enter '
            'your PIN.\n'
            '3. Come back here and tap "Agree and open settings" again.\n\n'
            'Samsung: if there is no ⋮ menu, first turn off Settings → '
            'Security and privacy → Auto Blocker.',
            style: TextStyle(fontSize: 13, height: 1.4),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => AndroidPermissionManager.startAction(
                kActionApplicationDetailsSettings),
            icon: const Icon(Icons.settings_outlined),
            label: const Text('Open App info'),
          ),
        ],
      ],
    );
  }
}
