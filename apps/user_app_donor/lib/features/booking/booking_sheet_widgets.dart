part of 'booking_sheet.dart';

class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ShodashaTheme.softBlueTintOf(context),
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
      ),
      child: Row(
        children: [
          Icon(
            icon,
            size: 18,
            color: ShodashaTheme.blueAccentOf(context),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 13,
                color: ShodashaTheme.inkOf(context),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StepHeader extends StatelessWidget {
  const _StepHeader({required this.step, required this.titles});

  final int step;
  final List<String> titles;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (var i = 0; i < titles.length; i++) ...[
          _Dot(index: i, current: step),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              titles[i],
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: i == step ? FontWeight.w800 : FontWeight.w600,
                color: i <= step
                    ? ShodashaTheme.inkOf(context)
                    : ShodashaTheme.mutedOf(context),
                fontSize: i == step ? 14 : 13,
              ),
            ),
          ),
          if (i < titles.length - 1) ...[
            const SizedBox(width: 6),
            Expanded(
              child: Divider(
                color: ShodashaTheme.borderOf(context),
                thickness: 2,
              ),
            ),
            const SizedBox(width: 6),
          ],
        ],
      ],
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.index, required this.current});

  final int index;
  final int current;

  @override
  Widget build(BuildContext context) {
    final done = index < current;
    final active = index == current;
    return Container(
      width: 24,
      height: 24,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: active || done
            ? ShodashaTheme.blue
            : ShodashaTheme.bgOf(context),
        border: Border.all(
          color: active || done
              ? ShodashaTheme.blue
              : ShodashaTheme.borderOf(context),
        ),
        shape: BoxShape.circle,
      ),
      child: done
          ? const Icon(Icons.check, size: 14, color: Colors.white)
          : Text(
              '${index + 1}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: active
                    ? Colors.white
                    : ShodashaTheme.mutedOf(context),
              ),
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
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: ShodashaTheme.borderOf(context)),
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: ShodashaTheme.softBlueTintOf(context),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.location_on,
              color: ShodashaTheme.blueAccentOf(context),
              size: 20,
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
                        '${a.label} • ${a.pincode}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: ShodashaTheme.inkOf(context),
                        ),
                      ),
                      Text(
                        addressDetailLine(a),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: ShodashaTheme.mutedOf(context),
                        ),
                      ),
                    ],
                  ),
          ),
          TextButton(
            onPressed: onChange,
            child: Text(a == null ? 'Add address' : 'Change'),
          ),
        ],
      ),
    );
  }
}
