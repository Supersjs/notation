import 'package:flutter/foundation.dart';
import 'package:notes/ink/ink_recognizer.dart' show HandwritingStatus;
import 'package:notes/speech/mic_recorder.dart';
import 'package:notes/speech/speech_to_text.dart';
import 'package:notes/speech/whisper_audio.dart';

/// A microphone that records [seconds] of silence, or refuses with [refused].
class FakeMic extends ChangeNotifier implements MicRecorder {
  final double seconds;
  final Object? refused;
  bool disposed = false;
  bool _recording = false;

  FakeMic({this.seconds = 2, this.refused});

  @override
  bool get recording => _recording;
  @override
  double get level => 0.5;
  @override
  Duration get length => Duration(milliseconds: (seconds * 1000).round());
  @override
  Future<bool> allowed() async => refused == null;
  @override
  Future<void> start() async {
    if (refused != null) throw refused!;
    _recording = true;
    notifyListeners();
  }

  @override
  Float32List take() => Float32List(0);

  @override
  Future<Float32List> stop() async {
    _recording = false;
    notifyListeners();
    return Float32List((seconds * whisperSampleRate).round());
  }

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}

/// An installed speech model that hears [said] in whatever it is given.
class FakeSpeech extends ChangeNotifier implements SpeechToText {
  final String said;
  FakeSpeech(this.said);

  @override
  HandwritingStatus get status => HandwritingStatus.installed;

  @override
  Future<String> transcribe(Float32List samples, {String? language, void Function(String)? onText, void Function(double)? progress, bool Function()? shouldStop}) async => said;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
