import 'dart:async';

import 'package:flutter/material.dart';
import '../theme/veda_theme.dart';
import '../widgets/veda_alarm_card.dart';
import '../widgets/activity_analysis_section.dart';
import '../widgets/device_editor_dialog.dart';
import '../widgets/device_pairing_dialog.dart';
import '../utils/registry_request_key.dart';
import 'alarm_details_screen.dart';

import '../models/alarm.dart';
import '../models/device.dart';
import '../models/home.dart';
import '../models/home_details_data.dart';
import '../models/home_safety_status.dart';
import '../models/sensor_event.dart';
import '../services/alarm_status_service.dart';
import '../services/api_exception.dart';
import '../services/auth_service.dart';
import '../utils/date_time_formatter.dart';

class HomeDetailsScreen
    extends StatefulWidget {
  const HomeDetailsScreen({
    required this.home,
    required this.authService,
    required this.onSessionExpired,
    this.openedAlarmId,
    super.key,
  });

  final Home home;
  final AuthService authService;
  final Future<void> Function()
      onSessionExpired;
  final int? openedAlarmId;

  @override
  State<HomeDetailsScreen> createState() =>
      _HomeDetailsScreenState();
}

class _HomeDetailsScreenState
    extends State<HomeDetailsScreen> {
  static const Duration
      _autoRefreshInterval =
      Duration(seconds: 3);

  HomeDetailsData? _data;
  Timer? _autoRefreshTimer;

  bool _loading = true;
  bool _refreshInProgress = false;
  Future<void>? _ongoingLoad;
  int? _acknowledgingAlarmId;
  String? _errorMessage;
  DateTime? _lastUpdatedAt;
  int _activityRefreshRevision = 0;
  bool _deviceActionBusy = false;
  int _section = 0;
  int _deviceFilter = 0;
  bool _alarmHistory = false;
  String? _expandedDeviceId;
  final _pageStorage = PageStorageBucket();

  bool get _canManageDevices => widget.home.role == 'owner' && _errorMessage == null && !_deviceActionBusy;

  bool get _canManageAlarms =>
      widget.home.role == 'owner' ||
      widget.home.role == 'caregiver';

  @override
  void initState() {
    super.initState();

    if (widget.openedAlarmId != null) _section = 1;
    _load(showLoading: true);

    _autoRefreshTimer =
        Timer.periodic(
      _autoRefreshInterval,
      (_) => _load(
        showLoading: false,
      ),
    );
  }

  @override
  void dispose() {
    _autoRefreshTimer?.cancel();
    super.dispose();
  }

  Future<void> _load({
    required bool showLoading,
  }) {
    final running = _ongoingLoad;
    if (running != null) {
      return running;
    }

    final request = _fetchHomeDetails(showLoading: showLoading);
    final tracked = request.whenComplete(() {
      _ongoingLoad = null;
    });
    _ongoingLoad = tracked;
    return tracked;
  }

  Future<void> _fetchHomeDetails({
    required bool showLoading,
  }) async {
    _refreshInProgress = true;

    if (mounted && showLoading) {
      setState(() {
        _loading = true;
        _errorMessage = null;
      });
    }

    try {
      final data =
          await widget.authService
              .loadHomeDetails(
        widget.home.id,
      );

      if (!mounted) {
        return;
      }

      setState(() {
        _data = data;
        _loading = false;
        _errorMessage = null;
        _lastUpdatedAt =
            DateTime.now();
      });
    } on ApiException catch (error) {
      if (error.isUnauthorized) {
        await widget
            .onSessionExpired();

        if (!mounted) {
          return;
        }

        Navigator.of(context)
            .popUntil(
          (route) => route.isFirst,
        );

        return;
      }

      if (!mounted) {
        return;
      }

      setState(() {
        if (error.isForbidden) {
          // Revoked access must not leave cached home details on screen.
          _data = null;
          _lastUpdatedAt = null;
          _expandedDeviceId = null;
        }
        _errorMessage =
            error.isForbidden
                ? 'Nie masz dostępu do tego gospodarstwa.'
                : error.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _errorMessage =
            'Nie udało się pobrać danych gospodarstwa.';
        _loading = false;
      });
    } finally {
      _refreshInProgress = false;
    }
  }

  Future<void> _manualRefresh() async {
    await _load(showLoading: _data == null);
    if (mounted) setState(() => ++_activityRefreshRevision);
  }

  Future<void> _activitySessionExpired() async {
    await widget.onSessionExpired();
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Future<void> _refreshAfterDeviceWrite() async {
    final running = _ongoingLoad;
    if (running != null) await running;
    if (mounted) await _load(showLoading: false);
  }

  Future<void> _showDeviceDialog({Device? device, bool pairing = false}) async {
    if (!_canManageDevices) return;
    setState(() => _deviceActionBusy = true);
    try {
      final result = await showDialog<DeviceEditorResult>(
        context: context,
        barrierDismissible: false,
        builder: (_) => pairing
            ? DevicePairingDialog(auth: widget.authService, home: widget.home, device: device!)
            : DeviceEditorDialog(auth: widget.authService, home: widget.home, device: device),
      );
      if (!mounted) return;
      if (result == DeviceEditorResult.expired) {
        await _activitySessionExpired();
      } else if (result == DeviceEditorResult.refresh) {
        await _refreshAfterDeviceWrite();
      }
    } finally {
      if (mounted) setState(() => _deviceActionBusy = false);
    }
  }

  Future<void> _retireDevice(Device device) async {
    if (!_canManageDevices) return;
    setState(() => _deviceActionBusy = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Wycofać czujnik?'),
          content: const Text('Urządzenie przestanie przesyłać zdarzenia. '
            'Historia i niezakończone alarmy pozostaną. '
            'Cofnięcie dostępu MQTT może wymagać ponowienia przez serwer.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Anuluj')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Wycofaj')),
          ],
        ),
      );
      if (!mounted || confirmed != true || _errorMessage != null) return;
      final retired = await widget.authService.retireDevice(widget.home, device, registryRequestKey());
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
        retired.revocationPending
            ? 'Wycofano czujnik. Oczekiwanie na cofnięcie dostępu MQTT.'
            : 'Wycofano czujnik.',
      )));
      await _refreshAfterDeviceWrite();
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.isUnauthorized) {
        await _activitySessionExpired();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text(
          'Nie potwierdzono wycofania. Sprawdź aktualny stan urządzenia.',
        )));
        await _refreshAfterDeviceWrite();
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text(
        'Nie potwierdzono wycofania. Sprawdź aktualny stan urządzenia.',
      )));
      await _refreshAfterDeviceWrite();
    } finally {
      if (mounted) setState(() => _deviceActionBusy = false);
    }
  }

  Future<void> _acknowledge(
    Alarm alarm,
  ) async {
    if (!_canManageAlarms ||
        alarm.status != 'active' ||
        _acknowledgingAlarmId != null) {
      return;
    }

    setState(() {
      _acknowledgingAlarmId =
          alarm.id;
    });

    try {
      await widget.authService
          .acknowledgeAlarm(
        homeId: widget.home.id,
        alarmId: alarm.id,
      );

      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context)
          .showSnackBar(
        const SnackBar(
          content: Text(
            'Alarm został potwierdzony.',
          ),
        ),
      );

      // A refresh started before the POST may return the old 'active'
      // alarm. Wait for it, then force a fresh read after the mutation.
      final running = _ongoingLoad;
      if (running != null) {
        await running;
      }
      if (!mounted) {
        return;
      }

      await _load(
        showLoading: false,
      );
    } on ApiException catch (error) {
      if (error.isUnauthorized) {
        await widget
            .onSessionExpired();

        if (!mounted) {
          return;
        }

        Navigator.of(context)
            .popUntil(
          (route) => route.isFirst,
        );

        return;
      }

      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context)
          .showSnackBar(
        SnackBar(
          content: Text(
            error.isForbidden
                ? 'Nie masz uprawnień do potwierdzania alarmów.'
                : error.message,
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _acknowledgingAlarmId =
              null;
        });
      }
    }
  }

  String _lastUpdatedLabel() {
    final value = _lastUpdatedAt;

    if (value == null) {
      return 'oczekiwanie na dane';
    }

    String twoDigits(int number) =>
        number
            .toString()
            .padLeft(2, '0');

    return '${twoDigits(value.hour)}:'
        '${twoDigits(value.minute)}:'
        '${twoDigits(value.second)}';
  }

  IconData _deviceIcon(
    Device device,
  ) {
    return switch (
        device.deviceType) {
      'sos_button' =>
        Icons.sos_outlined,
      'door_contact' =>
        Icons.door_front_door_outlined,
      'smoke_detector' =>
        Icons.smoke_free_outlined,
      'co_detector' =>
        Icons.air_outlined,
      'gas_detector' =>
        Icons.gas_meter_outlined,
      'flood_sensor' =>
        Icons.water_drop_outlined,
      _ => Icons.sensors_outlined,
    };
  }

  IconData _eventIcon(
    SensorEvent event,
  ) {
    return switch (
        event.eventType) {
      'sos_pressed' => Icons.sos,
      'sos_resolved' =>
        Icons.check_circle_outline,
      'door_opened' =>
        Icons.door_front_door_outlined,
      'door_closed' =>
        Icons.door_back_door_outlined,
      'smoke_detected' =>
        Icons.warning_amber_outlined,
      'smoke_cleared' =>
        Icons.check_circle_outline,
      'co_detected' =>
        Icons.warning_amber_outlined,
      'co_cleared' =>
        Icons.check_circle_outline,
      'gas_detected' =>
        Icons.warning_amber_outlined,
      'gas_cleared' =>
        Icons.check_circle_outline,
      'flood_detected' =>
        Icons.water_drop_outlined,
      'flood_cleared' =>
        Icons.check_circle_outline,
      _ =>
        Icons.notifications_none_outlined,
    };
  }

  static const _sections = ['Przegląd', 'Alarmy', 'Urządzenia', 'Historia', 'Analiza'];
  static const _mobileSections = ['Start', 'Alarmy', 'Czujniki', 'Historia', 'Analiza'];
  static const _icons = [
    Icons.dashboard_outlined, Icons.notifications_outlined,
    Icons.sensors_outlined, Icons.history, Icons.insights_outlined,
  ];

  void _selectSection(int index) {
    if (_section == index) return;
    setState(() => _section = index);
  }

  Widget _navigationIcon(int index) {
    final count = _data?.activeAlarms.length ?? 0;
    final icon = Icon(_icons[index], size: 22);
    return index == 1 && count > 0
        ? Badge(label: Text('$count'), child: icon)
        : icon;
  }

  Widget _refreshButton() => IconButton(
    tooltip: 'Odśwież teraz',
    onPressed: _refreshInProgress ? null : _manualRefresh,
    icon: const Icon(Icons.refresh),
  );

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final content = SafeArea(
        child: Column(
          children: [
            if (_section != 0 && _data != null &&
                (_errorMessage != null || _data!.activeAlarms.isNotEmpty))
              Material(
                color: _errorMessage != null ? VedaColors.warningSoft : VedaColors.criticalSoft,
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.warning_amber_outlined),
                  title: Text(_errorMessage != null
                      ? 'Dane nieaktualne — ostatni odczyt'
                      : 'Aktywne alarmy: ${_data!.activeAlarms.length}'),
                  trailing: _section == 1 ? null : const Icon(Icons.chevron_right),
                  onTap: () => _selectSection(1),
                ),
              ),
            Expanded(
              child: PageStorage(
                bucket: _pageStorage,
                child: RefreshIndicator(onRefresh: _manualRefresh, child: _buildBody(context)),
              ),
            ),
          ],
        ),
      );
      return Scaffold(
        backgroundColor: const Color(0xFFF5F7FA),
        appBar: AppBar(
          backgroundColor: VedaColors.surface,
          centerTitle: false,
          toolbarHeight: constraints.maxWidth >= 880 && constraints.maxHeight <= 820 &&
              MediaQuery.textScalerOf(context).scale(14) <= 16.8 ? 56 : 68,
          title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('VedaSentio', style: TextStyle(color: VedaColors.primary,
              fontSize: 18, fontWeight: FontWeight.w700)),
            Text(widget.home.name, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: VedaColors.secondary)),
          ]),
          actions: [_refreshButton()],
        ),
        body: content,
        bottomNavigationBar: NavigationBar(
          backgroundColor: VedaColors.surface,
          indicatorColor: VedaColors.primarySoft,
          height: constraints.maxWidth >= 880 && constraints.maxHeight <= 820 &&
              MediaQuery.textScalerOf(context).scale(14) <= 16.8 ? 64 : 72,
          labelBehavior: constraints.maxWidth >= 375 && MediaQuery.textScalerOf(context).scale(12) <= 14
              ? NavigationDestinationLabelBehavior.alwaysShow
              : NavigationDestinationLabelBehavior.onlyShowSelected,
          selectedIndex: _section,
          onDestinationSelected: _selectSection,
          destinations: [
            for (var i = 0; i < _sections.length; i++)
              NavigationDestination(
                key: ValueKey('monitoring-nav-$i'),
                icon: _navigationIcon(i), label: _mobileSections[i]),
          ],
        ),
      );
    });
  }

  Widget _buildBody(
    BuildContext context,
  ) {
    final viewport = MediaQuery.sizeOf(context);
    final narrowOverview = _section == 0 && viewport.width < 600;
    final dense = _section == 0 &&
        (narrowOverview || (viewport.width >= 880 && viewport.height <= 820)) &&
        MediaQuery.textScalerOf(context).scale(14) <= 16.8;
    if (_loading && _data == null) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: const [
          SizedBox(
            height: 320,
            child: Center(
              child: CircularProgressIndicator(),
            ),
          ),
        ],
      );
    }

    if (_errorMessage != null && _data == null) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(20),
        children: [
          const SizedBox(
            height: 80,
          ),
          Icon(
            Icons.cloud_off_outlined,
            size: 56,
            color: Theme.of(context).colorScheme.error,
          ),
          const SizedBox(
            height: 16,
          ),
          Text(
            _errorMessage!,
            textAlign: TextAlign.center,
          ),
          const SizedBox(
            height: 16,
          ),
          Center(
            child: FilledButton.icon(
              onPressed: _manualRefresh,
              icon: const Icon(
                Icons.refresh,
              ),
              label: const Text(
                'Spróbuj ponownie',
              ),
            ),
          ),
        ],
      );
    }

    final data = _data!;

    final activeDeviceCount = data.devices.where((device) => device.isActive).length;
    final onlineCount = data.devices
        .where((device) => device.isActive && device.isOnline)
        .length;

    final offlineDeviceCount = activeDeviceCount - onlineCount;

    final safetyStatus = AlarmStatusService.fromBackendAlarms(
      data.activeAlarms,
    );

    final resolvedAlarms = data.alarmHistory
        .where(
          (alarm) => alarm.isResolved,
        )
        .toList(
          growable: false,
        );

    Alarm? openedAlarm;

    if (widget.openedAlarmId != null) {
      for (Alarm alarm in data.activeAlarms) {
        if (alarm.id == widget.openedAlarmId) {
          openedAlarm = alarm;
          break;
        }
      }

      if (openedAlarm == null) {
        for (Alarm alarm in data.alarmHistory) {
          if (alarm.id == widget.openedAlarmId) {
            openedAlarm = alarm;
            break;
          }
        }
      }
    }

    final filteredDevices = data.devices.where((device) {
      if (_deviceFilter == 3) return device.lifecycle == 'retired';
      if (device.lifecycle == 'retired') return false;
      if (_deviceFilter == 1) return device.isActive && device.isOnline;
      if (_deviceFilter == 2) return device.isActive && !device.isOnline;
      return true;
    }).toList();
    final currentDevices = data.devices.where((d) => d.lifecycle != 'retired').length;
    final activeAlarms = [...data.activeAlarms]..sort((a, b) {
      if (a.isCritical != b.isCritical) return a.isCritical ? -1 : 1;
      if (a.isAcknowledged != b.isAcknowledged) return a.isAcknowledged ? 1 : -1;
      return b.id.compareTo(a.id);
    });

    Widget alarmCard(Alarm alarm) => _AlarmCard(
      alarm: alarm,
      canAcknowledge: _canManageAlarms && alarm.status == 'active',
      acknowledging: _acknowledgingAlarmId == alarm.id,
      onAcknowledge: () => _acknowledge(alarm),
    );

    Widget analysis({bool compact = false}) => ActivityAnalysisSection(
      key: ValueKey('activity-${widget.home.id}'),
      homeId: widget.home.id,
      authService: widget.authService,
      onSessionExpired: _activitySessionExpired,
      refreshRevision: _activityRefreshRevision,
      available: _errorMessage == null,
      compact: compact,
      dense: compact && dense,
      onOpen: compact ? () => _selectSection(4) : null,
    );

    final deviceNames = {for (final d in data.devices) d.id: d.name.isEmpty ? d.id : d.name};

    Widget eventList(Iterable<SensorEvent> events, {bool framed = true}) {
      final values = events.toList();
      if (values.isEmpty) {
        if (!framed) {
          return const Padding(
            padding: EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Brak zapisanych zdarzeń', style: TextStyle(fontWeight: FontWeight.w600)),
              SizedBox(height: 4),
              Text('Zdarzenia z urządzeń pojawią się w tym miejscu.',
                style: TextStyle(color: VedaColors.secondary, fontSize: 13)),
            ]),
          );
        }
        return const _SimpleInfoCard(
          icon: Icons.history_toggle_off_outlined,
          title: 'Brak zapisanych zdarzeń',
          subtitle: 'Zdarzenia z urządzeń pojawią się w tym miejscu.',
        );
      }
      final rows = Column(children: [
        for (var i = 0; i < values.length; i++) ...[
          if (i > 0) const Divider(height: 1),
          _EventCard(
            icon: _eventIcon(values[i]),
            title: values[i].displayType,
            deviceId: deviceNames[values[i].deviceId] ?? values[i].deviceId,
            receivedAt: DateTimeFormatter.compact(values[i].receivedAt),
            value: values[i].displayValue,
          ),
        ],
      ]);
      return framed ? _Panel(padding: EdgeInsets.zero, child: rows) : rows;
    }

    Widget link(String title, int section) => Align(
      alignment: Alignment.centerLeft,
      child: TextButton(
        onPressed: () => _selectSection(section),
        child: Text('$title  ›'),
      ),
    );

    final stale = _errorMessage != null;
    final hasActiveDevices = data.devices.any((d) => d.isActive && d.lifecycle != 'paired');
    final critical = safetyStatus.level == SafetyLevel.alarm;
    final warning = safetyStatus.level == SafetyLevel.warning || offlineDeviceCount > 0;
    final lastEvent = data.recentEvents.isEmpty ? null : data.recentEvents.first;
    final monitoringLabel = critical
        ? (stale ? 'Alarm (ostatni)' : 'Alarm')
        : stale ? 'Nieaktualny'
        : !hasActiveDevices ? 'Nieaktywny'
        : warning ? 'Wymaga uwagi' : 'Aktywny';
    final monitoringColor = critical ? VedaColors.criticalText
        : stale || (hasActiveDevices && warning) ? VedaColors.warningText
        : hasActiveDevices ? VedaColors.resolvedText : VedaColors.secondary;
    final live = _LiveMonitoringCard(
      lastUpdatedLabel: _lastUpdatedLabel(),
      refreshSeconds: _autoRefreshInterval.inSeconds,
      isStale: stale,
      isInactive: !hasActiveDevices,
      dense: dense,
    );
    final safety = _SafetyStatusCard(
      status: safetyStatus,
      activeAlarmCount: data.activeAlarms.length,
      offlineDeviceCount: offlineDeviceCount,
      hasActiveDevices: hasActiveDevices,
      isStale: stale,
      footer: live,
      dense: dense,
    );

    void openEvents() => setState(() {
      _alarmHistory = false;
      _section = 3;
    });

    final overview = <Widget>[
      LayoutBuilder(builder: (context, constraints) {
        final width = constraints.maxWidth;
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final columns = width >= 820 && scale <= 1.2 ? 4
            : width >= 340 && scale <= 1.25 ? 2 : 1;
        final cards = [
          _Metric(key: const ValueKey('overview-monitoring'), dense: dense,
            icon: Icons.shield_outlined,
            label: 'Stan monitoringu', value: monitoringLabel,
            description: stale ? 'Ostatni znany stan' : 'Stan łączności i alarmów',
            keepDescription: stale,
            color: monitoringColor, onTap: () => _selectSection(1)),
          _Metric(key: const ValueKey('overview-alarms'), dense: dense,
            icon: Icons.notifications_outlined,
            label: 'Aktywne alarmy', value: '${activeAlarms.length}',
            description: stale ? 'Ostatni znany odczyt' : 'Ostatni odczyt API',
            keepDescription: stale,
            color: activeAlarms.isNotEmpty ? VedaColors.criticalText : VedaColors.primary,
            onTap: () => _selectSection(1)),
          _Metric(key: const ValueKey('overview-devices'), dense: dense,
            icon: Icons.sensors_outlined,
            label: 'Urządzenia online', value: '$onlineCount / $activeDeviceCount',
            description: '$onlineCount z $activeDeviceCount urządzeń online',
            color: stale || offlineDeviceCount > 0 ? VedaColors.warningText
                : activeDeviceCount == 0 ? VedaColors.secondary : VedaColors.resolvedText,
            onTap: () => _selectSection(2)),
          _Metric(key: const ValueKey('overview-last-event'), dense: dense,
            icon: Icons.schedule_outlined,
            label: 'Ostatnia aktywność',
            value: lastEvent == null ? 'Brak zdarzeń'
                : DateTimeFormatter.compact(lastEvent.receivedAt),
            keepDescription: lastEvent != null,
            description: lastEvent == null ? 'Nie odebrano zdarzeń'
                : deviceNames[lastEvent.deviceId] ?? lastEvent.deviceId,
            color: VedaColors.primary, onTap: openEvents),
        ];
        final metrics = Column(children: [
          for (var start = 0; start < cards.length; start += columns) ...[
            if (start > 0) const SizedBox(height: 10),
            IntrinsicHeight(child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = start; i < start + columns; i++) ...[
                  if (i > start) const SizedBox(width: 10),
                  Expanded(child: cards[i]),
                ],
              ],
            )),
          ],
        ]);
        final status = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          safety,
          if (activeAlarms.isNotEmpty) ...[
            const SizedBox(height: 8),
            alarmCard(activeAlarms.first),
            if (activeAlarms.length > 1) link('Wszystkie alarmy', 1),
          ] else if (offlineDeviceCount > 0)
            link('Sprawdź urządzenia', 2),
        ]);
        final actions = _Panel(padding: EdgeInsets.all(dense ? 12 : 16), child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _SectionTitle(title: 'Szybkie działania'),
            SizedBox(height: dense ? 8 : 12),
            LayoutBuilder(builder: (context, inner) {
              final two = inner.maxWidth >= 300 && scale <= 1.25;
              final actionWidth = two ? (inner.maxWidth - 10) / 2 : inner.maxWidth;
              return Wrap(spacing: 10, runSpacing: dense ? 6 : 10, children: [
                for (final index in [1, 2, 3, 4])
                  SizedBox(width: actionWidth, child: OutlinedButton(
                    key: ValueKey('overview-action-$index'),
                    style: OutlinedButton.styleFrom(
                      padding: EdgeInsets.symmetric(horizontal: 10, vertical: dense ? 8 : 12),
                      minimumSize: Size(0, dense ? 40 : 48),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                    ),
                    onPressed: index == 3 ? openEvents : () => _selectSection(index),
                    child: Row(children: [
                      Icon(_icons[index], size: 20, color: VedaColors.primary),
                      const SizedBox(width: 8),
                      Expanded(child: Text(_mobileSections[index],
                        style: const TextStyle(color: VedaColors.text, fontWeight: FontWeight.w600))),
                      const Icon(Icons.chevron_right, size: 18, color: VedaColors.secondary),
                    ]),
                  )),
              ]);
            }),
          ],
        ));
        final recent = _Panel(padding: EdgeInsets.zero, child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(14, dense ? 2 : 8, 8, 2),
              child: Wrap(alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center, runSpacing: 2,
                children: [
                  const _SectionTitle(title: 'Ostatnie zdarzenia'),
                  TextButton(onPressed: openEvents, child: const Text('Cała historia ›')),
                ]),
            ),
            eventList(data.recentEvents.take(3), framed: false),
          ],
        ));
        Widget split(Widget left, Widget right, {bool equal = false}) {
          if (width < 660 || scale > 1.3) {
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [left, const SizedBox(height: 12), right]);
          }
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(flex: equal ? 1 : 3, child: left),
            const SizedBox(width: 12),
            Expanded(flex: equal ? 1 : 2, child: right),
          ]);
        }

        final priorityFirst = width < 660 && (activeAlarms.isNotEmpty || stale);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (priorityFirst) ...[status, const SizedBox(height: 12)],
          metrics,
          if (narrowOverview) ...[
            if (!priorityFirst) ...[
              SizedBox(height: dense ? 8 : 14),
              status,
            ],
            SizedBox(height: dense ? 8 : 14),
          ] else ...[
            SizedBox(height: dense ? 8 : 14),
            if (priorityFirst) actions else split(status, actions),
            SizedBox(height: dense ? 8 : 14),
          ],
          split(recent, analysis(compact: true), equal: dense),
        ]);
      }),
    ];

    final alarms = <Widget>[
      if (widget.openedAlarmId != null) ...[
        const _SectionTitle(title: 'Alarm z powiadomienia'),
        const SizedBox(height: 8),
        if (openedAlarm == null)
          _SimpleInfoCard(
            icon: Icons.notifications_active_outlined,
            title: 'Alarm ID ${widget.openedAlarmId}',
            subtitle: 'Alarm nie znajduje się w pobranej historii. Odśwież dane.',
          )
        else if (openedAlarm.isResolved)
          _AlarmHistoryCard(alarm: openedAlarm)
        else
          alarmCard(openedAlarm),
        const SizedBox(height: 16),
      ],
      const _SectionTitle(title: 'Aktywne alarmy'),
      const SizedBox(height: 10),
      if (activeAlarms.isEmpty)
        _SimpleInfoCard(
          icon: Icons.verified_user_outlined,
          title: 'Brak aktywnych alarmów',
          subtitle: _errorMessage != null
              ? 'Brak alarmów w ostatnich danych. Nie można potwierdzić obecnego stanu.'
              : activeDeviceCount == 0
                  ? 'Bez aktywnych czujników nie można potwierdzić stanu domu.'
                  : 'W ostatnim odczycie API nie ma aktywnych alarmów.',
        )
      else
        for (final alarm in activeAlarms.where((a) => a.id != openedAlarm?.id))
          Padding(padding: const EdgeInsets.only(bottom: 10), child: alarmCard(alarm)),
      const SizedBox(height: 8),
      const Text('Potwierdzenie alarmu nie oznacza automatycznie usunięcia przyczyny.',
        style: TextStyle(color: VedaColors.secondary)),
    ];

    final devices = <Widget>[
      if (widget.home.role == 'owner')
        Align(alignment: Alignment.centerRight, child: FilledButton.icon(
          onPressed: _canManageDevices ? () => _showDeviceDialog() : null,
          icon: const Icon(Icons.add), label: const Text('Dodaj czujnik'),
        )),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 4, children: [
        for (final entry in [
          'Wszystkie ($currentDevices)', 'Online ($onlineCount)',
          'Offline ($offlineDeviceCount)', 'Wycofane',
        ].asMap().entries)
          ChoiceChip(
            key: ValueKey('device-filter-${entry.key}'),
            label: Text(entry.value), selected: _deviceFilter == entry.key,
            onSelected: (_) => setState(() {
              _deviceFilter = entry.key;
              _expandedDeviceId = null;
            }),
          ),
      ]),
      const SizedBox(height: 12),
      if (filteredDevices.isEmpty)
        const _SimpleInfoCard(
          icon: Icons.sensors_off_outlined, title: 'Brak urządzeń',
          subtitle: 'Brak czujników w wybranym widoku.',
        )
      else ...[
        if (MediaQuery.sizeOf(context).width >= 1000)
          const _Panel(
            padding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(children: [
              Expanded(flex: 4, child: Text('Czujnik', style: _tableHeading)),
              Expanded(flex: 3, child: Text('Łączność', style: _tableHeading)),
              Expanded(flex: 3, child: Text('Stan', style: _tableHeading)),
              Expanded(flex: 3, child: Text('Ostatni kontakt', style: _tableHeading)),
              SizedBox(width: 24),
            ]),
          ),
        ...filteredDevices.map(
            (device) {
              final latest = data.latestEventsByDevice[device.id];

              String statusText;

              if (device.lifecycle == 'pending') {
                statusText = 'Oczekuje na parowanie';
              } else if (device.lifecycle == 'paired') {
                statusText = 'Sparowano — oczekuje na heartbeat';
              } else if (device.lifecycle == 'retired') {
                statusText = device.revocationPending ? 'Wycofano — cofanie dostępu MQTT' : 'Wycofano';
              } else if (!device.isActive) {
                statusText = 'Urządzenie nieaktywne';
              } else if (!device.isOnline) {
                statusText = 'Offline';
              } else if (latest == null) {
                statusText = 'Online • brak zapisanych zdarzeń';
              } else {
                statusText = 'Online • ${latest.displayType}';
                if (latest.eventType == 'temperature_reading' || latest.eventType == 'humidity_reading') {
                  statusText += ' ${latest.displayValue}';
                }
              }

              String lastSeenText = 'Brak kontaktu z urządzeniem';

              if (device.lastSeenAt != null &&
                  device.lastSeenAt!.isNotEmpty) {
                lastSeenText =
                    'Ostatni kontakt: ${DateTimeFormatter.compact(device.lastSeenAt!)}';
              }

              return Padding(
                padding: const EdgeInsets.only(
                  bottom: 10,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    InkWell(
                      key: ValueKey('device-details-${device.id}'),
                      onTap: () => setState(() => _expandedDeviceId =
                          _expandedDeviceId == device.id ? null : device.id),
                      child: _DeviceCard(
                      icon: _deviceIcon(device),
                      name: device.name.isEmpty ? device.displayType : device.name,
                      statusText: statusText,
                      lastSeenText: lastSeenText,
                      isActive: device.isActive,
                      isOnline: device.isOnline,
                      description: device.room.isEmpty ? device.displayType
                          : '${device.displayType} • ${device.room}',
                      ),
                    ),
                    if (_expandedDeviceId == device.id)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                        child: SelectableText('ID: ${device.id}',
                          style: const TextStyle(fontSize: 12, color: VedaColors.secondary)),
                      ),
                    if (_expandedDeviceId == device.id && widget.home.role == 'owner' &&
                        device.homeId == widget.home.id &&
                        device.revision != null && device.revision! > 0 &&
                        device.lifecycle != 'retired')
                      Wrap(
                        children: [
                          if (device.lifecycle == 'pending')
                            TextButton(
                              onPressed: _canManageDevices ? () => _showDeviceDialog(device: device, pairing: true) : null,
                              child: const Text('Paruj'),
                            ),
                          TextButton(
                            onPressed: _canManageDevices ? () => _showDeviceDialog(device: device) : null,
                            child: const Text('Edytuj czujnik'),
                          ),
                          TextButton(
                            onPressed: _canManageDevices ? () => _retireDevice(device) : null,
                            child: const Text('Wycofaj czujnik'),
                          ),
                        ],
                      ),
                  ],
                ),
              );
            }
        ),
      ],
      if (_deviceFilter != 3)
        const Text('Wycofane czujniki są domyślnie ukryte.',
          style: TextStyle(color: VedaColors.secondary)),
    ];

    final history = <Widget>[
      Wrap(spacing: 8, runSpacing: 4, children: [
        ChoiceChip(label: const Text('Zdarzenia czujników'), selected: !_alarmHistory,
          onSelected: (_) => setState(() => _alarmHistory = false)),
        ChoiceChip(label: const Text('Zakończone alarmy'), selected: _alarmHistory,
          onSelected: (_) => setState(() => _alarmHistory = true)),
      ]),
      const SizedBox(height: 12),
      if (_alarmHistory) ...[
        if (resolvedAlarms.isEmpty)
          const _SimpleInfoCard(
            icon: Icons.history, title: 'Brak zakończonych alarmów',
            subtitle: 'Historia pojawi się po zakończeniu pierwszego alarmu.',
          )
        else
          for (final alarm in resolvedAlarms)
            Padding(padding: const EdgeInsets.only(bottom: 10),
              child: _AlarmHistoryCard(alarm: alarm)),
      ] else
        eventList(data.recentEvents),
    ];

    final sections = [overview, alarms, devices, history, <Widget>[analysis()]];
    final subtitles = [
      'Najważniejsze informacje o domu, bez przeszukiwania całej historii.',
      'Aktywne alarmy i potwierdzanie reakcji opiekuna.',
      'Łączność, aktualny stan, dodawanie i parowanie czujników.',
      'Zdarzenia czujników i zakończone alarmy.',
      'Indywidualny profil aktywności oparty na obserwowanych zdarzeniach.',
    ];

    return ListView(
      key: PageStorageKey('monitoring-${widget.home.id}-$_section'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        narrowOverview ? 16 : (dense ? 20 : (viewport.width >= 1000 ? 32 : 16)),
        dense ? 10 : 20,
        narrowOverview ? 16 : (dense ? 20 : (viewport.width >= 1000 ? 32 : 16)),
        dense ? 12 : 28),
      children: [
        Text(_sections[_section], style: Theme.of(context).textTheme.headlineMedium),
        if (!dense) ...[
          const SizedBox(height: 4),
          Text(subtitles[_section], style: const TextStyle(color: VedaColors.secondary)),
        ],
        SizedBox(height: dense ? 8 : 18),
        if (_errorMessage != null) ...[
          _InlineError(message: _errorMessage!),
          const SizedBox(height: 12),
        ],
        ...sections[_section],
      ],
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child, this.padding = const EdgeInsets.all(16)});
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Material(
    color: VedaColors.surface,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10),
      side: const BorderSide(color: VedaColors.border)),
    clipBehavior: Clip.antiAlias,
    child: Padding(padding: padding, child: child),
  );
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value,
    required this.description, required this.icon, required this.color,
    required this.onTap, this.dense = false, this.keepDescription = false, super.key});
  final String label, value, description;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  final bool dense;
  final bool keepDescription;

  @override
  Widget build(BuildContext context) => _Panel(
    padding: EdgeInsets.zero,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.all(dense ? 10 : 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            Container(width: dense ? 24 : 30, height: dense ? 24 : 30,
              decoration: BoxDecoration(color: color.withAlpha(20),
                borderRadius: BorderRadius.circular(9)),
              child: Icon(icon, size: 18, color: color)),
            const SizedBox(width: 8),
            Expanded(child: Text(label, style: const TextStyle(
              color: VedaColors.secondary, fontSize: 13, fontWeight: FontWeight.w500))),
          ]),
          SizedBox(height: dense ? 4 : 8),
          Text(value, style: TextStyle(fontSize: dense ? 20 : 22,
            fontWeight: FontWeight.w600, color: color, height: 1.2)),
          if (!dense || keepDescription) ...[
            SizedBox(height: dense ? 2 : 4),
            if (dense)
              Tooltip(message: description, child: Text(description,
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: VedaColors.secondary, fontSize: 12)))
            else
              Text(description, style: const TextStyle(color: VedaColors.secondary, fontSize: 12)),
          ],
        ]),
      ),
    ),
  );
}

