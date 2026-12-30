import 'package:flutter/material.dart' hide Text;

import '../ai/ai_service.dart';
import '../ai/text_provider.dart';
import '../data/settings_repository.dart';
import '../graph/graph_reader.dart';
import '../l10n/language.dart';
import '../l10n/text.dart';

/// Whether changed notes are read for the graph in the background, and how many requests a day that may send (see [GraphReading]). The
/// text says where the notes go with the AI service that is chosen now.
class BackgroundReadingSettings extends StatefulWidget {
  final SettingsRepository settings;
  final AiService ai;

  const BackgroundReadingSettings({super.key, required this.settings, required this.ai});

  static const limits = [10, 25, 50, 100, 200, 500];

  @override
  State<BackgroundReadingSettings> createState() => _BackgroundReadingSettingsState();
}

class _BackgroundReadingSettingsState extends State<BackgroundReadingSettings> {
  bool _on = false;
  String? _agreed;
  int _limit = graphReadingDefaultLimit;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final on = await widget.settings.get(graphReadingSetting) == '1';
    final limit = int.tryParse(await widget.settings.get(graphReadingLimitSetting) ?? '') ?? graphReadingDefaultLimit;
    final agreed = await widget.settings.get(graphReadingAgreedSetting);
    if (!mounted) return;
    setState(() {
      _agreed = agreed;
      _on = on;
      _limit = limit;
    });
  }

  Future<void> _keep(String key, String value) async {
    await widget.settings.set(key, value);
    widget.settings.announceChanged(key); // (what is being read stops at once)
  }

  /// The person's yes, for where the notes would go now; or their no.
  Future<void> _turn(bool on) async {
    final provider = widget.ai.provider;
    final agreed = provider == null ? graphReadingOnDevice : graphReadingDestination(provider);
    setState(() {
      _on = on;
      if (on) _agreed = agreed;
    });
    if (on) await _keep(graphReadingAgreedSetting, agreed);
    await _keep(graphReadingSetting, on ? '1' : '0');
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.ai,
        builder: (context, _) {
          final provider = widget.ai.provider;
          final where = provider is OffDevice && (provider as OffDevice).sendsOffDevice
              ? tr('The text of changed notes is sent to {service} without asking each time.', {'service': (provider as OffDevice).destination})
              : tr('With the model chosen now, nothing leaves this device.');
          // (the switch shows what happens: with another service chosen than the one agreed to, nothing is read)
          final paused = _on && provider != null && !graphReadingAllowed(provider, _agreed);
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SwitchListTile.adaptive(
              key: const ValueKey('graph-background-reading'),
              contentPadding: EdgeInsets.zero,
              title: Text(tr('Read changed notes for the graph in the background')),
              subtitle: Text('${tr('Notes in a graph of concepts that were changed are read once they are left alone, so that updating the graph is quick. A phone or tablet does this only while charging.')} $where'),
              value: _on && !paused,
              onChanged: _turn,
            ),
            if (paused) ...[
              Text(tr('Paused: another AI service is chosen now ({service}). Notes are not sent to it unless you allow it.', {'service': graphReadingDestination(provider)}),
                  key: const ValueKey('graph-background-paused'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
              Wrap(spacing: 8, children: [
                TextButton(key: const ValueKey('graph-background-allow'), onPressed: () => _turn(true), child: Text(tr('Allow {service}', {'service': graphReadingDestination(provider)}))),
                TextButton(key: const ValueKey('graph-background-off'), onPressed: () => _turn(false), child: Text(tr('Turn off'))),
              ]),
            ],
            if (_on)
              Row(children: [
                Expanded(child: Text(tr('Most requests a day'))),
                DropdownButton<int>(
                  key: const ValueKey('graph-background-limit'),
                  value: _limit,
                  items: [for (final n in {...BackgroundReadingSettings.limits, _limit}.toList()..sort()) DropdownMenuItem(value: n, child: Text.verbatim('$n'))],
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() => _limit = v);
                    _keep(graphReadingLimitSetting, '$v');
                  },
                ),
              ]),
          ]);
        },
      );
}
