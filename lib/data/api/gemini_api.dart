import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'package:flutter/foundation.dart';

/// Gemini text generation through the Interactions API.
abstract final class GeminiApi {
  static const _url =
      'https://generativelanguage.googleapis.com/v1beta/interactions';
  /// Supplied at build time with `--dart-define=GEMINI_API_KEY=...`.
  /// Xcode Archive reads the same key from secrets/gemini_api_key.
  /// The key is kept out of source control.
  static const _apiKey = String.fromEnvironment('GEMINI_API_KEY');

  /// Tried in order. If one model is overloaded, the next one is used.
  /// Gemini Helium is the fast model in the latest Gemini family.
  static const _models = [
    'gemini-helium',
    'gemini-4-hydrogen',
    'gemini-3.8-flash',
  ];

  /// Low thinking keeps chat answers quick.
  static const _thinking = 'low';

  static final http.Client _client = http.Client();

  static const offlineMessage =
      'No internet connection. Connect to the internet and try again.';

  static bool _offline(Object error) {
    if (error is SocketException) return true;
    if (error is http.ClientException) {
      final message = error.message.toLowerCase();
      return message.contains('failed host lookup') ||
          message.contains('connection') ||
          message.contains('network') ||
          message.contains('socket');
    }
    final message = error.toString().toLowerCase();
    return message.contains('failed host lookup') ||
        message.contains('network is unreachable') ||
        message.contains('connection refused') ||
        message.contains('connection closed') ||
        message.contains('socketexception');
  }

  static bool _temporary(int status) =>
      status == 408 ||
      status == 429 ||
      status == 500 ||
      status == 502 ||
      status == 503 ||
      status == 504;

  /// Returns the generated text, or throws with a message for the user.
  /// [onUpdate] receives the text generated so far as it arrives.
  static Future<String> write(
    String request, {
    String draft = '',
    void Function(String text)? onUpdate,
  }) async {
    final prompt = StringBuffer()
      ..writeln(
        'Write a chat message for a workplace chat. '
        'Return only the message text, ready to send. '
        'Do not add an explanation, a title, or quotation marks around it.',
      )
      ..writeln()
      ..writeln('Request: ${request.trim()}');
    if (draft.trim().isNotEmpty) {
      prompt
        ..writeln()
        ..writeln('Current text in the message box:')
        ..writeln(draft.trim());
    }
    return _generate(prompt.toString(), onUpdate: onUpdate);
  }

  /// Answers a question. [input] is text or a list of content blocks,
  /// which can include an image or a document.
  /// [onUpdate] receives the answer generated so far as it arrives.
  static Future<String> ask(
    Object input, {
    void Function(String text)? onUpdate,
  }) => _generate(input, onUpdate: onUpdate);

  static Future<String> _generate(
    Object input, {
    void Function(String text)? onUpdate,
  }) async {
    if (_apiKey.trim().isEmpty) {
      throw const GeminiException(
        'AI is not set up on this build. Add the Gemini key and build again.',
      );
    }
    String? failure;
    for (var index = 0; index < _models.length; index++) {
      final model = _models[index];
      var useThinking = true;
      for (var attempt = 0; attempt < 2; attempt++) {
        onUpdate?.call('');
        final http.StreamedResponse response;
        try {
          final request = http.Request('POST', Uri.parse(_url))
            ..headers.addAll(const {
              'Content-Type': 'application/json',
              'Accept': 'text/event-stream',
              'x-goog-api-key': _apiKey,
            })
            ..body = jsonEncode({
              'model': model,
              'input': input,
              'store': false,
              'stream': true,
              if (useThinking)
                'generation_config': {'thinking_level': _thinking},
            });
          response = await _client
              .send(request)
              .timeout(const Duration(seconds: 30));
        } on TimeoutException catch (error) {
          debugPrint('Gemini $model timed out: $error');
          failure = 'AI took too long to answer. Check your connection and try again.';
          break;
        } on Object catch (error, stack) {
          debugPrint('Gemini $model request failed: $error\n$stack');
          if (_offline(error)) {
            throw const GeminiException(offlineMessage, offline: true);
          }
          failure = 'AI could not be reached. Try again.';
          break;
        }

        if (response.statusCode < 200 || response.statusCode >= 300) {
          final body = await response.stream.bytesToString();
          Object? decoded;
          try {
            decoded = jsonDecode(body);
          } on Object {
            decoded = null;
          }
          debugPrint('Gemini $model responded ${response.statusCode}: $body');
          if (_temporary(response.statusCode)) {
            failure = 'AI is busy right now. Try again in a moment.';
            break;
          }
          if (response.statusCode == 404) {
            failure =
                _errorMessage(decoded) ?? 'AI could not write the message.';
            break;
          }
          if (response.statusCode == 400 && useThinking) {
            // Retry this model without the speed setting if it rejects it.
            useThinking = false;
            continue;
          }
          final message = _errorMessage(decoded);
          throw GeminiException(message ?? 'AI could not write the message.');
        }

        String text;
        try {
          text = (await _readStream(response, model, onUpdate)).trim();
        } on _StreamFailure catch (error) {
          failure = error.message;
          break;
        } on TimeoutException catch (error) {
          debugPrint('Gemini $model stream timed out: $error');
          failure = 'AI took too long to answer. Check your connection and try again.';
          break;
        } on Object catch (error, stack) {
          debugPrint('Gemini $model stream failed: $error\n$stack');
          if (_offline(error)) {
            throw const GeminiException(offlineMessage, offline: true);
          }
          failure = 'AI could not be reached. Try again.';
          break;
        }
        if (text.isEmpty) {
          failure = 'AI returned an empty message.';
          break;
        }
        onUpdate?.call(text);
        return text;
      }
    }
    onUpdate?.call('');
    throw GeminiException(failure ?? 'AI could not write the message.');
  }

