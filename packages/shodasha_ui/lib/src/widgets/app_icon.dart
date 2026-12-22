import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';

export 'package:lucide_icons_flutter/lucide_icons.dart' show LucideIcons;

/// Returns true when [color] matches Shodasha's brand blue palette so light/glass
/// icon controls automatically receive [ShodashaTheme.blueIconGradient].
bool isShodashaBrandBlue(Color? color) =>
    color == null ||
    color == ShodashaTheme.blue ||
    color == ShodashaTheme.blueDark ||
    color == ShodashaTheme.blueBright ||
    color == ShodashaTheme.blueDeep ||
    color == InkHues.blue;

/// Single icon wrapper enforcing uniform Lucide stroke, optional [gradient]
/// shader fill, and optional Dew ink shadow.
class AppIcon extends StatelessWidget {
  const AppIcon(
    this.icon, {
    super.key,
    this.size = 20,
    this.color,
    this.gradient,
    this.shadows,
    this.semanticLabel,
  });

  final IconData icon;
  final double size;
  final Color? color;
  final Gradient? gradient;
  final List<Shadow>? shadows;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final glyph = Icon(
      icon,
      size: size,
      color: gradient != null ? Colors.white : color,
      shadows: shadows,
      semanticLabel: semanticLabel,
    );
    if (gradient == null) return glyph;
    return ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (bounds) => gradient!.createShader(bounds),
      child: glyph,
    );
  }
}

/// Canonical semantic icon registry backed by Lucide Regular (`1.8` stroke).
abstract final class AppIcons {
  static const IconData droplet = LucideIcons.droplet;
  static const IconData droplets = LucideIcons.droplets;
  static const IconData home = LucideIcons.home;
  static const IconData orders = LucideIcons.receiptText;
  static const IconData plans = LucideIcons.repeat;
  static const IconData wallet = LucideIcons.wallet;
  static const IconData profile = LucideIcons.user;
  static const IconData customers = LucideIcons.users;
  static const IconData riders = LucideIcons.bike;
  static const IconData money = LucideIcons.banknote;
  static const IconData rupee = LucideIcons.indianRupee;
  static const IconData duty = LucideIcons.power;
  static const IconData sync = LucideIcons.refreshCw;
  static const IconData support = LucideIcons.headphones;
  static const IconData phone = LucideIcons.phone;
  static const IconData chat = LucideIcons.messageCircle;
  static const IconData navigate = LucideIcons.navigation;
  static const IconData truck = LucideIcons.truck;
  static const IconData package = LucideIcons.package;
  static const IconData package2 = LucideIcons.package2;
  static const IconData check = LucideIcons.check;
  static const IconData checkCircle = LucideIcons.circleCheck;
  static const IconData close = LucideIcons.x;
  static const IconData closeCircle = LucideIcons.circleX;
  static const IconData back = LucideIcons.arrowLeft;
  static const IconData forward = LucideIcons.arrowRight;
  static const IconData plus = LucideIcons.plus;
  static const IconData minus = LucideIcons.minus;
  static const IconData info = LucideIcons.info;
  static const IconData warning = LucideIcons.triangleAlert;
  static const IconData error = LucideIcons.circleAlert;
  static const IconData clock = LucideIcons.clock;
  static const IconData calendar = LucideIcons.calendar;
  static const IconData search = LucideIcons.search;
  static const IconData trash = LucideIcons.trash2;
  static const IconData edit = LucideIcons.pencil;
  static const IconData copy = LucideIcons.copy;
  static const IconData star = LucideIcons.star;
  static const IconData shield = LucideIcons.shieldCheck;
  static const IconData bell = LucideIcons.bell;
  static const IconData settings = LucideIcons.settings;
  static const IconData lock = LucideIcons.lock;
  static const IconData mail = LucideIcons.mail;
  static const IconData eye = LucideIcons.eye;
  static const IconData eyeOff = LucideIcons.eyeOff;
  static const IconData ban = LucideIcons.ban;
  static const IconData wifiOff = LucideIcons.wifiOff;
  static const IconData cloudOff = LucideIcons.cloudOff;
  static const IconData history = LucideIcons.history;
  static const IconData mapPin = LucideIcons.mapPin;
  static const IconData map = LucideIcons.map;
  static const IconData list = LucideIcons.list;
  static const IconData sliders = LucideIcons.slidersHorizontal;
  static const IconData help = LucideIcons.circleHelp;
  static const IconData logout = LucideIcons.logOut;
  static const IconData more = LucideIcons.ellipsisVertical;
  static const IconData qrCode = LucideIcons.qrCode;
  static const IconData sun = LucideIcons.sun;
  static const IconData sunrise = LucideIcons.sunrise;
  static const IconData recycle = LucideIcons.recycle;
  static const IconData clipboard = LucideIcons.clipboardList;
  static const IconData inbox = LucideIcons.inbox;
  static const IconData chevronRight = LucideIcons.chevronRight;
  static const IconData chevronDown = LucideIcons.chevronDown;
  static const IconData work = LucideIcons.briefcase;
  static const IconData building = LucideIcons.building2;
  static const IconData fileText = LucideIcons.fileText;
  static const IconData creditCard = LucideIcons.creditCard;
  static const IconData zap = LucideIcons.zap;
}
