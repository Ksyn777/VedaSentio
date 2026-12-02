# #76 — wspólna baza firmware ESP32

**Rozszerzenie #77:** zobacz [profile cyfrowe i odczyty środowiskowe](sensor-profiles.md). Ten dokument opisuje bazę firmware #76. Odbiór rzeczywistego kontaktronu i diagnostykę opisano w [#84](physical-esp32-acceptance.md).

## Co / Jak / Dlaczego
Istniejący PlatformIO esp32dev, GPIO19 INPUT_PULLUP, stabilizacja 200 ms. Bez fizycznego podłączania w tym PR. Po stronie sieci osobne zadanie FreeRTOS: Wi-Fi, NTP, TLS, MQTT i publikacja. Pętla Arduino próbuje odczytać wejście co 5 ms niezależnie od blokującego DNS/TLS. Próba ponownego połączenia z rosnącą przerwą 1–30 s i jitterem, NTP bez oczekiwania 5 s w pętli. Walidacja CA i nazwy brokera przez WiFiClientSecure, brak setInsecure i fallback do TCP. Wiadomości JSON ze znacznikiem UTC, temat przypisany do home/device. Pierwszy heartbeat od razu po połączeniu, następne co 30 s; dopiero potem snapshot wejścia. Backend potwierdza aktywność urządzenia. Nie deklarujemy potwierdzenia zapisu przez broker ani DB.

## Konfiguracja stanowiska (później #84)
1. Owner tworzy pending i lokalny claim według [#75](device-pairing.md). Claim zwraca indywidualny username/client_id/password.
2. Skopiuj include/secrets.example.h do ignorowanego include/secrets.h. Wpisz lokalne Wi-Fi, nazwę DNS brokera zgodną z certyfikatem (SAN), port TLS, publiczny certyfikat CA w PEM, dokładne ID domu i czujnika, indywidualny username (również client ID) i password. Nie kopiuj prywatnego klucza CA. Przykład nie łączy się z siecią. GPIO19 tylko dla dotychczasowego profilu dry-contact esp32dev; rzeczywiste podłączenie sprawdzimy później.
3. Kompilacja lokalna i wgranie przez USB po wskazaniu faktycznego portu COM. Nie zapisuj sekretów w Git, logach lub zrzutach. Plik i wynikowy firmware zawierają dane dostępowe; prototyp nie zapewnia szyfrowania flash/NVS. Po utracie urządzenia wycofaj je na serwerze. Nie udostępniaj binariów z rzeczywistymi sekretami.
4. Broker musi być osiągalny z LAN, z poprawnym CA/nazwą; dostęp do NTP wymagany do ustawienia zegara. Ustawienie LAN i zapory #81. Backend HTTP claim pozostaje lokalny; ESP32 używa MQTT/TLS, nie HTTP claim.

Konfiguracja przez lokalny plik i rekompilację/USB jest celowym uproszczeniem akademickim. Nie ma NVS, BLE, QR, SoftAP, OTA ani kreatora.

## Odbiór
```powershell
cd firmware/door_contact_esp32
# jeśli brak lokalnej konfiguracji, do samej kompilacji:
if (!(Test-Path include/secrets.h)) { Copy-Item include/secrets.example.h include/secrets.h }
pio run
```
CI: kompilacja właściwego ESP32 z przykładem, przypięty espressif32 9.0.0 i PubSubClient 2.8 (wersje z poprzedniego zielonego CI), test czystego C++11 z -Werror. Na Linux można wykonać g++ -std=c++11 -Wall -Wextra -Wpedantic -Werror test/firmware_core_test.cpp -o /tmp/veda-fw-test oraz /tmp/veda-fw-test. Test konfiguracji, pełnych ID, debounce, retry, rollover, kolejności heartbeat, powrotu po awarii i zachowania najnowszego stanu. Test nie używa sieci ani płytki.

## Ograniczenia
PubSubClient publikuje QoS 0. Lokalny sukces nie jest potwierdzeniem broker/DB. Tylko ostatni stabilny stan, bez kolejki historycznych zdarzeń: przejściowe otwarcia w przerwie lub podczas wolnego połączenia mogą zniknąć. Snapshot po restarcie/reconnect opisuje stan, nie dowód nowego fizycznego otwarcia; może wpływać na profil #92. Używamy czasu publikacji, nie odtwarzamy historii. Heartbeat i okna pokrycia backendu nie gwarantują bezstratności. SOS i zalanie wymagają osobnej logiki profilu #77; nie wolno uznać samej obsługi kontaktronu za ich test. NTP sanity check nie uwierzytelnia źródła czasu. Na etapie #76 testy fizyczne były NOT RUN; późniejszy odbiór #84 potwierdził GPIO, Wi-Fi i rzeczywisty MQTT/TLS jednego kontaktronu. Pomiar energii pozostaje NOT RUN. Nie jest to system bezpieczeństwa ludzi ani certyfikowany czujnik.
