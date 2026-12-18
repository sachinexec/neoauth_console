import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_providers.dart';
import '../../../shared/widgets/common.dart';
import '../../../shared/widgets/dialogs.dart';
import '../apps_repository.dart';
import '../models/app_models.dart';

// Same shapes the server accepts.
final _emailPattern = RegExp(r'^[^\s@]{1,64}@[^\s@]+\.[^\s@]{2,}$');
final _codePattern = RegExp(r'^\d{6}$');
final _labelPattern = RegExp(r'^[a-z][a-z0-9_-]{0,23}$');

/// Store labels offered as one-tap picks when adding a code.
const reviewLabelPicks = ['apple', 'google'];

/// Store review login: one address that App Store, Google Play (and other
/// store) reviewers sign in with, and one fixed 6-digit code per store. The
/// server keeps only hashes, so a code is shown once, right after it is set.
class ReviewLoginSection extends ConsumerStatefulWidget {
  const ReviewLoginSection({super.key, required this.app});
  final AppModel app;

  @override
  ConsumerState<ReviewLoginSection> createState() => _ReviewLoginSectionState();
}

class _ReviewLoginSectionState extends ConsumerState<ReviewLoginSection> {
  final _form = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.app.reviewLoginEmail ?? '');
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _email.addListener(() => setState(() {}));
  }

  @override
  void didUpdateWidget(ReviewLoginSection old) {
    super.didUpdateWidget(old);
    // Take the fresh server value unless the admin is editing the address.
    if (old.app.reviewLoginEmail != widget.app.reviewLoginEmail &&
        _email.text.trim() == (old.app.reviewLoginEmail ?? '')) {
      _email.text = widget.app.reviewLoginEmail ?? '';
    }
  }

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  AppModel get app => widget.app;
  String get _typedEmail => _email.text.trim().toLowerCase();
  bool get _emailChanged => _emailPattern.hasMatch(_typedEmail) && _typedEmail != (app.reviewLoginEmail ?? '');

  void _refresh() => ref.invalidate(appDetailProvider(app.slug));

  Future<T?> _run<T>(Future<T> Function() action, {String? success}) async {
    setState(() => _busy = true);
    final result = await runAction(context, action, success: success);
    if (mounted) setState(() => _busy = false);
    return result;
  }

  Future<void> _saveEmail() async {
    if (!_form.currentState!.validate()) return;
    final labels = app.reviewLoginLabels;
    if (labels.isNotEmpty) {
      final ok = await showConfirmDialog(
        context,
        title: 'Change the review email?',
        message:
            'Changing the email removes all codes (${labels.join(', ')}). '
            'Add new codes afterwards and update the review notes in each store.',
        confirmLabel: 'Change email',
        destructive: true,
      );
      if (!ok || !mounted) return;
    }
    final result = await _run(() => ref.read(appsRepositoryProvider).setReviewLoginEmail(app.slug, _typedEmail));
    if (!mounted || result == null) return;
    _email.text = result.app.reviewLoginEmail ?? _typedEmail;
    _refresh();
    showSnack(
      context,
      result.codesRemoved.isEmpty
          ? 'Review email saved'
          : 'Review email saved. Removed codes: ${result.codesRemoved.join(', ')}',
    );
  }

  Future<void> _editCode({String? label}) async {
    final entry = await showDialog<({String label, String code})>(
      context: context,
      builder: (_) => _CodeDialog(label: label, taken: app.reviewLoginLabels.toSet()),
    );
    if (entry == null || !mounted) return;
    final updated = await _run(
      () => ref.read(appsRepositoryProvider).setReviewLoginCode(app.slug, entry.label, entry.code),
    );
    if (updated == null || !mounted) return;
    _refresh();
    await showSecretDialog(
      context,
      title: 'Code for ${entry.label} saved',
      label: 'Code',
      secret: entry.code,
      extra: [('Email', updated.reviewLoginEmail ?? ''), ('Store label', entry.label)],
      explanation:
          'Give this store\'s reviewers the email and code, e.g. in the App Review notes (App Store Connect) '
          'or the app access instructions (Google Play Console).',
    );
  }

  Future<void> _removeCode(String label) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Remove the $label code?',
      message: 'This code stops working at once. The other codes keep working.',
      confirmLabel: 'Remove',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final updated = await _run(
      () => ref.read(appsRepositoryProvider).removeReviewLoginCode(app.slug, label),
      success: 'Code for $label removed',
    );
    if (updated != null && mounted) _refresh();
  }

  Future<void> _clear() async {
    final ok = await showConfirmDialog(
      context,
      title: 'Turn off store review login?',
      message: 'The review email and all its codes stop working at once.',
      confirmLabel: 'Turn off',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final updated = await _run(
      () => ref.read(appsRepositoryProvider).clearReviewLogin(app.slug),
      success: 'Store review login turned off',
    );
    if (updated != null && mounted) {
      _email.clear();
      _refresh();
    }
  }

  String get _status {
    if (app.reviewLoginConfigured) return 'On for ${app.reviewLoginEmail}';
    if (app.reviewLoginEmail != null) return 'Add a code to turn it on for ${app.reviewLoginEmail}';
    return 'Off';
  }

  @override
  Widget build(BuildContext context) {
    final canEdit = ref.watch(roleProvider).canEdit;
    final theme = Theme.of(context);
    final labels = app.reviewLoginLabels;
    final hasEmail = app.reviewLoginEmail != null;
    return SectionCard(
      title: 'Store review login',
      subtitle:
          'For App Store and Google Play reviewers. This address signs in with the fixed codes below; no email is sent. '
          'Give each store its own code, so the app knows which store\'s reviewer signed in.',
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _status,
              key: const Key('reviewLogin.status'),
              style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
            if (canEdit) ...[
              const SizedBox(height: 16),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextFormField(
                      key: const Key('reviewLogin.email'),
                      controller: _email,
                      enabled: !_busy,
                      keyboardType: TextInputType.emailAddress,
                      autocorrect: false,
                      decoration: InputDecoration(
                        labelText: 'Review email',
                        hintText: 'review@example.com',
                        helperText: labels.isEmpty ? null : 'Changing it removes all codes.',
                      ),
                      validator: (v) =>
                          _emailPattern.hasMatch((v ?? '').trim().toLowerCase()) ? null : 'Enter a valid email address',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: BusyButton(
                      key: const Key('reviewLogin.saveEmail'),
                      onPressed: _emailChanged && !_busy ? _saveEmail : null,
                      label: 'Save email',
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            Text('Codes', style: theme.textTheme.titleSmall),
            if (labels.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  hasEmail ? 'No codes yet.' : 'Save the review email first, then add a code for each store.',
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
            for (final label in labels)
              ListTile(
                key: Key('reviewLogin.code.$label'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.storefront_outlined),
                title: Text(label),
                subtitle: const Text("Code hidden: it can't be shown again"),
                trailing: canEdit
                    ? Wrap(
                        spacing: 4,
                        children: [
                          TextButton(
                            key: Key('reviewLogin.replace.$label'),
                            onPressed: _busy ? null : () => _editCode(label: label),
                            child: const Text('Replace'),
                          ),
                          TextButton(
                            key: Key('reviewLogin.remove.$label'),
                            onPressed: _busy ? null : () => _removeCode(label),
                            child: const Text('Remove'),
                          ),
                        ],
                      )
                    : null,
              ),
            if (canEdit) ...[
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (hasEmail)
                    TextButton(
                      key: const Key('reviewLogin.clear'),
                      onPressed: _busy ? null : _clear,
                      child: const Text('Turn off'),
                    ),
                  const SizedBox(width: 8),
                  BusyButton(
                    key: const Key('reviewLogin.addCode'),
                    onPressed: hasEmail && !_busy ? () => _editCode() : null,
                    icon: Icons.add,
                    label: 'Add code',
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Asks for a store label (fixed when replacing) and a 6-digit code.
class _CodeDialog extends StatefulWidget {
  const _CodeDialog({this.label, required this.taken});
  final String? label;
  final Set<String> taken;

  @override
  State<_CodeDialog> createState() => _CodeDialogState();
}

class _CodeDialogState extends State<_CodeDialog> {
  final _form = GlobalKey<FormState>();
  late final _label = TextEditingController(text: widget.label ?? '');
  final _code = TextEditingController();

  bool get _replacing => widget.label != null;

  @override
  void initState() {
    super.initState();
    for (final c in [_label, _code]) {
      c.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    _label.dispose();
    _code.dispose();
    super.dispose();
  }

  void _generate() {
    final random = Random.secure();
    _code.text = List.generate(6, (_) => random.nextInt(10)).join();
  }

  String? _validateLabel(String? v) {
    final value = (v ?? '').trim();
    if (!_labelPattern.hasMatch(value)) return 'Lower-case letters first, then letters, digits, "_" or "-" (max 24)';
    if (!_replacing && widget.taken.contains(value)) return 'This store already has a code. Use Replace.';
    return null;
  }

  void _submit() {
    if (!_form.currentState!.validate()) return;
    Navigator.of(context).pop((label: _label.text.trim(), code: _code.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final picks = reviewLabelPicks.where((p) => !widget.taken.contains(p)).toList();
    return AlertDialog(
      title: Text(_replacing ? 'Replace the ${widget.label} code' : 'Add a review code'),
      // bottom-inset-ok: dialog content, not the bottom edge of the window
      content: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                key: const Key('reviewLogin.dialog.label'),
                controller: _label,
                enabled: !_replacing,
                autocorrect: false,
                decoration: const InputDecoration(labelText: 'Store', helperText: 'e.g. apple, google, huawei'),
                validator: _validateLabel,
              ),
              if (!_replacing && picks.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final p in picks)
                      ActionChip(
                        key: Key('reviewLogin.dialog.pick.$p'),
                        label: Text(p),
                        onPressed: () => _label.text = p,
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              TextFormField(
                key: const Key('reviewLogin.dialog.code'),
                controller: _code,
                keyboardType: TextInputType.number,
                maxLength: 6,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: 'Code',
                  helperText: '6 digits, different for each store',
                  suffixIcon: TextButton(
                    key: const Key('reviewLogin.dialog.generate'),
                    onPressed: _generate,
                    child: const Text('Generate'),
                  ),
                ),
                validator: (v) => _codePattern.hasMatch((v ?? '').trim()) ? null : 'Enter exactly 6 digits',
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          key: const Key('reviewLogin.dialog.save'),
          onPressed: _labelPattern.hasMatch(_label.text.trim()) && _codePattern.hasMatch(_code.text.trim())
              ? _submit
              : null,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
