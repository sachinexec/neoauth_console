import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme.dart';
import '../../../shared/widgets/async_value_view.dart';
import '../../../shared/widgets/common.dart';
import '../billing_models.dart';
import '../billing_repository.dart';

/// Package identifiers: what the app asks for (`monthly`, `yearly`, ...).
final billingPackageIdentifierPattern = RegExp(r'^[a-z0-9][a-z0-9_$-]{0,63}$');

const _maxPackages = 20;

/// A name for a package of [product], from what it sells: `monthly`, `yearly`,
/// `lifetime`, else its slug. Never one of [taken].
String suggestPackageIdentifier(BillingProduct product, Set<String> taken) {
  final days = product.periodDays ?? 0;
  final base = product.kind == ProductKind.lifetime
      ? 'lifetime'
      : switch (days) {
          7 => 'weekly',
          >= 28 && <= 31 => 'monthly',
          >= 89 && <= 92 => 'three_month',
          >= 180 && <= 184 => 'six_month',
          >= 365 && <= 366 => 'yearly',
          _ => product.slug,
        };
  if (!taken.contains(base)) return base;
  for (var n = 2;; n++) {
    final candidate = '${base}_$n';
    if (!taken.contains(candidate)) return candidate;
  }
}

typedef OfferingPackageInput = ({String identifier, String product});

typedef OfferingInput = ({
  String key,
  String name,
  bool active,
  bool makeCurrent,
  List<OfferingPackageInput> packages,
});

/// Create (when [editing] is null) or edit an offering.
Future<OfferingInput?> showOfferingEditor(
  BuildContext context, {
  required List<BillingProduct> products,
  required bool hasCurrent,
  BillingOffering? editing,
}) => showDialog<OfferingInput>(
  context: context,
  builder: (_) => _OfferingDialog(products: products, hasCurrent: hasCurrent, editing: editing),
);

/// Adds an offering, optionally making it current in the same step.
Future<void> createOfferingFlow(BuildContext context, WidgetRef ref, String slug) async {
  final products = ref.read(billingProductsProvider(slug)).value ?? const <BillingProduct>[];
  final offerings = ref.read(billingOfferingsProvider(slug)).value ?? const <BillingOffering>[];
  final input = await showOfferingEditor(
    context,
    products: products,
    hasCurrent: offerings.any((o) => o.isCurrent),
  );
  if (input == null || !context.mounted) return;
  final repo = ref.read(billingRepositoryProvider);
  await runAction(
    context,
    () async {
      final created = await repo.createOffering(slug, key: input.key, name: input.name, packages: input.packages);
      if (input.makeCurrent) await repo.setCurrentOffering(slug, created.key);
      return created;
    },
    success: input.makeCurrent ? 'Offering created and set as current' : 'Offering created',
  );
  // Even when making it current failed, the offering now exists.
  ref.invalidate(billingOfferingsProvider(slug));
}

Future<void> editOfferingFlow(BuildContext context, WidgetRef ref, String slug, BillingOffering offering) async {
  final products = ref.read(billingProductsProvider(slug)).value ?? const <BillingProduct>[];
  final input = await showOfferingEditor(context, products: products, hasCurrent: true, editing: offering);
  if (input == null || !context.mounted) return;
  final saved = await runAction(
    context,
    () => ref
        .read(billingRepositoryProvider)
        .replaceOffering(slug, offering.key, name: input.name, packages: input.packages, active: input.active),
    success: 'Saved',
  );
  if (saved != null) ref.invalidate(billingOfferingsProvider(slug));
}

/// Makes [offering] the one apps sell. Switching from another current offering
/// asks first, since every user sees the change at once.
Future<void> makeCurrentFlow(
  BuildContext context,
  WidgetRef ref,
  String slug,
  BillingOffering offering,
  List<BillingOffering> all,
) async {
  final previous = all.where((o) => o.isCurrent).firstOrNull;
  if (previous != null) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Make "${offering.name}" current?'),
        content: Text(
          'Apps will sell "${offering.name}" instead of "${previous.name}" from now on, '
          'except users in a running experiment.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Switch')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
  }
  await runAction(
    context,
    () => ref.read(billingRepositoryProvider).setCurrentOffering(slug, offering.key),
    success: '"${offering.name}" is now current',
  );
  ref.invalidate(billingOfferingsProvider(slug));
}

