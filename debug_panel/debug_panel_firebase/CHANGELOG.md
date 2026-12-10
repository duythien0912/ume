## 1.0.1

- Event params also show what the Firebase SDK adds to the event, under the names a web stream sends: `platform`, `screen_name`, `screen_class` and `session_id`. The cURL sends the same body.
- New: `sessionId` (pass `FirebaseAnalytics.instance.getSessionId`) and `defaultScreenClass`.

## 1.0.0

- First release: Firebase Analytics events in the debug_panel_dio Network list, with a Measurement Protocol cURL.
