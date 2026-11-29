# Software E2E: naturalny offline i automatyczny powrót

Refs #65, #27, #16, #61. Gałąź niezależna od zalania (#64), oparta na QA z PR #62 (`3b74971`). To syntetyczny test programowy z prawdziwymi usługami; nie stanowi pełnego odbioru fizycznego ESP32 w Issue #27.

## Warunki wynikające z kodu

- `Database::get_devices`: online wyłącznie dla aktywnego urządzenia z niepustym `last_seen_at >= NOW() - INTERVAL '2 minutes'`.
- `main.cpp`: kontrola co 10 s; pomija urządzenia nieaktywne i nigdy niewidziane. Stan offline tworzy `device_offline / warning / active`.
- `AlarmRepository`: wyszukuje istniejący active/acknowledged dla danego domu/urządzenia/typu i nie tworzy kolejnego; recovery ustawia resolved, resolved_at i resolution_source=sensor.
- `MqttClient`: po poprawnym komunikacie aktualizuje last_seen_at i rozwiązuje offline. Heartbeat kończy obsługę przed zapisem sensor_event. Payload timestamp nie zastępuje serwerowego NOW().

Test nie cofa last_seen_at w SQL i nie zmienia progu ani harmonogramu. Po odebraniu pierwszego heartbeat czeka na naturalny offline i alarm, następnie przez **co najmniej 22 s** obserwuje ten sam pojedynczy alarm. To obejmuje minimum dwa dalsze cykle po 10 s. Drugi heartbeat musi zmienić last_seen_at, przywrócić online i rozwiązać dokładnie ten sam alarm w historii. Oba heartbeat nie mogą zmienić listy zdarzeń.

## Wymagania Windows 11 i polecenia

PowerShell 7, działający lokalny Docker Desktop Linux, wolne porty QA 15433/28883/18080 oraz gotowe `vedasentio_backend.exe` i `vedasentio_create_dev_user.exe` z DLL w tym samym katalogu. Pierwszą kompilację opisuje [izolowane demo](isolated-software-demo.md). Jeśli gotowy backend pochodzi z tego samego drzewa backendu #62, można użyć go przez -BackendPath; nie ma potrzeby pobierać lub przebudowywać niezmienionych zależności.

Z katalogu tego worktree, w **nowym terminalu**, bez wczytywania istniejącego .env:

```powershell
./scripts/test_offline_recovery_logic.ps1
./scripts/test_offline_recovery_qa.ps1 -ConfirmIsolatedEnvironment
```

Domyślna ścieżka to backend/build/Debug/vedasentio_backend.exe. Własna istniejąca kompilacja i dodatkowy restart:

```powershell
$backend = 'C:/Users/kamil/.codex/worktrees/isolated-software-demo/VedaSentio-Git/backend/build/Debug/vedasentio_backend.exe'
./scripts/test_offline_recovery_qa.ps1 -ConfirmIsolatedEnvironment -BackendPath $backend -Scenario Both
```

Scenariusze: OfflineRecovery (domyślny), BrokerReconnect (tylko krótszy odbiór restartu) i Both. OfflineTimeoutSeconds domyślnie 160, dozwolone 140–240; jest limitem testu, nie ustawieniem backendu. Na pierwszą odpowiedź online i na recovery przypada po 15 s, HTTP ma timeout 3 s, odpytywanie co 1 s. Pojedyncza operacja może zakończyć się kilka sekund po granicy pętli. Test naturalnego offline z recovery trwa zwykle około 2,5 min; Both dodatkowo kilkadziesiąt sekund.

## Izolacja i sprzątanie

Runner wywołuje istniejący start z #62 i zapisuje wyłącznie ID wygenerowane przez własne wywołanie, także przy częściowym błędzie startu. Nie tworzy własnej kopii implementacji kontenerów ani bazy. Użytkownika tworzy istniejący program vedasentio_create_dev_user, a JWT pochodzi z prawdziwego endpointu logowania. Hasła i klucze są losowe, tylko w pamięci; dane fikcyjne; Firebase wyłączone przez start QA.

