import 'package:material_ui/material_ui.dart';
import 'package:net_watch/theme/dev_theme.dart';

/// Compact VS Code-style bottom status bar.
class StatusBar extends StatelessWidget {
  final bool connected;
  final bool grouped;
  final int rowCount;
  final int eventCount;
  final bool paused;
  final String? statusNotice;
  final int outBytes;
  final int inBytes;
  final VoidCallback onOpenExportsFolder;

  const StatusBar({
    super.key,
    required this.connected,
    required this.grouped,
    required this.rowCount,
    required this.eventCount,
    required this.paused,
    required this.statusNotice,
    required this.outBytes,
    required this.inBytes,
    required this.onOpenExportsFolder,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 26,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: const BoxDecoration(
        color: DevColors.panel,
        border: Border(top: BorderSide(color: DevColors.border)),
      ),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: connected ? DevColors.ok : DevColors.err,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            connected ? 'ws://127.0.0.1:8765' : 'disconnected',
            style: DevFormat.monoSmall,
          ),
          const SizedBox(width: 14),
          Text(
            grouped ? '$rowCount apps ($eventCount events)' : '$rowCount events',
            style: DevFormat.monoSmall,
          ),
          if (paused) ...[
            const SizedBox(width: 12),
            const Text(
              '[PAUSED]',
              style: TextStyle(
                fontFamily: 'Consolas',
                fontSize: 11.5,
                color: DevColors.warn,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
          if (statusNotice != null) ...[
            const SizedBox(width: 14),
            Text(
              statusNotice!,
              style: const TextStyle(
                fontFamily: 'Consolas',
                fontSize: 11.5,
                color: DevColors.ok,
              ),
            ),
            if (statusNotice!.startsWith('Saved ')) ...[
              const SizedBox(width: 8),
              InkWell(
                onTap: onOpenExportsFolder,
                child: const Text(
                  '[Open Folder]',
                  style: TextStyle(
                    fontFamily: 'Consolas',
                    fontSize: 11.5,
                    color: DevColors.outCol,
                  ),
                ),
              ),
            ],
          ],
          const Spacer(),
          Text(
            'OUT ${DevFormat.bytes(outBytes)}',
            style: const TextStyle(
              fontFamily: 'Consolas',
              fontSize: 11.5,
              color: DevColors.outCol,
            ),
          ),
          const SizedBox(width: 14),
          Text(
            'IN ${DevFormat.bytes(inBytes)}',
            style: const TextStyle(
              fontFamily: 'Consolas',
              fontSize: 11.5,
              color: DevColors.inCol,
            ),
          ),
        ],
      ),
    );
  }
}