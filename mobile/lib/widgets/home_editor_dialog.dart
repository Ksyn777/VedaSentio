import 'package:flutter/material.dart';

import '../models/home.dart';
import '../services/api_exception.dart';
import '../services/auth_service.dart';
import '../utils/registry_request_key.dart';

enum HomeEditorResult { saved, refresh, expired }

class HomeEditorDialog extends StatefulWidget {
  const HomeEditorDialog({required this.auth, this.home, super.key});

  final AuthService auth;
  final Home? home;

  @override
  State<HomeEditorDialog> createState() => _HomeEditorDialogState();
}

class _HomeEditorDialogState extends State<HomeEditorDialog> {
  late final TextEditingController _name;
  final _form = GlobalKey<FormState>();
  final _key = registryRequestKey();
  bool _saving = false;
  bool _uncertain = false;
  bool _refreshRequired = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.home?.name ?? '');
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || _refreshRequired || !_form.currentState!.validate()) return;
    final name = _name.text.trim();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final home = widget.home;
      if (home == null) {
        await widget.auth.createHome(name, _key);
      } else {
        await widget.auth.editHome(home, name);
      }
      if (mounted) Navigator.of(context).pop(HomeEditorResult.saved);
    } on ApiException catch (error) {
      if (!mounted) return;
      if (error.isUnauthorized) {
        Navigator.of(context).pop(HomeEditorResult.expired);
        return;
      }
      setState(() {
        if (error.statusCode == 409 || error.isForbidden || error.statusCode == 404) {
          _refreshRequired = true;
          _error = 'Dane lub uprawnienia uległy zmianie. Zamknij i odśwież listę.';
        } else if (error.statusCode == 400 && !_uncertain) {
          _error = 'Nieprawidłowa nazwa gospodarstwa.';
        } else {
          _uncertain = true;
          _refreshRequired = widget.home != null;
          _error = widget.home == null
              ? 'Nie potwierdzono zapisu. Ponów z tą samą nazwą lub odśwież listę.'
              : 'Nie potwierdzono zapisu. Odśwież listę przed kolejną edycją.';
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _uncertain = true;
        _refreshRequired = widget.home != null;
        _error = 'Nie potwierdzono zapisu. Sprawdź listę lub ponów operację.';
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving && !_uncertain && !_refreshRequired,
    child: AlertDialog(
      title: Text(widget.home == null ? 'Dodaj gospodarstwo' : 'Edytuj nazwę'),
      content: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _name,
                enabled: !_saving && !_uncertain && !_refreshRequired,
                decoration: const InputDecoration(labelText: 'Nazwa gospodarstwa'),
                maxLength: 100,
                validator: (value) {
                  final name = value?.trim() ?? '';
                  if (name.isEmpty || name.runes.length > 100 ||
                      name.runes.any((r) => r < 32 || r == 127)) {
                    return 'Podaj nazwę (1–100 znaków).';
                  }
                  return null;
                },
              ),
              if (_saving) const LinearProgressIndicator(),
              if (_error != null)
                Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(
            _uncertain || _refreshRequired ? HomeEditorResult.refresh : null,
          ),
          child: Text(_uncertain || _refreshRequired ? 'Zamknij i odśwież' : 'Anuluj'),
        ),
        FilledButton(
          onPressed: _saving || _refreshRequired ? null : _save,
          child: Text(_uncertain ? 'Ponów zapis' : 'Zapisz'),
        ),
      ],
    ),
  );
}
