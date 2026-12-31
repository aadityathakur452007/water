import 'dart:async';

import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../core/api_client.dart';
import '../customers/rider_customers_screen.dart';
import '../delivery/delivery_screen.dart';
import '../money/rider_money_screen.dart';
import '../shift/shift_screen.dart';
import '../sync/rider_sync_controller.dart';
import '../tracking/permission_primer_sheet.dart';
import '../tracking/tracking_service.dart';
import '../tracking/tracking_state.dart';

class RiderShell extends StatefulWidget {
  const RiderShell({
    super.key,
    required this.api,
    required this.onLogout,
    this.enableLocationHardware = true,
  });

  final ApiClient api;
  final VoidCallback onLogout;
  final bool enableLocationHardware;

  @override
  State<RiderShell> createState() => _RiderShellState();
}

class _RiderShellState extends State<RiderShell> with WidgetsBindingObserver {
  int _selectedIndex = 0;
  final Set<int> _mountedTabs = {0};
  int _moneyRequestCount = 0;
  RouteLoadState _loadState = RouteLoadState.loading;
  DutyToggleState _dutyState = DutyToggleState.idle;
  List<Map<String, dynamic>> _stops = [];
  Map<String, dynamic> _summary = {'total': 0, 'delivered': 0, 'pending': 0};
  String _dutyStatus = 'on_duty';
  String? _errorMessage;
  Timer? _pollTimer;
  // ADR-292: single-flight route loads (poll + resume + toggle overlap
  // caused duplicate requests/sockets → connection aborts).
  Future<void>? _routeInFlight;
  int _dutyEpoch = 0;
  bool _startupPrimerShown = false;
  late final RiderTrackingController _tracking;
  late final RiderSyncController _sync;

  @override
  void initState() {
    super.initState();
    _tracking = RiderTrackingController(
      api: widget.api,
      enableHardwarePlugins: widget.enableLocationHardware,
    );
    _sync = RiderSyncController(api: widget.api);
    unawaited(_sync.load());
    _tracking.onSyncSignal = _onRemoteSync;
    WidgetsBinding.instance.addObserver(this);
    _loadRoute();
    _startPolling();
  }

  int _pollSkipTick = 0;

  void _onRemoteSync() {
    if (mounted &&
        _dutyStatus == 'on_duty' &&
        _loadState != RouteLoadState.loading) {
      _loadRoute(silent: true);
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (!mounted ||
          _dutyStatus != 'on_duty' ||
          _loadState == RouteLoadState.loading) {
        return;
      }
      if (_tracking.isWsConnected) {
        _pollSkipTick = (_pollSkipTick + 1) % 4;
        if (_pollSkipTick != 0) return; // 180s safety poll while DO WS is live.
      }
      _loadRoute(silent: true);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_tracking.recheckPermissionsIfEligible());
      _loadRoute(silent: true);
      _startPolling();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _pollTimer?.cancel();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    _tracking.onSyncSignal = null;
    _tracking.dispose();
    _sync.dispose();
    super.dispose();
  }

  Future<void> _loadRoute({bool silent = false}) {
    final running = _routeInFlight;
    if (running != null) return running;
    final fut = _loadRouteInner(silent: silent);
    _routeInFlight = fut;
    fut.whenComplete(() {
      if (identical(_routeInFlight, fut)) _routeInFlight = null;
    });
    return fut;
  }

  Future<void> _refreshMoneyBadge() async {
    try {
      final raw = await widget.api.getRiderMoneyPos();
      final sum = raw['summary'];
      final cnt = sum is Map
          ? ((sum['requested_count'] as num?)?.toInt() ?? 0)
          : 0;
      if (mounted && _moneyRequestCount != cnt) {
        setState(() => _moneyRequestCount = cnt);
      }
    } catch (_) {
      // Best-effort badge refresh: Money tab loads full state when opened.
    }
  }

