import 'dart:async';

import 'package:flutter/services.dart';

/// Plays a gentle native click + tactile haptic feedback when an order or
/// subscription is confirmed (zero audioplayers native media-engine bloat).
class ConfirmSound {
  ConfirmSound._();

  static Future<void> play() async {
    unawaited(HapticFeedback.mediumImpact());
    try {
      await SystemSound.play(SystemSoundType.click);
    } catch (_) {
      // Headless tests / muted channels must never fail order confirmation.
    }
  }
}