/// The offerings of an app, with which one is current. Apps sell only the
/// current offering, so the section says so loudly when there is none.
class BillingOfferingsSection extends ConsumerWidget {
  const BillingOfferingsSection({super.key, required this.slug});
  final String slug;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canEdit = ref.watch(billingRoleProvider).canEdit;
    final offerings = ref.watch(billingOfferingsProvider(slug));
    final products = ref.watch(billingProductsProvider(slug));
    final productList = products.value ?? const <BillingProduct>[];
    return SectionCard(
      title: 'Offerings',
      subtitle: 'The packages your paywall sells. The app shows its current offering and nothing else.',
      trailing: canEdit && products.hasValue
          ? FilledButton.icon(
              onPressed: productList.isEmpty ? null : () => createOfferingFlow(context, ref, slug),
              icon: const Icon(Icons.add),
              label: const Text('New offering'),
            )
          : null,
      child: AsyncValueView(
        value: offerings,
        onRetry: () => ref.invalidate(billingOfferingsProvider(slug)),
        data: (list) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (list.isEmpty)
              _Notice(
                tone: ChipTone.warning,
                icon: Icons.warning_amber_rounded,
                text: productList.isEmpty
                    ? 'No offerings yet. Add a product first, then create an offering: apps have nothing to sell until one is current.'
                    : 'No offerings yet. Apps have nothing to sell until you create one and make it current.',
              )
            else if (!list.any((o) => o.isCurrent))
              const _Notice(
                tone: ChipTone.warning,
                icon: Icons.warning_amber_rounded,
                text:
                    'No offering is current, so apps are offered nothing and the paywall is empty. '
                    'Choose one below and press Make current.',
              ),
            for (final o in list)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: _OfferingCard(
                  offering: o,
                  products: productList,
                  canEdit: canEdit,
                  onEdit: () => editOfferingFlow(context, ref, slug, o),
                  onMakeCurrent: () => makeCurrentFlow(context, ref, slug, o, list),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.tone, required this.icon, required this.text});
  final ChipTone tone;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final (bg, fg) = switch (tone) {
      ChipTone.warning => (s.warningContainer, s.onWarningContainer),
      _ => (s.secondaryContainer, s.onSecondaryContainer),
    };
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: fg),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: TextStyle(color: fg))),
        ],
      ),
    );
  }
}

class _OfferingCard extends StatelessWidget {
  const _OfferingCard({
    required this.offering,
    required this.products,
    required this.canEdit,
    required this.onEdit,
    required this.onMakeCurrent,
  });

  final BillingOffering offering;
  final List<BillingProduct> products;
  final bool canEdit;
  final VoidCallback onEdit;
  final VoidCallback onMakeCurrent;