class _SafetyStatusCard extends StatelessWidget {
  const _SafetyStatusCard({
    required this.status,
    required this.activeAlarmCount,
    required this.offlineDeviceCount,
    required this.hasActiveDevices,
    required this.isStale,
    required this.footer,
    this.dense = false,
  });

  final HomeSafetyStatus status;
  final int activeAlarmCount;
  final int offlineDeviceCount;
  final bool hasActiveDevices;
  final bool isStale;
  final Widget footer;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final hasAlarm = status.level == SafetyLevel.alarm;
    final hasWarning = status.level == SafetyLevel.warning ||
        offlineDeviceCount > 0;
    final unknown = isStale || !hasActiveDevices;

    // An unmonitored or disconnected home cannot be confirmed safe.
    final String title;
    final String message;
    if (hasAlarm) {
      title = isStale ? 'ALARM — dane nieaktualne' : 'ALARM';
      message = isStale
          ? '${status.message} Brak bieżącego połączenia z serwerem.'
          : status.message;
    } else if (isStale) {
      title = 'Stan niepotwierdzony';
      message = 'Ostatni odczyt jest nieaktualny. '
          'Nie można potwierdzić obecnego stanu domu.';
    } else if (!hasActiveDevices) {
      title = 'Monitoring nieaktywny';
      message = dense
          ? 'Brak aktywnych czujników. Stan domu niepotwierdzony.'
          : 'Brak aktywnych czujników. '
              'System nie może jeszcze potwierdzać bezpieczeństwa domu.';
    } else if (hasWarning) {
      title = 'Wymagana uwaga';
      message = offlineDeviceCount > 0 && status.level == SafetyLevel.safe
          ? 'Nie wszystkie aktywne urządzenia odpowiadają. '
              'Sprawdź połączenie lub zasilanie.'
          : status.message;
    } else {
      title = 'Brak aktywnych alarmów';
      message = 'Ostatni odczyt API nie wykazał aktywnych alarmów.';
    }

