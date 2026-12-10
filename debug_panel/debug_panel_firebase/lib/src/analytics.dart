import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:debug_panel_dio/debug_panel_dio.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:dio/dio.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// Shows Firebase Analytics events in the Network list of `debug_panel_dio`.
///
/// The Firebase SDK sends events in its own batched format, so each event is
/// shown as the GA4 Measurement Protocol request that carries the same data.
/// Its cURL posts to the validation server by default, which checks the
/// payload and records nothing. Set `GA_API_SECRET` in the shell first.
///
/// The shown body also has a `firebase_sdk` block: what the SDK adds to the
/// event on its own (screen, session, app and device), named as in the
/// BigQuery export. The cURL leaves that block out.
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

  /// App and device fields the SDK adds to every batch. Read once.
  static Future<Map<String, Object?>> Function() loadAppInfo = _appInfo;

  /// Where the cURL posts; use `/mp/collect` to record the event for real.
  static Uri endpoint = Uri.parse(
    'https://www.google-analytics.com/debug/mp/collect',
  );

  static Future<Map<String, Object?>>? _appInfoFuture;
  static Future<void> _pending = Future<void>.value();
  static String? _screen;
  static String? _screenClass;
  static String? _previousScreen;
  static String? _previousScreenClass;

  /// Forgets the tracked screen and the cached app info (tests).
  static void reset() {
    _screen = null;
    _screenClass = null;
    _previousScreen = null;
    _previousScreenClass = null;
    _appInfoFuture = null;
  }

  /// Records one event as it was passed to `FirebaseAnalytics.logEvent`.
  /// Never throws, so it can't break the app's own analytics call.
  static void logEvent(String name, [Map<String, Object?>? parameters]) {
    if (!enabled) return;
    try {
      _log(name, parameters);
    } catch (e) {
      _warn(name, e);
    }
  }

  /// Resolves once the `firebase_sdk` block of every row so far is filled.
  static Future<void> flush() => _pending;

  static void _warn(String name, Object e) {
    assert(() {
      // ignore: avoid_print
      print('DebugPanelAnalytics: $name not shown: $e');
      return true;
    }());
  }

  /// The screen fields the SDK adds to [name]. Like the SDK, a
  /// `screen_view` makes its `screen_name` the current screen.
  static Map<String, Object?> _trackScreen(
    String name,
    Map<String, Object?>? parameters,
  ) {
    final isScreenView = name == 'screen_view';
    if (isScreenView) {
      _previousScreen = _screen;
      _previousScreenClass = _screenClass;
      _screen = parameters?['screen_name']?.toString();
      _screenClass =
          parameters?['screen_class']?.toString() ?? defaultScreenClass;
    }
    return <String, Object?>{
      'firebase_event_origin': 'app',
      if (_screen != null) 'firebase_screen': _screen,
      if (_screenClass != null) 'firebase_screen_class': _screenClass,
      if (isScreenView && _previousScreen != null)
        'firebase_previous_screen': _previousScreen,
      if (isScreenView && _previousScreenClass != null)
        'firebase_previous_class': _previousScreenClass,
    };
  }

  static void _log(String name, Map<String, Object?>? parameters) {
    final time = DateTime.now();
    final screen = _trackScreen(name, parameters);
    final body = measurementProtocolBody(name, parameters, time: time);
    // Filled in place once the session id and app info are read, so the
    // row shows at once and in the order the events were logged.
    final sdk = <String, Object?>{'event_params': screen};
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
        data: <String, Object?>{...body, 'firebase_sdk': sdk},
      ),
      ExternalRequest(
        source: source,
        title: name,
        status: 'Logged',
        curl: curl(body),
      ),
    );
    final fill = _fill(sdk, screen).catchError((Object e) => _warn(name, e));
    _pending = Future.wait<void>(<Future<void>>[_pending, fill]);
  }

  static Future<void> _fill(
    Map<String, Object?> sdk,
    Map<String, Object?> screen,
  ) async {
    final session = await sessionId?.call();
    final app = await (_appInfoFuture ??= loadAppInfo());
    sdk.addAll(sdkFields(screen: screen, session: session, app: app));
  }

  /// What the SDK adds to the event beyond its own parameters.
  static Map<String, Object?> sdkFields({
    required Map<String, Object?> screen,
    required int? session,
    required Map<String, Object?> app,
  }) => <String, Object?>{
    'event_params': <String, Object?>{
      ...screen,
      if (session != null) 'ga_session_id': session,
    },
    ...app,
  };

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

  static Future<Map<String, Object?>> _appInfo() async {
    final package = await PackageInfo.fromPlatform();
    final device = <String, Object?>{
      'operating_system': Platform.isIOS ? 'iOS' : 'Android',
      'language': PlatformDispatcher.instance.locale.toLanguageTag(),
    };
    final info = DeviceInfoPlugin();
    if (Platform.isAndroid) {
      final android = await info.androidInfo;
      device
        ..['operating_system_version'] = android.version.release
        ..['mobile_brand_name'] = android.brand
        ..['mobile_model_name'] = android.model;
    } else if (Platform.isIOS) {
      final ios = await info.iosInfo;
      device
        ..['operating_system_version'] = ios.systemVersion
        ..['mobile_brand_name'] = 'Apple'
        ..['mobile_model_name'] = ios.utsname.machine;
    }
    return <String, Object?>{
      'platform': Platform.operatingSystem.toUpperCase(),
      'app_info': <String, Object?>{
        'id': package.packageName,
        'version': package.version,
        'build': package.buildNumber,
      },
      'device': device,
    };
  }
}
