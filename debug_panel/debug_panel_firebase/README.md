# debug_panel_firebase

Firebase Analytics events in the Network list of [`debug_panel_dio`](https://pub.dev/packages/debug_panel_dio).

- Each event shows as a `GA4` row with the event name and its parameters.
- The row holds the GA4 Measurement Protocol request that carries the same event. Copy it as cURL, or copy everything with Copy all.
- The `GA4` switch in the list header hides or shows event rows.

## Usage

```dart
PluginManager.instance.register(DioInspector(dio: dio));

DebugPanelAnalytics.enabled = true;
DebugPanelAnalytics.firebaseAppId = Firebase.app().options.appId;
DebugPanelAnalytics.appInstanceId = await FirebaseAnalytics.instance.appInstanceId;

// Next to each FirebaseAnalytics call:
DebugPanelAnalytics.logEvent(name, parameters);
DebugPanelAnalytics.userId = userId; // after setUserId
```

Leave `enabled` false when the panel is off, so logging costs nothing.

## The cURL

The Firebase SDK sends events in its own batched format, so the cURL replays the event through the Measurement Protocol instead. It posts to the validation server (`/debug/mp/collect`), which checks the payload and records nothing. Set `DebugPanelAnalytics.endpoint` to `/mp/collect` to record events for real.

The API secret (GA4 → Data streams → Measurement Protocol API secrets) is read from the shell, so it never sits in the app or the clipboard:

```bash
export GA_API_SECRET=...
```

## Credits

MIT license; see LICENSE.
