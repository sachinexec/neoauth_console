import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neoauth_console/core/api/api_client.dart';
import 'package:neoauth_console/core/auth/auth_providers.dart';
import 'package:neoauth_console/features/apps/models/app_models.dart';
import 'package:neoauth_console/features/apps/widgets/review_login_section.dart';

import '../helpers.dart';

Map<String, dynamic> _appJson({String? email, List<String> labels = const []}) => {
  ...fixture('app_detail'),
  'review_login_email': email,
  'review_login_configured': email != null && labels.isNotEmpty,
  'review_login_labels': labels,
};

void main() {
  late FakeAdapter adapter;
  late Map<String, Object?> bodies;
  late String role;
  // Server state the fake answers from.
  late String? email;
  late List<String> labels;

  List<String> calls() => [for (final r in adapter.requests) '${r.method} ${r.path}'];

  setUp(() {
    bodies = {};
    role = 'admin';
    email = null;
    labels = [];
    adapter = FakeAdapter()
      ..handler = (o) {
        final key = '${o.method} ${o.path}';
        bodies[key] = o.data;
        const base = '/apps/sample-app/review-login';
        if (key == 'GET /me') return FakeReply(200, {...fixture('me'), 'role': role});
        if (key == 'GET /apps/sample-app') return FakeReply(200, _appJson(email: email, labels: labels));
        if (key == 'PUT $base') {
          final next = ((o.data as Map)['email'] as String).trim().toLowerCase();
          final removed = next == email ? <String>[] : [...labels];
          email = next;
          if (removed.isNotEmpty) labels = [];
          return FakeReply(200, {..._appJson(email: email, labels: labels), 'review_login_codes_removed': removed});
        }
        if (key == 'DELETE $base') {
          email = null;
          labels = [];
          return FakeReply(200, _appJson());
        }
        if (o.path.startsWith('$base/codes/')) {
          final label = o.path.split('/').last;
          if (o.method == 'PUT') labels = {...labels, label}.toList()..sort();
          if (o.method == 'DELETE') labels = labels.where((l) => l != label).toList();
          return FakeReply(200, _appJson(email: email, labels: labels));
        }
        return FakeReply(404, {'statusCode': 404, 'message': 'no route $key'});
      };
  });

  Future<void> pump(WidgetTester tester, AppModel app) async {
    await tester.binding.setSurfaceSize(const Size(900, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dio = Dio(BaseOptions(baseUrl: 'https://auth.test/admin'))..httpClientAdapter = adapter;
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          currentUserIdProvider.overrideWithValue('admin-1'),
          apiClientProvider.overrideWithValue(ApiClient(dio)),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: ReviewLoginSection(app: app)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  VoidCallback? onPressedOf(WidgetTester tester, Key key) {
    final self = tester.widget(find.byKey(key));
    if (self is ButtonStyleButton) return self.onPressed;
    return tester
        .widget<ButtonStyleButton>(
          find.descendant(of: find.byKey(key), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)).first,
        )
        .onPressed;
  }

  testWidgets('explains itself and is off by default', (tester) async {
    await pump(tester, AppModel.fromJson(_appJson()));
    expect(find.textContaining('For App Store and Google Play reviewers.'), findsOneWidget);
    expect(find.textContaining('no email is sent'), findsOneWidget);
    expect(find.text('Off'), findsOneWidget);
    expect(find.byKey(const Key('reviewLogin.clear')), findsNothing);
    // A code needs the address first.
    expect(onPressedOf(tester, const Key('reviewLogin.addCode')), isNull);
  });

  testWidgets('saves the email, then adds a store code shown once', (tester) async {
    await pump(tester, AppModel.fromJson(_appJson()));
    await tester.enterText(find.byKey(const Key('reviewLogin.email')), 'Reviewer@Example.com');
    await tester.pump();
    await tester.tap(find.byKey(const Key('reviewLogin.saveEmail')));
    await tester.pumpAndSettle();
    expect(bodies['PUT /apps/sample-app/review-login'], {'email': 'reviewer@example.com'});

    // The parent would rebuild with the fresh app; do that here.
    await pump(tester, AppModel.fromJson(_appJson(email: 'reviewer@example.com')));
    expect(find.textContaining('Add a code to turn it on'), findsOneWidget);
    await tester.tap(find.byKey(const Key('reviewLogin.addCode')));
    await tester.pumpAndSettle();

    // Quick pick for the label, Generate for the code.
    await tester.tap(find.byKey(const Key('reviewLogin.dialog.pick.apple')));
    await tester.tap(find.byKey(const Key('reviewLogin.dialog.generate')));
    await tester.pump();
    final code = tester.widget<TextFormField>(find.byKey(const Key('reviewLogin.dialog.code'))).controller!.text;
    expect(code, matches(RegExp(r'^\d{6}$')));
    await tester.tap(find.byKey(const Key('reviewLogin.dialog.save')));
    await tester.pumpAndSettle();
    expect(bodies['PUT /apps/sample-app/review-login/codes/apple'], {'code': code});

    // Shown once, in the one-time dialog, with the email and store beside it.
    expect(find.text('Code for apple saved'), findsOneWidget);
    await tester.tap(find.byTooltip('Reveal Code'));
    await tester.pump();
    expect(find.text(code), findsOneWidget);
    await tester.tap(find.text("I've saved it"));
    await tester.pumpAndSettle();
    expect(find.text(code), findsNothing);
  });

  testWidgets('the add dialog refuses bad labels, taken labels and bad codes', (tester) async {
    await pump(tester, AppModel.fromJson(_appJson(email: 'reviewer@example.com', labels: ['apple'])));
    await tester.tap(find.byKey(const Key('reviewLogin.addCode')));
    await tester.pumpAndSettle();
    // apple already has a code: no quick pick for it.
    expect(find.byKey(const Key('reviewLogin.dialog.pick.apple')), findsNothing);
    expect(find.byKey(const Key('reviewLogin.dialog.pick.google')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('reviewLogin.dialog.label')), 'Apple Store');
    await tester.enterText(find.byKey(const Key('reviewLogin.dialog.code')), '123456');
    await tester.pump();
    expect(onPressedOf(tester, const Key('reviewLogin.dialog.save')), isNull);

    await tester.enterText(find.byKey(const Key('reviewLogin.dialog.label')), 'apple');
    await tester.pump();
    await tester.tap(find.byKey(const Key('reviewLogin.dialog.save')));
    await tester.pump();
    expect(find.textContaining('already has a code'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('reviewLogin.dialog.label')), 'huawei');
    await tester.enterText(find.byKey(const Key('reviewLogin.dialog.code')), '12a4');
    await tester.pump();
    expect(onPressedOf(tester, const Key('reviewLogin.dialog.save')), isNull);
    expect(calls().where((c) => c.contains('/codes/')), isEmpty);
  });

  testWidgets('lists codes by label, never a code; replace and remove one', (tester) async {
    email = 'reviewer@example.com';
    labels = ['apple', 'google'];
    await pump(tester, AppModel.fromJson(_appJson(email: email, labels: labels)));
    expect(find.text('On for reviewer@example.com'), findsOneWidget);
    expect(find.byKey(const Key('reviewLogin.code.apple')), findsOneWidget);
    expect(find.byKey(const Key('reviewLogin.code.google')), findsOneWidget);
    expect(find.textContaining("can't be shown again"), findsNWidgets(2));

    // Replace keeps the label fixed.
    await tester.tap(find.byKey(const Key('reviewLogin.replace.google')));
    await tester.pumpAndSettle();
    expect(find.text('Replace the google code'), findsOneWidget);
    expect(tester.widget<TextFormField>(find.byKey(const Key('reviewLogin.dialog.label'))).enabled, isFalse);
    await tester.enterText(find.byKey(const Key('reviewLogin.dialog.code')), '424242');
    await tester.pump();
    await tester.tap(find.byKey(const Key('reviewLogin.dialog.save')));
    await tester.pumpAndSettle();
    expect(bodies['PUT /apps/sample-app/review-login/codes/google'], {'code': '424242'});
    await tester.tap(find.text("I've saved it"));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('reviewLogin.remove.apple')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove').last);
    await tester.pumpAndSettle();
    expect(calls(), contains('DELETE /apps/sample-app/review-login/codes/apple'));
    expect(find.text('Code for apple removed'), findsOneWidget);
  });

  testWidgets('changing the email warns that it removes all codes', (tester) async {
    email = 'reviewer@example.com';
    labels = ['apple', 'google'];
    await pump(tester, AppModel.fromJson(_appJson(email: email, labels: labels)));
    expect(find.text('Changing it removes all codes.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('reviewLogin.email')), 'new@example.com');
    await tester.pump();
    await tester.tap(find.byKey(const Key('reviewLogin.saveEmail')));
    await tester.pumpAndSettle();
    expect(find.textContaining('removes all codes (apple, google)'), findsOneWidget);
    await tester.tap(find.text('Change email'));
    await tester.pumpAndSettle();
    expect(bodies['PUT /apps/sample-app/review-login'], {'email': 'new@example.com'});
    expect(find.textContaining('Removed codes: apple, google'), findsOneWidget);
  });

  testWidgets('turn off clears everything', (tester) async {
    email = 'reviewer@example.com';
    labels = ['apple'];
    await pump(tester, AppModel.fromJson(_appJson(email: email, labels: labels)));
    await tester.tap(find.byKey(const Key('reviewLogin.clear')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Turn off').last);
    await tester.pumpAndSettle();
    expect(calls(), contains('DELETE /apps/sample-app/review-login'));
    expect(find.text('Store review login turned off'), findsOneWidget);
  });

  testWidgets('viewers see the labels but cannot change anything', (tester) async {
    role = 'viewer';
    await pump(tester, AppModel.fromJson(_appJson(email: 'reviewer@example.com', labels: ['apple'])));
    expect(find.text('On for reviewer@example.com'), findsOneWidget);
    expect(find.byKey(const Key('reviewLogin.code.apple')), findsOneWidget);
    expect(find.byKey(const Key('reviewLogin.email')), findsNothing);
    expect(find.byKey(const Key('reviewLogin.addCode')), findsNothing);
    expect(find.byKey(const Key('reviewLogin.remove.apple')), findsNothing);
  });
}
