import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../../shared/ui/app_card.dart';
import '../../../shared/ui/app_text_field.dart';
import '../config/household_strings.dart';
import '../controller/household_controller.dart';
import '../model/household_models.dart';

Future<bool?> showAppointMemberSheet(
  BuildContext context, {
  required HouseholdController controller,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  return showAppSheet<bool>(
    context: context,
    enableDrag: false,
    initialLarge: true,
    builder: (_) => _AppointMemberSheet(controller: controller),
  );
}

class _AppointMemberSheet extends StatefulWidget {
  const _AppointMemberSheet({required this.controller});

  final HouseholdController controller;

  @override
  State<_AppointMemberSheet> createState() => _AppointMemberSheetState();
}

class _AppointMemberSheetState extends State<_AppointMemberSheet> {
  final _formKey = GlobalKey<FormState>();
  final _phoneCtrl = TextEditingController();
  HouseholdRole _selectedRole = HouseholdRole.receiver;
  bool _submitting = false;
  bool _sent = false;
  String? _phoneInlineError;

  @override
  void initState() {
    super.initState();
    widget.controller.clearMutationError();
  }

  @override
  void dispose() {
    _phoneCtrl.dispose();
    super.dispose();
  }

  String? _validatePhone(String? raw) {
    final v = (raw ?? '').trim();
    var digits = v.replaceAll(RegExp(r'\D'), '');
    if (digits.startsWith('91') && digits.length == 12) {
      digits = digits.substring(2);
    } else if (digits.startsWith('0') && digits.length == 11) {
      digits = digits.substring(1);
    }
    if (!RegExp(r'^[6-9]\d{9}$').hasMatch(digits)) {
      return householdStrings['phoneError'];
    }
    return null;
  }

  Future<void> _submit() async {
    if (_submitting || _sent) return;
    if (widget.controller.rateLimitSecondsRemaining > 0) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _phoneInlineError = null);
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() => _submitting = true);
    final ok = await widget.controller.appointMember(
      rawPhone: _phoneCtrl.text,
      role: _selectedRole,
    );
    if (!mounted) return;
    if (ok) {
      setState(() {
        _submitting = false;
        _sent = true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 480));
      if (mounted) Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _submitting = false;
      _phoneInlineError = widget.controller.mutationError;
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final rateWait = widget.controller.rateLimitSecondsRemaining;
        final disabled = _submitting || _sent || rateWait > 0;
        final footerLabel = rateWait > 0
            ? 'Wait ${rateWait}s'
            : householdStrings['sendInvite']!;

        return PopScope(
          canPop: !_submitting && !_sent,
          child: AppSheet(
            title: householdStrings['appointTitle'],
            onClose: _submitting || _sent
                ? null
                : () => Navigator.of(context).pop(false),
            footer: AppButton(
              label: footerLabel,
              kind: AppButtonKind.primary,
              busy: _submitting,
              busyLabel: householdStrings['sendingInvite'],
              success: _sent,
              successLabel: householdStrings['inviteSent'],
              onPressed: disabled ? null : _submit,
            ),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppTextField(
                    controller: _phoneCtrl,
                    label: householdStrings['phoneLabel'],
                    hint: householdStrings['phoneHint'],
                    helper: householdStrings['phoneHelper'],
                    error: _phoneInlineError,
                    keyboardType: TextInputType.phone,
                    textInputAction: TextInputAction.done,
                    autofillHints: const [AutofillHints.telephoneNumber],
                    prefixIcon: const Icon(Icons.phone_outlined),
                    onChanged: (_) {
                      if (_phoneInlineError != null) {
                        setState(() => _phoneInlineError = null);
                      }
                    },
                    onSubmitted: (_) => _submit(),
                    validator: _validatePhone,
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Text(
                    householdStrings['roleSection']!,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: ShodashaTheme.inkOf(context),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  _RoleChoiceCard(
                    title: householdStrings['receiverTitle']!,
                    description: householdStrings['receiverDesc']!,
                    selected: _selectedRole == HouseholdRole.receiver,
                    onTap: _submitting || _sent
                        ? null
                        : () => setState(
                            () => _selectedRole = HouseholdRole.receiver,
                          ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  _RoleChoiceCard(
                    title: householdStrings['managerTitle']!,
                    description: householdStrings['managerDesc']!,
                    selected: _selectedRole == HouseholdRole.manager,
                    onTap: _submitting || _sent
                        ? null
                        : () => setState(
                            () => _selectedRole = HouseholdRole.manager,
                          ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: ShodashaTheme.blueTintOf(context),
                      borderRadius: BorderRadius.circular(
                        ShodashaTheme.radiusSm,
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.shield_outlined,
                          size: 18,
                          color: ShodashaTheme.blueAccentOf(context),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Text(
                            householdStrings['headOnlyNote']!,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.4,
                              color: ShodashaTheme.blueAccentOf(context),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _RoleChoiceCard extends StatelessWidget {
  const _RoleChoiceCard({
    required this.title,
    required this.description,
    required this.selected,
    this.onTap,
  });

  final String title;
  final String description;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap?.call();
      },
      child: AppCard(
        elevation: false,
        color: selected
            ? ShodashaTheme.blueTintOf(context)
            : ShodashaTheme.surfaceOf(context),
        borderColor: selected
            ? ShodashaTheme.blueAccentOf(context)
            : ShodashaTheme.borderOf(context),
        padding: const EdgeInsets.all(AppSpacing.md),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: ShodashaTheme.minTarget),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                selected ? Icons.radio_button_checked : Icons.radio_button_off,
                color: selected
                    ? ShodashaTheme.blueAccentOf(context)
                    : ShodashaTheme.mutedOf(context),
                size: 20,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.inkOf(context),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      description,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: ShodashaTheme.mutedOf(context),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
