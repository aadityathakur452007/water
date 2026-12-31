// S8 — Edit-profile bottom sheet (PATCH /v1/auth/me).
//
// States.md form coverage: default (prefilled), focused, filled, required/
// invalid (inline name + mobile + any-valid-email errors), submitting (button
// spinner, fields locked), submission failed (server message passthrough),
// success (sheet pops true; the caller confirms with a snackbar).
//
// Validation mirrors workers/api/src/app/services/auth_service.py:update_me
// (034: any valid email is accepted); the server remains the final gate and
// its message is shown verbatim.

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:shodasha_ui/shodasha_ui.dart';

import 'profile_controller.dart';

class EditProfileSheet extends StatefulWidget {
  const EditProfileSheet({super.key, required this.controller});

  final ProfileController controller;

  @override
  State<EditProfileSheet> createState() => _EditProfileSheetState();
}

class _EditProfileSheetState extends State<EditProfileSheet> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _emailCtrl;

  String? _emailError;
  String? _serverError;
  bool _saving = false;
  bool _saved = false;
  String _initialName = '';
  String _initialPhone = '';
  String _initialEmail = '';

  bool get _dirty =>
      _nameCtrl.text.trim() != _initialName ||
      _emailCtrl.text.trim() != _initialEmail;

  void _onFieldChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    final user = widget.controller.user;
    _nameCtrl = TextEditingController(text: (user?['name'] ?? '') as String);
    _phoneCtrl = TextEditingController(text: (user?['phone'] ?? '') as String);
    _emailCtrl = TextEditingController(text: (user?['email'] ?? '') as String);
    _initialName = _nameCtrl.text.trim();
    _initialPhone = _phoneCtrl.text.trim();
    _initialEmail = _emailCtrl.text.trim();
    _nameCtrl.addListener(_onFieldChanged);
    _emailCtrl.addListener(_onFieldChanged);
  }

  Future<void> _requestClose() async {
    if (_saving || _saved) return;
    if (_dirty) {
      final discard = await showConfirmSheet(
        context: context,
        title: 'Discard changes?',
        message: 'Your unsaved profile changes will be lost.',
        confirmLabel: 'Discard',
        cancelLabel: 'Keep editing',
        destructive: true,
      );
      if (discard != true || !mounted) return;
    }
    Navigator.of(context).pop(false);
  }

  @override
  void dispose() {
    _nameCtrl.removeListener(_onFieldChanged);
    _emailCtrl.removeListener(_onFieldChanged);
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() {
        _serverError = 'Name cannot be blank';
      });
      return;
    }
    final email = _emailCtrl.text.trim();
    final emailError = email.isEmpty ? null : validateProfileEmail(email);
    setState(() {
      _emailError = emailError;
      _serverError = null;
    });
    if (emailError != null) {
      return;
    }

    setState(() => _saving = true);
    final error = await widget.controller.updateProfile(
      name: name,
      phone: _initialPhone,
      email: _emailCtrl.text,
    );
    if (!mounted) return;
    if (error != null) {
      setState(() {
        _saving = false;
        _serverError = error;
      });
      return;
    }
    setState(() {
      _saving = false;
      _saved = true;
    });
    await Future<void>.delayed(const Duration(milliseconds: 480));
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_saving && !_saved && !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _saving || _saved) return;
        await _requestClose();
      },
      child: AppSheet(
        title: 'Edit profile',
        onClose: (_saving || _saved) ? null : _requestClose,
        footer: AppButton(
          key: const Key('profile-save'),
          label: 'Save changes',
          busy: _saving,
          success: _saved,
          busyLabel: 'Saving…',
          successLabel: 'Profile saved',
          onPressed: (_saving || _saved || !_dirty) ? null : _save,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Keep your contact details up to date for delivery updates.',
              style: TextStyle(
                fontSize: 14,
                color: ShodashaTheme.mutedOf(context),
                height: 1.4,
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            TextField(
              key: const Key('profile-name'),
              controller: _nameCtrl,
              enabled: !_saving,
              maxLength: 50,
              autocorrect: false,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.name],
              inputFormatters: [
                FilteringTextInputFormatter.deny(RegExp('[0-9]')),
                FilteringTextInputFormatter.deny(RegExp(r'^\s')),
                FilteringTextInputFormatter.deny(
                  RegExp(r'\s\s'),
                  replacementString: ' ',
                ),
              ],
              style: TextStyle(
                fontSize: 16,
                color: ShodashaTheme.inkOf(context),
              ),
              decoration: const InputDecoration(
                labelText: 'Your name',
                helperText: 'Name for delivery orders',
                counterText: '',
                prefixIcon: Icon(Icons.person_outline),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              key: const Key('profile-phone'),
              controller: _phoneCtrl,
              enabled: false,
              style: TextStyle(
                fontSize: 16,
                color: ShodashaTheme.mutedOf(context),
              ),
              decoration: InputDecoration(
                labelText: 'Mobile number',
                helperText: 'Account phone number is locked',
                prefixIcon: const Icon(Icons.phone_outlined),
                suffixIcon: Icon(
                  Icons.lock_outline,
                  size: 18,
                  color: ShodashaTheme.mutedOf(context),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              key: const Key('profile-email'),
              controller: _emailCtrl,
              enabled: !_saving,
              autocorrect: false,
              autofillHints: const [AutofillHints.email],
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) {
                if (!_saving) _save();
              },
              style: TextStyle(
                fontSize: 16,
                color: ShodashaTheme.inkOf(context),
              ),
              onChanged: (_) {
                if (_emailError != null) setState(() => _emailError = null);
              },
              decoration: InputDecoration(
                labelText: 'Email (optional)',
                hintText: 'you@example.com',
                helperText: 'Optional — used for receipts and updates.',
                prefixIcon: const Icon(Icons.email_outlined),
                errorText: _emailError,
              ),
            ),
            if (_serverError != null) ...[
              const SizedBox(height: AppSpacing.md),
              _ServerError(message: _serverError!),
            ],
          ],
        ),
      ),
    );
  }
}

/// Server/transport failure banner — the message is never swallowed.
class _ServerError extends StatelessWidget {
  const _ServerError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final dangerInk = ShodashaTheme.dangerInkOf(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: ShodashaTheme.dangerTintOf(context),
        border: Border.all(color: dangerInk.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.error_outline,
            size: 18,
            color: dangerInk,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                color: dangerInk,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
