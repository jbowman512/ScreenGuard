import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:screenguard/api/screenguard_api.dart';
import 'package:screenguard/screens/site_blocked_screen.dart';

void main() {
  testWidgets('shows label and rule, offers dashboard, no escape hatches',
      (tester) async {
    final api = ScreenGuardApi.forGui();
    await tester.pumpWidget(
      Provider<ScreenGuardApi>.value(
        value: api,
        child: const MaterialApp(
          home: SiteBlockedScreen(label: 'bad.example', rule: 'domain_block'),
        ),
      ),
    );
    expect(find.text('Site Blocked'), findsOneWidget);
    expect(find.textContaining('bad.example'), findsOneWidget);
    expect(find.text('Blocked domain'), findsOneWidget);
    expect(find.text('Back to Dashboard'), findsOneWidget);
    // No escape hatches: no +15 min, no close app.
    expect(find.text('+15 Min'), findsNothing);
    expect(find.text('Close App'), findsNothing);
  });

  testWidgets('maps unknown rule to the Content filter fallback',
      (tester) async {
    final api = ScreenGuardApi.forGui();
    await tester.pumpWidget(
      Provider<ScreenGuardApi>.value(
        value: api,
        child: const MaterialApp(
          home: SiteBlockedScreen(label: 'bad.example', rule: 'mystery'),
        ),
      ),
    );
    expect(find.text('Content filter'), findsOneWidget);
    expect(find.text('mystery'), findsNothing);
  });
}
