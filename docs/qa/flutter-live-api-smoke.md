# Flutter z prawdziwym API w izolowanym QA — Issue #67

Refs #67, #18, #19, #21, #61. Baza: PR #62 (`3b74971`). Nie wymaga PR #58, #64 ani #66. Nie zmienia backendu, schematu bazy ani infrastruktury start/stop.

## Status odbioru

- **PASS — programowa integracja Flutter Windows:** prawdziwy AuthService, natywny flutter_secure_storage z osobnym kluczem QA, PostgreSQL 17, Mosquitto i backend C++/JWT API. Logowanie ownera, odtworzenie zapisanej sesji, home_001 i urządzenia, sos_pressed → sos/critical/active → acknowledged → sos_resolved → ten sam resolved/sensor w historii; wylogowanie czyści sesję QA.
- W rzeczywistym przebiegu owner ID=1, alarm ID=1, source_event_id=1 i last_event_id=2 po rozwiązaniu. Powiązania są sprawdzane po ID i unikalnym timestampie, nie na podstawie HTTP 200 czy wyniku publikacji. Powtórne potwierdzenie jest sprawdzane jako idempotentne; nie tworzy drugiego alarmu.
- **PENDING — ręczny odbiór UI:** logowanie przez formularz, widoczność alarmu, kliknięcie potwierdzenia i oglądanie historii. integration_test wykonuje rzeczywisty kod usług, ale nie sprawdza wyglądu ekranów. W tej sesji nie używano Computer Use, myszy, klawiatury pulpitu, automatycznych kliknięć ani zrzutów ekranu.
- **PASS — odporność w istniejących testach widgetów:** home_details_network_test i alarm_acknowledgement_flow_test obejmują brak połączenia/timeout, nieaktualne dane, retry, 401, 403, błąd potwierdzenia i wielokrotne kliknięcie. Są to testy z kontrolowanymi odpowiedziami; nie są pełnym UI E2E na sieci.
- Fizyczne ESP32, Android/emulator i FCM na telefonie: **NOT RUN**.

## Wymagania

Windows 11, PowerShell 7, lokalny Docker Desktop Linux, Flutter 3.44.2 (Dart 3.12.2) z Windows Desktop, Visual Studio C++, CMake oraz gotowe vedasentio_backend.exe i vedasentio_create_dev_user.exe z DLL w tym samym katalogu. Dla kompilacji backendu użyj instrukcji [izolowanego QA](isolated-software-demo.md). Test może użyć istniejącego builda z #62 — nie pobieraj ponownie vcpkg ani Firebase SDK.

Porty własnego QA: PostgreSQL 127.0.0.1:15433, MQTT 127.0.0.1:28883 i API 127.0.0.1:18080. Zajęte porty przerywają start. Istniejące kontenery 1883/5433 nie są zatrzymywane ani zmieniane.

## Jawny tryb debug QA

Wszystkie polecenia poniżej używają `--dart-define=VEDASENTIO_QA_DISABLE_PUSH=true`. To świadomy wariant QA, domyślnie wyłączony. Startup dopuszcza go wyłącznie w debug z lokalnym HTTP (loopback lub alias emulatora 10.0.2.2). Normalne buildy zachowują dotychczasowe Firebase i klucz sesji vedasentio_access_token. QA używa odrębnego vedasentio_qa_access_token.

Na Windows sam brak Firebase poświadczeń nie wystarczał: konfiguracja próbowała pobrać natywny SDK. QA CMake przygotowuje w build/ kopie reguł i rejestracji bez firebase_core. Nie edytuje plików generowanych przez Flutter, zachowuje inne pluginy, w tym secure storage i testy. Dla QA dopuszcza tylko Debug. Zwykła konfiguracja nadal używa oryginalnych plików i Firebase. Pokrywają to testy CMake unset/false/true i regresje Dart obu kluczy sesji. Pełnego zwykłego Windows builda z dużym Firebase SDK nie pobierano/nie kompilowano; sprawdzono jego niezmienioną konfigurację.

## Kontrole programowe i prawdziwy test API

Z katalogu głównego tego worktree:

