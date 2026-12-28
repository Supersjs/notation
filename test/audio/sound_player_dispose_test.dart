import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:notes/audio/sound_player.dart';

void main() {
  test('ProcessSoundPlayer.dispose cleans up a paused process and does not notify after dispose', () async {
    final player = ProcessSoundPlayer(
      command: (_, _) async => Platform.isWindows ? ['powershell', '-NoProfile', '-Command', 'Start-Sleep -Seconds 30'] : ['sleep', '30'],
    );
    var notifications = 0;
    var notifiedAfterDispose = false;
    var disposed = false;
    player.addListener(() {
      notifications++;
      if (disposed) notifiedAfterDispose = true;
    });

    await player.play('dummy.wav');
    expect(player.playing, isTrue);
    expect(notifications, greaterThan(0));

    await player.pause();
    if (!Platform.isWindows) {
      expect(player.paused, isTrue);
    }

    disposed = true;
    player.dispose();
    // Give the process exit callback a chance to run; _end() must not notify after dispose.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(notifiedAfterDispose, isFalse);
  });
}
