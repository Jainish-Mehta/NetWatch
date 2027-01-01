import 'package:material_ui/material_ui.dart';
import 'package:net_watch/theme/dev_theme.dart';

/// Compact DevTools search input supporting include and -exclude terms.
class SearchFilterBar extends StatelessWidget {
  final TextEditingController controller;
  final String filter;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  const SearchFilterBar({
    super.key,
    required this.controller,
    required this.filter,
    required this.onChanged,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: DevColors.bg,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: DevColors.border),
      ),
      child: Row(
        children: [
          const Icon(Icons.search, size: 15, color: DevColors.muted),
          const SizedBox(width: 6),
          Expanded(
            child: TextField(
              controller: controller,
              style: const TextStyle(fontFamily: 'Consolas', fontSize: 12.5),
              decoration: const InputDecoration(
                hintText: 'Search app, service, message, country (e.g. Gemini -msn)',
                hintStyle: TextStyle(color: DevColors.muted, fontSize: 12),
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
              ),
              onChanged: onChanged,
            ),
          ),
          if (filter.isNotEmpty)
            InkWell(
              onTap: onClear,
              child: const Icon(Icons.close, size: 14, color: DevColors.muted),
            ),
        ],
      ),
    );
  }
}