  bool _inactive(String productSlug) => products.any((p) => p.slug == productSlug && !p.active);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canMakeCurrent = canEdit && !offering.isCurrent && offering.active;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(offering.name, style: theme.textTheme.titleSmall)),
                if (canEdit)
                  IconButton(
                    tooltip: 'Edit ${offering.name}',
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: onEdit,
                  ),
              ],
            ),
            SelectableText(offering.key, style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace')),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (offering.isCurrent)
                  const StatusChip(label: 'Current', tone: ChipTone.success, icon: Icons.check_circle_outline)
                else
                  const StatusChip(label: 'Not current'),
                if (!offering.active) const StatusChip(label: 'Inactive', tone: ChipTone.warning),
                if (canMakeCurrent)
                  OutlinedButton(
                    key: Key('offering.makeCurrent.${offering.key}'),
                    onPressed: onMakeCurrent,
                    child: const Text('Make current'),
                  ),
              ],
            ),
            if (!offering.active && !offering.isCurrent)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Switch it on in Edit before it can be made current.',
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
            const SizedBox(height: 8),
            for (final p in offering.packages)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.inventory_2_outlined, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${p.identifier} → ${p.product.name}', style: theme.textTheme.bodyMedium),
                          Text(
                            'Apple: ${p.product.appleProductId ?? '—'} · Google: ${p.product.googleProductId ?? '—'}',
                            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                          ),
                          if (_inactive(p.product.slug))
                            Text(
                              'This product is inactive, so apps do not see it.',
                              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onWarningContainer),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PackageRow {
  _PackageRow(String identifier, this.product) : id = TextEditingController(text: identifier), n = _rowCount++;
  static var _rowCount = 0;

  /// Stable for the row's life, so fields keep their state when rows move.
  final int n;
  final TextEditingController id;
  String? product;
}

class _OfferingDialog extends StatefulWidget {
  const _OfferingDialog({required this.products, required this.hasCurrent, this.editing});
  final List<BillingProduct> products;
  final bool hasCurrent;
  final BillingOffering? editing;

  @override
  State<_OfferingDialog> createState() => _OfferingDialogState();
}

class _OfferingDialogState extends State<_OfferingDialog> {
  final _form = GlobalKey<FormState>();
  late final _key = TextEditingController(text: widget.editing?.key);
  late final _name = TextEditingController(text: widget.editing?.name);
  late bool _active = widget.editing?.active ?? true;
  late bool _makeCurrent = !widget.hasCurrent;
  late final List<_PackageRow> _rows = [
    for (final p in widget.editing?.packages ?? const <BillingOfferingPackage>[])
      _PackageRow(p.identifier, p.product.slug),
  ];
  String? _packagesError;

  bool get _editing => widget.editing != null;

  @override
  void initState() {
    super.initState();
    // A new offering starts with every active product in it: usually that is the paywall.
    if (!_editing && _rows.isEmpty) _addAll();
  }

  @override
  void dispose() {
    _key.dispose();
    _name.dispose();
    for (final r in _rows) {
      r.id.dispose();
    }
    super.dispose();
  }

  Set<String> get _takenIds => {for (final r in _rows) r.id.text.trim()};

  BillingProduct? _product(String? slug) => widget.products.where((p) => p.slug == slug).firstOrNull;

  void _addAll() {
    final used = {for (final r in _rows) r.product};
    final taken = _takenIds;
    for (final p in widget.products.where((p) => p.active && !used.contains(p.slug))) {
      final id = suggestPackageIdentifier(p, taken);
      taken.add(id);
      _rows.add(_PackageRow(id, p.slug));
    }
  }

  void _move(int index, int by) {
    final to = index + by;
    if (to < 0 || to >= _rows.length) return;
    setState(() => _rows.insert(to, _rows.removeAt(index)));
  }

  String? _checkPackages() {
    if (_rows.isEmpty) return 'Add at least one package.';
    final seen = <String>{};
    for (final r in _rows) {
      final id = r.id.text.trim();
      if (!billingPackageIdentifierPattern.hasMatch(id)) {
        return 'Package names use lowercase letters, digits, _ - \$ (up to 64).';
      }
      if (!seen.add(id)) return 'Two packages are named "$id". Names must be unique.';
      if (r.product == null) return 'Choose a product for "$id".';
    }
    return null;
  }

