// VendorShell: POS-style 5-tab shell (Today · Money · Customers · Riders ·
// More) with floating crystal-clear LiquidGlassNavBar and off-duty lock.
// Support/complaints live inside More, off the home tab (ADR-292).

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api_client.dart' show kSupportPhone, ApiClient;

import 'package:shodasha_ui/shodasha_ui.dart';

import '../../core/vendor_locale.dart';
import '../auth/auth_controller.dart';
import '../auth/vendor_strings.dart';
import '../customers/customers_controller.dart';
import '../customers/customers_screen.dart';
import '../duty/duty_controller.dart';
import '../duty/duty_screen.dart';
import '../earnings/earnings_controller.dart';
import '../earnings/earnings_screen.dart';
import '../profile/profile_screen.dart';
import '../riders/riders_screen.dart';
import '../route/route_controller.dart';
import '../route/route_screen.dart';
import '../stops/stop_detail_screen.dart';
import '../stops/stops_controller.dart';
import '../support/support_controller.dart';
import '../support/support_screen.dart';
import '../sync/sync_controller.dart';
import '../sync/sync_screen.dart';
import '../tracking/tracking_controller.dart';
import 'more_hub_screen.dart';

class VendorShell extends StatefulWidget {
  const VendorShell({
    super.key,
    required this.auth,
    required this.duty,
    required this.route,
    required this.stops,
    required this.sync,
    required this.earnings,
    required this.support,
    required this.customers,
    required this.meLoader,
    this.profileLoader,
    this.profileSaver,
    this.api,
    this.tracking,
  });

  final AuthController auth;
  final DutyController duty;
  final RouteController route;
  final StopsController stops;
  final SyncController sync;
  final EarningsController earnings;
  final SupportController support;
  final CustomersController customers;
  final Future<Map<String, dynamic>> Function() meLoader;
  final Future<Map<String, dynamic>> Function()? profileLoader;
  final Future<Map<String, dynamic>> Function(Map<String, String> fields)?
  profileSaver;
  final ApiClient? api;
  final VendorTrackingController? tracking;

  @override
  State<VendorShell> createState() => _VendorShellState();
}

