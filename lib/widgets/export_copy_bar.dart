import 'package:material_ui/material_ui.dart';
import 'package:net_watch/theme/dev_theme.dart';

/// Toolbar controls for 1-click Copy 24h and Export 24h (JSON/CSV/TXT + Open Folder).
class ExportCopyBar extends StatelessWidget {
  final VoidCallback onCopy24h;
  final ValueChanged<String> onExport24h;
  final VoidCallback onOpenExportsFolder;

  const ExportCopyBar({
    super.key,
    required this.onCopy24h,
    required this.onExport24h,
    required this.onOpenExportsFolder,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          onTap: onCopy24h,
          child: Container(
            height: 28,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            decoration: BoxDecoration(
              color: DevColors.bg,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: DevColors.border),
            ),
            child: const Row(
              children: [
                Icon(Icons.copy, size: 13, color: DevColors.inCol),
                SizedBox(width: 5),
                Text('Copy 24h', style: TextStyle(fontSize: 12, color: DevColors.inCol)),
              ],
            ),
          ),
        ),
        const SizedBox(width: 6),
        PopupMenuButton<String>(
          tooltip: 'Download last 24h logs',
          color: DevColors.panel,
          onSelected: (choice) {
            if (choice == 'open') {
              onOpenExportsFolder();
            } else {
              onExport24h(choice);
            }
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'json', child: Text('Download 24h as JSON (.json)')),
            PopupMenuItem(value: 'csv', child: Text('Download 24h as CSV (.csv)')),
            PopupMenuItem(value: 'txt', child: Text('Download 24h as Text (.txt)')),
            PopupMenuDivider(),
            PopupMenuItem(value: 'open', child: Text('Open Exports Folder')),
          ],
          child: Container(
            height: 28,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            decoration: BoxDecoration(
              color: DevColors.bg,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: DevColors.border),
            ),
            child: const Row(
              children: [
                Icon(Icons.download, size: 14, color: DevColors.text),
                SizedBox(width: 5),
                Text('Export 24h', style: TextStyle(fontSize: 12, color: DevColors.text)),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Inline per-channel 24h actions: Copy | JSON | CSV | TXT.
class ChannelExportActions extends StatelessWidget {
  final String channel;
  final VoidCallback onCopy;
  final ValueChanged<String> onExport;

  const ChannelExportActions({
    super.key,
    required this.channel,
    required this.onCopy,
    required this.onExport,
  });

  Widget _pill(String label, VoidCallback onTap, {Color color = DevColors.outCol}) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: DevColors.panel,
          borderRadius: BorderRadius.circular(3),
          border: Border.all(color: DevColors.border),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: 'Consolas',
            fontSize: 11,
            color: color,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '$channel (24h): ',
          style: const TextStyle(fontSize: 11.5, color: DevColors.muted),
        ),
        _pill('Copy', onCopy, color: DevColors.inCol),
        const SizedBox(width: 4),
        _pill('JSON', () => onExport('json')),
        const SizedBox(width: 4),
        _pill('CSV', () => onExport('csv')),
        const SizedBox(width: 4),
        _pill('TXT', () => onExport('txt')),
      ],
    );
  }
}