    final Color accent;
    final Color tint;
    final IconData icon;
    if (hasAlarm) {
      accent = VedaColors.criticalText;
      tint = VedaColors.criticalSoft;
      icon = Icons.crisis_alert;
    } else if (unknown) {
      accent = VedaColors.secondary;
      tint = VedaColors.primarySoft;
      icon = Icons.help_outline_rounded;
    } else if (hasWarning) {
      accent = VedaColors.warningText;
      tint = VedaColors.warningSoft;
      icon = Icons.warning_amber_outlined;
    } else {
      accent = VedaColors.resolvedText;
      tint = VedaColors.resolvedSoft;
      icon = Icons.verified_outlined;
    }

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: VedaColors.border),
      ),
      padding: EdgeInsets.all(dense ? 12 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!dense) Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Text(
                'Status domu',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  color: VedaColors.text, fontWeight: FontWeight.w600,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10, vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: tint,
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Text(
                  unknown ? 'NIEPOTWIERDZONY' : 'OSTATNI ODCZYT',
                  style: TextStyle(
                    color: accent,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          if (!dense) const SizedBox(height: 15),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                height: dense ? 36 : 42,
                width: dense ? 36 : 42,
                decoration: BoxDecoration(
                  color: tint,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: accent, size: 24),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      color: accent, fontWeight: FontWeight.w600,
                    )),
                    if (dense) ...[
                      const SizedBox(height: 4),
                      Text(message, style: const TextStyle(color: VedaColors.secondary, height: 1.3)),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (!dense) ...[
            const SizedBox(height: 12),
            Text(
              message,
              style: const TextStyle(color: VedaColors.secondary, height: 1.4),
            ),
          ],
          if (activeAlarmCount > 0) ...[
            const SizedBox(height: 12),
            Text(
              'Aktywne alarmy: $activeAlarmCount',
              style: TextStyle(color: accent, fontWeight: FontWeight.w600),
            ),
          ],
          SizedBox(height: dense ? 6 : 10),
          const Divider(height: 1),
          footer,
        ],
      ),
    );
  }
}

