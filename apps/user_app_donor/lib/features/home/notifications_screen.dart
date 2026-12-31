// Notifications derived from the account's real orders/subscriptions.
// The donor app kept a local list of fake "delivery partner" and "wallet"
// notifications. This screen never invents events; it reads the same server
// state the Orders and Subscriptions tabs show.

import 'package:material_ui/material_ui.dart';

import '../../core/api_client.dart';

import 'package:shodasha_ui/shodasha_ui.dart';
import 'package:shodasha_core/shodasha_core.dart';

import '../../shared/ui/app_banner.dart';
import '../../shared/ui/app_card.dart';
import '../../shared/ui/app_state_view.dart';
import '../orders/orders_controller.dart';

class DonorNotificationsScreen extends StatefulWidget {
  const DonorNotificationsScreen({
    super.key,
    required this.api,
    required this.orders,
    this.onOpenOrder,
    this.onOpenSubscriptions,
  });

  final ApiClient api;
  final OrdersController orders;
  final void Function(String orderId)? onOpenOrder;
  final VoidCallback? onOpenSubscriptions;

  @override
  State<DonorNotificationsScreen> createState() =>
      _DonorNotificationsScreenState();
}

class _DonorNotificationsScreenState extends State<DonorNotificationsScreen> {
  List<_Note> _subs = const [];
  bool _loadingSubs = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.orders.status == OrdersListStatus.initial) {
      widget.orders.load();
    }
    _loadSubs();
  }

  Future<void> _loadSubs() async {
    setState(() {
      _loadingSubs = true;
      _error = null;
    });
    try {
      final rows = await widget.api.listSubscriptions();
      if (!mounted) return;
      setState(() {
        _subs = [
          for (final row in rows)
            if (row is Map<String, dynamic>)
              _Note(
                icon: Icons.autorenew,
                title: 'Plan · ${_status(row)}',
                body:
                    '${(row['qty'] ?? 1)} × 20L · next delivery ${_date(row['next_run'])}',
                at: _parse(row['next_run']),
                onTap: widget.onOpenSubscriptions,
              ),
        ];
        _loadingSubs = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.isOffline
            ? 'No internet — could not load subscription updates.'
            : e.isServerError
            ? 'Server problem — could not load subscription updates.'
            : 'Could not load subscription updates.';
        _loadingSubs = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load subscription updates.';
        _loadingSubs = false;
      });
    }
  }

  Future<void> _refresh() async {
    await Future.wait([widget.orders.refresh(), _loadSubs()]);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ShodashaTheme.bgOf(context),
      body: Stack(
        children: [
          const SkyWaterBackdrop(height: 240),
          SafeArea(
            bottom: false,
            child: Column(
              children: [
                SkyWaterPageHeader(
                  title: 'Notifications',
                  showBack: true,
                  trailing: WaterBubbleIconButton(
                    icon: Icons.refresh_rounded,
                    tooltip: 'Refresh notifications',
                    onPressed: _refresh,
                  ),
                ),
                Expanded(
                  child: ListenableBuilder(
                    listenable: widget.orders,
                    builder: (context, _) {
                      final notes =
                          <_Note>[
                            for (final o in widget.orders.allOrders.take(20))
                              _Note(
                                icon: _orderIcon(o.state),
                                title:
                                    'Order #${o.id.length > 8 ? o.id.substring(0, 8).toUpperCase() : o.id.toUpperCase()} · ${orderStateLabel(o.state)}',
                                body: o.itemSummary.isEmpty
                                    ? 'Tap to see delivery details.'
                                    : o.itemSummary,
                                at: o.createdAt,
                                onTap: widget.onOpenOrder == null
                                    ? null
                                    : () => widget.onOpenOrder!(o.id),
                              ),
                            ..._subs,
                          ]..sort((a, b) {
                            final ad = a.at;
                            final bd = b.at;
                            if (ad == null && bd == null) return 0;
                            if (ad == null) return 1;
                            if (bd == null) return -1;
                            return bd.compareTo(ad);
                          });

                      final orderError = widget.orders.errorMessage == null
                          ? null
                          : widget.orders.isOffline
                          ? 'No internet — could not refresh order updates.'
                          : 'Could not refresh order updates.';
                      final banners = <Widget>[
                        if (orderError != null)
                          Padding(
                            padding: const EdgeInsets.only(
                              bottom: AppSpacing.sm,
                            ),
                            child: AppBanner.stale(
                              message: orderError,
                              onRetry: _refresh,
                            ),
                          ),
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.only(
                              bottom: AppSpacing.sm,
                            ),
                            child: AppBanner.stale(
                              message: _error!,
                              onRetry: _refresh,
                            ),
                          ),
                      ];
                      final loading =
                          (widget.orders.status == OrdersListStatus.initial ||
                                  widget.orders.status ==
                                      OrdersListStatus.loading) &&
                              widget.orders.allOrders.isEmpty ||
                          _loadingSubs && _subs.isEmpty;

                      if (notes.isEmpty && banners.isEmpty && loading) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: AppStateView.loading(
                            message: 'Loading updates',
                          ),
                        );
                      }
                      final isEmpty = notes.isEmpty && banners.isEmpty;
                      final headerCount = banners.length + (banners.isNotEmpty ? 1 : 0);
                      final itemCount = headerCount + (isEmpty ? 1 : notes.length + 1);
                      return RefreshIndicator(
                        onRefresh: _refresh,
                        child: Scrollbar(
                          child: ListView.builder(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: EdgeInsets.fromLTRB(
                              24,
                              0,
                              24,
                              MediaQuery.viewPaddingOf(context).bottom + 24,
                            ),
                            itemCount: itemCount,
                            itemBuilder: (context, index) {
                              if (index < banners.length) return banners[index];
                              if (banners.isNotEmpty && index == banners.length) {
                                return const SizedBox(height: AppSpacing.xs);
                              }
                              final bodyIdx = index - headerCount;
                              if (isEmpty) {
                                return AppStateView.empty(
                                  title: 'No updates yet',
                                  message:
                                      'Order and subscription updates will appear here.',
                                  icon: Icons.notifications_none_rounded,
                                );
                              }
                              if (bodyIdx >= notes.length) {
                                return const SizedBox(height: 16);
                              }
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: _NoteTile(note: notes[bodyIdx]),
                              );
                            },
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static IconData _orderIcon(OrderState state) {
    if (state == OrderState.delivered) return Icons.check_circle_outline;
    if (state == OrderState.cancelled || state == OrderState.failed) {
      return Icons.error_outline;
    }
    return Icons.local_shipping_outlined;
  }

  static String _status(Map<String, dynamic> row) {
    final status = row['status']?.toString().toLowerCase();
    if (status != null && status.isNotEmpty) {
      return status[0].toUpperCase() + status.substring(1);
    }
    if (row['cancelled_at'] != null || row['canceled'] == true) {
      return 'Cancelled';
    }
    if (row['paused'] == true) return 'Paused';
    return 'Active';
  }

  static DateTime? _parse(Object? value) {
    if (value == null) return null;
    return DateTime.tryParse(value.toString());
  }

  static String _date(Object? value) {
    final parsed = _parse(value);
    if (parsed == null) return 'not scheduled';
    return formatDayOrDate(parsed.toLocal());
  }
}

class _Note {
  const _Note({
    required this.icon,
    required this.title,
    required this.body,
    required this.at,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String body;
  final DateTime? at;
  final VoidCallback? onTap;
}

class _NoteTile extends StatelessWidget {
  const _NoteTile({required this.note});

  final _Note note;

  @override
  Widget build(BuildContext context) {
    final at = note.at?.toLocal();
    final date = at == null
        ? ''
        : '${at.day}/${at.month}/${at.year} ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
    final accent = ShodashaTheme.blueAccentOf(context);
    final muted = ShodashaTheme.mutedOf(context);
    return AppCard(
      onTap: note.onTap,
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            height: 40,
            width: 40,
            decoration: BoxDecoration(
              color: ShodashaTheme.softBlueTintOf(context),
              borderRadius: BorderRadius.circular(ShodashaTheme.radius),
            ),
            child: Icon(note.icon, color: accent, size: 20),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  note.title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.inkOf(context),
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  note.body,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: muted,
                  ),
                ),
                if (date.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    date,
                    style: TextStyle(
                      fontSize: 12,
                      color: muted,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (note.onTap != null)
            Padding(
              padding: const EdgeInsets.only(left: AppSpacing.sm, top: AppSpacing.sm),
              child: Icon(
                Icons.chevron_right_rounded,
                size: 22,
                color: muted,
              ),
            ),
        ],
      ),
    );
  }
}
