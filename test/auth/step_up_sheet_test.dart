import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:neoauth_console/core/router.dart';
import 'package:neoauth_console/features/auth/step_up.dart';

void main() {
  testWidgets('the step-up sheet opens from the root navigator (no widget context)', (tester) async {
    final router = GoRouter(
      navigatorKey: rootNavigatorKey,
      routes: [GoRoute(path: '/', builder: (_, _) => const Scaffold(body: Text('home')))],
    );
    await tester.pumpWidget(ProviderScope(child: MaterialApp.router(routerConfig: router)));
    await tester.pumpAndSettle();

    final context = rootNavigatorKey.currentContext;
    expect(context, isNotNull);
    // ignore: unawaited_futures
    showStepUpSheet(context!);
    await tester.pumpAndSettle();
    expect(find.text("Confirm it's you"), findsOneWidget);
  });
}
