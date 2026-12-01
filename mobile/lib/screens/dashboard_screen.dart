import 'dart:async';

import 'package:flutter/material.dart';
import '../theme/veda_theme.dart';

import '../models/alarm.dart';
import '../models/home.dart';
import '../models/session_data.dart';
import '../services/api_exception.dart';
import '../widgets/veda_alarm_card.dart';
import '../widgets/home_editor_dialog.dart';
import '../services/auth_service.dart';
import 'account_screen.dart';
import 'activity_screen.dart';
import 'alarm_history_screen.dart';
import 'alarm_details_screen.dart';
import 'home_details_screen.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    required this.session,
    required this.auth,
    required this.onLogout,
    required this.onSessionExpired,
    this.onSessionChanged,
    super.key,
  });

  final SessionData session;
  final AuthService auth;
  final Future<void> Function() onLogout;
  final Future<void> Function() onSessionExpired;
  final void Function(SessionData)? onSessionChanged;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

typedef _HomeAlarmSnapshot = ({
  List<Alarm> alarms,
  Map<String, String> deviceNames,
});

class _DashboardScreenState extends State<DashboardScreen>
    with WidgetsBindingObserver {
  int _selectedIndex = 0;
  final _snapshots = <String, _HomeAlarmSnapshot>{};
  final _failedHomes = <String>{};
  final _acknowledging = <(String, int)>{};
  Timer? _timer;
  bool _foreground = true;
  bool _loading = false;
  bool _refreshRequested = false;
  int _generation = 0;
  bool _homesLoading = false;
  bool _homeEditorOpen = false;
  String? _homesError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground = WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _startPolling();
    _refresh();
  }

  @override
  void didUpdateWidget(covariant DashboardScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.session, widget.session) ||
        !identical(oldWidget.auth, widget.auth)) {
      _invalidate();
      _homesLoading = false;
      _homeEditorOpen = false;
      _homesError = null;
      _selectedIndex = 0;
      _startPolling();
      _refresh();
    }
  }

  void _invalidate() {
    _generation++;
    _snapshots.clear();
    _failedHomes.clear();
    _acknowledging.clear();
    _loading = false;
    _refreshRequested = false;
  }

  void _startPolling() {
    _timer?.cancel();
    _timer = null;
    if (!_foreground || _selectedIndex != 0 || widget.session.homes.isEmpty) {
      return;
    }
    // Poll only the active dashboard; skip covered routes.
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted && ModalRoute.of(context)?.isCurrent != false) {
        _refresh();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _startPolling();
    if (_foreground && _selectedIndex == 0) {
      _refresh(afterNavigation: true);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _generation++;
    super.dispose();
  }

  Future<void> _refresh({bool afterNavigation = false}) async {
    if (!mounted || !_foreground || _selectedIndex != 0) return;
    if (_loading) {
      _refreshRequested |= afterNavigation;
      return;
    }
    final generation = _generation;
    final session = widget.session;
    final auth = widget.auth;
    if (session.homes.isEmpty) return;
    setState(() => _loading = true);
    final next = <String, _HomeAlarmSnapshot>{};
    final failed = <String>{};
    final forbidden = <String>{};
    var unauthorized = false;
    await Future.wait(session.homes.map((home) async {
      try {
        final data = await auth.loadDashboardHome(home.id);
        final unique = <int, Alarm>{};
        for (final alarm in data.alarms) {
          if (alarm.homeId != home.id || alarm.id <= 0) {
            throw const ApiException('Nieprawidłowe dane alarmów.');
          }
          if (alarm.isActive) unique[alarm.id] = alarm;
        }
        if (!data.complete) {
          failed.add(home.id);
          // Keep previously seen hazards when the server could not return
          // every page. Only a complete response may clear them.
          for (final alarm in _snapshots[home.id]?.alarms ?? const <Alarm>[]) {
            unique.putIfAbsent(alarm.id, () => alarm);
          }
        }
        next[home.id] = (
          alarms: unique.values.toList(),
          deviceNames: {
            if (!data.complete) ...?_snapshots[home.id]?.deviceNames,
            ...data.deviceNames,
          },
        );
      } on ApiException catch (error) {
        if (error.isUnauthorized) unauthorized = true;
        if (error.isForbidden || error.statusCode == 404) {
          forbidden.add(home.id);
        }
        failed.add(home.id);
      } catch (_) {
        failed.add(home.id);
      }
    }));
    if (!mounted || generation != _generation) return;
    if (unauthorized) {
      setState(_invalidate);
      _timer?.cancel();
      await widget.onSessionExpired();
      return;
    }
    final repeat = _refreshRequested;
    setState(() {
      _snapshots.addAll(next);
      for (final id in forbidden) {
        _snapshots.remove(id);
      }
      _failedHomes
        ..clear()
        ..addAll(failed);
      _loading = false;
      _refreshRequested = false;
    });
    if (repeat) await _refresh();
  }

  Future<void> _logout() async {
    setState(_invalidate);
    await widget.onLogout();
  }

  List<({Home home, Alarm alarm})> _activeAlarms() {
    final entries = <({Home home, Alarm alarm})>[
      for (final home in widget.session.homes)
        for (final alarm in _snapshots[home.id]?.alarms ?? const <Alarm>[])
          (home: home, alarm: alarm),
    ];
    entries.sort((a, b) {
      if (a.alarm.isCritical != b.alarm.isCritical) {
        return a.alarm.isCritical ? -1 : 1;
      }
      final aTime = DateTime.tryParse(a.alarm.startedAt);
      final bTime = DateTime.tryParse(b.alarm.startedAt);
      if (aTime != null && bTime != null) {
        final timeOrder = bTime.compareTo(aTime);
        if (timeOrder != 0) return timeOrder;
      } else if (aTime != null || bTime != null) {
        return aTime != null ? -1 : 1;
      }
      final idOrder = b.alarm.id.compareTo(a.alarm.id);
      return idOrder != 0 ? idOrder : a.home.id.compareTo(b.home.id);
    });
    return entries;
  }

  String _source(Home home, Alarm alarm) {
    final name = _snapshots[home.id]?.deviceNames[alarm.deviceId];
    final device = name ?? (alarm.deviceId.isEmpty
        ? 'Urządzenie nieznane'
        : 'Urządzenie ${alarm.deviceId}');
    return '${home.name} • $device';
  }

  Widget _homeAlarmState(Home home) {
    final alarms = _snapshots[home.id]?.alarms;
    final unknown = alarms == null || _failedHomes.contains(home.id);
    final critical = alarms?.any((a) => a.isCritical) ?? false;
    final count = alarms?.length ?? 0;
    final label = count > 0
        ? '${critical ? 'Alarm krytyczny' : 'Ostrzeżenie'} • $count'
        : unknown || _loading
            ? 'Stan nieznany / sprawdzanie'
            : 'Brak aktywnych alarmów';
    return Text(
      unknown && count > 0 ? '$label • dane nieaktualne' : label,
      style: TextStyle(
        color: count > 0
            ? (critical ? VedaColors.criticalText : VedaColors.warningText)
            : VedaColors.secondary,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
    );
  }

  List<Widget> _alarmSection() {
    final entries = _activeAlarms();
    final incomplete = widget.session.homes.any(
      (home) => !_snapshots.containsKey(home.id) ||
          _failedHomes.contains(home.id),
    );
    return [
      Row(
        children: [
          Expanded(
            child: Text('Aktywne alarmy',
                style: Theme.of(context).textTheme.titleLarge),
          ),
          IconButton(
            tooltip: 'Odśwież alarmy',
            onPressed: _loading ? null : () => _refresh(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      if (_loading) const LinearProgressIndicator(),
      if (incomplete && (!_loading || _failedHomes.isNotEmpty))
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Text(
            'Nie udało się sprawdzić wszystkich gospodarstw. '
            'Stan bezpieczeństwa jest nieznany; widoczne alarmy mogą być nieaktualne.',
            style: TextStyle(color: VedaColors.warningText),
          ),
        ),
      if (entries.isEmpty && !incomplete && !_loading)
        Text(widget.session.homes.isEmpty
            ? 'Brak gospodarstw do monitorowania'
            : 'Brak aktywnych alarmów'),
      for (final entry in entries)
        Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 4),
          child: VedaAlarmCard(
            key: ValueKey('dashboard-${entry.home.id}-${entry.alarm.id}'),
            alarm: entry.alarm,
            sourceLabel: _source(entry.home, entry.alarm),
            onTap: _failedHomes.contains(entry.home.id)
                ? null
                : () => _openAlarm(entry.home, entry.alarm),
          ),
        ),
      const SizedBox(height: 24),
    ];
  }

  Future<void> _openAlarm(Home home, Alarm alarm) async {
    final canAck = (home.role == 'owner' || home.role == 'caregiver') &&
        alarm.status == 'active' &&
        !_acknowledging.contains((home.id, alarm.id));
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AlarmDetailsScreen(
          alarm: alarm,
          sourceLabel: _source(home, alarm),
          onAcknowledge: canAck ? () => _acknowledge(home, alarm) : null,
        ),
      ),
    );
    if (mounted) await _refresh(afterNavigation: true);
  }

  Future<void> _acknowledge(Home home, Alarm alarm) async {
    if (!mounted || (home.role != 'owner' && home.role != 'caregiver')) return;
    final key = (home.id, alarm.id);
    if (!_acknowledging.add(key)) return;
    final generation = _generation;
    try {
      await widget.auth.acknowledgeAlarm(homeId: home.id, alarmId: alarm.id);
    } on ApiException catch (error) {
      if (!mounted || generation != _generation) return;
      if (error.isUnauthorized) {
        setState(_invalidate);
        _timer?.cancel();
        await widget.onSessionExpired();
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message)),
      );
    } catch (_) {
      if (!mounted || generation != _generation) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Nie udało się potwierdzić alarmu.')),
      );
    } finally {
      if (mounted && generation == _generation) {
        _acknowledging.remove(key);
        await _refresh(afterNavigation: true);
      }
    }
  }

  Future<void> _refreshHomes({bool saved = false}) async {
    if (_homesLoading || widget.onSessionChanged == null) return;
    final session = widget.session;
    final auth = widget.auth;
    setState(() { _homesLoading = true; _homesError = null; });
    bool current() => mounted && identical(widget.session, session) && identical(widget.auth, auth);
    try {
      final next = await auth.refreshHomeSession();
      if (!current()) return;
      if (next.user.id != session.user.id) throw const ApiException('Sesja uległa zmianie.');
      widget.onSessionChanged!(next);
    } on ApiException catch (error) {
      if (!current()) return;
      if (error.isUnauthorized) {
        await widget.onSessionExpired();
        return;
      }
      setState(() => _homesError = saved
          ? 'Zapis potwierdzony, ale lista nie została odświeżona. Ponów odczyt.'
          : 'Nie udało się odświeżyć gospodarstw. Ponów odczyt.');
    } catch (_) {
      if (current()) setState(() => _homesError = 'Nie udało się odświeżyć gospodarstw. Ponów odczyt.');
    } finally {
      if (current()) setState(() => _homesLoading = false);
    }
  }

  Future<void> _editHome([Home? home]) async {
    if (_homeEditorOpen || _homesLoading || _homesError != null || widget.onSessionChanged == null) return;
    final session = widget.session;
    final auth = widget.auth;
    setState(() => _homeEditorOpen = true);
    final result = await showDialog<HomeEditorResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => HomeEditorDialog(auth: auth, home: home),
    );
    if (!mounted || !identical(session, widget.session) || !identical(auth, widget.auth)) return;
    setState(() => _homeEditorOpen = false);
    if (result == HomeEditorResult.expired) {
      await widget.onSessionExpired();
    } else if (result != null) {
      await _refreshHomes(saved: result == HomeEditorResult.saved);
    }
  }

  Future<void> _openHome(
    BuildContext context,
    int index,
  ) async {
    final home = widget.session.homes[index];

    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => HomeDetailsScreen(
          home: home,
          authService: widget.auth,
          onSessionExpired: widget.onSessionExpired,
        ),
      ),
    );
    if (mounted) await _refresh(afterNavigation: true);
  }

  String _roleLabel(String role) {
    if (role == 'owner') {
      return 'Właściciel';
    }

    if (role == 'caregiver') {
      return 'Opiekun';
    }
    if (role == 'viewer') {
      return 'Obserwator';
    }

    return role.isEmpty ? 'Użytkownik' : role;
  }

  Widget _buildHomeTab(BuildContext context) {
    return SafeArea(
      child: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
          children: [
            const Text(
              'VedaSentio',
              style: TextStyle(
                color: VedaColors.text,
                fontSize: 24,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 32),
            Text(
              'Witaj, ${widget.session.user.displayName}',
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    color: VedaColors.text,
                    fontWeight: FontWeight.w600,
                  ),
            ),
            const SizedBox(height: 5),
            Text(
              widget.session.user.email,
              style: const TextStyle(
                color: VedaColors.secondary,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Sprawdź aktualny stan bezpieczeństwa swoich bliskich.',
              style: TextStyle(
                color: VedaColors.secondary,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 30),
            ..._alarmSection(),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Twoje gospodarstwa',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          color: VedaColors.text,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
                Container(
                  width: 42,
                  height: 42,
                  decoration: const BoxDecoration(
                    color: VedaColors.primarySoft,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.home_work_outlined,
                    color: VedaColors.primary,
                    size: 22,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (widget.onSessionChanged != null) ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: _homesLoading || _homeEditorOpen || _homesError != null ? null : () => _editHome(),
                    icon: const Icon(Icons.add),
                    label: const Text('Dodaj gospodarstwo'),
                  ),
                  OutlinedButton(
                    onPressed: _homesLoading || _homeEditorOpen ? null : () => _refreshHomes(),
                    child: const Text('Odśwież gospodarstwa'),
                  ),
                ],
              ),
              if (_homesLoading) const LinearProgressIndicator(),
              if (_homesError != null) Text(_homesError!, style: const TextStyle(color: VedaColors.warningText)),
              const SizedBox(height: 12),
            ],
            if (widget.session.homes.isEmpty)
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: VedaColors.border,
                  ),
                ),
                child: const Row(
                  children: [
                    Icon(
                      Icons.home_outlined,
                      color: VedaColors.secondary,
                    ),
                    SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Brak przypisanych gospodarstw',
                        style: TextStyle(
                          color: VedaColors.text,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              ...List.generate(
                widget.session.homes.length,
                (index) {
                  final home = widget.session.homes[index];
  
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(22),
                        onTap: () => _openHome(context, index),
                        child: Ink(
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(22),
                            border: Border.all(
                              color: VedaColors.border,
                            ),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x0F000000),
                                blurRadius: 18,
                                offset: Offset(0, 8),
                              ),
                            ],
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 56,
                                height: 56,
                                decoration: const BoxDecoration(
                                  color: VedaColors.primarySoft,
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.home_outlined,
                                  color: VedaColors.primary,
                                  size: 29,
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      home.name,
                                      style: const TextStyle(
                                        color: VedaColors.text,
                                        fontSize: 17,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 5),
                                    Text(
                                      'Dom • ${_roleLabel(home.role)}',
                                      style: const TextStyle(
                                        color: VedaColors.secondary,
                                        fontSize: 13,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    _homeAlarmState(home),
                                    if (widget.onSessionChanged != null && home.role == 'owner')
                                      TextButton(
                                        onPressed: _homesLoading || _homeEditorOpen || _homesError != null || home.revision == null || home.revision! < 1
                                            ? null : () => _editHome(home),
                                        child: const Text('Edytuj nazwę'),
                                      ),
                                    const SizedBox(height: 10),
                                    const Row(
                                      children: [
                                        Icon(
                                          Icons.sensors_outlined,
                                          size: 17,
                                          color: VedaColors.primary,
                                        ),
                                        SizedBox(width: 6),
                                        Flexible(
                                            child: Text(
                                          'Otwórz monitoring',
                                          style: TextStyle(
                                            color: VedaColors.primary,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        )),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const Icon(
                                Icons.chevron_right_rounded,
                                color: VedaColors.secondary,
                                size: 28,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: VedaColors.background,
      body: IndexedStack(
        index: _selectedIndex,
        children: [
          _buildHomeTab(context),
          ActivityScreen(
            key: ObjectKey(widget.session),
            isActive: _selectedIndex == 1,
            session: widget.session,
            auth: widget.auth,
            onSessionExpired: widget.onSessionExpired,
          ),
          AlarmHistoryScreen(
            key: ValueKey((widget.session, 'history')),
            isActive: _selectedIndex == 2,
            session: widget.session,
            auth: widget.auth,
            onSessionExpired: widget.onSessionExpired,
          ),
          AccountScreen(
            session: widget.session,
            onLogout: _logout,
          ),
        ],
      ),
      bottomNavigationBar: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: NavigationBar(
            selectedIndex: _selectedIndex,
            onDestinationSelected: (index) {
              setState(() {
                _selectedIndex = index;
              });
              _startPolling();
              if (index == 0) _refresh(afterNavigation: true);
            },
            height: 72,
            backgroundColor: Colors.white,
            indicatorColor: VedaColors.primary,
            surfaceTintColor: Colors.transparent,
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home_rounded, color: Colors.white),
                label: 'Dom',
              ),
              NavigationDestination(
                icon: Icon(Icons.timeline_outlined),
                selectedIcon: Icon(Icons.timeline_rounded, color: Colors.white),
                label: 'Aktywność',
              ),
              NavigationDestination(
                icon: Icon(Icons.history_outlined),
                selectedIcon: Icon(Icons.history_rounded, color: Colors.white),
                label: 'Historia',
              ),
              NavigationDestination(
                icon: Icon(Icons.person_outline_rounded),
                selectedIcon: Icon(Icons.person_rounded, color: Colors.white),
                label: 'Konto',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
