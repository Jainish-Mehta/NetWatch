import 'package:material_ui/material_ui.dart';
import 'package:net_watch/models/packet_models.dart';
import 'package:net_watch/theme/dev_theme.dart';
import 'package:net_watch/widgets/packet_inspector.dart';

/// Main content area: column header bar + scrollable click-to-expand zebra table.
class PacketTable extends StatelessWidget {
  final bool grouped;
  final List<ChannelRow> channelRows;
  final List<PacketEvent> packets;
  final String? expandedChannelKey;
  final int? expandedPacketId;
  final Set<int> rawBodyIds;
  final ValueChanged<String> onToggleChannelExpand;
  final ValueChanged<int> onTogglePacketExpand;
  final ValueChanged<int> onToggleRawBody;
  final ValueChanged<String> onCopyMessage;
  final ValueChanged<String> onCopyChannel;
  final void Function(String format, String channel) onExportChannel;

  const PacketTable({
    super.key,
    required this.grouped,
    required this.channelRows,
    required this.packets,
    required this.expandedChannelKey,
    required this.expandedPacketId,
    required this.rawBodyIds,
    required this.onToggleChannelExpand,
    required this.onTogglePacketExpand,
    required this.onToggleRawBody,
    required this.onCopyMessage,
    required this.onCopyChannel,
    required this.onExportChannel,
  });

  Widget _headerCell(String label, {double? width, bool right = false}) {
    final child = Text(
      label,
      textAlign: right ? TextAlign.right : TextAlign.left,
      style: const TextStyle(
        fontSize: 11,
        letterSpacing: 0.6,
        fontWeight: FontWeight.w600,
        color: DevColors.muted,
      ),
    );
    return width != null ? SizedBox(width: width, child: child) : Expanded(child: child);
  }

