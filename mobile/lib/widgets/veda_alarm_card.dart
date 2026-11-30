import 'package:flutter/material.dart';
import '../models/alarm.dart';
import '../theme/veda_theme.dart';
import '../utils/date_time_formatter.dart';

/// Acknowledgement does not clear the hazard. Only resolved uses green.
class AlarmPalette {
  const AlarmPalette(this.background, this.text, this.accent, this.chip);

  final Color background;
  final Color text;
  final Color accent;
  final Color chip;

  static AlarmPalette forAlarm(Alarm alarm) {
    if (alarm.isResolved) {
      return const AlarmPalette(
        VedaColors.resolvedSoft,
        VedaColors.resolvedText,
        VedaColors.resolved,
        VedaColors.resolvedChip,
      );
    }
    if (alarm.isCritical) {
      return const AlarmPalette(
        VedaColors.criticalSoft,
        VedaColors.criticalText,
        VedaColors.critical,
        VedaColors.criticalChip,
      );
    }
    return const AlarmPalette(
      VedaColors.warningSoft,
      VedaColors.warningText,
      VedaColors.warning,
      VedaColors.warningChip,
    );
  }
}

class VedaAlarmCard extends StatelessWidget {
  const VedaAlarmCard({
    required this.alarm,
    this.sourceLabel,
    this.onTap,
    this.footer,
    super.key,
  });

  final Alarm alarm;
  final String? sourceLabel;
  final VoidCallback? onTap;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final palette = AlarmPalette.forAlarm(alarm);
    final statusStyle = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      color: palette.text,
    );

    return Material(
      color: palette.background,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: Container(
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: palette.accent, width: 5)),
        ),
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Only the summary opens details. The footer has its own actions,
            // so tapping a disabled acknowledgement button cannot navigate.
            InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(14),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    alignment: Alignment.center,
                    child: Image.asset(
                      alarm.isResolved
                          ? 'assets/figma/check.png'
                          : 'assets/figma/alert.png',
                      width: 23,
                      height: 23,
                      color: palette.text,
                      excludeFromSemantics: true,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          alarm.typeLabel,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: palette.text,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: palette.chip,
                            borderRadius: BorderRadius.circular(100),
                          ),
                          child: Wrap(
                            spacing: 4,
                            children: [
                              Text('${alarm.severityLabel} •',
                                  style: statusStyle),
                              Text(alarm.statusLabel, style: statusStyle),
                            ],
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          DateTimeFormatter.compact(alarm.startedAt),
                          style: const TextStyle(
                            fontSize: 12,
                            color: VedaColors.secondary,
                          ),
                        ),
                        if (sourceLabel != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Źródło: $sourceLabel',
                            style: const TextStyle(
                              fontSize: 12,
                              color: VedaColors.secondary,
                            ),
                          ),
                        ],
                        if (alarm.resolvedAt != null &&
                            alarm.resolvedAt!.isNotEmpty)
                          Text(
                            'Zakończono: ${DateTimeFormatter.compact(alarm.resolvedAt!)}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: VedaColors.secondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (onTap != null) ...[
                    const SizedBox(width: 8),
                    Image.asset(
                      'assets/figma/chevron.png',
                      width: 18,
                      height: 18,
                      color: palette.text,
                      excludeFromSemantics: true,
                    ),
                  ],
                ],
              ),
            ),
            if (footer != null) ...[
              const SizedBox(height: 16),
              footer!,
            ],
          ],
        ),
      ),
    );
  }
}