class _LiveMonitoringCard extends StatelessWidget {
  const _LiveMonitoringCard({
    required this.lastUpdatedLabel,
    required this.refreshSeconds,
    required this.isStale,
    required this.isInactive,
    this.dense = false,
  });

  final String lastUpdatedLabel;
  final int refreshSeconds;
  final bool isStale;
  final bool isInactive;
  final bool dense;

  @override
  Widget build(
    BuildContext context,
  ) {
    return Padding(
      padding: EdgeInsets.only(top: dense ? 6 : 12),
      child: Row(
        children: [
          Icon(
            isStale
                ? Icons.cloud_off_outlined
                : isInactive
                    ? Icons.sensors_off_outlined
                    : Icons.sync,
            size: 20,
            color: isStale || isInactive
                ? VedaColors.secondary
                : VedaColors.resolvedText,
          ),
          const SizedBox(
            width: 10,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isStale
                      ? 'Dane nieaktualne'
                      : isInactive
                          ? 'Brak aktywnych czujników'
                          : 'Monitoring na żywo',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    color: VedaColors.text,
                  ),
                ),
                const SizedBox(
                  height: 2,
                ),
                Text(
                  isStale
                      ? 'Nie można potwierdzić obecnego stanu • ostatnio $lastUpdatedLabel'
                      : isInactive
                          ? (dense ? 'Odczyt API: $lastUpdatedLabel' : 'Odczyt API: $lastUpdatedLabel • brak aktywnego monitoringu')
                          : 'Odświeżanie co $refreshSeconds s • ostatnio $lastUpdatedLabel',
                  style: const TextStyle(
                    fontSize: 12,
                    color: VedaColors.secondary,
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

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({
    required this.title,
  });

  final String title;

  @override
  Widget build(
    BuildContext context,
  ) {
    return Text(
      title,
      style: Theme.of(context).textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w600,
            color: VedaColors.text,
          ),
    );
  }
}

class _AlarmCard extends StatelessWidget {
  const _AlarmCard({
    required this.alarm,
    required this.canAcknowledge,
    required this.acknowledging,
    required this.onAcknowledge,
  });

  final Alarm alarm;
  final bool canAcknowledge;
  final bool acknowledging;
  final VoidCallback onAcknowledge;

  @override
  Widget build(BuildContext context) {
    return VedaAlarmCard(
      alarm: alarm,
      sourceLabel: alarm.deviceId,
      onTap: acknowledging ? null : () => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => AlarmDetailsScreen(
          alarm: alarm,
          sourceLabel: alarm.deviceId,
          onAcknowledge: canAcknowledge && !acknowledging ? onAcknowledge : null,
        ),
      )),
      footer: alarm.isAcknowledged || canAcknowledge
          ? Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (alarm.isAcknowledged)
            Text(alarm.acknowledgedBy == null
                ? 'Potwierdzony przez opiekuna'
                : 'Potwierdzony przez opiekuna (ID ${alarm.acknowledgedBy})',
                style: const TextStyle(color: VedaColors.secondary, fontSize: 12)),
          if (canAcknowledge)
            FilledButton(
              onPressed: acknowledging ? null : onAcknowledge,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (acknowledging)
                      const SizedBox.square(dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    else
                      const Icon(Icons.done_all, size: 20),
                    const SizedBox(width: 8),
                    Flexible(child: Text(
                      acknowledging ? 'Potwierdzanie...' : 'Potwierdź alarm',
                      textAlign: TextAlign.center,
                    )),
                  ],
                ),
              ),
            ),
        ],
      )
          : null,
    );
  }
}