  @override
  Widget build(BuildContext context) {
    final rowCount = grouped ? channelRows.length : packets.length;

    return Column(
      children: [
        // Table column headers
        Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: const BoxDecoration(
            color: Color(0xFF19191C),
            border: Border(bottom: BorderSide(color: DevColors.border)),
          ),
          child: grouped
              ? Row(
                  children: [
                    const SizedBox(width: 20),
                    _headerCell('LAST', width: 68),
                    _headerCell('APP / SERVICE'),
                    _headerCell('TYPE', width: 88),
                    _headerCell('LOCATION', width: 175),
                    _headerCell('REQS', width: 42, right: true),
                    _headerCell('OUT', width: 74, right: true),
                    _headerCell('IN', width: 74, right: true),
                  ],
                )
              : Row(
                  children: [
                    const SizedBox(width: 20),
                    _headerCell('TIME', width: 68),
                    _headerCell('FLOW', width: 195),
                    _headerCell('MESSAGE / ACTIVITY'),
                    _headerCell('LOCATION', width: 155),
                    _headerCell('SIZE', width: 74, right: true),
                  ],
                ),
        ),

        // Scrollable zebra table
        Expanded(
          child: ListView.builder(
            itemCount: rowCount,
            itemBuilder: (context, i) {
              final rowBg = i.isEven ? DevColors.bg : DevColors.rowAlt;
              return grouped
                  ? _buildChannelItem(channelRows[i], rowBg)
                  : _buildPacketItem(packets[i], rowBg);
            },
          ),
        ),
      ],
    );
  }

  Widget _buildChannelItem(ChannelRow r, Color rowBg) {
    final isOpen = expandedChannelKey == r.key;
    return Column(
      children: [
        InkWell(
          onTap: () => onToggleChannelExpand(r.key),
          child: Container(
            height: 29,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: isOpen ? const Color(0xFF222228) : rowBg,
              border: const Border(bottom: BorderSide(color: Color(0xFF1F1F24))),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 20,
                  child: Icon(
                    isOpen ? Icons.expand_more : Icons.chevron_right,
                    size: 16,
                    color: DevColors.muted,
                  ),
                ),
                SizedBox(
                  width: 68,
                  child: Text(r.lastTime,
                      style: DevFormat.mono.copyWith(color: DevColors.muted)),
                ),
                Expanded(
                  child: Row(
                    children: [
                      Text(
                        r.channel,
                        style: DevFormat.mono.copyWith(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          r.primaryHost,
                          overflow: TextOverflow.ellipsis,
                          style: DevFormat.mono.copyWith(
                              color: DevColors.muted, fontSize: 11.5),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  width: 88,
                  child: Text(
                    r.category,
                    overflow: TextOverflow.ellipsis,
                    style: DevFormat.mono.copyWith(
                      fontSize: 11.5,
                      color: DevFormat.categoryColor(r.category),
                    ),
                  ),
                ),
                SizedBox(
                  width: 175,
                  child: Text(
                    DevFormat.shortLocation(r.location),
                    overflow: TextOverflow.ellipsis,
                    style: DevFormat.mono.copyWith(
                        color: DevColors.locCol, fontSize: 11.5),
                  ),
                ),
                SizedBox(
                  width: 42,
                  child: Text(
                    '${r.reqCount}',
                    textAlign: TextAlign.right,
                    style: DevFormat.mono.copyWith(color: DevColors.muted),
                  ),
                ),
                SizedBox(
                  width: 74,
                  child: Text(
                    DevFormat.bytes(r.outBytes),
                    textAlign: TextAlign.right,
                    style: DevFormat.mono.copyWith(color: DevColors.outCol),
                  ),
                ),
                SizedBox(
                  width: 74,
                  child: Text(
                    DevFormat.bytes(r.inBytes),
                    textAlign: TextAlign.right,
                    style: DevFormat.mono.copyWith(color: DevColors.inCol),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (isOpen)
          ChannelExpandedPanel(
            row: r,
            rawBodyIds: rawBodyIds,
            onToggleRawBody: onToggleRawBody,
            onCopyMessage: onCopyMessage,
            onCopyChannel: () => onCopyChannel(r.channel),
            onExportChannel: (fmt) => onExportChannel(fmt, r.channel),
          ),
      ],
    );
  }

  Widget _buildPacketItem(PacketEvent p, Color rowBg) {
    final isIn = p.direction == 'IN';
    final isOpen = expandedPacketId == p.id;
    final previewLine = (p.readable.isNotEmpty && !p.readable.startsWith('['))
        ? p.readable.split('\n').first
        : (p.summary.isNotEmpty ? p.summary : '${p.method} ${p.remoteHost}${p.path}');

    return Column(
      children: [
        InkWell(
          onTap: () => onTogglePacketExpand(p.id),
          child: Container(
            height: 29,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: isOpen ? const Color(0xFF222228) : rowBg,
              border: const Border(bottom: BorderSide(color: Color(0xFF1F1F24))),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 20,
                  child: Icon(
                    isOpen ? Icons.expand_more : Icons.chevron_right,
                    size: 16,
                    color: DevColors.muted,
                  ),
                ),
                SizedBox(
                  width: 68,
                  child: Text(p.timestamp,
                      style: DevFormat.mono.copyWith(color: DevColors.muted)),
                ),
                SizedBox(
                  width: 195,
                  child: Text(
                    p.flowLabel,
                    overflow: TextOverflow.ellipsis,
                    style: DevFormat.mono.copyWith(
                      fontWeight: FontWeight.w600,
                      color: isIn ? DevColors.inCol : DevColors.outCol,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    previewLine,
                    overflow: TextOverflow.ellipsis,
                    style: DevFormat.mono,
                  ),
                ),
                SizedBox(
                  width: 155,
                  child: Text(
                    DevFormat.shortLocation(p.location),
                    overflow: TextOverflow.ellipsis,
                    style: DevFormat.mono.copyWith(
                        color: DevColors.locCol, fontSize: 11.5),
                  ),
                ),
                SizedBox(
                  width: 74,
                  child: Text(
                    DevFormat.bytes(p.bytes),
                    textAlign: TextAlign.right,
                    style: DevFormat.mono,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (isOpen)
          RawExpandedPanel(
            packet: p,
            showRaw: rawBodyIds.contains(p.id),
            onToggleRawBody: () => onToggleRawBody(p.id),
            onCopyMessage: onCopyMessage,
            onCopyChannel: () => onCopyChannel(p.channel),
            onExportChannel: (fmt) => onExportChannel(fmt, p.channel),
          ),
      ],
    );
  }
}