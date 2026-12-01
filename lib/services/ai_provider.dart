import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../core/repo.dart';
import '../core/security.dart';

/// Optional online AI. Disabled by default. The API key is entered by the
/// owner at runtime and stored in Android Keystore-backed secure storage —
/// never inside the APK. Nothing is sent unless the user confirms the exact
/// context shown in the consent dialog.
class AiProvider {
  static const keySecret = 'ai.api_key';

  static Future<String> provider() async => (await Repo.i.setting('ai.provider')) ?? 'none';
  static Future<String> baseUrl() async => (await Repo.i.setting('ai.base_url')) ?? '';
  static Future<String> model() async => (await Repo.i.setting('ai.model')) ?? '';

  static Future<bool> configured() async {
    final p = await provider();
    if (p == 'none') return false;
    final k = await Security.readSecret(keySecret);
    return k != null && k.isNotEmpty && (await model()).isNotEmpty;
  }

  /// messages: [{'role':'user'|'assistant','content':...}]
  static Future<String> chat(String system, List<Map<String, String>> messages) async {
    final p = await provider();
    final key = await Security.readSecret(keySecret);
    final m = await model();
    if (p == 'none' || key == null || key.isEmpty || m.isEmpty) {
      throw StateError('AI provider not configured');
    }
    http.Response res;
    if (p == 'anthropic') {
      final base = (await baseUrl()).isEmpty ? 'https://api.anthropic.com' : await baseUrl();
      res = await http
          .post(Uri.parse('$base/v1/messages'),
              headers: {
                'content-type': 'application/json',
                'x-api-key': key,
                'anthropic-version': '2023-06-01',
              },
              body: jsonEncode({'model': m, 'max_tokens': 1500, 'system': system, 'messages': messages}))
          .timeout(const Duration(seconds: 90));
      if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}: ${res.body}');
      final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      final content = (j['content'] as List).where((c) => c['type'] == 'text').map((c) => c['text']).join('\n');
      return content;
    } else {
      final base = await baseUrl();
      if (base.isEmpty) throw StateError('Base URL required for OpenAI-compatible provider');
      res = await http
          .post(Uri.parse('$base/chat/completions'),
              headers: {'content-type': 'application/json', 'authorization': 'Bearer $key'},
              body: jsonEncode({
                'model': m,
                'messages': [
                  {'role': 'system', 'content': system},
                  ...messages,
                ],
              }))
          .timeout(const Duration(seconds: 90));
      if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}: ${res.body}');
      final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      return ((j['choices'] as List).first['message']['content'] ?? '').toString();
    }
  }

  /// Host that data is sent to (shown in consent dialogs).
  static Future<String> host() async {
    final p = await provider();
    final b = await baseUrl();
    if (p == 'anthropic' && b.isEmpty) return 'api.anthropic.com';
    return Uri.tryParse(b)?.host ?? b;
  }

  /// Multimodal request: [jpegs] are sent as base64 images with [prompt].
  /// Requires a vision-capable model. Returns the model's text.
  static Future<String> vision(String system, String prompt, List<Uint8List> jpegs, {int maxTokens = 1500}) async {
    final p = await provider();
    final key = await Security.readSecret(keySecret);
    final m = await model();
    if (p == 'none' || key == null || key.isEmpty || m.isEmpty) {
      throw StateError('AI provider not configured');
    }
    http.Response res;
    if (p == 'anthropic') {
      final base = (await baseUrl()).isEmpty ? 'https://api.anthropic.com' : await baseUrl();
      final content = <Map<String, dynamic>>[
        for (final j in jpegs)
          {
            'type': 'image',
            'source': {'type': 'base64', 'media_type': 'image/jpeg', 'data': base64Encode(j)},
          },
        {'type': 'text', 'text': prompt},
      ];
      res = await http
          .post(Uri.parse('$base/v1/messages'),
              headers: {'content-type': 'application/json', 'x-api-key': key, 'anthropic-version': '2023-06-01'},
              body: jsonEncode({
                'model': m,
                'max_tokens': maxTokens,
                'system': system,
                'messages': [
                  {'role': 'user', 'content': content}
                ],
              }))
          .timeout(const Duration(seconds: 120));
      if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}: ${res.body}');
      final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      return (j['content'] as List).where((c) => c['type'] == 'text').map((c) => c['text']).join('\n');
    }
    final base = await baseUrl();
    if (base.isEmpty) throw StateError('Base URL required for OpenAI-compatible provider');
    final content = <Map<String, dynamic>>[
      {'type': 'text', 'text': prompt},
      for (final j in jpegs)
        {
          'type': 'image_url',
          'image_url': {'url': 'data:image/jpeg;base64,${base64Encode(j)}'},
        },
    ];
    res = await http
        .post(Uri.parse('$base/chat/completions'),
            headers: {'content-type': 'application/json', 'authorization': 'Bearer $key'},
            body: jsonEncode({
              'model': m,
              'max_tokens': maxTokens,
              'messages': [
                {'role': 'system', 'content': system},
                {'role': 'user', 'content': content},
              ],
            }))
        .timeout(const Duration(seconds: 120));
    if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}: ${res.body}');
    final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    return ((j['choices'] as List).first['message']['content'] ?? '').toString();
  }
}
