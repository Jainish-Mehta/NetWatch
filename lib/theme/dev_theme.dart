import 'package:material_ui/material_ui.dart';

/// Neutral dark developer palette (VS Code / DevTools style).
class DevColors {
  static const bg = Color(0xFF141416);
  static const panel = Color(0xFF1C1C1F);
  static const expandBg = Color(0xFF101012);
  static const rowAlt = Color(0xFF18181B);
  static const border = Color(0xFF2B2B30);
  static const text = Color(0xFFD4D4D8);
  static const muted = Color(0xFF8A8A93);
  static const inCol = Color(0xFF4EC9B0);
  static const outCol = Color(0xFF569CD6);
  static const locCol = Color(0xFFDCDCAA);
  static const ok = Color(0xFF3FB950);
  static const err = Color(0xFFF85149);
  static const warn = Color(0xFFD19A66);
  static const aiCol = Color(0xFFC586C0);
}

class DevFormat {
  static const TextStyle mono = TextStyle(
    fontFamily: 'Consolas',
    fontSize: 12.5,
    color: DevColors.text,
  );

  static const TextStyle monoSmall = TextStyle(
    fontFamily: 'Consolas',
    fontSize: 11.5,
    color: DevColors.muted,
  );

  static String bytes(int b) {
    if (b < 1024) return '$b B';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} KB';
    return '${(b / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  static String shortLocation(String loc) {
    if (loc.isEmpty) return '-';
    final idx = loc.indexOf(' (');
    return idx > 0 ? loc.substring(0, idx) : loc;
  }

  static Color categoryColor(String cat) {
    switch (cat) {
      case 'AI / Chat':
        return DevColors.aiCol;
      case 'Telemetry':
        return DevColors.warn;
      case 'API':
      case 'Search':
        return DevColors.outCol;
      case 'Web Page':
        return DevColors.inCol;
      default:
        return DevColors.muted;
    }
  }
}