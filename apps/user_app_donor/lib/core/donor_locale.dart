// Minimal Hindi/English locale controller for the donor app (WS-H3b, REQ-A18).
// Mirrors VendorLocaleController; keeps Latin digits mandatory for DewFlow safety.

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class DonorLocaleController extends ChangeNotifier {
  DonorLocaleController._();
  static final DonorLocaleController instance = DonorLocaleController._();

  static const String prefKey = 'donor_language';

  String _lang = 'en';
  String get lang => _lang;
  bool get isHindi => _lang == 'hi';

  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(prefKey);
      if (saved == 'en' || saved == 'hi') {
        _lang = saved!;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> setLanguage(String lang) async {
    if (_lang == lang || (lang != 'hi' && lang != 'en')) return;
    _lang = lang;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefKey, lang);
    } catch (_) {}
  }

  @visibleForTesting
  void resetForTest([String lang = 'en']) {
    _lang = lang;
    notifyListeners();
  }
}

/// Picks Hindi when enabled, else English. Always preserves Latin digits (0-9).
String dtr(String hi, String en) =>
    DonorLocaleController.instance.isHindi ? hi : en;
