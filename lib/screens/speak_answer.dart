/// Saying an answer instead of typing it: recorded, written down on the device, and put into the field where it is read and corrected
/// before anything marks it. The sound is only held in memory, and is gone with the dialog.
library;

import 'package:flutter/material.dart' hide Text;
import 'package:material_symbols_icons/symbols.dart';

import '../app_services.dart' show AppScope;
import '../l10n/language.dart';
import '../l10n/text.dart';
import '../speech/mic_recorder.dart';
import '../speech/speech_to_text.dart';
import 'speech_recorder.dart';

/// The model that writes speech down, here; null where there is none to have (a browser).
SpeechToText? speechOf(BuildContext context) => AppScope.maybeOf(context)?.speech;

/// Puts [said] behind what [field] holds already.
void addSpoken(TextEditingController field, String said) {
  final before = field.text.trimRight();
  final text = before.isEmpty ? said.trim() : '$before ${said.trim()}';
  field.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
}

/// The button that records an answer into [field]; nothing where speech cannot be written down.
class SpeakButton extends StatelessWidget {
  final TextEditingController field;
  final bool enabled;

  /// For tests: the model and the microphone.
  final SpeechToText? speech;
  final MicRecorder Function()? mic;

  const SpeakButton({super.key, required this.field, this.enabled = true, this.speech, this.mic});

  @override
  Widget build(BuildContext context) {
    final speech = this.speech ?? speechOf(context);
    if (speech == null) return const SizedBox.shrink();
    return TextButton.icon(
      key: const ValueKey('speak-answer'),
      style: TextButton.styleFrom(minimumSize: const Size(44, 40)),
      onPressed: !enabled
          ? null
          : () async {
              final said = await showSpeechRecorder(context, speech: speech, mic: mic?.call(), title: tr('Answer aloud'));
              if (said != null && said.trim().isNotEmpty && context.mounted) addSpoken(field, said);
            },
      icon: const Icon(Symbols.mic, size: 18),
      label: const Text('Answer aloud'),
    );
  }
}