Przed narzędziem konta sprawdzana jest zgodność środowiska DB z nowym QA. Przed heartbeat i restartem weryfikowane są: ID/nazwy/etykiety, lokalne mapowania portów, wspólna sieć i jej członkowie, executable/czas/PID backendu oraz właściciel nasłuchu API. JWT i urządzenie są sprawdzane przed publikacją. Istniejący alarm offline dla door_001 blokuje test. Inny publikator dla tego urządzenia oznacza błąd — QA musi być jedynym źródłem komunikatów.

Runner w finally używa oryginalnego stop z #62. Stop ponownie weryfikuje tożsamości i odmawia ryzykownego sprzątania. Nie kasuje się rekordów w trakcie scenariusza, żeby uzyskać PASS; dopiero normalne zatrzymanie własnego jednorazowego QA usuwa jego tmpfs. Porównywany jest hash konfiguracji, mountów, statusu, czasów startu/zakończenia oraz restart count wcześniejszych kontenerów. Pełne Docker inspect nie jest logowane, ponieważ może zawierać istniejące sekrety użytkownika.

Przy przerwaniu samej sesji PowerShell użyj ID wypisanego przez start:

```powershell
./scripts/stop_isolated_qa.ps1 -Id '<12 znaków ID z komunikatu QA>' -ConfirmStop
```

Nie używaj prune, compose down -v ani zatrzymywania innych usług. Zamknij dedykowany terminal po zakończeniu, aby usunąć z jego pamięci konfigurację QA. Nie drukuj środowiska, tokenów ani pełnych wyjątków HTTP z treścią odpowiedzi.

## Restart brokera z tmpfs

Nie używa się bezwarunkowego docker restart. Osobny scenariusz przed zatrzymaniem odczytuje dokładną konfigurację i plik **hashy** haseł wyłącznie do pamięci, ponownie sprawdza właściciela, zatrzymuje tylko własny pełny container ID i sprawdza żywy, niezmieniony backend. Po docker start istniejący entrypoint oczekuje na ready. Skrypt odtwarza pliki przez stdin, porównuje ich zawartość w pamięci i dopiero wtedy tworzy ready. Nie zapisuje kopii sekretów na dysku ani nie tworzy kontenerów zastępczych.

Paho ma reconnect 1–30 s. Skrypt daje 35 s na backoff i subskrypcję, cały czas kontrolując ten sam proces backendu. Następnie istniejący smoke drzwi publikuje jedno nowe door_opened i wymaga świeżego rekordu z API. To potwierdzenie działania subskrypcji po odzyskaniu połączenia, a nie sam sukces publikacji. Awaria odtworzenia kończy test błędem i uruchamia stop wyłącznie QA. Restart nie jest testowany na brokerze użytkownika 1883.

## Testy logiki i błędy

`test_offline_recovery_logic.ps1` używa jawnie symulowanego HTTP/MQTT i monotonicznego zegara. Sprawdza pełny przebieg, timeouty, brak JWT, błędny token, niedostępne API, nieaktywne/brakujące urządzenie, brak skutku MQTT, brak alarmu, duplikaty, błędny dom/urządzenie/typ/ID/status/severity/timestamp, zbyt wczesny alarm, nieudane recovery, błędne resolution_source, niezmienione last_seen, niepożądany zapis heartbeat, błędne QA i ochronę obcego kontenera/publicznego mapowania portu. Sprawdza też brak wycieku kontrolnej wartości sekretu w wyjątkach i składnię wszystkich skryptów. To nie dowód E2E.

- Docker engine niedostępny: uruchom lokalny Docker Desktop i poczekaj na Linux engine; runner nie instaluje narzędzi ani nie przełącza kontekstu.
- Port zajęty: przerwij i pozostaw proces użytkownika. Nie przełączaj testu na broker produkcyjny.
- 401/403: błąd dostępu, bez publikacji; nie wyłączaj JWT.
- Brak online po heartbeat: sprawdź własny broker, poświadczenia QA i zgodność backendu/DLL.
- Brak alarmu po limicie: sprawdź, czy działa prawdziwy main.cpp i brak innego publikatora; nie cofaj czasu w DB.
- Niezgodność ID/liczby alarmów: FAIL; nie usuwaj rekordów, żeby ponowić test na tej samej bazie.
- Timeout recovery: FAIL nawet jeśli samo urządzenie jest online; wymagany jest ten sam resolved alarm z sensor w historii.

