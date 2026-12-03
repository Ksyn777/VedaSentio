import 'dart:async';

import 'package:flutter/material.dart';

import '../config/app_config.dart';
import '../models/activity_analysis.dart';
import '../services/api_exception.dart';
import '../services/auth_service.dart';
import '../theme/veda_theme.dart';
import '../utils/date_time_formatter.dart';

/// Independent of the live alarm requests: analytics failure never hides alarms.
class ActivityAnalysisSection extends StatefulWidget {
  const ActivityAnalysisSection({
    required this.homeId,
    required this.authService,
    required this.onSessionExpired,
    this.refreshRevision = 0,
    this.available = true,
    this.compact = false,
    this.dense = false,
    this.onOpen,
    super.key,
  });

  final String homeId;
  final AuthService authService;
  final Future<void> Function() onSessionExpired;
  final int refreshRevision;
  final bool available;
  final bool compact;
  final bool dense;
  final VoidCallback? onOpen;

  @override
  State<ActivityAnalysisSection> createState() =>
      _ActivityAnalysisSectionState();
}

class _ActivityAnalysisSectionState extends State<ActivityAnalysisSection> {
  ActivityAnalysisData? _data;
  String? _error;
  bool _loading = false;
  int _generation = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.available) unawaited(_load());
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (widget.available) unawaited(_load());
    });
  }

  @override
  void didUpdateWidget(covariant ActivityAnalysisSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.homeId != widget.homeId ||
        oldWidget.authService != widget.authService ||
        oldWidget.available != widget.available) {
      ++_generation;
      _loading = false;
      _data = null;
      _error = null;
      if (widget.available) unawaited(_load());
    } else if (oldWidget.refreshRevision != widget.refreshRevision &&
        widget.available) {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    if (_loading || !widget.available) return;
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
      _data = null;
    });
    try {
      final result = await widget.authService.loadActivityAnalysis(widget.homeId);
      if (!mounted || generation != _generation) return;
      if (result.homeId != widget.homeId) {
        throw const ApiException('Nieprawidłowe gospodarstwo.');
      }
      setState(() => _data = result);
    } on ApiException catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = error.isForbidden
            ? 'Brak dostępu do analizy aktywności.'
            : 'Nie udało się pobrać analizy aktywności.';
      });
      if (error.isUnauthorized) await widget.onSessionExpired();
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() => _error = 'Nie udało się pobrać analizy aktywności.');
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  void dispose() {
    ++_generation;
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.available ? _data : null;
    final warning = data?.latest.status == 'anomaly';
    return Card(
      margin: EdgeInsets.zero,
      color: warning ? VedaColors.warningSoft : VedaColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: VedaColors.border)),
      child: Padding(
        padding: EdgeInsets.all(widget.dense ? 12 : 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Analiza aktywności',
                style: Theme.of(context).textTheme.titleMedium),
            SizedBox(height: widget.dense ? 4 : 8),
            if (AppConfig.qaDisablePush)
              Text('Środowisko testowe QA — możliwe dane syntetyczne.',
                style: widget.dense ? const TextStyle(fontSize: 12, color: VedaColors.secondary) : null),
            if (!widget.available)
              const Text('Analiza niedostępna — brak aktualnych danych domu.')
            else if (_loading)
              const Text('Pobieranie analizy aktywności…')
            else if (_error != null) ...[
              Text(_error!),
              TextButton(onPressed: _load, child: const Text('Ponów analizę')),
            ] else if (data == null)
              const Text('Brak wyników analizy.')
            else ...[
              if (widget.compact)
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (!widget.dense) ...[
                    Container(width: 38, height: 38,
                      decoration: BoxDecoration(color: VedaColors.primarySoft,
                        borderRadius: BorderRadius.circular(9)),
                      child: const Icon(Icons.insights, color: VedaColors.primary)),
                    const SizedBox(width: 10),
                  ],
                  Expanded(child: Text(switch (data.latest.status) {
                  'anomaly' => 'Wykryto nietypową aktywność',
                  'normal' => 'Zdarzenia zgodne z profilem',
                  'learning' => 'Uczenie profilu',
                  _ => 'Brak wystarczających danych',
                }, style: Theme.of(context).textTheme.titleMedium)),
                ])
              else
                _WindowSummary(window: data.latest),
              if (!widget.compact && data.history.isNotEmpty)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(bottom: 8),
                  title: const Text('Historia analizy'),
                  children: [
                    for (final window in data.history)
                      Padding(
                        padding: const EdgeInsets.only(top: 8, bottom: 8),
                        child: _WindowSummary(window: window),
                      ),
                  ],
                )
              else if (!widget.compact)
                const Text('Brak zapisanych okien obserwacji.'),
            ],
            if (widget.onOpen != null)
              TextButton(onPressed: widget.onOpen,
                style: widget.dense ? TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: const Size(0, 40)) : null,
                child: const Text('Otwórz analizę ›')),
            SizedBox(height: widget.dense ? 2 : 8),
            const Text(
              'Analiza dotyczy zdarzeń czujników, a nie stanu zdrowia '
              'lub bezpieczeństwa domownika.',
              style: TextStyle(color: VedaColors.secondary, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

class _WindowSummary extends StatelessWidget {
  const _WindowSummary({required this.window});
  final ActivityWindow window;

  String get _title => switch (window.status) {
        'anomaly' => 'Wykryto nietypową aktywność',
        'normal' => 'Zdarzenia zgodne z profilem',
        'learning' => 'Uczenie profilu',
        _ => 'Brak wystarczających danych',
      };

  String get _reason => switch (window.reason) {
        'low_activity' => 'Mniej otwarć drzwi niż zwykle.',
        'high_activity' => 'Więcej otwarć drzwi niż zwykle.',
        'long_gap' => 'Nietypowo długa przerwa między otwarciami.',
        'within_profile' => 'Wynik w wyuczonym zakresie.',
        'insufficient_history' => 'Potrzeba co najmniej 7 wcześniejszych okien tej pory.',
        'incomplete_observation' => 'Przerwa w obserwacji — nie oceniamy aktywności.',
        _ => 'Brak zakończonego okna z obserwacją.',
      };

  String _date(int epoch) => DateTimeFormatter.compact(
        DateTime.fromMillisecondsSinceEpoch(epoch * 1000, isUtc: true)
            .toIso8601String(),
      );

  @override
  Widget build(BuildContext context) {
    final warning = window.status == 'anomaly';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(warning ? Icons.warning_amber_outlined : Icons.insights,
                color: warning ? VedaColors.warningText : VedaColors.secondary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(_title,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: warning ? VedaColors.warningText : VedaColors.text,
                  )),
            ),
          ],
        ),
        Text('${_date(window.startEpoch)} – ${_date(window.endEpoch)}',
            style: const TextStyle(color: VedaColors.secondary, fontSize: 12)),
        Text(_reason),
        if (window.observedCount != null)
          Text('Zaobserwowane otwarcia: ${window.observedCount}'),
        if (window.expectedCountLow != null)
          Text('Typowy zakres: ${window.expectedCountLow}–${window.expectedCountHigh}'),
        if (window.reason == 'long_gap')
          Text('Przerwa: ${window.longestGapSeconds} s; typowa granica: '
              '${window.expectedGapHighSeconds} s'),
        if (window.status != 'unknown')
          Text('Próbki profilu: ${window.trainingSamples}'),
      ],
    );
  }
}
