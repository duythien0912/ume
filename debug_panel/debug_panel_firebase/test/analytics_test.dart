import 'dart:convert';

import 'package:debug_panel_core/debug_panel_core.dart';
import 'package:debug_panel_dio/debug_panel_dio.dart';
// ignore: implementation_imports
import 'package:debug_panel_dio/src/instances.dart';
import 'package:debug_panel_firebase/debug_panel_firebase.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Answers every Dio request with `200 {"ok":true}`.
class _OkAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    '{"ok":true}',
    200,
    headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>[Headers.jsonContentType],
    },
  );

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  String? clipboard;
  setUp(() {
    clipboard = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = (call.arguments as Map)['text'] as String?;
          }
          return null;
        });
    DebugPanelAnalytics.enabled = true;
    DebugPanelAnalytics.firebaseAppId = '1:123:android:abc';
    DebugPanelAnalytics.appInstanceId = 'f00d';
    DebugPanelAnalytics.userId = 'member-1';
    DebugPanelAnalytics.reset();
    DebugPanelAnalytics.defaultScreenClass = 'MainActivity';
    DebugPanelAnalytics.sessionId = () async => 1796721737;
    DebugPanelAnalytics.loadAppInfo = () async => <String, Object?>{
      'platform': 'ANDROID',
      'app_info': <String, Object?>{'id': 'com.example', 'version': '3.3.9'},
    };
  });

  tearDown(() {
    DebugPanelAnalytics.enabled = false;
  });

  test('cURL posts the event body to the validation server', () {
    final body = DebugPanelAnalytics.measurementProtocolBody(
      'purchase',
      <String, Object?>{'value': 12, 'currency': 'VND'},
      time: DateTime.fromMicrosecondsSinceEpoch(1700000000000000),
    );
    expect(body, <String, Object?>{
      'app_instance_id': 'f00d',
      'user_id': 'member-1',
      'timestamp_micros': 1700000000000000,
      'events': <Object?>[
        <String, Object?>{
          'name': 'purchase',
          'params': <String, Object?>{'value': 12, 'currency': 'VND'},
        },
      ],
    });
    final curl = DebugPanelAnalytics.curl(body);
    expect(
      curl,
      'curl -X POST "https://www.google-analytics.com/debug/mp/collect'
      '?firebase_app_id=1%3A123%3Aandroid%3Aabc&api_secret=\$GA_API_SECRET" \\\n'
      "  -H 'Content-Type: application/json' \\\n"
      "  --data-raw '${jsonEncode(body)}'",
    );
  });

  test('cURL escapes single quotes in params', () {
    final curl = DebugPanelAnalytics.curl(
      DebugPanelAnalytics.measurementProtocolBody(
        'search',
        <String, Object?>{'term': "it's"},
        time: DateTime(2026),
      ),
    );
    expect(curl, contains(r"it'\''s"));
  });

  test('values JSON cannot hold never throw into the caller', () {
    expect(
      () => DebugPanelAnalytics.logEvent('odd', <String, Object?>{
        'nan': double.nan,
        'at': DateTime(2026),
      }),
      returnsNormally,
    );
    final curl = DebugPanelAnalytics.curl(
      DebugPanelAnalytics.measurementProtocolBody(
        'odd',
        <String, Object?>{'nan': double.nan},
        time: DateTime(2026),
      ),
    );
    expect(curl, contains('"nan":"NaN"'));
  });

  test('shown body adds what the SDK attaches; the cURL leaves it out', () async {
    InspectorInstance.httpContainer.clearRequests();
    DebugPanelAnalytics.logEvent('screen_view', <String, Object?>{
      'screen_name': 'splash',
    });
    DebugPanelAnalytics.logEvent('screen_view', <String, Object?>{
      'screen_name': 'home',
      'screen_class': '/home',
    });
    DebugPanelAnalytics.logEvent('login', <String, Object?>{'method': 'otp'});
    await DebugPanelAnalytics.flush();

    // The list is newest first.
    final rows = InspectorInstance.httpContainer.requests.reversed.toList();
    Map<String, Object?> sdk(int i) =>
        (rows[i].requestOptions.data as Map)['firebase_sdk']
            as Map<String, Object?>;
    expect(rows.map((r) => externalRequestOf(r)!.title).toList(), <String>[
      'screen_view',
      'screen_view',
      'login',
    ]);
    expect(sdk(0)['event_params'], <String, Object?>{
      'firebase_event_origin': 'app',
      'firebase_screen': 'splash',
      'firebase_screen_class': 'MainActivity',
      'ga_session_id': 1796721737,
    });
    expect(sdk(1)['event_params'], <String, Object?>{
      'firebase_event_origin': 'app',
      'firebase_screen': 'home',
      'firebase_screen_class': '/home',
      'firebase_previous_screen': 'splash',
      'firebase_previous_class': 'MainActivity',
      'ga_session_id': 1796721737,
    });
    // Other events carry the current screen, not the previous one.
    expect(sdk(2)['event_params'], <String, Object?>{
      'firebase_event_origin': 'app',
      'firebase_screen': 'home',
      'firebase_screen_class': '/home',
      'ga_session_id': 1796721737,
    });
    expect(sdk(2)['platform'], 'ANDROID');
    expect(sdk(2)['app_info'], containsPair('version', '3.3.9'));
    final curl = externalRequestOf(rows[2])!.curl!;
    expect(curl, isNot(contains('firebase_sdk')));
    expect(curl, contains('"params":{"method":"otp"}'));
  });

  testWidgets('events show in Network, copy as cURL, and hide with GA4', (
    tester,
  ) async {
    final dio = Dio()..httpClientAdapter = _OkAdapter();
    await tester.pumpWidget(
      MaterialApp(
        theme: debugPanelTheme,
        home: Scaffold(body: DioInspector(dio: dio)),
      ),
    );

    // Start from an empty list: rows are kept app-wide, across tests too.
    if (tester.widget<TextButton>(find.byType(TextButton)).onPressed != null) {
      await tester.tap(find.text('Clear'));
      await tester.pump();
    }
    await tester.runAsync(() => dio.get<dynamic>('https://api.test/v1/me'));
    // Off: no row, so a production build without the panel pays nothing.
    DebugPanelAnalytics.enabled = false;
    DebugPanelAnalytics.logEvent('ignored');
    DebugPanelAnalytics.enabled = true;
    DebugPanelAnalytics.logEvent('purchase', <String, Object?>{
      'value': 12,
      'currency': 'VND',
    });
    await tester.pumpAndSettle();

    expect(find.text('https://api.test/v1/me'), findsOneWidget);
    expect(find.text('purchase'), findsOneWidget);
    expect(find.textContaining('Logged', findRichText: true), findsOneWidget);
    expect(find.text('ignored'), findsNothing);
    expect(find.text('2 requests'), findsOneWidget);

    // Open the event and copy its cURL.
    await tester.tap(find.text('purchase'));
    await tester.pumpAndSettle();
    expect(find.text('Options'), findsNothing);
    // The request body is open as soon as the row expands.
    expect(find.textContaining('"name": "purchase"', findRichText: true), findsOneWidget);
    await tester.tap(find.byTooltip('Copy as cURL').first);
    await tester.pump();
    expect(clipboard, startsWith('curl -X POST "https://www.google-analytics'));
    expect(clipboard, contains('"name":"purchase"'));

    // Copy everything about the event.
    await tester.tap(find.byTooltip('Copy request and response').first);
    await tester.pump();
    expect(clipboard, contains('Status: Logged'));
    expect(clipboard, contains('--- cURL ---'));
    await tester.pump(const Duration(seconds: 2));

    // The GA4 switch hides analytics rows and keeps the count honest.
    await tester.tap(find.byTooltip('Hide GA4 rows'));
    await tester.pumpAndSettle();
    expect(find.text('purchase'), findsNothing);
    expect(find.text('https://api.test/v1/me'), findsOneWidget);
    expect(find.text('1 requests · 1 hidden'), findsOneWidget);

    // Events logged while hidden stay hidden until switched back on.
    DebugPanelAnalytics.logEvent('login');
    await tester.pumpAndSettle();
    expect(find.text('login'), findsNothing);

    await tester.tap(find.byTooltip('Show GA4 rows'));
    await tester.pumpAndSettle();
    expect(find.text('purchase'), findsOneWidget);
    expect(find.text('login'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });
}
