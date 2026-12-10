import 'dart:convert';

import 'package:debug_panel_dio/debug_panel_dio.dart';
import 'package:dio/dio.dart';

/// Shows Firebase Analytics events in the Network list of `debug_panel_dio`.
///
/// The Firebase SDK sends events in its own batched format, so each event is
/// shown as the GA4 Measurement Protocol request that carries the same data.
/// Its cURL posts to the validation server by default, which checks the
/// payload and records nothing. Set `GA_API_SECRET` in the shell first.
class DebugPanelAnalytics {
  DebugPanelAnalytics._();

  /// The tag on event rows and the name of their show/hide switch.
  static const String source = 'GA4';

  /// Off by default, so [logEvent] costs nothing when the panel is off.
  static bool enabled = false;

  /// `Firebase.app().options.appId`.
  static String? firebaseAppId;

  /// `FirebaseAnalytics.instance.appInstanceId`.
  static String? appInstanceId;

  /// The id passed to `FirebaseAnalytics.setUserId`.
  static String? userId;

  /// Where the cURL posts; use `/mp/collect` to record the event for real.
  static Uri endpoint = Uri.parse(
    'https://www.google-analytics.com/debug/mp/collect',
  );

  /// Records one event as it was passed to `FirebaseAnalytics.logEvent`.
  /// Never throws, so it can't break the app's own analytics call.
  static void logEvent(String name, [Map<String, Object?>? parameters]) {
    if (!enabled) return;
    try {
      _log(name, parameters);
    } catch (e) {
      assert(() {
        // ignore: avoid_print
        print('DebugPanelAnalytics: $name not shown: $e');
        return true;
      }());
    }
  }

  static void _log(String name, Map<String, Object?>? parameters) {
    final body = measurementProtocolBody(
      name,
      parameters,
      time: DateTime.now(),
    );
    final url = endpoint.replace(
      queryParameters: <String, String>{
        'firebase_app_id': firebaseAppId ?? 'FIREBASE_APP_ID',
        'api_secret': 'API_SECRET',
      },
    );
    addExternalRequest(
      RequestOptions(
        method: 'POST',
        path: '$url',
        contentType: Headers.jsonContentType,
        headers: <String, dynamic>{
          Headers.contentTypeHeader: Headers.jsonContentType,
        },
        data: body,
      ),
      ExternalRequest(
        source: source,
        title: name,
        status: 'Logged',
        curl: curl(body),
      ),
    );
  }

  /// The Measurement Protocol body for one event (Firebase stream).
  static Map<String, Object?> measurementProtocolBody(
    String name,
    Map<String, Object?>? parameters, {
    required DateTime time,
  }) => <String, Object?>{
    'app_instance_id': appInstanceId ?? 'APP_INSTANCE_ID',
    if (userId != null) 'user_id': userId,
    'timestamp_micros': time.microsecondsSinceEpoch,
    'events': <Object?>[
      <String, Object?>{
        'name': name,
        'params': <String, Object?>{...?parameters},
      },
    ],
  };

  /// A cURL that posts [body] to [endpoint], reading the API secret from
  /// `$GA_API_SECRET` so it never sits in the app or the clipboard.
  static String curl(Map<String, Object?> body) {
    final appId = Uri.encodeQueryComponent(firebaseAppId ?? 'FIREBASE_APP_ID');
    final url = '${endpoint.origin}${endpoint.path}';
    return <String>[
      'curl -X POST "$url?firebase_app_id=$appId&api_secret=\$GA_API_SECRET"',
      "-H 'Content-Type: application/json'",
      // NaN, dates and other values JSON can't hold are sent as text.
      '--data-raw ${_quote(jsonEncode(body, toEncodable: (v) => '$v'))}',
    ].join(' \\\n  ');
  }

  static String _quote(String value) => "'${value.replaceAll("'", r"'\''")}'";
}
