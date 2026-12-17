part of 'booking_sheet.dart';

class _InfoCard extends StatelessWidget {
  const _InfoCard({
    required this.icon,
    required this.text,
    this.iconColor = InkHues.blue,
  });

  final IconData icon;
  final String text;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return InkSurface(
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          AppIcon(icon, size: 18, color: iconColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 13, color: ShodashaTheme.ink),
            ),
          ),
        ],
      ),
    );
  }
}

class _AddressRow extends StatelessWidget {
  const _AddressRow({required this.address, required this.onChange});

  final AddressEntry? address;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) {
    final a = address;
    return InkSurface(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          const DewBeadSurface(
            tone: AppGlassTone.blue,
            shape: BoxShape.circle,
            padding: EdgeInsets.all(9),
            shadowEnabled: false,
            child: AppIcon(
              AppIcons.mapPin,
              color: Colors.white,
              size: 18,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: a == null
                ? const Text('Choose a delivery address')
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${a.label} · ${a.pincode}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      Text(
                        addressDetailLine(a),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: ShodashaTheme.muted,
                        ),
                      ),
                    ],
                  ),
          ),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: ShodashaTheme.minTarget,
              minHeight: ShodashaTheme.minTarget,
            ),
            child: TextButton(
              onPressed: onChange,
              child: Text(a == null ? 'Add address' : 'Change'),
            ),
          ),
        ],
      ),
    );
  }
}
