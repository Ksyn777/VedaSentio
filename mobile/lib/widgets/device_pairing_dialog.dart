import 'dart:async';

import 'package:flutter/material.dart';

import '../models/device.dart';
import '../models/home.dart';
import '../services/api_exception.dart';
import '../services/auth_service.dart';
import 'device_editor_dialog.dart';

/// Owner-side local pairing. The adapter, not Flutter, performs the claim.
class DevicePairingDialog extends StatefulWidget {
  const DevicePairingDialog({required this.auth, required this.home,
    required this.device, super.key});
  final AuthService auth;
  final Home home;
  final Device device;

  @override
  State<DevicePairingDialog> createState() => _DevicePairingDialogState();
}

class _DevicePairingDialogState extends State<DevicePairingDialog>
    with WidgetsBindingObserver {
  String? _secret;
  String? _message;
  bool _busy = false;
  bool _requested = false;
  bool _foreground = true;
  int _remaining = 0;
  final _elapsed = Stopwatch();
  int _duration = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground && mounted) {
      setState(() {
        _secret = null;
        if (_requested) _message = 'Kod ukryto po opuszczeniu aplikacji.';
      });
    }
  }

  Future<void> _issue() async {
    if (_busy || _requested) return;
    setState(() { _busy = true; _requested = true; });
    // Measure from request start, so the displayed lifetime cannot exceed
    // the server's advertised lifetime due to response latency.
    _elapsed.start();
    try {
      final result = await widget.auth.beginDevicePairing(widget.home, widget.device);
      if (!mounted) return;
      _duration = result.expiresInSeconds;
      _remaining = (_duration - _elapsed.elapsed.inSeconds).clamp(0, _duration).toInt();
      setState(() {
        if (_foreground && _remaining > 0) {
          _secret = result.secret;
        } else {
          _message = 'Kod niedostępny. Sprawdź stan urządzenia.';
        }
      });
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() {
          _remaining = (_duration - _elapsed.elapsed.inSeconds).clamp(0, _duration).toInt();
          if (_remaining == 0) {
            _secret = null;
            _message = 'Kod wygasł. Zamknij i odśwież urządzenia.';
            _timer?.cancel();
          }
        });
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.isUnauthorized) {
        Navigator.pop(context, DeviceEditorResult.expired);
        return;
      }
      setState(() => _message = error.statusCode == 409
          ? 'Sesja już istnieje lub stan urządzenia się zmienił. Sprawdź listę; nieużyty kod wygasa do 10 minut.'
          : 'Nie udało się potwierdzić wydania kodu. Sprawdź dostęp i połączenie.');
    } catch (_) {
      if (mounted) setState(() => _message = 'Nie potwierdzono wydania kodu.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _secret = null;
    _timer?.cancel();
    _elapsed.stop();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AlertDialog(
      title: const Text('Parowanie lokalne — tryb testowy'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.device.name),
            Text('Dom: ${widget.home.id}'),
            Text('Czujnik: ${widget.device.id}'),
            const SizedBox(height: 8),
            const Text('Przekaż jednorazowy kod lokalnemu adapterowi testowemu '
              'lub konfiguracji USB. Nie zapisuj kodu w logach, plikach ani na GitHubie.'),
            const Text('Po claim urządzenie musi wysłać prawidłowy heartbeat MQTT/TLS. '
              'Wydanie kodu nie oznacza połączenia.'),
            if (_busy) const LinearProgressIndicator(),
            if (_secret != null) ...[
              const SizedBox(height: 8),
              Text('Pozostało około $_remaining s'),
              SelectableText(_secret!, style: const TextStyle(fontFamily: 'monospace')),
            ],
            if (_message != null) Text(_message!),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context,
          _requested ? DeviceEditorResult.refresh : null),
          child: const Text('Zamknij')),
        if (!_requested)
          FilledButton(onPressed: _issue, child: const Text('Wygeneruj kod')),
      ],
    ),
  );
}
