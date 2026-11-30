# Odbiór #86 — aktywne alarmy na pulpicie
Baza PR #70 (1987ca5). Bez zmian backendu, MQTT, PostgreSQL ani konfiguracji runnera.
Pulpit korzysta z istniejącego /api/homes/{homeId}/alarms?active=true oraz /devices dla domów z alarmami. Nie czyta ograniczonej historii. Odczyt co 15 s na widocznym pulpicie, bez nakładających się odczytów w tej samej sesji; ręczny refresh, powrót z zakładki/monitoringu/szczegółów, wznowienie aplikacji. 15 s jest propozycją kompromisu pomiędzy obciążeniem a opóźnieniem, nie gwarancją doręczenia. Alarmy nieaktualne są oznaczone, 403/404 usuwa dane danego domu, 401 kończy sesję. Identyfikator urządzenia zastępuje nazwę tylko gdy jej nie udało się pobrać. Kliknięcie otwiera istniejące szczegóły, owner/caregiver może potwierdzić, viewer nie. Potwierdzenie nie kończy zagrożenia.

## Windows PowerShell 7
Po zakończeniu poprzedniego QA zamknij aplikację. Z istniejącego worktree:
```powershell
cd "$HOME\vs70-qa"
git fetch origin
git worktree add --detach "$HOME\vs86-qa" origin/feat/86-dashboard-active-alarms
cd "$HOME\vs86-qa\mobile"
flutter pub get
flutter analyze
flutter test test/dashboard_active_alarms_test.dart
flutter test
cd ..
$backend = "$HOME\.codex\worktrees\isolated-software-demo\VedaSentio-Git\backend\build\Debug\vedasentio_backend.exe"
./scripts/test_flutter_live_api_qa.ps1 -ConfirmIsolatedEnvironment -BackendPath $backend
cd mobile
flutter build windows --debug --target lib/main.dart --dart-define=VEDASENTIO_QA_DISABLE_PUSH=true --dart-define=VEDASENTIO_API_BASE_URL=http://127.0.0.1:18080
cd ..
./scripts/start_flutter_live_qa.ps1 -ConfirmIsolatedEnvironment -BackendPath $backend
$id = $global:VEDASENTIO_QA_ID
. ./scripts/flutter_live_qa_common.ps1
$null = Assert-FlutterQaState $id
./scripts/mqtt_test_event.ps1 -HomeId home_001 -DeviceId sos_001 -EventType sos_pressed -ValueJson true
```
Właściwy e-mail jest wypisany przez launcher. Wybierz hasło minimum 10 znaków. Na pulpicie sprawdź czerwony SOS, otwórz szczegóły i potwierdź, kolor pozostaje czerwony. Brak heartbeat syntetycznych czujników po przekroczeniu progu może utworzyć żółte ostrzeżenie offline — sprawdź równoczesną widoczność. Nie zatrzymuj usług innych projektów.
```powershell
$null = Assert-FlutterQaState $id
./scripts/mqtt_test_event.ps1 -HomeId home_001 -DeviceId sos_001 -EventType sos_resolved -ValueJson false
```
Sprawdź zniknięcie SOS z pulpitu, zachowaną historię, odświeżenie i wylogowanie. Zamknij aplikację.
```powershell
./scripts/stop_isolated_qa.ps1 -Id $id -ConfirmStop
```
Nie uruchamiaj równolegle testów RentPark mogących zmieniać inwentarz Dockera. Nie wyłączaj kontroli bezpieczeństwa.

## Granice
Nowe testy widgetowe i istniejąca regresja UI są zapisane w repo, nie stanowią dowodu E2E. Native smoke sprawdza prawdziwe usługi, nie widoczność widgetów. Ręczny odbiór #86 i test na dwóch prawdziwych gospodarstwach nadal PENDING. Flutter SDK niedostępne w środowisku autora zmian; wyniki CI i lokalne do odnotowania oddzielnie. Sprawdzić ograniczenia/paginację istniejącego endpointu active=true podczas przeglądu backendu; nie deklarować nieograniczonej liczby alarmów bez weryfikacji. Telefonia/FCM #87/#82 i fizyczne ESP32 NOT RUN.
