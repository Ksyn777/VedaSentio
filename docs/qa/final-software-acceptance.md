# #83 — końcowy odbiór oprogramowania VedaSentio

Status: kandydat do odbioru, nie zatwierdzenie SOFTWARE READY. Właściciel zatwierdza po CI na jednym HEAD i lokalnym odbiorze. Brak automatycznego merge, wdrożenia i zamknięcia issue. #84 pozostaje etapem fizycznym.

## Architektura
```mermaid
flowchart TD
    Sim["Symulator QA / ESP32 (fizyczny #84)"] -->|MQTT TLS, indywidualny ACL| Broker["Mosquitto"]
    Broker --> Backend["Backend C++20: ingest, JWT, reguły alarmów"]
    Backend --> DB["PostgreSQL 17: prywatny loopback"]
    DB --> Analysis["Profil godzinowy #92"]
    Analysis --> Backend
    Backend -->|REST API loopback| App["Flutter Windows / Android USB"]
    Backend -. opcjonalny test HTTP v1 .-> FCM["Firebase FCM"]
    FCM -. test dostarczenia .-> App
```
Laptop Windows 11 = serwer stanowiska badawczego; Docker wyłącznie izolowane zasoby QA. Nie używać starych usług plaintext ani danych innych projektów. Nie ma centrali w domu, VPS, publicznego port forwarding, iOS release, telefonii ani certyfikowanej ochrony ludzi.

## Bramka CI na wspólnym SHA
Zmiana tego pliku uruchamia istniejące sześć workflowów warunkowych oraz ogólne CI. Nie dodajemy kolejnej platformy testowej.
| Kontrola | Dowód wymagany na HEAD tego PR |
| --- | --- |
| CI | backend Windows CTest, Flutter analyze/test (3 tryby), ESP32 host-native i build, alarm regression |
| API access regression | JWT/role, cross-home, rejestr, profil #92: kompletność/uczenie/anomalie |
| MQTT device security | TLS/ACL/claim/9 profili, offline/reconnect/revoke, lab SOS i DEMO, cleanup, software-e2e.json |
| Isolated MQTT reconnect smoke | rzeczywisty reconnect/DB |
| MQTT SOS and flood alarm integration | regresja alarmów i ścieżka MQTT/DB |
| Push logout authorization regression | autoryzacja/revokacja tokenów |
| Academic anomaly experiment | rzeczywisty C++ vs Isolation Forest, artefakt academic-anomaly-results |
Wyniki należy zapisać z numerami runów, SHA i artefaktami dopiero po wykonaniu. Dotychczasowy #105 776e77c: CI 46640551556 oraz MQTT security 46640551434 PASS, [raport 9/9](https://github.com/Ksyn777/VedaSentio/actions/runs/46640551434/artifacts/15485082951). To poprzedni SHA, nie zastępuje nowej bramki.

