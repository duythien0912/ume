import 'dart:async';

import 'package:flutter/material.dart';
import 'package:dio/dio.dart';
import 'package:debug_panel_core/debug_panel_core.dart';

import '../constants/extensions.dart';
import '../instances.dart';

import '../models/external_request.dart';
import '../models/request_text.dart';
import '../pluggable.dart';
import 'code_view.dart';

class DioPluggableState extends State<DioInspector> {
  /// The one request shown expanded; opening another collapses it.
  Response<dynamic>? _expanded;

  /// The list as it was when [_expanded] opened, so new requests don't push
  /// the open one away while it is being read.
  List<Response<dynamic>>? _frozen;

  @override
  void initState() {
    super.initState();
    InspectorInstance.httpContainer.addListener(_listener);
  }

  @override
  void dispose() {
    InspectorInstance.httpContainer.removeListener(_listener);
    super.dispose();
  }

  void _listener() {
    // Requests can land mid-frame; rebuild on the next microtask instead.
    Future.microtask(() {
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final container = InspectorInstance.httpContainer;
    final hidden = container.hiddenSources;
    bool shown(Response<dynamic> r) =>
        !hidden.contains(externalRequestOf(r)?.source);
    final all = container.requests;
    final visible = all.where(shown).toList();
    final requests = (_frozen ?? all).where(shown).toList();
    final waiting = visible.length - requests.length;
    final hiddenCount = all.length - visible.length;
    // Every source in the list, plus hidden ones so they can be shown again.
    // Sorted, so a switch doesn't move as rows from other sources arrive.
    final sources = <String>{
      for (final r in all) ?externalRequestOf(r)?.source,
      ...hidden,
    }.toList()..sort();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  <String>[
                    '${requests.length} requests',
                    if (waiting > 0) '$waiting new',
                    if (hiddenCount > 0) '$hiddenCount hidden',
                  ].join(' · '),
                  style: const TextStyle(
                    fontSize: 12,
                    color: DebugPanelColors.textMuted,
                  ),
                ),
              ),
              for (final source in sources)
                _SourceSwitch(
                  source: source,
                  shown: !hidden.contains(source),
                  onChanged: (show) {
                    setState(() => _expanded = _frozen = null);
                    container.setSourceHidden(source, !show);
                  },
                ),
              TextButton.icon(
                onPressed: all.isEmpty
                    ? null
                    : () {
                        setState(() => _expanded = _frozen = null);
                        container.clearRequests();
                      },
                icon: const Icon(Icons.delete_outline_rounded, size: 16),
                label: const Text('Clear'),
                style: TextButton.styleFrom(
                  foregroundColor: DebugPanelColors.text,
                  disabledForegroundColor: DebugPanelColors.border,
                  minimumSize: const Size(0, 28),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  textStyle: Theme.of(context).textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ),
            ],
          ),
        ),
        const Divider(),
        Expanded(
          child: requests.isEmpty
              ? EmptyHint(
                  hiddenCount > 0
                      ? 'Every request is hidden. Turn a switch on to see it.'
                      : 'No requests yet. Dio calls show up here.',
                  icon: Icons.wifi_tethering_rounded,
                )
              : ListView.separated(
                  padding: EdgeInsets.only(
                    bottom: MediaQuery.paddingOf(context).bottom + 8,
                  ),
                  itemCount: requests.length,
                  separatorBuilder: (_, __) => const Divider(),
                  itemBuilder: (_, int index) {
                    final response = requests[index];
                    final expanded = identical(response, _expanded);
                    return _RequestRow(
                      key: ObjectKey(response),
                      response: response,
                      expanded: expanded,
                      onTap: (rowContext) {
                        setState(() {
                          _expanded = expanded ? null : response;
                          _frozen = expanded ? null : List.of(all);
                        });
                        if (expanded) return;
                        // Bring the opened request to the top of the sheet.
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (rowContext.mounted) {
                            Scrollable.ensureVisible(
                              rowContext,
                              duration: const Duration(milliseconds: 200),
                            );
                          }
                        });
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _RequestRow extends StatelessWidget {
  const _RequestRow({
    super.key,
    required this.response,
    required this.expanded,
    required this.onTap,
  });

  final Response<dynamic> response;
  final bool expanded;
  final ValueChanged<BuildContext> onTap;

  @override
  Widget build(BuildContext context) {
    final text = RequestText.of(response);
    final external = text.external;
    final uri = text.uri;
    final start = response.startTime;
    final duration = external == null ? response.duration : null;
    final size = external == null ? text.responseBytes : text.requestBytes;
    return Container(
      decoration: BoxDecoration(
        color: expanded ? DebugPanelColors.surface : null,
        border: Border(
          left: BorderSide(
            color: expanded ? DebugPanelColors.accent : Colors.transparent,
            width: 2,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InkWell(
            onTap: () => onTap(context),
            onLongPress: () async => debugPanelCopy(
              context,
              await text.fullText(),
              message: 'Copied request and response',
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: external == null
                        ? Tag(
                            label: text.method,
                            color: DebugPanelColors.method(text.method),
                            width: 58,
                          )
                        : Tag(
                            label: external.source,
                            color: DebugPanelColors.warning,
                            width: 58,
                          ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          external?.title ??
                              '${uri.path.isEmpty ? '/' : uri.path}'
                                  '${uri.hasQuery ? '?${uri.query}' : ''}',
                          maxLines: expanded ? null : 1,
                          overflow: expanded ? null : TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w400,
                            color: DebugPanelColors.text,
                            height: 1.3,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text.rich(
                          TextSpan(
                            children: <InlineSpan>[
                              TextSpan(
                                text: external != null
                                    ? external.status
                                    : text.statusCode == null
                                    ? 'Failed'
                                    : text.statusLabel(),
                                style: TextStyle(
                                  color: external != null
                                      ? DebugPanelColors.success
                                      : DebugPanelColors.status(
                                          text.statusCode,
                                        ),
                                  fontWeight: FontWeight.w400,
                                ),
                              ),
                              if (duration != null)
                                TextSpan(
                                  text: '  ·  ${duration.inMilliseconds} ms',
                                ),
                              if (size != null)
                                TextSpan(text: '  ·  ${debugPanelBytes(size)}'),
                            ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: DebugPanelColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (start != null)
                    Padding(
                      padding: const EdgeInsets.only(left: 8, top: 1),
                      child: Text(
                        start.toString().substring(11, 19),
                        style: const TextStyle(
                          fontSize: 11,
                          color: DebugPanelColors.textMuted,
                          fontFeatures: <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (expanded) _Details(text: text),
        ],
      ),
    );
  }
}

class _Details extends StatelessWidget {
  const _Details({required this.text});

  final RequestText text;

  @override
  Widget build(BuildContext context) {
    final error = text.error;
    final finalUri = text.finalUri;
    final redirects = text.redirects;
    final start = text.response.startTime;
    final end = text.response.endTime;
    final requestBytes = text.requestBytes;
    final responseBytes = text.responseBytes;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (error != null) _Field(label: 'Error', value: error, danger: true),
          _Field(label: 'URL', value: '${text.uri}'),
          if (finalUri != null) _Field(label: 'Final', value: '$finalUri'),
          if (redirects != null) _Field(label: 'Redirects', value: redirects),
          Row(
            children: <Widget>[
              Expanded(
                child: start == null
                    ? const SizedBox.shrink()
                    : _Field(
                        label: 'Time',
                        value: end == null || text.external != null
                            ? '$start'
                            : '$start → ${'$end'.substring(11)}',
                      ),
              ),
              DebugPanelCopyButton(
                tooltip: 'Copy request and response',
                icon: Icons.copy_all_rounded,
                size: 17,
                dense: true,
                color: DebugPanelColors.text,
                text: text.fullText,
              ),
              DebugPanelCopyButton(
                tooltip: 'Copy as cURL',
                icon: Icons.terminal_rounded,
                size: 17,
                dense: true,
                color: DebugPanelColors.text,
                text: () => text.curl,
              ),
            ],
          ),
          if (text.requestHeaders != null)
            _Section.text(
              title: 'Request headers',
              note: '${text.requestHeaderEntries.length}',
              headers: true,
              text: text.requestHeaders!,
            ),
          if (text.hasRequestBody)
            _Section(
              title: 'Request body',
              note: requestBytes == null ? null : debugPanelBytes(requestBytes),
              load: text.requestBodyText,
            ),
          if (text.external == null)
            _Section.text(title: 'Options', headers: true, text: text.options),
          if (text.responseHeaders != null)
            _Section.text(
              title: 'Response headers',
              note: '${text.responseHeaderEntries.length}',
              headers: true,
              text: text.responseHeaders!,
            ),
          if (text.hasResponseBody)
            _Section(
              title: 'Response body',
              note: responseBytes == null
                  ? null
                  : debugPanelBytes(responseBytes),
              load: text.responseBodyText,
              initiallyOpen: true,
            ),
          if (text.stackTrace != null)
            _Section.text(title: 'Stack trace', text: text.stackTrace!),
        ],
      ),
    );
  }
}

class _Field extends StatelessWidget {
  const _Field({required this.label, required this.value, this.danger = false});

  final String label;
  final String value;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 60,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                height: 1.5,
                color: DebugPanelColors.textMuted,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: debugPanelMonoStyle.copyWith(
                color: danger ? DebugPanelColors.danger : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A titled block that opens and closes; its text is formatted on first open.
class _Section extends StatefulWidget {
  const _Section({
    required this.title,
    required this.load,
    this.note,
    this.initiallyOpen = false,
  }) : text = null,
       headers = false;

  /// A section whose text is already at hand.
  const _Section.text({
    required this.title,
    required String this.text,
    this.note,
    this.headers = false,
  }) : load = null,
       initiallyOpen = false;

  final String title;
  final String? text;
  final FutureOr<BodyText?> Function()? load;
  final String? note;
  final bool headers;
  final bool initiallyOpen;

  @override
  State<_Section> createState() => _SectionState();
}

class _SectionState extends State<_Section> {
  late bool _open = widget.initiallyOpen;
  bool _requested = false;
  BodyText? _body;

  /// Reused so list rebuilds don't re-tokenize a large body.
  Widget? _block;

  void _load() {
    if (_requested) return;
    _requested = true;
    final text = widget.text;
    final result = text != null ? BodyText(text, null) : widget.load!();
    if (result is Future<BodyText?>) {
      result.then((body) {
        if (mounted) setState(() => _body = body);
      });
    } else {
      _body = result;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_open) _load();
    final body = _body;
    final bytes = body?.bytes;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        DebugPanelSectionHeader(
          title: widget.title,
          open: _open,
          onTap: () => setState(() => _open = !_open),
          // The formatted body's decoded size beats the early estimate.
          note: bytes == null ? widget.note : debugPanelBytes(bytes),
          copyText: () async =>
              widget.text ?? (await widget.load!())?.text ?? '',
        ),
        if (_open)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: body == null
                ? const Padding(
                    padding: EdgeInsets.all(8),
                    child: Center(
                      child: SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                : _block ??= CodeBlock(
                    text: body.text,
                    headers: widget.headers,
                  ),
          ),
      ],
    );
  }
}

/// Shows or hides the rows of one external source, such as analytics events.
class _SourceSwitch extends StatelessWidget {
  const _SourceSwitch({
    required this.source,
    required this.shown,
    required this.onChanged,
  });

  final String source;
  final bool shown;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: shown ? 'Hide $source rows' : 'Show $source rows',
      child: InkWell(
        onTap: () => onChanged(!shown),
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.only(left: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                source,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w400,
                  color: shown
                      ? DebugPanelColors.text
                      : DebugPanelColors.textMuted,
                ),
              ),
              SizedBox(
                width: 40,
                height: 28,
                child: FittedBox(
                  child: Switch(
                    value: shown,
                    onChanged: onChanged,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
