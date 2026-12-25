import 'package:ad_skip/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const control = MethodChannel('ad_skip/control');
  const events = MethodChannel('ad_skip/events');

  setUp(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(control, (call) async {
      switch (call.method) {
        case 'isServiceEnabled':
          return false;
        case 'isServiceRunning':
          return false;
        case 'isAutoSkipEnabled':
          return true;
        case 'getSkippedCount':
          return 0;
        case 'getDebugLog':
          return <String>[];
        case 'isDebugLogEnabled':
          return false;
        default:
          return null;
      }
    });
    messenger.setMockMethodCallHandler(events, (call) async => null);
  });

  tearDown(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(control, null);
    messenger.setMockMethodCallHandler(events, null);
  });

  testWidgets('首页展示服务状态和开关', (tester) async {
    await tester.pumpWidget(const AdSkipApp());
    await tester.pump();

    expect(find.text('广告跳过'), findsOneWidget);
    expect(find.text('未开启'), findsOneWidget);
    expect(find.text('去开启'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '去开启'), findsOneWidget);
    expect(find.text('自动跳过开屏广告'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('记录诊断日志'), 300);
    await tester.pumpAndSettle();
    expect(find.text('诊断日志'), findsOneWidget);
    expect(find.text('记录诊断日志'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
