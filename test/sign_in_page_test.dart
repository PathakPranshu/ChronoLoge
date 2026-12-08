import 'package:chronologe/core/widgets/journal_cover.dart';
import 'package:chronologe/features/authentication/viewmodels/authentication_view_model.dart';
import 'package:chronologe/features/authentication/views/authentication_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('sign-in shows the logo and opens forgot password', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authenticatedUserProvider.overrideWith((ref) => Stream.value(null)),
        ],
        child: const MaterialApp(home: AuthenticationPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('ChronoLoge logo'), findsOneWidget);
    expect(find.byType(JournalCover), findsNothing);
    expect(find.text('Welcome back'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Email'),
      'alex@example.com',
    );
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();

    expect(find.text('Reset your password'), findsOneWidget);
    // The email already typed carries over.
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      'alex@example.com',
    );

    // Registering has no "Forgot password?" link.
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Register'));
    await tester.pumpAndSettle();
    expect(find.text('Forgot password?'), findsNothing);
    expect(find.text('Create your account'), findsOneWidget);
  });
}
