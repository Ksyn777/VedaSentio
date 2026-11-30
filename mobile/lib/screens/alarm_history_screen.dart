import 'package:flutter/material.dart';
import '../theme/veda_theme.dart';
import '../widgets/veda_alarm_card.dart';

import '../models/alarm.dart';
import '../models/session_data.dart';
import '../services/api_exception.dart';
import '../services/auth_service.dart';
import 'alarm_details_screen.dart';

class AlarmHistoryScreen extends StatefulWidget {
  const AlarmHistoryScreen({
    required this.session,
    required this.auth,
    required this.onSessionExpired,
    this.isActive = true,
    super.key,
  });

  final SessionData session;
  final AuthService auth;
  final Future<void> Function() onSessionExpired;
  final bool isActive;

  @override
  State<AlarmHistoryScreen> createState() => _AlarmHistoryScreenState();
}

class _AlarmHistoryScreenState extends State<AlarmHistoryScreen> {
  int _selectedHomeIndex = 0;
  String _selectedFilter = 'all';
  bool _loading = true;
  String? _errorMessage;
  List<Alarm> _alarms = const [];
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    if (widget.isActive) {
      _loadHistory();
    } else {
      _loading = false;
    }
  }

  @override
  void didUpdateWidget(covariant AlarmHistoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) {
      _loadHistory();
    }
  }

  Future<void> _loadHistory() async {
    final generation = ++_loadGeneration;
    if (widget.session.homes.isEmpty) {
      setState(() {
        _loading = false;
        _alarms = const [];
        _errorMessage = null;
      });
      return;
    }

    setState(() {
      _loading = true;
      _errorMessage = null;
    });

    final home = widget.session.homes[_selectedHomeIndex];

    try {
      final alarms = await widget.auth.loadHomeAlarms(
        home.id,
        limit: 50,
      );

      if (!mounted || generation != _loadGeneration) {
        return;
      }

      setState(() {
        _alarms = alarms;
        _loading = false;
      });
    } on ApiException catch (error) {
      if (!mounted || generation != _loadGeneration) {
        return;
      }
      if (error.isUnauthorized) {
        await widget.onSessionExpired();
        return;
      }

      if (!mounted || generation != _loadGeneration) {
        return;
      }

      setState(() {
        _errorMessage = error.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || generation != _loadGeneration) {
        return;
      }

      setState(() {
        _errorMessage = 'Nie udało się pobrać historii alarmów.';
        _loading = false;
      });
    }
  }

  void _selectHome(int index) {
    if (_selectedHomeIndex == index) {
      return;
    }

    setState(() {
      _selectedHomeIndex = index;
      _alarms = const [];
      _loading = true;
      _errorMessage = null;
    });

    _loadHistory();
  }

  List<Alarm> _filteredAlarms() {
    List<Alarm> result = [];

    for (final alarm in _alarms) {
      if (_selectedFilter == 'critical' && !alarm.isCritical) {
        continue;
      }

      if (_selectedFilter == 'warning' && alarm.isCritical) {
        continue;
      }

      result.add(alarm);
    }

    return result;
  }

  String _alarmSourceLabel(Alarm alarm) {
    if (alarm.alarmType == 'sos') {
      return 'Przycisk SOS';
    }

    if (alarm.alarmType == 'smoke') {
      return 'Czujnik dymu';
    }

    if (alarm.alarmType == 'co') {
      return 'Czujnik CO';
    }

    if (alarm.alarmType == 'gas') {
      return 'Czujnik gazu';
    }

    if (alarm.alarmType == 'flood') {
      return 'Czujnik zalania';
    }

    if (alarm.alarmType == 'device_offline') {
      return 'Problem z połączeniem urządzenia';
    }

    if (alarm.deviceId.isEmpty) {
      return 'Urządzenie';
    }

    return 'Urządzenie ${alarm.deviceId}';
  }

  IconData _alarmIcon(Alarm alarm) {
    if (alarm.alarmType == 'sos') {
      return Icons.sos;
    }

    if (alarm.alarmType == 'smoke') {
      return Icons.local_fire_department_outlined;
    }

    if (alarm.alarmType == 'co' || alarm.alarmType == 'gas') {
      return Icons.warning_amber_rounded;
    }

    if (alarm.alarmType == 'flood') {
      return Icons.water_drop_outlined;
    }

    if (alarm.alarmType == 'device_offline') {
      return Icons.wifi_off_rounded;
    }

    if (alarm.isResolved) {
      return Icons.history_rounded;
    }

    return Icons.crisis_alert;
  }

  void _openAlarmDetails(Alarm alarm) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => AlarmDetailsScreen(
          alarm: alarm,
          sourceLabel: _alarmSourceLabel(alarm),
        ),
      ),
    );
  }

  Widget _buildHomeSelector() {
    if (widget.session.homes.length <= 1) {
      return const SizedBox.shrink();
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: List.generate(
        widget.session.homes.length,
        (index) {
          final home = widget.session.homes[index];

          return FilterChip(
            selected: _selectedHomeIndex == index,
            onSelected: (_) => _selectHome(index),
            label: Text(home.name),
            selectedColor: VedaColors.primarySoft,
            checkmarkColor: VedaColors.primary,
            backgroundColor: Colors.white,
            side: const BorderSide(
              color: VedaColors.border,
            ),
          );
        },
      ),
    );
  }

  Widget _buildAlarmFilter(
    String label,
    String value,
  ) {
    bool selected = _selectedFilter == value;

    return ChoiceChip(
      selected: selected,
      onSelected: (_) {
        setState(() {
          _selectedFilter = value;
        });
      },
      label: Text(label),
      selectedColor: VedaColors.primarySoft,
      backgroundColor: Colors.white,
      side: const BorderSide(
        color: VedaColors.border,
      ),
      labelStyle: TextStyle(
        color: selected ? VedaColors.primary : VedaColors.secondary,
        fontWeight: FontWeight.w600,
      ),
      showCheckmark: false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final visibleAlarms = _filteredAlarms();

    return SafeArea(
      child: RefreshIndicator(
        onRefresh: _loadHistory,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 22, 20, 28),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Historia alarmów',
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                          color: VedaColors.text,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
                IconButton(
                  tooltip: 'Odśwież teraz',
                  onPressed: _loading ? null : _loadHistory,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Wszystkie zarejestrowane alarmy i ostrzeżenia w jednym miejscu.',
              style: TextStyle(
                color: VedaColors.secondary,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 22),
            _buildHomeSelector(),
            if (widget.session.homes.length > 1) const SizedBox(height: 22),
            if (widget.session.homes.isNotEmpty) ...[
              Text(
                widget.session.homes[_selectedHomeIndex].name,
                style: const TextStyle(
                  color: VedaColors.text,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _buildAlarmFilter('Wszystkie', 'all'),
                  _buildAlarmFilter('Krytyczne', 'critical'),
                  _buildAlarmFilter('Ostrzeżenia', 'warning'),
                ],
              ),
              const SizedBox(height: 16),
            ],
            if (_loading)
              const Padding(
                padding: EdgeInsets.only(top: 60),
                child: Center(
                  child: CircularProgressIndicator(),
                ),
              )
            else if (_errorMessage != null)
              _HistoryMessageCard(
                icon: Icons.cloud_off_outlined,
                title: 'Nie udało się pobrać historii',
                subtitle: _errorMessage!,
              )
            else if (widget.session.homes.isEmpty)
              const _HistoryMessageCard(
                icon: Icons.home_outlined,
                title: 'Brak gospodarstw',
                subtitle: 'Nie masz jeszcze przypisanego gospodarstwa.',
              )
            else if (_alarms.isEmpty)
              const _HistoryMessageCard(
                icon: Icons.verified_user_outlined,
                title: 'Brak alarmów',
                subtitle: 'Historia alarmów jest obecnie pusta.',
              )
            else if (visibleAlarms.isEmpty)
              const _HistoryMessageCard(
                icon: Icons.filter_alt_off_outlined,
                title: 'Brak wyników',
                subtitle: 'W tej kategorii nie ma obecnie żadnych alarmów.',
              )
            else
              ...visibleAlarms.map(
                (alarm) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _AlarmHistoryCard(
                    alarm: alarm,
                    sourceLabel: _alarmSourceLabel(alarm),
                    icon: _alarmIcon(alarm),
                    onTap: () => _openAlarmDetails(alarm),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _AlarmHistoryCard extends StatelessWidget {
  const _AlarmHistoryCard({
    required this.alarm,
    required this.sourceLabel,
    required this.icon,
    required this.onTap,
  });

  final Alarm alarm;
  final String sourceLabel;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => VedaAlarmCard(
        alarm: alarm,
        sourceLabel: sourceLabel,
        onTap: onTap,
      );
}

class _HistoryMessageCard extends StatelessWidget {
  const _HistoryMessageCard({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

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
      child: Row(
        children: [
          Icon(
            icon,
            color: VedaColors.primary,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: VedaColors.text,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: VedaColors.secondary,
                    height: 1.3,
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
