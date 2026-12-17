import 'package:material_ui/material_ui.dart';

import '../../core/api_client.dart' show kSupportPhone;

import 'package:shodasha_ui/shodasha_ui.dart';

import '../../core/vendor_locale.dart';

class MoreHubScreen extends StatefulWidget {
  const MoreHubScreen({
    super.key,
    required this.onOpenSync,
    required this.onOpenDuty,
    required this.onOpenProfile,
    required this.onOpenSupport,
    required this.onWhatsApp,
    required this.onLogout,
    this.pendingSyncCount = 0,
    this.onDuty = false,
  });

  final VoidCallback onOpenSync;
  final VoidCallback onOpenDuty;
  final VoidCallback onOpenProfile;
  final VoidCallback onOpenSupport;
  final VoidCallback onWhatsApp;
  final VoidCallback onLogout;
  final int pendingSyncCount;
  final bool onDuty;

  @override
  State<MoreHubScreen> createState() => _MoreHubScreenState();
}

class _MoreHubScreenState extends State<MoreHubScreen> {
  final ScrollController _scrollCtrl = ScrollController();

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ShodashaTheme.bg,
      body: Stack(
        children: [
          const EmeraldGlassBackdrop(height: 240),
          SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                VendorPageHeader(title: vtr('अधिक सेवाएं', 'More Tools')),
                Expanded(
                  child: PrimaryScrollController(
                    controller: _scrollCtrl,
                    child: Scrollbar(
                      controller: _scrollCtrl,
                      child: ListView(
                        controller: _scrollCtrl,
                        padding: EdgeInsets.fromLTRB(
                          24,
                          4,
                          24,
                          BottomPadding.of(context, minimum: 116),
                        ),
                        children: [
                          LiquidGlassCard(
                            tinted: widget.onDuty,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 6,
                            ),
                            child: ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: LiquidGlassIcon(
                                icon: widget.onDuty
                                    ? Icons.check_circle_outline_rounded
                                    : Icons.pause_circle_outline_rounded,
                                size: 42,
                                iconSize: 22,
                                color: widget.onDuty
                                    ? ShodashaTheme.blueDark
                                    : ShodashaTheme.warning,
                              ),
                              title: Text(
                                widget.onDuty
                                    ? vtr('ड्यूटी चालू है', 'Duty: Active')
                                    : vtr('ड्यूटी बंद है', 'Duty: Off'),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: ShodashaTheme.ink,
                                ),
                              ),
                              subtitle: Text(
                                widget.onDuty
                                    ? 'Deliveries enabled · Tap for duty & SOS'
                                    : 'Turn on duty to receive delivery stops',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: ShodashaTheme.muted,
                                ),
                              ),
                              trailing: const Icon(
                                Icons.chevron_right_rounded,
                                color: ShodashaTheme.muted,
                              ),
                              onTap: widget.onOpenDuty,
                            ),
                          ),
                          const SectionHeader(title: 'Tools & operations'),
                          _MenuCard(
                            children: [
                              ListTile(
                                leading: Badge(
                                  isLabelVisible: widget.pendingSyncCount > 0,
                                  backgroundColor: ShodashaTheme.danger,
                                  label: Text('${widget.pendingSyncCount}'),
                                  child: const AppIcon(
                                    AppIcons.sync,
                                    color: InkHues.cyan,
                                  ),
                                ),
                                title: Text(vtr('सिंक स्थिति', 'Sync Log')),
                                subtitle: Text(
                                  widget.pendingSyncCount > 0
                                      ? '${widget.pendingSyncCount} pending sync'
                                      : 'All offline records synced',
                                ),
                                trailing: const Icon(
                                  Icons.chevron_right_rounded,
                                  color: ShodashaTheme.muted,
                                ),
                                onTap: widget.onOpenSync,
                              ),
                            ],
                          ),
                          const SectionHeader(title: 'Account & support'),
                          _MenuCard(
                            children: [
                              ListTile(
                                leading: const AppIcon(
                                  AppIcons.support,
                                  color: InkHues.violet,
                                ),
                                title: Text(
                                  vtr(
                                    'सहायता और शिकायत',
                                    'Support & complaints',
                                  ),
                                ),
                                subtitle: Text(
                                  vtr(
                                    'शिकायत दर्ज करें या मदद मांगें',
                                    'Raise a complaint or ask for help',
                                  ),
                                ),
                                trailing: const Icon(
                                  Icons.chevron_right_rounded,
                                  color: ShodashaTheme.muted,
                                ),
                                onTap: widget.onOpenSupport,
                              ),
                              const Divider(height: 1),
                              ListTile(
                                leading: const AppIcon(
                                  AppIcons.profile,
                                  color: InkHues.blue,
                                ),
                                title: Text(vtr('प्रोफ़ाइल', 'Profile')),
                                subtitle: Text(
                                  vtr(
                                    'दुकान प्रोफ़ाइल, भाषा और सेटिंग्स',
                                    'Shop profile, leaves & language',
                                  ),
                                ),
                                trailing: const Icon(
                                  Icons.chevron_right_rounded,
                                  color: ShodashaTheme.muted,
                                ),
                                onTap: widget.onOpenProfile,
                              ),
                              const Divider(height: 1),
                              ListTile(
                                leading: const AppIcon(
                                  AppIcons.chat,
                                  color: InkHues.green,
                                ),
                                title: Text('WhatsApp Help ($kSupportPhone)'),
                                subtitle: const Text('Direct desk assistance'),
                                trailing: const Icon(
                                  Icons.open_in_new_rounded,
                                  size: 18,
                                  color: ShodashaTheme.muted,
                                ),
                                onTap: widget.onWhatsApp,
                              ),
                              const Divider(height: 1),
                              ListTile(
                                leading: const AppIcon(
                                  AppIcons.logout,
                                  color: InkHues.red,
                                ),
                                title: Text(
                                  vtr('लॉग आउट', 'Log out'),
                                  style: const TextStyle(
                                    color: ShodashaTheme.danger,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                onTap: () async {
                                  final ok = await showConfirmSheet(
                                    context: context,
                                    title: vtr('लॉग आउट करें?', 'Log out?'),
                                    message: vtr(
                                      'क्या आप लॉग आउट करना चाहते हैं?',
                                      'Are you sure you want to log out of Shodasha Partner?',
                                    ),
                                    confirmLabel: 'Log out',
                                    destructive: true,
                                  );
                                  if (ok == true) widget.onLogout();
                                },
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MenuCard extends StatelessWidget {
  const _MenuCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: ShodashaTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
        side: const BorderSide(color: ShodashaTheme.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }
}
