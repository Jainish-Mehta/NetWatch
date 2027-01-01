import 'package:material_ui/material_ui.dart';
import 'package:net_watch/models/packet_models.dart';
import 'package:net_watch/theme/dev_theme.dart';
import 'package:net_watch/widgets/export_copy_bar.dart';

/// Single message card with Clean/Raw toggle and 1-click Copy.
class PacketDetailCard extends StatelessWidget {
  final PacketEvent packet;
  final bool showRaw;
  final VoidCallback onToggleRaw;
  final ValueChanged<String> onCopyText;

  const PacketDetailCard({
    super.key,
    required this.packet,
    required this.showRaw,
    required this.onToggleRaw,
    required this.onCopyText,
  });

  @override
  Widget build(BuildContext context) {
    const mono = TextStyle(fontFamily: 'Consolas', fontSize: 12, color: DevColors.text);
    final isOut = packet.direction == 'OUT';
    final dirColor = isOut ? DevColors.outCol : DevColors.inCol;
    final displayText = showRaw ? packet.body : packet.readable;

    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: DevColors.panel,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: DevColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '${packet.timestamp}  ${packet.flowLabel}',
                style: mono.copyWith(color: dirColor, fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '${packet.method} ${packet.remoteHost}${packet.path}',
                  overflow: TextOverflow.ellipsis,
                  style: mono.copyWith(color: DevColors.muted, fontSize: 11.5),
                ),
              ),
              Text(DevFormat.bytes(packet.bytes), style: mono.copyWith(color: DevColors.muted)),
              if (packet.body.isNotEmpty) ...[
                const SizedBox(width: 10),
                InkWell(
                  onTap: onToggleRaw,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Text(
                      showRaw ? 'Clean' : 'Raw',
                      style: const TextStyle(fontSize: 11, color: DevColors.locCol),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                InkWell(
                  onTap: () => onCopyText(displayText),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Text(
                      'Copy',
                      style: TextStyle(fontSize: 11, color: DevColors.inCol),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          if (displayText.isEmpty)
            Text('(no message body)', style: mono.copyWith(color: DevColors.muted, fontSize: 11.5))
          else
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxHeight: 200),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: DevColors.bg,
                borderRadius: BorderRadius.circular(3),
                border: Border.all(color: const Color(0xFF232329)),
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  displayText,
                  style: mono.copyWith(fontSize: 12, height: 1.4),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Expanded inspector for a grouped App/Service channel row.
class ChannelExpandedPanel extends StatelessWidget {
  final ChannelRow row;
  final Set<int> rawBodyIds;
  final ValueChanged<int> onToggleRawBody;
  final ValueChanged<String> onCopyMessage;
  final VoidCallback onCopyChannel;
  final ValueChanged<String> onExportChannel;

  const ChannelExpandedPanel({
    super.key,
    required this.row,
    required this.rawBodyIds,
    required this.onToggleRawBody,
    required this.onCopyMessage,
    required this.onCopyChannel,
    required this.onExportChannel,
  });

  @override
  Widget build(BuildContext context) {
    const mono = TextStyle(fontFamily: 'Consolas', fontSize: 12, color: DevColors.text);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(28, 10, 14, 12),
      decoration: const BoxDecoration(
        color: DevColors.expandBg,
        border: Border(bottom: BorderSide(color: DevColors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 18,
                  runSpacing: 6,
                  children: [
                    Text(
                      'WHERE: ${row.location.isEmpty ? "Unknown" : row.location}',
                      style: mono.copyWith(color: DevColors.locCol),
                    ),
                    Text(
                      'IP: ${row.ip.isEmpty ? "-" : row.ip}',
                      style: mono.copyWith(color: DevColors.muted),
                    ),
                    Text(
                      'HOST: ${row.primaryHost}',
                      style: mono.copyWith(color: DevColors.muted),
                    ),
                  ],
                ),
              ),
              ChannelExportActions(
                channel: row.channel,
                onCopy: onCopyChannel,
                onExport: onExportChannel,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'RECENT MESSAGES (latest ${row.recent.length}):',
            style: const TextStyle(
              fontSize: 11,
              letterSpacing: 0.5,
              color: DevColors.muted,
              fontWeight: FontWeight.w600,
            ),
          ),
          for (final pkt in row.recent)
            PacketDetailCard(
              packet: pkt,
              showRaw: rawBodyIds.contains(pkt.id),
              onToggleRaw: () => onToggleRawBody(pkt.id),
              onCopyText: onCopyMessage,
            ),
        ],
      ),
    );
  }
}

/// Expanded inspector for a single Live Feed packet row.
class RawExpandedPanel extends StatelessWidget {
  final PacketEvent packet;
  final bool showRaw;
  final VoidCallback onToggleRawBody;
  final ValueChanged<String> onCopyMessage;
  final VoidCallback onCopyChannel;
  final ValueChanged<String> onExportChannel;

  const RawExpandedPanel({
    super.key,
    required this.packet,
    required this.showRaw,
    required this.onToggleRawBody,
    required this.onCopyMessage,
    required this.onCopyChannel,
    required this.onExportChannel,
  });

  @override
  Widget build(BuildContext context) {
    const mono = TextStyle(fontFamily: 'Consolas', fontSize: 12, color: DevColors.text);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(28, 8, 14, 12),
      decoration: const BoxDecoration(
        color: DevColors.expandBg,
        border: Border(bottom: BorderSide(color: DevColors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 18,
                  runSpacing: 6,
                  children: [
                    Text(
                      'WHERE: ${packet.location.isEmpty ? "Unknown" : packet.location}',
                      style: mono.copyWith(color: DevColors.locCol),
                    ),
                    Text(
                      'IP: ${packet.ip.isEmpty ? "-" : packet.ip}',
                      style: mono.copyWith(color: DevColors.muted),
                    ),
                  ],
                ),
              ),
              ChannelExportActions(
                channel: packet.channel,
                onCopy: onCopyChannel,
                onExport: onExportChannel,
              ),
            ],
          ),
          PacketDetailCard(
            packet: packet,
            showRaw: showRaw,
            onToggleRaw: onToggleRawBody,
            onCopyText: onCopyMessage,
          ),
        ],
      ),
    );
  }
}