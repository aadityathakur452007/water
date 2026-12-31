// AuthGate: splash → restoreSession → vendor shell / access-code login.

import 'package:material_ui/material_ui.dart';

import 'package:shodasha_ui/shodasha_ui.dart';
import 'auth_controller.dart';
import 'vendor_code_screen.dart';

class AuthGate extends StatefulWidget {
  const AuthGate({
    super.key,
    required this.controller,
    required this.home,
  });

  final AuthController controller;
  final Widget home;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  bool _restoring = true;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChange);
    _restore();
  }

  Future<void> _restore() async {
    await widget.controller.restoreSession();
    if (mounted) setState(() => _restoring = false);
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_restoring) {
      return Scaffold(
        backgroundColor: ShodashaTheme.bgOf(context),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.local_drink,
                size: 64,
                color: ShodashaTheme.inkOf(context),
              ),
              const SizedBox(height: 16),
              Text(
                'Shodasha Vendor',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: ShodashaTheme.inkOf(context),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (widget.controller.isAuthenticated) return widget.home;
    return VendorCodeScreen(controller: widget.controller);
  }
}