  Future<void> _loadRouteInner({bool silent = false}) async {
    final startEpoch = _dutyEpoch;
    if (!silent && _stops.isEmpty) {
      setState(() {
        _loadState = RouteLoadState.loading;
        _errorMessage = null;
      });
    }

    try {
      var data = await widget.api.getTodayRoute();
      var dutyStatus = (data['duty_status'] as String?) ?? 'on_duty';
      if (dutyStatus == 'on_duty' && _sync.queue.isNotEmpty) {
        final flushed = await _sync.syncNow();
        if (flushed) {
          data = await widget.api.getTodayRoute();
          dutyStatus = (data['duty_status'] as String?) ?? 'on_duty';
        }
      }
      final stopsRaw = data['stops'] as List<dynamic>? ?? [];
      final summaryRaw = data['summary'] as Map<String, dynamic>? ?? {};
      final stops = stopsRaw
          .map((s) => Map<String, dynamic>.from(s as Map))
          .toList();

      if (mounted) {
        setState(() {
          _stops = stops;
          _summary = summaryRaw;
          if (startEpoch == _dutyEpoch) {
            _dutyStatus = dutyStatus;
          }
          _errorMessage = null;
          _loadState = stops.isEmpty
              ? RouteLoadState.empty
              : RouteLoadState.ready;
        });
        if (startEpoch == _dutyEpoch) {
          unawaited(_tracking.syncFromRoutePayload(data));
          unawaited(_refreshMoneyBadge());
        }
        if (widget.enableLocationHardware && !_startupPrimerShown) {
          _startupPrimerShown = true;
          unawaited(_promptStartupLocationPermissionIfNeeded());
        }
      }
    } catch (e) {
      if (mounted) {
        final msg = friendlyErrorText(
          e,
          fallback: 'Could not load today’s route. Please retry.',
        );
        if (_stops.isNotEmpty) {
          setState(() {
            _loadState = RouteLoadState.ready;
            _errorMessage = msg;
          });
        } else if (!silent) {
          setState(() {
            _loadState = RouteLoadState.error;
            _errorMessage = msg;
          });
        }
      }
    }
  }

  Future<void> _promptStartupLocationPermissionIfNeeded() async {
    if (!mounted || !widget.enableLocationHardware) return;
    final perm = await _tracking.currentPermissionLevel();
    if (!mounted ||
        perm == null ||
        perm == LocationPermission.always ||
        perm == LocationPermission.deniedForever) {
      return;
    }

    // Foreground-first (ADR-358): While-in-use is enough to run the
    // location foreground service for a shift. "Allow all the time" stays
    // an optional on-evidence upgrade from the tracking card, never an
    // upfront demand at sign-in/startup.
    if (perm == LocationPermission.whileInUse) return;
    final agreed = await showLocationPrimerSheet(
      context,
      foregroundAlreadyGranted: false,
    );
    if (!agreed || !mounted) return;
    await _tracking.requestPermissionsAndStart();
    await _tracking.recheckPermissionsIfEligible();
  }

