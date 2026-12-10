import 'dart:convert';

import 'package:debug_panel_dio/debug_panel_dio.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

/// Shows Firebase Analytics events in the Network list of `debug_panel_dio`.
///
/// The Firebase SDK sends events in its own batched format, so each event is
/// shown as the GA4 Measurement Protocol request that carries the same data.
/// Its params are the ones passed to `logEvent`, plus the ones the SDK adds
/// on its own, under the names a web stream sends them: `platform`,
/// `screen_name`, `screen_class` and `session_id`. The cURL posts that body
/// to the validation server by default, which checks the payload and records
/// nothing. Set `GA_API_SECRET` in the shell first.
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

  /// `FirebaseAnalytics.instance.getSessionId`. Read for each event, since
  /// a new session starts after 30 minutes in the background.
  static Future<int?> Function()? sessionId;

  /// The screen class the SDK adds when a `screen_view` has none: the
  /// Activity on Android, the root view controller on iOS.
  static String? defaultScreenClass;

  /// Where the cURL posts; use `/mp/collect` to record the event for real.
  static Uri endpoint = Uri.parse(
    'https://www.google-analytics.com/debug/mp/collect',
  );

  static Future<void> _pending = Future<void>.value();
  static String? _screen;
  static String? _screenClass;

  /// Forgets the current screen (tests).
  static void reset() {
    _screen = null;
    _screenClass = null;
  }

  /// Records one event as it was passed to `FirebaseAnalytics.logEvent`.
  /// Never throws, so it can't break the app's own analytics call.
  static void logEvent(String name, [Map<String, Object?>? parameters]) {
    if (!enabled) return;
    try {
      final time = DateTime.now();
      final params = sdkParams(name, parameters);
      final readSession = sessionId;
      if (readSession == null) {
        _add(name, params, time);
        return;
      }
      // Platform channel calls answer in order, so rows keep event order.
      final added = readSession().then(
        (id) => _add(name, <String, Object?>{
          ...params,
          if (id != null && !params.containsKey('session_id')) 'session_id': id,
        }, time),
        onError: (Object e) {
          _warn(name, e);
          _add(name, params, time);
        },
      );
      _pending = Future.wait<void>(<Future<void>>[_pending, added]);
    } catch (e) {
      _warn(name, e);
    }
  }

  /// Resolves once every event logged so far is in the Network list.
  static Future<void> flush() => _pending;

  static void _warn(String name, Object e) {
    assert(() {
      // ignore: avoid_print
      print('DebugPanelAnalytics: $name not shown: $e');
      return true;
    }());
  }

  /// [parameters] plus what the SDK adds to the event, without
  /// `session_id`. Like the SDK, a `screen_view` sets the current screen,
  /// which every later event carries. Values the app passed win.
  static Map<String, Object?> sdkParams(
    String name,
    Map<String, Object?>? parameters,
  ) {
    if (name == 'screen_view') {
      _screen = parameters?['screen_name']?.toString();
      _screenClass =
          parameters?['screen_class']?.toString() ?? defaultScreenClass;
    }
    return <String, Object?>{
      'platform': defaultTargetPlatform.name.toLowerCase(),
      if (_screen != null) 'screen_name': _screen,
      if (_screenClass != null) 'screen_class': _screenClass,
      ...?parameters,
    };
  }

  static void _add(String name, Map<String, Object?> params, DateTime time) {
    final body = measurementProtocolBody(name, params, time: time);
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
