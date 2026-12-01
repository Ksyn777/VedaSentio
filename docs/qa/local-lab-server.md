# #81 — lokalne stanowisko badawcze na laptopie Windows 11

## Cel i granice

Aktualizacja #82: [odbiór aplikacji i świadomie włączany test FCM](mobile-push-acceptance.md). Domyślny tryb pozostaje bez PUSH.
Wykorzystujemy runner TLS z #74/#78, bez VPS, domeny publicznej, kont produkcyjnych ani dodatkowego serwera. Stary infrastructure/docker-compose.yml i start_isolated_qa.ps1 NIE są właściwym uruchomieniem stanowiska LAN: wykorzystują nieszyfrowany MQTT. Nie zmieniaj ich ani istniejących kontenerów. Nowy tryb --lab uruchamia własny Mosquitto z indywidualnymi poświadczeniami i TLS, prywatny PostgreSQL, natywny C++ i właściciela testowego. Backend API oraz port DB tylko loopback. Bez Firebase/FCM. Nie przekazuj rzeczywistych danych osobowych. To sesja jednorazowa z DB tmpfs, nowym CA (1 dzień) i domyślnie losowymi portami; kończenie sesji usuwa dane oraz poświadczenia. Eksportuj wyniki i wykonaj zrzuty bez sekretów przed jej zamknięciem. Nie jest to trwały serwer do całodobowej opieki.

## Przygotowanie
PowerShell 7, osobny worktree VedaSentio (nie terminal RentPark/FireControl), aktualny HEAD PR #81, Docker Desktop Linux i Python/OpenSSL jak przy #74. Użyj istniejącego skonfigurowanego toolchainu:

```powershell
cmake --build backend/build --config Debug --parallel 2 -- /nodeReuse:false
if ($LASTEXITCODE -ne 0) { throw 'Build failed' }
python scripts/test_mqtt_device_security.py --confirm-isolated --binary-directory backend/build/Debug --lab
```

Podaj własne testowe hasło w ukrytym polu. Zostaw terminal otwarty. Odczytaj wypisany lokalny URL API, port MQTT/TLS, ścieżkę CA i adres konta lab@example.invalid. Serwer tworzy jedynie pusty dom bootstrap; resztę tworzy owner przez aplikację. Brak ręcznego SQL przez użytkownika. Nie uruchamiaj równolegle operacji zmieniających Docker inventory. Nie zatrzymuj pozostałych projektów.

## Flutter Windows i Android
W drugim terminalu tego samego worktree, podstaw faktyczny port wypisany przez runner:

```powershell
cd mobile
flutter pub get
flutter run -d windows --dart-define=VEDASENTIO_QA_DISABLE_PUSH=true --dart-define=VEDASENTIO_API_BASE_URL=http://127.0.0.1:<API_PORT>
```

Na emulatorze Android wybierz urządzenie z flutter devices i użyj http://10.0.2.2:<API_PORT>. Fizyczny Android w kontrolowanej sesji USB: wybierz właściwy serial z adb devices, ustaw adb -s <SERIAL> reverse tcp:<API_PORT> tcp:<API_PORT>, uruchom debug z API http://127.0.0.1:<API_PORT>. Po teście usuń wyłącznie tę regułę adb -s <SERIAL> reverse --remove tcp:<API_PORT>. Nie włączamy HTTP w LAN. Bezpośrednie Android LAN wymaga osobnego HTTPS z zaufanym CA i odcięciem lokalnej ścieżki /api/local/pairing od klientów sieciowych; pozostaje PENDING do odbioru #82, nie obchodzimy walidacji certyfikatów. Realny FCM osobno #82.

## Opcjonalny ESP32 w LAN — dopiero #84
Domyślnie wszystkie porty są loopback. Przy fizycznym odbiorze potwierdź własny prywatny IPv4 laptopa, kontrolowaną sieć i lokalną nazwę DNS, która rozwiązuje się do tego adresu również na ESP32. Ustaw zaporę Windows na profilu Private, dopuszczając wyłącznie zakres stanowiska testowego dla wybranego portu MQTT/TLS. W trybie LAN wybierz wcześniej wolny port TCP (np. 28883, jeśli rzeczywiście wolny), sprawdź go na loopback i IP hosta, a regułę ogranicz do tego portu, lokalnego IP i konkretnych adresów testowych. Nie twórz szerokiej reguły dla całego procesu Docker. Nie otwieraj całej sieci ani routera; nie wyłączaj zapory. Flaga potwierdza przygotowanie zapory przez użytkownika, nie konfiguruje jej ani nie dowodzi izolacji LAN. Jeżeli nie da się tego sprawdzić, nie uruchamiaj opcji LAN.

```powershell
# Podstaw własny IP/nazwę i nową ścieżkę publicznego CA poza repo.
python scripts/test_mqtt_device_security.py --confirm-isolated --binary-directory backend/build/Debug --lab --lan-ip <HOST_IPV4> --broker-name <LOCAL_DNS_NAME> --mqtt-port <FREE_TCP_PORT> --confirm-lan-firewall --ca-out "$env:LOCALAPPDATA/VedaSentio-lab-ca.pem"
```

Runner odrzuca publiczny IP, niezgodną lokalną nazwę, adres nieprzypisany do hosta i brak potwierdzenia. Broker dodatkowo binduje wskazany IP i certyfikat ma IP/DNS SAN. CA export jest tylko publicznym certyfikatem, nie kluczem. Sprawdź bind i firewall na laptopie oraz prawidłowy/nieprawidłowy dostęp z odrębnego urządzenia przed podłączeniem ESP32. Urządzenie używa nazwy DNS i portu z terminala, CA PEM oraz indywidualnych credential z lokalnego claim #75. Nigdy setInsecure. Nie kopiuj prywatnego klucza CA; nie commituj secrets.h ani binariów z sekretami. Przy kolejnej sesji trzeba sparować i skonfigurować urządzenie ponownie. Nie używaj LAN przed faktycznym sprawdzeniem firewalla. NTP/DNS i certyfikaty muszą działać; test fizyczny PENDING.

## Zakończenie i odbiór
Zatrzymaj tylko własne instancje Flutter i usuń tylko własne adb reverse. Naciśnij Enter w terminalu runnera; sprząta własne zasoby po ID/etykietach, kontroluje niezmienność pozostałych kontenerów. Nie używaj globalnego down/prune. Usuń własny wyeksportowany publiczny CA i tymczasową regułę zapory po sesji; nie ruszaj innych reguł. Awaryjne zamknięcie terminala/kill może zostawić zasoby — sprawdzić identyfikator QA i własność przed ręcznym sprzątaniem.

CI wykonuje --lab-smoke na loopback z losowym hasłem, testem health/login/create i cleanup. Lokalny Windows, adb, firewall, LAN DNS i fizyczne ESP32 wymagają odbioru na rzeczywistym laptopie. Nie deklarujemy PASS bez testu. Zachowaj rzeczywiste czasy, identyfikator sesji, zrzuty bez sekretów i raport badań.