class _VendorShellState extends State<VendorShell> with WidgetsBindingObserver {
  int _tab = 0;
  final Set<int> _mounted = {0};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.auth.addListener(_onAuth);
    widget.duty.addListener(_onDuty);
    widget.sync.addListener(_onSync);
    widget.tracking?.onSyncScope = _onRemoteSync;
    widget.duty.load();
    widget.sync.load();
    _syncDiscovery();
  }

  void _onRemoteSync(String scope) {
    if (!mounted || !widget.duty.onDuty) return;
    if (scope == 'orders' || scope == 'route' || scope == 'wallet') {
      widget.route.load(silent: true);
      widget.route.refreshPlaced();
    }
  }

  void _onAuth() {
    if (mounted) setState(() {});
  }

  void _onDuty() {
    if (mounted) setState(() {});
    _syncDiscovery();
  }

  /// Discovery poll and live fleet stream run on-duty only (foreground).
  void _syncDiscovery() {
    if (widget.duty.onDuty) {
      final hasWs = widget.tracking?.enableWebSocket ?? false;
      widget.route.startDiscovery(
        interval: Duration(seconds: hasWs ? 180 : 45),
      );
      widget.tracking?.start();
    } else {
      widget.route.stopDiscovery();
      widget.tracking?.stop();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _onAppResumed();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      widget.route.stopDiscovery();
      widget.tracking?.stop();
    }
  }

  Future<void> _onAppResumed() async {
    if (widget.auth.session?.isExpired == true) {
      await widget.auth.refreshSession();
    }
    if (!mounted || !widget.auth.isAuthenticated) return;
    widget.duty.load();
    widget.route.load(silent: true);
    _syncDiscovery();
  }

  void _onSync() {
    widget.route.pendingSync = widget.sync.queue.length;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (widget.tracking?.onSyncScope == _onRemoteSync) {
      widget.tracking?.onSyncScope = null;
    }
    widget.route.stopDiscovery();
    widget.tracking?.stop();
    widget.auth.removeListener(_onAuth);
    widget.duty.removeListener(_onDuty);
    widget.sync.removeListener(_onSync);
    super.dispose();
  }

  void _selectTab(int i) {
    setState(() {
      _mounted.add(i);
      _tab = i;
    });
  }

  void _openStop(BuildContext context, RouteStop stop) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => StopDetailScreen(
          controller: widget.stops,
          stopId: stop.id,
          stopLabel: 'Stop ${stop.seq}: ${stop.customerName}',
          jarsHeld: stop.jarsHeld,
          outbox: widget.sync,
          tracking: widget.tracking,
          onCompleted: () => widget.route.load(silent: true),
        ),
      ),
    );
  }

  void _push(Widget screen) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
  }

  Future<void> _whatsapp() async {
    final digits = kSupportPhone.replaceAll(RegExp(r'[^0-9]'), '');
    final uri = Uri.parse('https://wa.me/$digits');
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Widget _bodyFor(int index, bool isOffDuty, int pending) {
    if (!_mounted.contains(index)) return const SizedBox.shrink();
    return switch (index) {
      0 =>
        isOffDuty
            ? _OffDutyRouteLock(
                loading: widget.duty.state == DutyState.loading,
                onGoOnDuty: () => widget.duty.setDuty(true),
                onOpenEarnings: () => _selectTab(1),
              )
            : RouteScreen(
                controller: widget.route,
                api: widget.api,
                tracking: widget.tracking,
                onOpenStop: (s) => _openStop(context, s),
                onOpenCustomers: () => _selectTab(2),
                onOpenSync: () => _push(SyncScreen(controller: widget.sync)),
                earnings: widget.earnings,
                customers: widget.customers,
              ),
      1 => EarningsScreen(controller: widget.earnings),
      2 => CustomersScreen(controller: widget.customers),
      3 => RidersScreen(api: widget.api, tracking: widget.tracking),
      4 => MoreHubScreen(
        onOpenSupport: () => _push(SupportScreen(controller: widget.support)),
        onOpenSync: () => _push(SyncScreen(controller: widget.sync)),
        onOpenDuty: () =>
            _push(DutyScreen(controller: widget.duty, api: widget.api)),
        onOpenProfile: () => _push(
          ProfileScreen(
            auth: widget.auth,
            meLoader: widget.meLoader,
            profileLoader: widget.profileLoader,
            profileSaver: widget.profileSaver,
            api: widget.api,
          ),
        ),
        onWhatsApp: _whatsapp,
        onLogout: () async {
          await widget.auth.logout();
        },
        pendingSyncCount: pending,
        onDuty: widget.duty.onDuty,
      ),
      _ => const SizedBox.shrink(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final pending = widget.sync.queue.length;
    final dutyError = widget.duty.state == DutyState.error;
    final isOffDuty =
        !widget.duty.onDuty &&
        widget.duty.state != DutyState.loading &&
        !dutyError;

    return Scaffold(
      extendBody: true,
      body: Column(
        children: [
          if (dutyError)
            _DutyErrorBanner(
              message: widget.duty.error ?? 'Could not verify duty status.',
              onRetry: () => widget.duty.load(),
            )
          else if (isOffDuty)
            _OffDutyBanner(
              loading: widget.duty.updating,
              onGoOnDuty: () => widget.duty.setDuty(true),
            ),
          if (widget.auth.capExpiresSoon)
            SafeArea(
              bottom: false,
              top: !isOffDuty && !dutyError,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xl,
                  vertical: AppSpacing.sm,
                ),
                color: ShodashaTheme.successTintOf(context),
                child: Text(
                  vendorStringsHi['capExpiring']!,
                  style: TextStyle(
                    color: ShodashaTheme.successInkOf(context),
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ),
            ),
          Expanded(
            child: MediaQuery.removePadding(
              context: context,
              removeTop: dutyError || isOffDuty || widget.auth.capExpiresSoon,
              child: IndexedStack(
                index: _tab,
                children: [
                  _bodyFor(0, isOffDuty, pending),
                  _bodyFor(1, isOffDuty, pending),
                  _bodyFor(2, isOffDuty, pending),
                  _bodyFor(3, isOffDuty, pending),
                  _bodyFor(4, isOffDuty, pending),
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: LiquidGlassNavBar(
        selectedIndex: _tab,
        onDestinationSelected: _selectTab,
        items: [
          const LiquidNavItem(
            icon: Icons.today_outlined,
            selectedIcon: Icons.today_rounded,
            label: 'Today',
          ),
          const LiquidNavItem(
            icon: Icons.payments_outlined,
            selectedIcon: Icons.payments_rounded,
            label: 'Money',
          ),
          const LiquidNavItem(
            icon: Icons.people_outline_rounded,
            selectedIcon: Icons.people_rounded,
            label: 'Customers',
          ),
          const LiquidNavItem(
            icon: Icons.two_wheeler_outlined,
            selectedIcon: Icons.two_wheeler_rounded,
            label: 'Riders',
          ),
          LiquidNavItem(
            icon: Icons.grid_view_outlined,
            selectedIcon: Icons.grid_view_rounded,
            label: 'More',
            badgeCount: pending,
          ),
        ],
      ),
    );
  }
}

class _DutyErrorBanner extends StatelessWidget {
  const _DutyErrorBanner({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final dangerInk = ShodashaTheme.dangerInkOf(context);
    return Container(
      width: double.infinity,
      color: ShodashaTheme.dangerTintOf(context),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xl,
            vertical: AppSpacing.sm,
          ),
          child: Row(
            children: [
              Icon(
                Icons.error_outline_rounded,
                size: 20,
                color: dangerInk,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: ShodashaTheme.inkOf(context),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              TextButton(
                onPressed: onRetry,
                style: TextButton.styleFrom(
                  minimumSize: const Size(64, 48),
                  foregroundColor: dangerInk,
                ),
                child: const Text(
                  'Retry',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OffDutyBanner extends StatelessWidget {
  const _OffDutyBanner({required this.loading, required this.onGoOnDuty});

  final bool loading;
  final VoidCallback onGoOnDuty;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: ShodashaTheme.warningTintOf(context),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xl,
            vertical: AppSpacing.sm,
          ),
          child: Row(
            children: [
              Icon(
                Icons.pause_circle_outline_rounded,
                size: 20,
                color: ShodashaTheme.warningInkOf(context),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      vtr('अभी ड्यूटी बंद है', 'Currently Off Duty'),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.inkOf(context),
                      ),
                    ),
                    Text(
                      'Turn on duty to receive delivery stops',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: ShodashaTheme.inkSecondaryOf(context),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              TextButton(
                onPressed: loading ? null : onGoOnDuty,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  minimumSize: const Size(64, ShodashaTheme.minTarget),
                  backgroundColor: ShodashaTheme.emeraldDark,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                child: loading
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text(
                        'Go On Duty',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OffDutyRouteLock extends StatelessWidget {
  const _OffDutyRouteLock({
    required this.loading,
    required this.onGoOnDuty,
    required this.onOpenEarnings,
  });

  final bool loading;
  final VoidCallback onGoOnDuty;
  final VoidCallback onOpenEarnings;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        const EmeraldGlassBackdrop(height: 220),
        Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 116),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: kMaxContentWidth),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  LiquidGlassIcon(
                    icon: Icons.pause_circle_rounded,
                    size: 64,
                    iconSize: 32,
                    color: ShodashaTheme.warningInkOf(context),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Text(
                    'You are currently Off Duty',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.4,
                      color: ShodashaTheme.inkOf(context),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    'Delivery stops are paused while off duty.\nEarnings and tools remain accessible.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.45,
                      color: ShodashaTheme.mutedOf(context),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xl),
                  AppGradientButton(
                    label: vtr('ड्यूटी शुरू करें', 'Go On Duty'),
                    busy: loading,
                    busyLabel: 'Starting duty…',
                    icon: Icons.play_arrow_rounded,
                    onTap: onGoOnDuty,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  TextButton(
                    onPressed: onOpenEarnings,
                    child: Text(vtr('कमाई देखें', 'View Earnings')),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
