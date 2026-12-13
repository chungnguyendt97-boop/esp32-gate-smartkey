import 'package:flutter/material.dart';

class GateStatusTiles extends StatelessWidget {
  const GateStatusTiles({
    required this.doorStatus,
    required this.bleStatus,
    required this.wifiStatus,
    super.key,
  });

  final String doorStatus;
  final String bleStatus;
  final String wifiStatus;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const spacing = 8.0;
        final columns = constraints.maxWidth < 440 ? 2 : 3;
        final tileWidth =
            (constraints.maxWidth - spacing * (columns - 1)) / columns;
        final tiles = [
          _StatusTile(label: 'Cảm biến cửa', value: doorStatus),
          _StatusTile(label: 'BLE', value: bleStatus),
          _StatusTile(label: 'Wi-Fi / IP', value: wifiStatus),
        ];

        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final tile in tiles)
              SizedBox(width: tileWidth, child: tile),
          ],
        );
      },
    );
  }
}

class _StatusTile extends StatelessWidget {
  const _StatusTile({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF0D1524),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF22304A)),
      ),
      child: Column(
        children: [
          Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: Color(0xFF8B9BB8)),
          ),
          const SizedBox(height: 4),
          Tooltip(
            message: value,
            child: Text(
              value,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }
}