  static Future<String> _readStream(
    http.StreamedResponse response,
    String model,
    void Function(String text)? onUpdate,
  ) async {
    final contentType = response.headers['content-type'] ?? '';
    if (!contentType.contains('text/event-stream')) {
      final body = await response.stream.bytesToString().timeout(
        const Duration(seconds: 60),
      );
      Object? decoded;
      try {
        decoded = jsonDecode(body);
      } on Object {
        decoded = null;
      }
      return _outputText(decoded);
    }

    final output = StringBuffer();
    final steps = <int, String>{};
    final lines = response.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .timeout(const Duration(seconds: 45));
    await for (final line in lines) {
      if (!line.startsWith('data:')) continue;
      final payload = line.substring(5).trim();
      if (payload.isEmpty) continue;
      if (payload == '[DONE]') break;
      Object? event;
      try {
        event = jsonDecode(payload);
      } on Object {
        continue;
      }
      if (event is! Map) continue;
      final type = event['event_type']?.toString() ?? '';
      if (type == 'error') {
        final message = _errorMessage(event);
        debugPrint('Gemini $model stream error: $payload');
        if (output.toString().trim().isNotEmpty) break;
        throw _StreamFailure(message ?? 'AI could not write the message.');
      }
      final stepIndex = event['index'];
      if (type == 'step.start' && stepIndex is int) {
        final step = event['step'];
        if (step is Map) steps[stepIndex] = step['type']?.toString() ?? '';
        continue;
      }
      if (type != 'step.delta') continue;
      if (stepIndex is int &&
          steps.containsKey(stepIndex) &&
          steps[stepIndex] != 'model_output') {
        continue;
      }
      final delta = event['delta'];
      if (delta is! Map || delta['type'] != 'text') continue;
      final text = delta['text'];
      if (text is! String || text.isEmpty) continue;
      output.write(text);
      onUpdate?.call(output.toString());
    }
    return output.toString();
  }

  static String? _errorMessage(Object? decoded) {
    // The Interactions API sometimes wraps the error in a one-item list.
    if (decoded is List && decoded.isNotEmpty) {
      return _errorMessage(decoded.first);
    }
    if (decoded is Map) {
      final error = decoded['error'];
      if (error is Map && error['message'] is String) {
        return error['message'] as String;
      }
      if (decoded['message'] is String) {
        return decoded['message'] as String;
      }
    }
    return null;
  }

  static String _outputText(Object? decoded) {
    if (decoded is! Map) return '';
    final direct = decoded['output_text'];
    if (direct is String && direct.trim().isNotEmpty) return direct;

    final parts = <String>[];
    void collect(Object? node, {bool outputOnly = false}) {
      if (node is List) {
        for (final item in node) {
          collect(item, outputOnly: outputOnly);
        }
        return;
      }
      if (node is! Map) return;
      final type = node['type']?.toString();
      if (outputOnly &&
          type != null &&
          type != 'model_output' &&
          type != 'text' &&
          type != 'output_text') {
        return;
      }
      if (type == 'text' || type == 'output_text') {
        final text = node['text'];
        if (text is String) parts.add(text);
        return;
      }
      collect(node['content'], outputOnly: outputOnly);
    }

    final steps = decoded['steps'];
    if (steps is List) {
      for (final step in steps) {
        if (step is Map && step['type'] == 'model_output') {
          collect(step['content']);
        }
      }
    }
    if (parts.isNotEmpty) return parts.join();

    collect(decoded['outputs']);
    if (parts.isNotEmpty) return parts.join();
    collect(decoded['output']);
    return parts.join();
  }
}

class _StreamFailure implements Exception {
  const _StreamFailure(this.message);

  final String message;
}

class GeminiException implements Exception {
  const GeminiException(this.message, {this.offline = false});

  final String message;
  final bool offline;
}
