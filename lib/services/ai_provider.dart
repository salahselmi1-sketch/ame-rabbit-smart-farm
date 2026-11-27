import 'dart:convert';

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
}