## Pierwsze lokalne uruchomienie (Windows PowerShell 7)
Na laptopie uruchom Docker Desktop i PowerShell 7. Osobny worktree z końcowego PR; nie wykonuj pull/reset na aktywnej gałęzi innego projektu. Po sklonowaniu VedaSentio lub wejściu do jego istniejącego repo:
```powershell
git fetch origin
git worktree add --detach "$HOME/VedaSentio-final-qa" origin/feat/83-final-software-acceptance
cd "$HOME/VedaSentio-final-qa"
git rev-parse HEAD
if (!(Test-Path "$env:VCPKG_ROOT/scripts/buildsystems/vcpkg.cmake")) { throw 'Set VCPKG_ROOT to your existing vcpkg installation.' }
cmake -S backend -B backend/build "-DCMAKE_TOOLCHAIN_FILE=$env:VCPKG_ROOT/scripts/buildsystems/vcpkg.cmake" -DVCPKG_TARGET_TRIPLET=x64-windows
if ($LASTEXITCODE -ne 0) { throw 'Configure failed' }
cmake --build backend/build --config Debug --parallel 2 -- /nodeReuse:false
if ($LASTEXITCODE -ne 0) { throw 'Build failed' }
ctest --test-dir backend/build -C Debug --output-on-failure
if ($LASTEXITCODE -ne 0) { throw 'CTest failed' }
python scripts/test_mqtt_device_security.py --confirm-isolated --binary-directory backend/build/Debug --lab
```
Nie powtarzaj worktree add, jeśli katalog już istnieje. Zweryfikuj zgodność HEAD z zielonym PR. Hasło wpisz prywatnie, zachowaj terminal z numerem portu API. W drugim terminalu:
```powershell
cd "$HOME/VedaSentio-final-qa/mobile"
flutter pub get
$port = Read-Host "API port from LAB"
flutter run -d windows --dart-define=VEDASENTIO_QA_DISABLE_PUSH=true "--dart-define=VEDASENTIO_API_BASE_URL=http://127.0.0.1:$port"
```
Login lab@example.invalid; hasło z pierwszego terminala. Android: osobna sesja, emulator 10.0.2.2 lub fizyczny telefon przez adb reverse; [instrukcja #82](mobile-push-acceptance.md). Nie wystawiaj HTTP w LAN. Najpierw Windows, następnie Android.

## Ręczna demonstracja bez sprzętu
W aplikacji utwórz nowy dom i trzy pending: kontaktron, SOS, zalanie. W terminalu LAB wybierz DEMO. Wybierz dom i każde oczekujące urządzenie numerem z rzeczywistej listy API. Enter odświeża listę; B cofa wybór. Przy prośbie o kod wygeneruj go w dialogu Paruj, zaznacz i skopiuj jeszcze przed przełączeniem okna, potem wklej do terminala (bez echa). B lub pusty kod pozwala zmienić urządzenie. Niepoprawny format nie wysyła żądania, odrzucony claim 400/409 wraca do listy, bez kończenia sesji; limit pięciu prób i ważność kodu nadal obowiązują. Jeśli kod ukryto, poczekaj na wygaśnięcie albo wycofaj i odtwórz wyłącznie testowy czujnik, odśwież listę i wybierz nowy. END jawnie kończy sesję w menu głównym. Nie przerywaj procesu po częściowym claim; wcześniej wydane poświadczenia pozostają wyłącznie w pamięci. Claim rzeczywisty lokalny. Terminal potwierdza heartbeat i zapis zdarzeń. Wróć do pulpitu: sprawdź czerwony SOS i żółte zalanie, otwórz i potwierdź oba w 120 s. ACK nie rozwiązuje alarmu. Symulator zamyka drzwi i wysyła clear, potwierdza resolved z tymi samymi ID. Zrób zrzut historii i wycofaj trzy urządzenia w aplikacji (120 s); runner potwierdzi revokację i zachowaną historię. CI wykonuje tę ścieżkę z automatycznym API zamiast ręcznego UI, bez dowodu wizualnego. Nie fotografuj kodów, JWT i hasła.
Na ekranie analizy nowej sesji oczekuj unknown/learning, nie sztucznej anomalii. Model wymaga 7 wcześniejszych kompletnych okien tej samej godziny, a sesja jednorazowa nie dostarcza historii tygodnia. CI #92 sprawdza kontrolowaną historię syntetyczną i API, #93 widgety. Nie wstawiaj danych do zwykłej bazy w celu udawania fizycznej obserwacji.
Sprawdź odświeżanie i logout. Zakończ runner Enter, zapisując dowody przed usunięciem sesji. Zapisz identyfikator QA, ID alarmów, zrzuty bez sekretów i obserwacje. Potem powtórz Android, a rzeczywisty FCM według #82 (oddzielna sesja, tryb SOS, własny telefon/projekt). Nie deklaruj doręczenia na podstawie HTTP 200 FCM. Android LAN HTTPS NOT RUN; USB jest jawnym lokalnym wariantem demonstracji.

## Wyniki pracy naukowej
[#92 model](activity-analysis.md) i [#94 metodologia](activity-experiment.md). Model wykorzystuje liczbę otwarć i maksymalną przerwę. Porównanie dwóch metod na syntetycznych danych (2 domy, 28 dni, 3 seedy), rozłączne train/test. Zapisz actual report.md, summary.csv, predictions.csv, dataset.csv, metrics.csv, environment.json z końcowego workflow. Nie traktować wyników jako obserwacji człowieka, skuteczności klinicznej ani gwarancji. PIR/temperatura/wilgotność nie są cechami aktualnego modelu. Rzeczywiste opóźnienie zdarzeń i pobór energii to oddzielne pomiary #84.

## Formularz odbioru do uzupełnienia lokalnie
| Scenariusz | Stan początkowy |
| --- | --- |
| Windows UI: dom/rejestr/claim/heartbeat | NOT RUN na finalnym SHA |
| Windows UI: czerwony/żółty alarm, ACK/resolve, historia/retire | NOT RUN |
| Android debug build i UI: te same kroki | NOT RUN |
| Stan analizy z rzeczywistego API i screenshot | NOT RUN |
| FCM: rejestracja, faktyczne odebranie/tap, ACK/logout | NOT RUN |
| Fizyczne ESP32, piny, Wi-Fi/TLS, DNS/firewall | NOT RUN |
| Właściciel SOFTWARE READY | PENDING |
Wpisz PASS/FAIL/NOT RUN, datę, HEAD, platformę, ID QA/zdarzeń i nazwę dowodu. Nie zapisuj danych osobowych ani sekretów. Ewentualny FAIL popraw przed akceptacją. Brak rzeczywistych testów nie oznacza awarii kodu, ale nie jest też PASS.

## #84 — kolejny krok po odbiorze
Przygotować zdjęcie/model płytki ESP32, listę posiadanych czujników oraz ich oznaczenia i źródło zasilania; nie zakładać pinów innej płytki. Minimum kontaktron, potem SOS/zalanie/PIR, temperatura/wilgotność według potwierdzonego modelu. [Firmware](esp32-firmware.md), [profile](sensor-profiles.md), [parowanie lokalne](device-pairing.md), [LAN TLS](local-lab-server.md). Dym/CO/gaz tylko syntetyczne. Sprawdzić poziomy logiczne i typ styków przed podłączeniem; nie łączyć 5 V lub sieci z GPIO. Sekrety.h lokalny, nie commitować, nie publikować binariów. Pomiar opóźnień i zachowania offline/reconnect, obudowy po ustaleniu wymiarów elektroniki. Nie rozpoczynać fizycznego testu bez akceptacji #83.
