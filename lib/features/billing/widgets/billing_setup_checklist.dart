import 'package:flutter/material.dart';

import '../../../core/theme.dart';

/// One step of getting an app ready to sell.
class BillingSetupStep {
  const BillingSetupStep({required this.title, required this.detail, required this.done, this.actionLabel, this.onAction});

  final String title;
  final String detail;
  final bool done;

  /// Offered only on the first unfinished step.
  final String? actionLabel;
  final VoidCallback? onAction;
}

/// "Set up billing": the steps an app needs before it can sell, in order, with
/// a button on the next one. Shown until every step is done.
class BillingSetupChecklist extends StatelessWidget {
  const BillingSetupChecklist({super.key, required this.steps});
  final List<BillingSetupStep> steps;

  bool get complete => steps.every((s) => s.done);

  @override
  Widget build(BuildContext context) {
    if (complete) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final next = steps.indexWhere((e) => !e.done);
    final doneCount = steps.where((e) => e.done).length;
    return Card(
      color: s.primaryContainer.withValues(alpha: 0.4),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(header: true, child: Text('Set up billing', style: theme.textTheme.titleMedium)),
            const SizedBox(height: 4),
            Text(
              '$doneCount of ${steps.length} done. Apps can sell once every step is finished.',
              style: theme.textTheme.bodySmall?.copyWith(color: s.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < steps.length; i++)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      steps[i].done ? Icons.check_circle : Icons.radio_button_unchecked,
                      color: steps[i].done ? s.onSuccessContainer : s.outline,
                      semanticLabel: steps[i].done ? 'Done' : 'To do',
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            steps[i].title,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: i == next ? FontWeight.w600 : FontWeight.w400,
                              decoration: steps[i].done ? TextDecoration.lineThrough : null,
                            ),
                          ),
                          if (!steps[i].done)
                            Text(
                              steps[i].detail,
                              style: theme.textTheme.bodySmall?.copyWith(color: s.onSurfaceVariant),
                            ),
                          if (i == next && steps[i].onAction != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: FilledButton.tonal(
                                key: const Key('setup.next'),
                                onPressed: steps[i].onAction,
                                child: Text(steps[i].actionLabel ?? 'Continue'),
                              ),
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
