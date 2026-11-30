import 'package:flutter/material.dart';
import '../theme/veda_theme.dart';
import '../widgets/veda_alarm_card.dart';

import '../models/alarm.dart';
import '../utils/date_time_formatter.dart';

class AlarmDetailsScreen extends StatelessWidget {
  const AlarmDetailsScreen({
    required this.alarm,
    required this.sourceLabel,
    this.onAcknowledge,
    super.key,
  });

  final Alarm alarm;
  final String sourceLabel;
  final VoidCallback? onAcknowledge;

  String _resolutionLabel() {
    if (alarm.resolutionSource == null || alarm.resolutionSource!.isEmpty) {
      return 'Brak informacji';
    }

    if (alarm.resolutionSource == 'sensor_event' ||
        alarm.resolutionSource == 'sensor') {
      return 'Zdarzenie z czujnika';
    }

    if (alarm.resolutionSource == 'heartbeat') {
      return 'Urządzenie ponownie online';
    }

    if (alarm.resolutionSource == 'manual') {
      return 'Ręcznie';
    }

    return alarm.resolutionSource!;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: VedaColors.background,
      appBar: AppBar(
        backgroundColor: VedaColors.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: const Text(
          'Szczegóły alarmu',
          style: TextStyle(
            color: VedaColors.text,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        children: [
          VedaAlarmCard(alarm: alarm),
          if (onAcknowledge != null && alarm.status == 'active') ...[
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () {
                Navigator.of(context).pop();
                onAcknowledge!();
              },
              child: const Text('Potwierdź alarm'),
            ),
            const SizedBox(height: 8),
            const Text(
                'Potwierdzenie nie kończy alarmu. Zagrożenie może nadal trwać.',
                style: TextStyle(color: VedaColors.secondary, fontSize: 12)),
          ],
          const SizedBox(height: 20),
          _DetailsCard(
            title: 'Informacje',
            children: [
              _DetailsRow(
                icon: Icons.sensors_outlined,
                label: 'Źródło',
                value: sourceLabel,
              ),
              if (alarm.deviceId.isNotEmpty)
                _DetailsRow(
                  icon: Icons.memory_outlined,
                  label: 'Identyfikator urządzenia',
                  value: alarm.deviceId,
                ),
              _DetailsRow(
                icon: Icons.home_outlined,
                label: 'Gospodarstwo',
                value: alarm.homeId,
              ),
              _DetailsRow(
                icon: Icons.flag_outlined,
                label: 'Poziom',
                value: alarm.severityLabel,
              ),
              _DetailsRow(
                icon: Icons.info_outline_rounded,
                label: 'Status',
                value: alarm.statusLabel,
              ),
            ],
          ),
          const SizedBox(height: 14),
          _DetailsCard(
            title: 'Przebieg zdarzenia',
            children: [
              _DetailsRow(
                icon: Icons.play_circle_outline_rounded,
                label: 'Rozpoczęto',
                value: DateTimeFormatter.compact(alarm.startedAt),
              ),
              if (alarm.acknowledgedAt != null &&
                  alarm.acknowledgedAt!.isNotEmpty)
                _DetailsRow(
                  icon: Icons.done_all_rounded,
                  label: 'Potwierdzono',
                  value: DateTimeFormatter.compact(alarm.acknowledgedAt!),
                ),
              if (alarm.acknowledgedBy != null)
                _DetailsRow(
                    icon: Icons.person_outline,
                    label: 'Potwierdził',
                    value: 'ID ${alarm.acknowledgedBy}'),
              if (alarm.resolvedAt != null && alarm.resolvedAt!.isNotEmpty)
                _DetailsRow(
                  icon: Icons.check_circle_outline_rounded,
                  label: 'Zakończono',
                  value: DateTimeFormatter.compact(alarm.resolvedAt!),
                ),
              if (alarm.isResolved)
                _DetailsRow(
                  icon: Icons.rule_outlined,
                  label: 'Sposób zakończenia',
                  value: _resolutionLabel(),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: VedaColors.border,
              ),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  color: VedaColors.primary,
                ),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Historia alarmu jest zachowywana po jego zakończeniu, aby opiekun mógł później sprawdzić przebieg zdarzenia.',
                    style: TextStyle(
                      color: VedaColors.secondary,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailsCard extends StatelessWidget {
  const _DetailsCard({
    required this.title,
    required this.children,
  });

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: VedaColors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              color: VedaColors.text,
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 14),
          ...children,
        ],
      ),
    );
  }
}

class _DetailsRow extends StatelessWidget {
  const _DetailsRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 13),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            icon,
            color: VedaColors.primary,
            size: 20,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    color: VedaColors.secondary,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: const TextStyle(
                    color: VedaColors.text,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
