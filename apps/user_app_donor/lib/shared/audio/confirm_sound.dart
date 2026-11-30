import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';

/// Plays a gentle, warm two-note confirmation chime paired with tactile haptic
/// feedback when an order or subscription is confirmed.
class ConfirmSound {
  ConfirmSound._();

  static AudioPlayer? _player;

  static Future<void> play() async {
    unawaited(HapticFeedback.mediumImpact());
    try {
      final player = _player ??= AudioPlayer();
      await player.setVolume(0.45);
      await player.play(
        AssetSource('sounds/confirm_chime.wav'),
        mode: PlayerMode.lowLatency,
      );
    } catch (_) {
      // Headless tests / muted audio channels must never fail order confirmation.
    }
  }
}
