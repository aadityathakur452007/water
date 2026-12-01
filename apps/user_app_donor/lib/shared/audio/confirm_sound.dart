import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';

/// Plays a gentle, warm two-note confirmation chime paired with tactile haptic
/// feedback when an order or subscription is confirmed.
class ConfirmSound {
  ConfirmSound._();

  static final AudioContext _audioContext = AudioContext(
    android: const AudioContextAndroid(
      isSpeakerphoneOn: false,
      stayAwake: false,
      contentType: AndroidContentType.sonification,
      usageType: AndroidUsageType.notificationEvent,
      audioFocus: AndroidAudioFocus.gainTransientMayDuck,
    ),
    iOS: AudioContextIOS(
      category: AVAudioSessionCategory.ambient,
      options: {AVAudioSessionOptions.mixWithOthers},
    ),
  );

  static Future<void> play() async {
    unawaited(HapticFeedback.mediumImpact());
    try {
      final player = AudioPlayer();
      await player.setAudioContext(_audioContext);
      await player.setReleaseMode(ReleaseMode.release);
      await player.setVolume(1.0);
      await player.play(
        AssetSource('sounds/confirm_chime.wav'),
        mode: PlayerMode.mediaPlayer,
      );
      // Dispose after chime completes (~440ms) with a generous buffer.
      unawaited(
        Future<void>.delayed(const Duration(seconds: 2), () async {
          try {
            await player.dispose();
          } catch (_) {}
        }),
      );
    } catch (_) {
      // Headless tests / muted audio channels must never fail order confirmation.
    }
  }
}