  Future<void> _toggleDuty() async {
    if (_dutyState == DutyToggleState.updating) return;
    final next = _dutyStatus == 'on_duty' ? 'off_duty' : 'on_duty';
    if (next == 'on_duty' && mounted) {
      // Foreground-first: only ask when we have no location permission at
      // all. Background ("all the time") is never demanded at duty-on.
      final perm = await _tracking.currentPermissionLevel();
      if (!mounted) return;
      if (perm != null && perm != LocationPermission.whileInUse && perm != LocationPermission.always) {
        final agreed = await showLocationPrimerSheet(
          context,
          foregroundAlreadyGranted: false,
        );
        if (agreed && mounted) {
          await _tracking.requestPermissionsAndStart();
        }
      }
      if (mounted) await _tracking.recheckPermissionsIfEligible();
    }
    _dutyEpoch++;
    setState(() => _dutyState = DutyToggleState.updating);
    try {
      final res = await widget.api.setDuty(next);
      if (mounted) {
        final updated = (res['duty_status'] as String?) ?? next;
        setState(() {
          _dutyStatus = updated;
          _dutyState = DutyToggleState.idle;
        });
        showAppToast(
          context,
          updated == 'on_duty'
              ? 'Shift active · Location sharing follows active stops'
              : 'You are now off duty · Location sharing stopped',
          tone: AppToastTone.info,
        );
        if (updated == 'on_duty') {
          try {
            await widget.api.setTrackingSession('start');
          } catch (_) {
            // Best-effort; route sync reconciles session state.
          }
          _startPolling();
          await _loadRoute(silent: true);
        } else {
          try {
            await widget.api.setTrackingSession('stop');
          } catch (_) {
            // Server stops tracking on setDuty('off_duty') too.
          }
          await _tracking.stopTracking(
            targetState: RiderTrackingState.trackingStopped,
          );
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _dutyState = DutyToggleState.idle);
        showAppToast(
          context,
          friendlyErrorText(
            e,
            fallback: 'Could not update duty status. Please retry.',
          ),
          tone: AppToastTone.error,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final pendingCount = _summary['pending'] as int? ?? 0;

    return Scaffold(
      extendBody: true,
      backgroundColor: ShodashaTheme.bgOf(context),
      body: IndexedStack(
        index: _selectedIndex,
        children: [
          DeliveryScreen(
            key: const ValueKey('tab_route'),
            api: widget.api,
            loadState: _loadState,
            stops: _stops,
            summary: _summary,
            dutyStatus: _dutyStatus,
            errorMessage: _errorMessage,
            onRefresh: _loadRoute,
            tracking: _tracking,
            syncController: _sync,
            onOpenShift: () => setState(() {
              _mountedTabs.add(3);
              _selectedIndex = 3;
            }),
          ),
          if (_mountedTabs.contains(1))
            RiderCustomersScreen(
              key: const ValueKey('tab_customers'),
              api: widget.api,
              dutyStatus: _dutyStatus,
              onSyncedAction: _loadRoute,
              onOpenShift: () => setState(() {
                _mountedTabs.add(3);
                _selectedIndex = 3;
              }),
            )
          else
            const SizedBox.shrink(),
          if (_mountedTabs.contains(2))
            RiderMoneyScreen(
              key: const ValueKey('tab_money'),
              api: widget.api,
              dutyStatus: _dutyStatus,
              onSyncedAction: _loadRoute,
              onOpenShift: () => setState(() {
                _mountedTabs.add(3);
                _selectedIndex = 3;
              }),
              onRequestCountChanged: (cnt) {
                if (mounted && _moneyRequestCount != cnt) {
                  setState(() => _moneyRequestCount = cnt);
                }
              },
            )
          else
            const SizedBox.shrink(),
          ShiftScreen(
            key: const ValueKey('tab_shift'),
            api: widget.api,
            dutyStatus: _dutyStatus,
            dutyState: _dutyState,
            summary: _summary,
            onToggleDuty: _toggleDuty,
            onDutyChanged: (status) async {
              if (!mounted) return;
              setState(() => _dutyStatus = status);
              if (status == 'on_duty') {
                try {
                  await widget.api.setTrackingSession('start');
                } catch (_) {}
                _startPolling();
                await _loadRoute(silent: true);
              } else {
                try {
                  await widget.api.setTrackingSession('stop');
                } catch (_) {}
                await _tracking.stopTracking(
                  targetState: RiderTrackingState.trackingStopped,
                );
                if (!mounted) return;
                showAppToast(
                  this.context,
                  'Cash declared · You are now off duty',
                  tone: AppToastTone.info,
                );
              }
            },
            tracking: _tracking,
            onLogout: () async {
              await _tracking.stopTracking();
              await _sync.clearAll();
              widget.onLogout();
            },
          ),
        ],
      ),
      bottomNavigationBar: LiquidGlassNavBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (i) => setState(() {
          _mountedTabs.add(i);
          _selectedIndex = i;
        }),
        items: [
          LiquidNavItem(
            icon: Icons.route_outlined,
            selectedIcon: Icons.route_rounded,
            label: 'Route',
            badgeCount: pendingCount,
          ),
          const LiquidNavItem(
            icon: Icons.people_outline_rounded,
            selectedIcon: Icons.people_rounded,
            label: 'Customers',
          ),
          LiquidNavItem(
            icon: Icons.payments_outlined,
            selectedIcon: Icons.payments_rounded,
            label: 'Money',
            badgeCount: _moneyRequestCount,
          ),
          const LiquidNavItem(
            icon: Icons.badge_outlined,
            selectedIcon: Icons.badge_rounded,
            label: 'Shift',
          ),
        ],
      ),
    );
  }
}