class _AlarmHistoryCard extends StatelessWidget {
  const _AlarmHistoryCard({required this.alarm});
  final Alarm alarm;

  @override
  Widget build(BuildContext context) {
    return VedaAlarmCard(
      alarm: alarm,
      sourceLabel: alarm.deviceId,
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => AlarmDetailsScreen(alarm: alarm, sourceLabel: alarm.deviceId),
      )),
    );
  }
}

const _tableHeading = TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: VedaColors.secondary);

class _DeviceCard extends StatelessWidget {
  const _DeviceCard({
    required this.icon,
    required this.name,
    required this.statusText,
    required this.lastSeenText,
    required this.isActive,
    required this.isOnline,
    required this.description,
  });

  final IconData icon;
  final String name, statusText, lastSeenText, description;
  final bool isActive, isOnline;

  @override
  Widget build(BuildContext context) {
    final statusColor = !isActive
        ? VedaColors.secondary
        : isOnline ? VedaColors.resolvedText : VedaColors.warningText;
    final online = statusText.startsWith('Online • ');
    final connection = online ? 'Online' : statusText;
    final state = online ? statusText.substring('Online • '.length) : '—';
    final nameBlock = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
      Text(description, style: const TextStyle(fontSize: 12, color: VedaColors.secondary)),
    ]);
    final statusStyle = TextStyle(color: statusColor, fontWeight: FontWeight.w600, fontSize: 13);
    final time = lastSeenText.replaceFirst('Ostatni kontakt: ', '');
    return _Panel(
      padding: const EdgeInsets.all(14),
      child: LayoutBuilder(builder: (context, constraints) {
        if (MediaQuery.sizeOf(context).width >= 1000) {
          return Row(children: [
            Expanded(flex: 4, child: Padding(padding: const EdgeInsets.only(right: 12), child: nameBlock)),
            Expanded(flex: 3, child: Padding(padding: const EdgeInsets.only(right: 8),
              child: Text(connection, style: statusStyle))),
            Expanded(flex: 3, child: Padding(padding: const EdgeInsets.only(right: 8), child: Text(state))),
            Expanded(flex: 3, child: Text(time, style: const TextStyle(fontSize: 12, color: VedaColors.secondary))),
            const Icon(Icons.chevron_right, size: 24, color: VedaColors.secondary),
          ]);
        }
        return Row(children: [
          Icon(icon, size: 22, color: VedaColors.primary),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            nameBlock,
            const SizedBox(height: 4),
            Text(statusText, style: statusStyle),
            Text(lastSeenText, style: const TextStyle(color: VedaColors.secondary, fontSize: 12)),
          ])),
          const SizedBox(width: 8),
          const Icon(Icons.chevron_right, color: VedaColors.secondary),
        ]);
      }),
    );
  }
}

