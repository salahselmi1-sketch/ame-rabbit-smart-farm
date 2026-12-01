import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../core/repo.dart';

/// Voice input/output for the assistant. Uses the phone's speech services:
/// recognition may be processed by the device vendor (e.g. Google) — the
/// app shows this before the first use. Nothing is recorded by the app.
class Voice {
  Voice._();
  static final Voice i = Voice._();
  final SpeechToText _stt = SpeechToText();
  final FlutterTts _tts = FlutterTts();
  bool _ready = false;

  Future<bool> init() async {
    if (_ready) return true;
    try {
      _ready = await _stt.initialize(onError: (e) => Repo.i.logError('voice.stt', e.errorMsg));
    } catch (e, st) {
      await Repo.i.logError('voice.init', e, st);
      _ready = false;
    }
    return _ready;
  }

  bool get listening => _stt.isListening;

  /// Picks an Arabic or English recognition locale available on the device.
  Future<String?> _locale(bool ar) async {
    final ls = await _stt.locales();
    final want = ar ? 'ar' : 'en';
    for (final l in ls) {
      if (l.localeId.toLowerCase().startsWith(want)) return l.localeId;
    }
    return null;
  }

  Future<void> listen({required bool ar, required void Function(String text, bool isFinal) onText}) async {
    if (!await init()) throw StateError('speech recognition not available');
    await _stt.listen(
      localeId: await _locale(ar),
      listenFor: const Duration(seconds: 20),
      pauseFor: const Duration(seconds: 3),
      partialResults: true,
      onResult: (r) => onText(r.recognizedWords, r.finalResult),
    );
  }

  Future<void> stopListening() => _stt.stop();

  Future<void> speak(String text, {required bool ar}) async {
    try {
      await _tts.stop();
      await _tts.setLanguage(ar ? 'ar' : 'en-US');
      await _tts.setSpeechRate(0.45);
      // keep speech short: first ~600 characters
      await _tts.speak(text.length > 600 ? '${text.substring(0, 600)}…' : text);
    } catch (e, st) {
      await Repo.i.logError('voice.tts', e, st);
    }
  }

  Future<void> stopSpeaking() => _tts.stop();
}