```powershell
cd mobile
flutter pub get
flutter analyze
flutter test
flutter test test/qa_push_configuration_test.dart --dart-define=VEDASENTIO_QA_DISABLE_PUSH=true --dart-define=VEDASENTIO_API_BASE_URL=http://127.0.0.1:18080
cd ..
./scripts/test_flutter_qa_configuration.ps1
$backend = 'C:/Users/kamil/.codex/worktrees/isolated-software-demo/VedaSentio-Git/backend/build/Debug/vedasentio_backend.exe'
./scripts/test_flutter_live_api_qa.ps1 -ConfirmIsolatedEnvironment -BackendPath $backend
```

Runner używa istniejącego start/stop #62 i narzędzia tworzącego użytkownika. Weryfikuje pełne ID, etykiety, sieć, lokalne porty i właściciela procesu/nasłuchu. Fikcyjne hasło losuje do pamięci. Wyłącznie na czas natywnego testu przekazuje je w krótkotrwałym pliku session.json w prywatnym katalogu TEMP poza repozytorium; test usuwa go po odczycie, a finally usuwa pozostałości. JWT nigdy nie jest drukowany ani zapisywany do repo. Nie otwieraj ani nie publikuj fixture. Native test używa produkcyjnego AuthService i rzeczywistego magazynu QA, nie atrap HTTP/storage. Publikacje idą przez istniejący mqtt_test_event.ps1. Na końcu czyści QA sesję, zatrzymuje tylko własne zasoby i porównuje konfigurację oraz stan wcześniejszych kontenerów.

**Ważne:** integration_test nadpisuje plik exe w katalogu build. Przed demonstracją zawsze wykonaj poniższy build lib/main.dart. Launcher sprawdza, czy jest to właściwy normalny target z flagami QA i API; nie uruchamia przypadkiem binarki testowej lub zwykłego klienta na porcie 8080.

## Ręczna demonstracja — użytkownik wykonuje kliknięcia

### 1. Zbuduj normalną aplikację QA

```powershell
cd mobile
flutter build windows --debug --target lib/main.dart --dart-define=VEDASENTIO_QA_DISABLE_PUSH=true --dart-define=VEDASENTIO_API_BASE_URL=http://127.0.0.1:18080
cd ..
```

### 2. Uruchom osobne QA i aplikację

W nowym terminalu PowerShell 7 w katalogu repo, bez wczytywania istniejącego .env:

```powershell
$backend = 'C:/Users/kamil/.codex/worktrees/isolated-software-demo/VedaSentio-Git/backend/build/Debug/vedasentio_backend.exe'
./scripts/start_flutter_live_qa.ps1 -ConfirmIsolatedEnvironment -BackendPath $backend
$id = $global:VEDASENTIO_QA_ID
```

Skrypt poprosi o wybrane przez Ciebie fikcyjne hasło (minimum 10 znaków) i wypisze e-mail flutter-<id>@example.invalid. Hasła nie drukuje ani nie zapisuje w repo. Użyj tego e-maila i hasła w formularzu Fluttera, kliknij **Zaloguj**. Otwórz kartę **Dom testowy** (home_001, rola Właściciel). Sprawdź urządzenia door_001 i sos_001.

Do pokazania bieżącego stanu drzwi, w tym samym terminalu:

```powershell
. ./scripts/flutter_live_qa_common.ps1
$null = Assert-FlutterQaState $id
./scripts/mqtt_test_door_contact.ps1 -State opened
```

W aplikacji kliknij ikonę **Odśwież teraz**. Powinien pojawić się nowy stan/zdarzenie otwarcia drzwi, urządzenie online i aktualny kontakt. Brak kontaktu przez ponad 2 minuty może później pokazać offline — syntetyczny publikator nie wysyła heartbeat w tle.

### 3. Wywołaj SOS i sprawdź szczegóły

```powershell
$null = Assert-FlutterQaState $id
./scripts/mqtt_test_event.ps1 -HomeId home_001 -DeviceId sos_001 -EventType sos_pressed -ValueJson true
```

Po automatycznym odświeżeniu lub **Odśwież teraz** oczekuj stanu **ALARM**, jednego alarmu **Alarm SOS**, poziomu **Krytyczny**, statusu **Aktywny** i urządzenia sos_001. Otwórz szczegóły alarmu i sprawdź typ, poziom, status i czas; wróć do karty alarmu.

