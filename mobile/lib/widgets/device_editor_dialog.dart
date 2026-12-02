import 'package:flutter/material.dart';

import '../models/device.dart';
import '../models/home.dart';
import '../services/api_exception.dart';
import '../services/auth_service.dart';
import '../utils/registry_request_key.dart';

enum DeviceEditorResult { refresh, expired }

const deviceTypes = {
  'door_contact': 'Czujnik drzwi',
  'sos_button': 'Przycisk SOS',
  'flood_sensor': 'Czujnik zalania',
  'pir_sensor': 'Czujnik ruchu PIR',
  'temperature_sensor': 'Czujnik temperatury',
  'humidity_sensor': 'Czujnik wilgotności',
  'smoke_detector': 'Czujnik dymu (symulacja)',
  'co_detector': 'Czujnik CO (symulacja)',
  'gas_detector': 'Czujnik gazu (symulacja)',
};

class DeviceEditorDialog extends StatefulWidget {
  const DeviceEditorDialog({required this.auth, required this.home,
    this.device, super.key});
  final AuthService auth;
  final Home home;
  final Device? device;

  @override
  State<DeviceEditorDialog> createState() => _DeviceEditorDialogState();
}

class _DeviceEditorDialogState extends State<DeviceEditorDialog> {
  late final _name = TextEditingController(text: widget.device?.name ?? '');
  late final _room = TextEditingController(text: widget.device?.room ?? '');
  final _key = registryRequestKey();
  final _form = GlobalKey<FormState>();
  String _type = 'door_contact';
  bool _busy = false;
  bool _uncertain = false;
  bool _refresh = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _room.dispose();
    super.dispose();
  }

  String? _validate(String? value, {bool mustHaveValue = false}) {
    final text = value?.trim() ?? '';
    if ((mustHaveValue && text.isEmpty) || text.runes.length > 100 ||
        text.runes.any((r) => r < 32 || r == 127)) {
      return 'Nieprawidłowa wartość (maks. 100 znaków).';
    }
    return null;
  }

  Future<void> _save() async {
    if (_busy || _refresh || !_form.currentState!.validate()) return;
    setState(() { _busy = true; _error = null; });
    try {
      final device = widget.device;
      if (device == null) {
        await widget.auth.createDevice(widget.home, _type,
            _name.text.trim(), _room.text.trim(), _key);
      } else {
        await widget.auth.editDevice(widget.home, device,
            _name.text.trim(), _room.text.trim());
      }
      if (mounted) Navigator.pop(context, DeviceEditorResult.refresh);
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.isUnauthorized) {
        Navigator.pop(context, DeviceEditorResult.expired);
        return;
      }
      setState(() {
        if (error.statusCode == 409 || error.isForbidden || error.statusCode == 404) {
          _refresh = true;
          _error = 'Stan lub uprawnienia uległy zmianie. Odśwież urządzenia.';
        } else if (error.statusCode == 400 && !_uncertain) {
          _error = 'Sprawdź dane czujnika.';
        } else {
          _uncertain = true;
          _refresh = widget.device != null;
          _error = 'Nie potwierdzono zapisu. Ponów te same dane lub odśwież listę.';
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _uncertain = true;
          _refresh = widget.device != null;
          _error = 'Nie potwierdzono zapisu. Sprawdź listę urządzeń.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final editable = !_busy && !_uncertain && !_refresh;
    return PopScope(
      canPop: editable,
      child: AlertDialog(
        title: Text(widget.device == null ? 'Dodaj czujnik' : 'Edytuj czujnik'),
        content: SingleChildScrollView(
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.device == null) ...[
                  DropdownButtonFormField<String>(
                    initialValue: _type,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Typ czujnika'),
                    items: deviceTypes.entries.map((e) => DropdownMenuItem(
                      value: e.key, child: Text(e.value),
                    )).toList(),
                    onChanged: editable ? (value) => setState(() => _type = value!) : null,
                  ),
                  const SizedBox(height: 12),
                ],
                TextFormField(controller: _name, enabled: editable,
                  decoration: const InputDecoration(labelText: 'Nazwa czujnika'),
                  maxLength: 100, validator: (v) => _validate(v, mustHaveValue: true)),
                TextFormField(controller: _room, enabled: editable,
                  decoration: const InputDecoration(labelText: 'Pomieszczenie'),
                  maxLength: 100, validator: _validate),
                const Text('Prototyp akademicki. Rejestracja nie potwierdza połączenia czujnika.'),
                if (_busy) const LinearProgressIndicator(),
                if (_error != null) Text(_error!, style: TextStyle(
                  color: Theme.of(context).colorScheme.error)),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: _busy ? null : () => Navigator.pop(context,
              _uncertain || _refresh ? DeviceEditorResult.refresh : null),
            child: Text(_uncertain || _refresh ? 'Zamknij i odśwież' : 'Anuluj')),
          FilledButton(onPressed: _busy || _refresh ? null : _save,
            child: Text(_uncertain ? 'Ponów zapis' : 'Zapisz czujnik')),
        ],
      ),
    );
  }
}
