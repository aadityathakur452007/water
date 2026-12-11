import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../core/api_client.dart';
import '../delivery/delivery_screen.dart';
import '../shift/shift_screen.dart';

class RiderShell extends StatefulWidget {
  const RiderShell({
    super.key,
    required this.api,
    required this.onLogout,
  });

  final ApiClient api;
  final VoidCallback onLogout;

  @override
  State<RiderShell> createState() => _RiderShellState();
}

class _RiderShellState extends State<RiderShell> with WidgetsBindingObserver {
  int _selectedIndex = 0;
  RouteLoadState _loadState = RouteLoadState.loading;
  DutyToggleState _dutyState = DutyToggleState.idle;
  List<Map<String, dynamic>> _stops = [];
  Map<String, dynamic> _summary = {'total': 0, 'delivered': 0, 'pending': 0};
  String _dutyStatus = 'on_duty';
  String? _errorMessage;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadRoute();
    _startPolling();
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (mounted &&
          _dutyStatus == 'on_duty' &&
          _loadState != RouteLoadState.loading) {
        _loadRoute(silent: true);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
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
    super.dispose();
  }

  Future<void> _loadRoute({bool silent = false}) async {
    if (!silent && _stops.isEmpty) {
      setState(() {
        _loadState = RouteLoadState.loading;
        _errorMessage = null;
      });
    }

    try {
      final data = await widget.api.getTodayRoute();
      final stopsRaw = data['stops'] as List<dynamic>? ?? [];
      final summaryRaw = data['summary'] as Map<String, dynamic>? ?? {};
      var dutyStatus = data['duty_status'] as String?;
      if (dutyStatus == null || dutyStatus.isEmpty) {
        try {
          final dutyData = await widget.api.getDuty();
          dutyStatus = dutyData['duty_status'] as String?;
        } catch (_) {}
      }
      final resolvedDuty = (dutyStatus == null || dutyStatus.isEmpty)
          ? 'off_duty'
          : dutyStatus;
      final stops =
          stopsRaw.map((s) => Map<String, dynamic>.from(s as Map)).toList();

      if (mounted) {
        setState(() {
          _stops = stops;
          _summary = summaryRaw;
          _dutyStatus = resolvedDuty;
          _errorMessage = null;
          _loadState =
              stops.isEmpty ? RouteLoadState.empty : RouteLoadState.ready;
        });
      }
    } catch (e) {
      if (mounted && !silent) {
        setState(() {
          _loadState = RouteLoadState.error;
          _errorMessage = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Future<void> _toggleDuty() async {
    if (_dutyState == DutyToggleState.updating) return;
    final next = _dutyStatus == 'on_duty' ? 'off_duty' : 'on_duty';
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
          updated == 'on_duty' ? 'You are now on duty' : 'You are now off duty',
          tone: AppToastTone.info,
        );
        if (updated == 'on_duty') {
          _startPolling();
          _loadRoute(silent: true);
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _dutyState = DutyToggleState.idle);
        showAppToast(
          context,
          e.toString().replaceFirst('Exception: ', ''),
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
      backgroundColor: ShodashaTheme.bg,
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
          ),
          ShiftScreen(
            key: const ValueKey('tab_shift'),
            api: widget.api,
            dutyStatus: _dutyStatus,
            dutyState: _dutyState,
            summary: _summary,
            onToggleDuty: _toggleDuty,
            onLogout: widget.onLogout,
          ),
        ],
      ),
      bottomNavigationBar: DewScrollEdge(
        side: DewEdgeSide.bottom,
        extent: MediaQuery.viewPaddingOf(context).bottom + 94,
        child: SafeArea(
          top: false,
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: kMaxContentWidth),
              child: LiquidGlassNavBar(
                selectedIndex: _selectedIndex,
                onDestinationSelected: (i) =>
                    setState(() => _selectedIndex = i),
                items: [
                  LiquidNavItem(
                    icon: Icons.route_outlined,
                    selectedIcon: Icons.route_rounded,
                    label: 'Route',
                    badgeCount: pendingCount,
                  ),
                  const LiquidNavItem(
                    icon: Icons.badge_outlined,
                    selectedIcon: Icons.badge_rounded,
                    label: 'Shift',
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
