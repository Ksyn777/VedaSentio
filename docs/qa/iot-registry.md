# #73 — rejestr gospodarstw i urządzeń

Baza #89 (96878d0), ADR #72. Implementacja backendu, bez Flutter UI i provisioningu #74–#75.

## API i zasady

| Metoda | Ścieżka | Dostęp |
|---|---|---|
| POST | /api/homes | zalogowany użytkownik, owner tylko nowego domu |
| PATCH | /api/homes/{home_id} | owner |
| GET | /api/homes | dotychczasowe członkostwa + revision |
| POST | /api/homes/{home_id}/devices | owner |
| GET | /api/homes/{home_id}/devices | owner/caregiver/viewer |
| GET | /api/homes/{home_id}/devices/{device_id} | owner/caregiver/viewer |
| PATCH | /api/homes/{home_id}/devices/{device_id} | owner |
| POST | /api/homes/{home_id}/devices/{device_id}/retire | owner |

Tworzenie domu i członkostwa w jednej transakcji. Losowy ID serwera, bez dowolnego ID klienta. POST tworzące i retire wymagają Idempotency-Key UUID; porównanie JSON + revision w scope actor/route/home/device. Ponowienie tej samej operacji zwraca pierwotny zapisany wynik, odśwież GET po replay; inny payload 409. PATCH i retire wymagają If-Match z revision w cudzysłowie. Race zapisów rozstrzygany przez lock DB. Weryfikacja aktywnego konta i owner powtarzana pod blokadą w transakcji. Nieznana własna jednostka 404, obcy dom 403, niepoprawne pola 400, wygasły JWT 401, konflikt stanu/rewizji 409, błąd zależności 503. Parametryzowane SQL. Brak podnoszenia roli z body i brak publicznej rejestracji kont.

Nowe urządzenie ma lifecycle=pending, connection=unknown, is_active=false, is_online=false, test_status=not_tested. Klient nie może przesłać is_active, lifecycle, firmware, credential ani wyniku testu. PATCH tylko name/room. Retire nie usuwa rekordów ani alarmów, blokuje nowe zapisy/last_seen w DB i nie rozwiązuje offline przez fikcyjny recovery. Dla aktywnego legacy ustawia revocation_pending=true (broker ma jeszcze wspólne hasło, #74 dopiero wdroży indywidualne revoke). Pending bez credential może zostać wycofany bez pending revoke. Nie przywracać wycofanego ID. Audit w tej samej transakcji, bez sekretów. Odczyty zachowują legacy pola is_active/is_online; czasy na starych GET zachowują dotychczasowy format PostgreSQL, nowe odpowiedzi SQL JSON mogą mieć ISO separator T. #79/#80 powinny odświeżać membership i model UI, a nie interpretować pending jako uszkodzony czujnik.

Istniejące ingest i alarm processing to osobne transakcje: event zapisany przed retire może zostać przetworzony po nim. Nowy zapis po retire jest zablokowany; pełna transakcyjność zdarzenie/alarm/outbox oraz kolejność/receipt pozostają #74/#76/#87. Żadnej zmiany portów, brokera, FCM lub firmware.

## Migracja 009

Przed jakąkolwiek migracją istniejącego środowiska: zatwierdzenie administratora, backup pg_dump i sprawdzony restore do osobnej bazy; zaplanować okno serwisowe. W tym PR uruchamiamy wyłącznie izolowane QA. 009 jest jednorazową addytywną transakcją: revision, metadata i dwa nowe stoły. Nie kasuje ani nie zmienia kluczy (home_id,id), sensor_events i alarms. NULL lifecycle jest jawnym markerem legacy, zwracane legacy=true i status active/retired na podstawie poprzedniego is_active. Nie przypisuje automatycznie nowych credential, parowania lub wyniku testu. Seed i stare fixture nadal działają po migracji. Stary backend może odczytywać dodatkowe kolumny po rollbacku aplikacji, pending/retired pozostają is_active=false; nie cofamy migracji przez DROP, nie tracimy audytu. Przed produkcją uzgodnić retencję idempotency/audytu i politykę dostępu do backupów. CI testuje przed-009 istniejące aktywne/nieaktywne urządzenie, zdarzenie i nierozwiązany alarm, następnie start pełnej bazy.

## Odbiór lokalny Windows

Po zamknięciu poprzedniego QA, w istniejącym krótkim worktree (build i vcpkg zachowamy tylko gdy git status jest czysty):
```powershell
cd "$HOME\vs86-final"
git fetch origin
git status --short
# Jeśli jakiekolwiek zmiany — zatrzymaj się, nie resetuj i nie kasuj.
git switch --detach origin/feat/73-iot-registry
git diff --check origin/docs/72-iot-architecture...HEAD
cmake --build backend/build --config Debug --parallel 2
if ($LASTEXITCODE -ne 0) { throw 'Backend build failed' }
ctest --test-dir backend/build -C Debug --output-on-failure
if ($LASTEXITCODE -ne 0) { throw 'CTest failed' }
$backend = "$HOME\vs86-final\backend\build\Debug\vedasentio_backend.exe"
./scripts/test_isolated_qa_integration.ps1 -ConfirmIsolatedEnvironment -BackendPath $backend
```
Oczekiwane [REGISTRY QA] PASS oraz [ALARM-TEST] Pending/retired ingest and alarm guards OK. Skrypt tworzy tylko własne disposable DB/MQTT, stosuje 009 i testuje realny HTTP owner oraz stary smoke. Po zakończeniu inventory guard musi przejść. Nie zatrzymuj cudzych kontenerów; nie uruchamiaj równolegle zmian inwentarza RentPark. Testy ról, współbieżności, legacy migration i powtórzeń HTTP uruchamia rozszerzony API CI. CTest nie zastępuje testu PostgreSQL. Po odbiorze można ponowić test Flutter live API (bez zmian Flutter). Jeśli brakuje aktualnego CMakeCache, odczytaj toolchain z poprzedniego builda jak w #86.

## Granice

Kod i testy zapisane, przed CI/lokalnym wykonaniem nie deklarować PASS. Backend lokalny, nie publiczny. Indywidualne poświadczenia MQTT, pairing/claim, UI, zaproszenia i rzeczywiste ESP32 pozostają poza #73. Bez zakupu, deploy, merge/close. Nie obiecujemy bezpieczeństwa systemu opieki bez dalszych bramek.