class _EventCard extends StatelessWidget {
  const _EventCard({
    required this.icon, required this.title, required this.deviceId,
    required this.receivedAt, required this.value,
  });

  final IconData icon;
  final String title, deviceId, receivedAt, value;

  @override
  Widget build(BuildContext context) {
    final event = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      if (value.isNotEmpty) Text(value, style: const TextStyle(fontSize: 12, color: VedaColors.secondary)),
    ]);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: LayoutBuilder(builder: (context, constraints) {
        if (constraints.maxWidth >= 600) {
          return Row(children: [
            Expanded(flex: 3, child: Text(receivedAt, style: const TextStyle(color: VedaColors.secondary, fontSize: 13))),
            Expanded(flex: 5, child: event),
            Expanded(flex: 4, child: Text(deviceId, style: const TextStyle(color: VedaColors.secondary))),
          ]);
        }
        return Row(children: [
          Icon(icon, color: VedaColors.primary, size: 22),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            event,
            const SizedBox(height: 4),
            Text('$deviceId • $receivedAt', style: const TextStyle(color: VedaColors.secondary, fontSize: 12)),
          ])),
        ]);
      }),
    );
  }
}

class _SimpleInfoCard extends StatelessWidget {
  const _SimpleInfoCard({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(
    BuildContext context,
  ) {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: VedaColors.border,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: const BoxDecoration(
              color: VedaColors.primarySoft,
              shape: BoxShape.circle,
            ),
            child: Icon(
              icon,
              color: VedaColors.secondary,
            ),
          ),
          const SizedBox(
            width: 12,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    color: VedaColors.text,
                  ),
                ),
                const SizedBox(
                  height: 4,
                ),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: VedaColors.secondary,
                    fontSize: 12,
                    height: 1.35,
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

class _InlineError extends StatelessWidget {
  const _InlineError({
    required this.message,
  });

  final String message;

  @override
  Widget build(
    BuildContext context,
  ) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: VedaColors.criticalSoft,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.error_outline,
            color: VedaColors.critical,
          ),
          const SizedBox(
            width: 10,
          ),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                color: VedaColors.criticalText,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
