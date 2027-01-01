import 'package:material_ui/material_ui.dart';
import 'package:net_watch/theme/dev_theme.dart';
import 'package:net_watch/widgets/export_copy_bar.dart';
import 'package:net_watch/widgets/search_filter_bar.dart';

/// Top DevTools toolbar combining Search, Noise toggle, View switch, Copy/Export, and Pause/Clear.
class TopToolbar extends StatelessWidget {
  final TextEditingController filterCtrl;
  final String filter;
  final ValueChanged<String> onFilterChanged;
  final VoidCallback onFilterClear;
  final bool hideNoise;
  final VoidCallback onToggleHideNoise;
  final bool grouped;
  final ValueChanged<bool> onGroupedChanged;
  final bool paused;
  final VoidCallback onTogglePause;
  final VoidCallback onClearTable;
  final VoidCallback onCopy24h;
  final ValueChanged<String> onExport24h;
  final VoidCallback onOpenExportsFolder;

  const TopToolbar({
    super.key,
    required this.filterCtrl,
    required this.filter,
    required this.onFilterChanged,
    required this.onFilterClear,
    required this.hideNoise,
    required this.onToggleHideNoise,
    required this.grouped,
    required this.onGroupedChanged,
    required this.paused,
    required this.onTogglePause,
    required this.onClearTable,
    required this.onCopy24h,
    required this.onExport24h,
    required this.onOpenExportsFolder,
  });

  Widget _segmentButton({
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: active ? const Color(0xFF2D2D34) : Colors.transparent,
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: active ? DevColors.text : DevColors.muted,
            fontWeight: active ? FontWeight.w600 : FontWeight.normal,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: const BoxDecoration(
        color: DevColors.panel,
        border: Border(bottom: BorderSide(color: DevColors.border)),
      ),
      child: Row(
        children: [
          const Text(
            'NETWATCH',
            style: TextStyle(
              fontFamily: 'Consolas',
              fontSize: 13,
              fontWeight: FontWeight.bold,
              letterSpacing: 1.0,
              color: DevColors.text,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: SearchFilterBar(
              controller: filterCtrl,
              filter: filter,
              onChanged: onFilterChanged,
              onClear: onFilterClear,
            ),
          ),
          const SizedBox(width: 10),
          InkWell(
            onTap: onToggleHideNoise,
            child: Container(
              height: 28,
              padding: const EdgeInsets.symmetric(horizontal: 9),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: hideNoise ? const Color(0xFF23352A) : DevColors.bg,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                  color: hideNoise ? DevColors.ok : DevColors.border,
                ),
              ),
              child: Text(
                hideNoise ? 'Noise Hidden' : 'Hide Noise',
                style: TextStyle(
                  fontSize: 12,
                  color: hideNoise ? DevColors.ok : DevColors.muted,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: DevColors.bg,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: DevColors.border),
            ),
            child: Row(
              children: [
                _segmentButton(
                  label: 'Apps',
                  active: grouped,
                  onTap: () => onGroupedChanged(true),
                ),
                _segmentButton(
                  label: 'Live Feed',
                  active: !grouped,
                  onTap: () => onGroupedChanged(false),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          ExportCopyBar(
            onCopy24h: onCopy24h,
            onExport24h: onExport24h,
            onOpenExportsFolder: onOpenExportsFolder,
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: paused ? 'Resume capture' : 'Pause capture',
            iconSize: 18,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
            icon: Icon(
              paused ? Icons.play_arrow : Icons.pause,
              color: paused ? DevColors.ok : DevColors.text,
            ),
            onPressed: onTogglePause,
          ),
          IconButton(
            tooltip: 'Clear table',
            iconSize: 18,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
            icon: const Icon(Icons.delete_outline, color: DevColors.muted),
            onPressed: onClearTable,
          ),
        ],
      ),
    );
  }
}