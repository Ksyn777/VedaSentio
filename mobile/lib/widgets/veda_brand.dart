import 'package:flutter/material.dart';

class VedaBrand extends StatelessWidget {
  const VedaBrand({super.key, this.size = 56, this.showName = true});
  final double size;
  final bool showName;
  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(size * 0.23),
            child: Image.asset(
              'assets/figma/vedasentio.png',
              width: size,
              height: size,
              semanticLabel: 'Logo VedaSentio',
            ),
          ),
          if (showName) ...[
            const SizedBox(width: 12),
            const Flexible(
              child: Text(
                'VedaSentio',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ],
      );
}