## Odbiór sprzętowy pozostaje osobny

Test nie sprawdza fizycznego ESP32, Wi-Fi, czujnika, Flutter UI ani FCM. Pełny #27 wymaga późniejszego udokumentowanego testu prawdziwego urządzenia, utraty łączności i powrotu. Nie zamykać Issue #27 na podstawie tego smoke.

## Wyniki rzeczywistego odbioru 29.11.2026

- Gotowy backend pochodzi z niezmienionego drzewa backendu PR #62, commit `3b7497104c8f8697679875aaf55c87b382f6a80d`. SHA256 użytego Debug exe: `C7E054DB46A1AB2D188A9F255834FF92F77BF19A7A5AB73E803EB304A0432BFE`. Nie przebudowywano niezmienionych zależności.
- CTest 4/4 i istniejące kontrole QA 36/36: PASS.
- Testy kontrolne: 30/30, w tym rzeczywisty predykat własności kontenera i odrzucenie online bez last_seen_at. HTTP/MQTT i czas są w tych krótkich testach jawnie symulowane.
- Scenariusz Both na prawdziwym QA `ea1c59746c08`: PASS. Pierwszy heartbeat dał last_seen_at `2026-11-29T12:05:27.4172940+00:00`. Naturalny offline otworzył alarm warning ID 1. Przez dodatkowe 22 s nadal był tylko jeden alarm. Drugi heartbeat dał `2026-11-29T12:08:03.2814350+00:00`, online i ten sam alarm resolved/sensor w historii. Oba heartbeat nie stworzyły sensor_event.
- Brak JWT, błędny JWT (prawdziwe HTTP 401), obcy kontener i nieprawidłowe ID QA zostały odrzucone przed heartbeat. last_seen_at i historia alarmów pozostały niezmienione po tych próbach.
- Restart tylko własnego brokera, odtworzenie tmpfs i weryfikacja identycznej konfiguracji/hashów w pamięci: PASS. Nowe door_opened o czasie `2026-11-29T12:08:51.749Z` dało event ID 1 w JWT API; PID i czas utworzenia backendu pozostały takie same.
- Własny backend, dwa kontenery i sieć zostały sprzątnięte. Porównanie wcześniejszych kontenerów (konfiguracja, mounty, status, czasy, restart count) przeszło.
- Docker Desktop początkowo nie działał: pierwsza próba zakończyła się w preflight bez zasobów QA. Uruchomiono istniejący lokalny Docker Desktop; jego dotychczasowe kontenery wznowiły się według własnej konfiguracji. Porównanie izolacji obejmuje stan po gotowości silnika, przed startem QA, do końca testu. Nie zmieniano konfiguracji ani nie zatrzymywano tych kontenerów.
- Nie wykonano odbioru ESP32, Wi-Fi, Flutter UI ani FCM. Reguły produkcyjne i baza schematu pozostały bez zmian. Wyniki GitHub Actions są podane w PR, oddzielnie od lokalnego E2E.

Przykładowy faktycznie uzyskany wynik:

```text
[OFFLINE] PASS heartbeat -> online; last_seen_at=...
[OFFLINE] PASS natural offline + warning alarm ID=1; single alarm through 22 additional seconds.
[OFFLINE] PASS heartbeat -> online; alarm ID=1 resolved/sensor preserved in history; last_seen_at=...
[RECONNECT] PASS fresh door_opened observed in JWT API after owned broker restart; backend PID/creation time unchanged.
[OFFLINE] PASS existing container configuration/state unchanged.
[OFFLINE] PASS selected scenario Both through real MQTT, backend, PostgreSQL and JWT API.
```

Osobny lekki workflow `Offline recovery control logic` uruchamia krótkie testy na Windows. Nie pobiera vcpkg, nie tworzy Dockera i nie udaje naturalnego E2E. Pełny naturalny test jest uruchamiany jawnie powyższym poleceniem. Nie zmieniono ci.yml ani integracji z PR #64.
