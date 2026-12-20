// Loads a URL in a real web view so JS-rendered pages work, then hands the
// post-JS HTML to the SAME Dart extractor used on every other platform. Keeping
// one extraction pipeline guarantees identical, equally clean text everywhere.
library;

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'text_tutor_web_import.dart';

class TextTutorWebPageDialog extends StatefulWidget {
  const TextTutorWebPageDialog({
    super.key,
    required this.url,
    required this.onResult,
  });

  final Uri url;
  final ValueChanged<TextTutorWebImportResult> onResult;

  @override
  State<TextTutorWebPageDialog> createState() => _TextTutorWebPageDialogState();
}

class _TextTutorWebPageDialogState extends State<TextTutorWebPageDialog> {
  bool _extracted = false;
  bool _extracting = false;
  bool _fetching = false;
  String _status = 'Loading the page…';

  Future<void> _extract(InAppWebViewController controller) async {
    if (_extracted || _extracting || !mounted) return;
    _extracting = true;
    try {
      // Give SPA/JS-rendered articles a brief moment to settle after load.
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (!mounted || _extracted) return;
      final raw = await controller.evaluateJavascript(
        source:
            'document.documentElement ? '
            'document.documentElement.outerHTML : ""',
      );
      if (raw is! String || raw.isEmpty) {
        throw const TextTutorWebImportException(
          TextTutorWebImportFailure.noContent,
        );
      }
      // Same extractor as the pure-Dart fallback: one pipeline for all
      // platforms, including Satori Reader's embedded-model handling.
      final result = TextTutorWebImport.fromHtml(raw, widget.url);
      _extracted = true;
      if (!mounted) return;
      widget.onResult(result);
      Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _status =
            'Reader mode found no article here. You can try a direct '
            'fetch of the page text instead.';
      });
    } finally {
      _extracting = false;
    }
  }

  Future<void> _fetchDirectly() async {
    if (_fetching) return;
    setState(() {
      _fetching = true;
      _status = 'Fetching the page text…';
    });
    try {
      final result = await TextTutorWebImport.fetch(widget.url);
      _extracted = true;
      if (!mounted) return;
      widget.onResult(result);
      Navigator.of(context).pop();
    } on TextTutorWebImportException catch (e) {
      if (!mounted) return;
      setState(() {
        _fetching = false;
        _status = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _fetching = false;
        _status = 'Could not fetch this page: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: SizedBox(
        height: 520,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Import web page',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                widget.url.toString(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: InAppWebView(
                  initialUrlRequest: URLRequest(
                    url: WebUri(widget.url.toString()),
                  ),
                  onLoadStop: (controller, url) => _extract(controller),
                  onLoadError: (controller, url, code, message) {
                    if (!mounted || _extracted) return;
                    setState(
                      () => _status = 'Could not load this page: $message',
                    );
                  },
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
              child: Column(
                children: [
                  Text(
                    _status,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: _fetching ? null : _fetchDirectly,
                        child: Text(
                          _fetching ? 'Fetching…' : 'Fetch text directly',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