  void _submit() {
    final formOk = _form.currentState!.validate();
    final error = _checkPackages();
    setState(() => _packagesError = error);
    if (!formOk || error != null) return;
    Navigator.of(context).pop((
      key: (widget.editing?.key ?? _key.text).trim(),
      name: _name.text.trim(),
      active: _active,
      makeCurrent: !_editing && _makeCurrent && _active,
      packages: [for (final r in _rows) (identifier: r.id.text.trim(), product: r.product!)],
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(_editing ? 'Edit offering' : 'New offering'),
      // bottom-inset-ok: dialog content, not the bottom edge of the window
      content: SingleChildScrollView(
        child: SizedBox(
          width: double.maxFinite,
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  key: const Key('offering.name'),
                  controller: _name,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'Name', hintText: 'Launch'),
                  validator: (v) {
                    final t = (v ?? '').trim();
                    return t.isEmpty || t.length > 100 ? 'Enter a name (up to 100 characters)' : null;
                  },
                ),
                const SizedBox(height: 16),
                TextFormField(
                  key: const Key('offering.key'),
                  controller: _key,
                  enabled: !_editing,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: 'Key',
                    hintText: 'default',
                    helperText: _editing ? 'Cannot be changed.' : 'Stable id. Lowercase, no spaces.',
                  ),
                  validator: (v) =>
                      _editing || billingSlugPattern.hasMatch((v ?? '').trim())
                      ? null
                      : 'Lowercase letters, digits, _ - (up to 64)',
                ),
                const SizedBox(height: 16),
                Text('Packages', style: theme.textTheme.labelLarge),
                const SizedBox(height: 4),
                Text(
                  'Each package is a product under the name your app asks for. They show in this order.',
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                for (var i = 0; i < _rows.length; i++) _packageRow(i),
                if (_packagesError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(_packagesError!, style: TextStyle(color: theme.colorScheme.error)),
                  ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _rows.length >= _maxPackages
                          ? null
                          : () => setState(() => _rows.add(_PackageRow('', null))),
                      icon: const Icon(Icons.add),
                      label: const Text('Add package'),
                    ),
                    TextButton(
                      onPressed: () => setState(_addAll),
                      child: const Text('Add all products'),
                    ),
                  ],
                ),
                if (_editing)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Active'),
                    subtitle: const Text('An inactive offering cannot be current.'),
                    value: _active,
                    onChanged: (v) => setState(() => _active = v),
                  )
                else
                  CheckboxListTile(
                    key: const Key('offering.makeCurrent'),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _makeCurrent,
                    title: const Text('Make this the current offering'),
                    subtitle: Text(
                      widget.hasCurrent
                          ? 'Apps would switch to it straight away.'
                          : 'Apps only sell the current offering, and none is set yet.',
                    ),
                    onChanged: (v) => setState(() => _makeCurrent = v ?? false),
                  ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: Text(_editing ? 'Save' : 'Create')),
      ],
    );
  }

  Widget _packageRow(int i) {
    final row = _rows[i];
    final theme = Theme.of(context);
    final product = _product(row.product);
    return Card(
      key: ObjectKey(row),
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              key: Key('package.id.${row.n}'),
              controller: row.id,
              autocorrect: false,
              decoration: const InputDecoration(labelText: 'Package name', hintText: 'monthly'),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: Key('package.product.${row.n}'),
              initialValue: row.product,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Product'),
              items: [
                for (final p in widget.products)
                  DropdownMenuItem(
                    value: p.slug,
                    child: Text('${p.name} · ${p.slug}', overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) => setState(() {
                row.product = v;
                // An unnamed package takes the name its product suggests.
                if (row.id.text.trim().isEmpty && v != null) {
                  final p = _product(v);
                  if (p != null) row.id.text = suggestPackageIdentifier(p, _takenIds);
                }
              }),
            ),
            if (product != null && !product.active)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'Inactive product: apps will not see this package.',
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onWarningContainer),
                ),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                children: [
                  IconButton(
                    tooltip: 'Move up',
                    icon: const Icon(Icons.arrow_upward),
                    onPressed: i == 0 ? null : () => _move(i, -1),
                  ),
                  IconButton(
                    tooltip: 'Move down',
                    icon: const Icon(Icons.arrow_downward),
                    onPressed: i == _rows.length - 1 ? null : () => _move(i, 1),
                  ),
                  IconButton(
                    tooltip: 'Remove package',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => setState(() => _rows.removeAt(i).id.dispose()),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
