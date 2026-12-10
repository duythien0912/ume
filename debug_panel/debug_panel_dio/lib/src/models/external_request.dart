import 'package:dio/dio.dart';

import '../constants/constants.dart';
import '../instances.dart';

/// A request another tool recorded in the Network list without Dio, such as
/// an analytics event.
class ExternalRequest {
  const ExternalRequest({
    required this.source,
    required this.title,
    required this.status,
    this.curl,
  });

  /// The row's tag, and the name of its show/hide switch (e.g. "GA4").
  final String source;

  /// The row's title in place of the URL path (e.g. the event name).
  final String title;

  /// The row's status in place of an HTTP status (e.g. "Logged").
  final String status;

  /// The cURL to copy; null builds one from the request options.
  final String? curl;
}

/// Adds [request] to the Network list; [options] holds what it sends
/// (URL, headers, body).
void addExternalRequest(RequestOptions options, ExternalRequest request) {
  final now = DateTime.now().millisecondsSinceEpoch;
  options.extra
    ..[DIO_EXTRA_START_TIME] = now
    ..[DIO_EXTRA_END_TIME] = now
    ..[DIO_EXTRA_EXTERNAL] = request;
  InspectorInstance.httpContainer.addRequest(
    Response<dynamic>(requestOptions: options),
  );
}

/// The [ExternalRequest] behind [response], or null for a Dio request.
ExternalRequest? externalRequestOf(Response<dynamic> response) {
  final value = response.requestOptions.extra[DIO_EXTRA_EXTERNAL];
  return value is ExternalRequest ? value : null;
}
