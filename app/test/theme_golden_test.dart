import 'package:climbcp/theme/app_theme.dart';
import 'package:climbcp/widgets/primitives.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('token values are locked', () {
    expect(AppColors.bg, const Color(0xFF0F1B2D));
    expect(AppColors.surface, const Color(0xFF172740));
    expect(AppColors.border, const Color(0xFF233757));
    expect(AppColors.fog, const Color(0xFFB8C4D6));
    expect(AppColors.text, const Color(0xFFF1F5F9));
    expect(AppColors.aqua, const Color(0xFF37E0D0));
  });

  testWidgets('primitives golden', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: _bundledFontTheme(),
      home: const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppButton(label: 'CONTINUE', onPressed: null),
              SizedBox(height: 8),
              AppChip(label: 'UNVERIFIED'),
              SizedBox(height: 8),
              AppCard(child: Text('CARD')),
              SizedBox(height: 8),
              AppBadge(label: 'AC'),
            ],
          ),
        ),
      ),
    ));
    await expectLater(find.byType(Scaffold), matchesGoldenFile('goldens/primitives.png'));
  });

  testWidgets('button lays out in a row with unbounded width', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: const Scaffold(
        body: Row(
          children: [
            Text('HANDLES'),
            AppButton(label: 'ADD HANDLE', onPressed: null),
          ],
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    final size = tester.getSize(find.byType(AppButton));
    expect(size.width.isFinite, isTrue);
    expect(size.height, 48);
  });
}

ThemeData _bundledFontTheme() {
  final theme = buildAppTheme();
  return theme.copyWith(
    textTheme: theme.textTheme.apply(fontFamily: 'Cousine'),
    primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: 'Cousine'),
  );
}
