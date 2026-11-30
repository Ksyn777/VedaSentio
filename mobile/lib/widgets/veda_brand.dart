import 'package:flutter/material.dart';

class VedaBrand extends StatelessWidget {
  const VedaBrand({super.key, this.size = 56, this.showName = true});
  final double size;
  final bool showName;
  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Image.asset('assets/figma/vedasentio.png',
              width: 56, height: 56, semanticLabel: 'Logo VedaSentio'),
          const SizedBox(width: 12),
          Image.asset(
            'assets/figma/vedasentio.png',
            width: size,
            height: size,
            semanticLabel: 'Logo VedaSentio',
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
