# Odbiór #86 — aktywne alarmy na pulpicie
Baza PR #70 (1987ca5). Backend: wyłącznie kompatybilny opcjonalny kursor alarmów; bez zmian MQTT, schematu PostgreSQL ani konfiguracji runnera.
Pulpit korzysta z istniejącego /api/homes/{homeId}/alarms?active=true oraz /devices dla domów z alarmami. Nie czyta ograniczonej historii. Pierwszy odczyt limit=500; po nasyceniu odczyt rosnąco po ID (`after_id=0`, potem ostatnie ID), do 20 stron po 500 na cykl. Stary backend dla małych odpowiedzi pozostaje kompatybilny, lecz brak przesuwania kursora albo niepełne strony oznaczają niepełne dane; znane zagrożenia nie są usuwane. Każda strona nadal wymaga uprawnienia do domu. Stronicowanie nie jest atomowym snapshotem bazy; nowe/rozwiązane alarmy są korygowane kolejnym odczytem. Odczyt co 15 s na widocznym pulpicie, bez nakładających się odczytów w tej samej sesji; ręczny refresh, powrót z zakładki/monitoringu/szczegółów, wznowienie aplikacji. 15 s jest propozycją kompromisu pomiędzy obciążeniem a opóźnieniem, nie gwarancją doręczenia. Alarmy nieaktualne są oznaczone, 403/404 usuwa dane danego domu, 401 kończy sesję. Identyfikator urządzenia zastępuje nazwę tylko gdy jej nie udało się pobrać. Kliknięcie otwiera istniejące szczegóły, owner/caregiver może potwierdzić, viewer nie. Potwierdzenie nie kończy zagrożenia.

## Windows PowerShell 7
Po zakończeniu poprzedniego QA zamknij aplikację. Z istniejącego worktree:
```powershell
cd "$HOME\vs70-qa"
git fetch origin
git worktree add --detach "$HOME\vs86-qa" origin/feat/86-dashboard-active-alarms
cd "$HOME\vs86-qa\mobile"
flutter pub get
flutter analyze
flutter test test/dashboard_active_alarms_test.dart test/dashboard_alarm_pagination_test.dart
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
Nowe testy widgetowe i istniejąca regresja UI są zapisane w repo, nie stanowią dowodu E2E. Native smoke sprawdza prawdziwe usługi, nie widoczność widgetów. Ręczny odbiór #86 i test na dwóch prawdziwych gospodarstwach nadal PENDING. Flutter SDK niedostępne w środowisku autora zmian; wyniki CI i lokalne do odnotowania oddzielnie. Limit dotychczasowego API: 100 domyślnie, maks. 500. Dodano kursor i testy mock 501 alarmów oraz regresję PostgreSQL. Przy przekroczeniu budżetu stron UI jawnie sygnalizuje niepełne dane. Pełny odbiór stronicowania wymaga builda backendu z #88, nie starego exe #62; dotychczasowy exe nadaje się wyłącznie do podstawowego małego scenariusza UI. Telefonia/FCM #87/#82 i fizyczne ESP32 NOT RUN.