### 4. Potwierdź z aplikacji

Kliknij **Potwierdź alarm** na aktywnej karcie jako owner. Oczekuj **Potwierdzony**, informacji o opiekunie i braku ponownej aktywnej akcji. Odśwież ponownie: ten sam alarm ma pozostać potwierdzony, bez duplikatu. Potwierdzenie nie oznacza zakończenia zagrożenia.

### 5. Zakończ SOS

```powershell
$null = Assert-FlutterQaState $id
./scripts/mqtt_test_event.ps1 -HomeId home_001 -DeviceId sos_001 -EventType sos_resolved -ValueJson false
```

Odśwież aplikację. Nie powinno być aktywnego SOS; w **Historia alarmów** ten sam alarm ma status **Zakończony**. W szczegółach źródło rozwiązania to **Zdarzenie z czujnika** (backend sensor). Inne ostrzeżenia offline, jeśli minęły 2 minuty, nie oznaczają drugiego SOS.

### 6. Zakończ demonstrację

Wyloguj się ręcznie w aplikacji, zamknij jej okno, a następnie:

```powershell
./scripts/stop_isolated_qa.ps1 -Id $id -ConfirmStop
```

Nie używaj prune ani compose down -v. Przy przerwanym starcie ID jest w komunikacie QA; launcher sprząta własne częściowo utworzone QA przez istniejący stop. Gdy własność jest niejasna, stop przerywa zamiast usuwać cudze zasoby. Terminal przechowuje konfigurację testową tylko w procesie — zamknij go po odbiorze.

## Android i sieć

Android nie był uruchamiany ani instalowany. Jeśli masz działający emulator, użyj np. adb -s emulator-5554 reverse tcp:18080 tcp:18080, a następnie flutter run -d emulator-5554 z tymi samymi dwoma dart-define. 127.0.0.1 bez tunelu wskazuje emulator, nie Windows; 10.0.2.2 jest aliasem hosta emulatora. Nie wystawiaj API na 0.0.0.0. Ten odbiór nie testuje Firebase ani powiadomień telefonu.

Testy widgetów potwierdzają, że 401 kończy sesję, 403 pozostaje odmową, nieaktualne dane nie udają bieżących, retry odzyskuje dane, a błąd/ponowne potwierdzenie nie daje fałszywego sukcesu. Ręczne sprawdzenie tych ekranów pozostaje PENDING. Nie zatrzymuj cudzych usług do demonstracji awarii.

## Rzeczywiste wyniki i poprawki

30.11.2026: programowy Windows integration_test PASS; alarm 1, source event 1, resolved event 2, przejście active → acknowledged → resolved/sensor i sesja QA wyczyszczona. Native build testowy Windows PASS. CMake unset/false/true: 3/3 PASS. Testy opt-in konfiguracji/storage: 4/4 PASS. Pełny flutter test: 107 PASS i 1 celowy skip (test wymagający QA; osobno zaliczony z flagą). flutter analyze: kod 0, bez uwag.

Naprawiono tylko: obsługę natywnego Firebase w jawnym debug QA; izolację sesji i walidację konfiguracji; brak tłumaczenia rzeczywistego resolution_source=sensor (regresja najpierw wykazała błąd, po poprawce oba warianty sensor/sensor_event przechodzą); starą uwagę interpolacji tekstu w ekranie objętym odbiorem. Domyślna autoryzacja i push pozostają niezmienione. Generowane pliki Fluttera nie mają zmian treści.

Odbiór UI: PENDING. Zrzutów UI nie wykonano. FCM/ESP32: NOT RUN. GitHub Actions oraz końcowy commit są raportowane w PR. Issue #67 pozostaje otwarte do ręcznego odbioru.

CI jest przypięte do przetestowanego Flutter 3.44.2 (c9a6c48423). Pierwszy przebieg z ruchomym stable/Dart 3.14 zgłosił 17 ostrzeżeń o wycofywaniu importu Material. Migracja całego UI do nowego pakietu jest poza zakresem; nie ignorujemy tych ostrzeżeń. Nowsze SDK wymagają osobnej weryfikacji i migracji. Kompilacje i wyniki lokalne powyżej dotyczą 3.44.2.
