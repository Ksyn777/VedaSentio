# ADR-072 — centralny system IoT, bez obowiązkowej centrali

Status: decyzja projektowa do odbioru (#72); nie wdrożenie. Baza: PR #88, d74d539. EPIC #71, #30, #1. Dokument docelowy, nie zastępuje opisu obecnego lokalnego prototypu w [architecture-mqtt](../architecture-mqtt.md). Kontrakt: [OpenAPI](iot-api-v1.json), [protokół i stany](iot-protocol.md), [zagrożenia i odbiór](iot-threat-model.md).

## 1. Topologia i granice zaufania

```mermaid
flowchart LR
  subgraph Home["Dom podopiecznego"]
    S["ESP32 / wejścia sensorów"]
    W["Router Wi-Fi 2.4 GHz"]
    S --> W
    L["Niezależne certyfikowane alarmy"]
    L -. sygnał zgodny z instrukcją .-> S
  end
  subgraph Server["Centralny serwer — docelowo Linux"]
    M["Mosquitto TLS :8883"]
    P["HTTPS reverse proxy :443"]
    B["C++ backend"]
    D[("PostgreSQL prywatny")]
    O["Outbox + worker #87"]
    M --> B
    P --> B
    B <--> D
    D --> O
  end
  W -->|"wychodzące MQTT/TLS"| M
  A["Flutter Android/iOS"] -->|"HTTPS/JWT"| P
  A -. "lokalnie tylko podczas konfiguracji: BLE" .-> S
  O --> N["Dopuszczony provider głosowy / dodatkowy push"]
  N --> C["Telefon uprawnionego opiekuna"]
```

ESP32 nie wystawia portów do Internetu, nie potrzebuje publicznego IP, nie używa telefonu jako bramki po parowaniu. Router klienta zapewnia Wi-Fi i Internet. Broker i API publiczne wyłącznie po TLS; backend, DB, administracja brokera, kopie w prywatnej sieci. Żadnego publicznego PostgreSQL/1883. Telefon nie otrzymuje hasła administracyjnego MQTT, nie subskrybuje tematów sensorów. Model centralny ułatwia aktualizacje i izolację domów; pojedynczy serwer i domowa sieć są punktami awarii. Brak HA, gwarancji dostarczenia czy czasu pracy na baterii do czasu pomiarów. #81 uzgodni RPO/RTO, monitorowanie, backup/restore, koszty, serwer i system wdrożeniowy. Obecny backend Windows ma zależność winhttp — Linux to wymóg portu/testów #81, nie obecna cecha.

Alternatywy: centrala lokalna (dodatkowy koszt, instalacja, zasilanie, aktualizacje; umożliwiłaby sensory bez Wi-Fi i lokalne reguły), telefon jako gateway (zależność od obecności i systemu telefonu), bezpośrednio HTTPS zamiast MQTT (prostszy ingress, mniej naturalne subskrypcje/reconnect). MVP: bez centrali. Gateway, LTE, Zigbee/Thread są osobnym zakresem. Przy braku Internetu alarm lokalny działa niezależnie, a zdalny nie jest gwarantowany.

## 2. ADR: lokalna konfiguracja

Preferowany BLE z zabezpieczonym protokołem provisioningu Espressif (Security 2: SRP6a i AES-GCM), jeśli potwierdzi się zgodność konkretnej płytki, toolchainu i adapterów Android/iOS. SoftAP z identycznym uwierzytelnionym, szyfrowanym protokołem to tryb awaryjny dla modułu bez BLE/odmowy uprawnień; USB tylko lokalny serwis/QA z fizycznym dostępem, nie zdalne obejście. Nigdy security 0, plaintext Wi-Fi/sekretów, własna kryptografia ani insecure TLS. Aktualne firmware: Arduino/PlatformIO esp32dev + PubSubClient, bez gotowej implementacji tej ścieżki; #76 ma sprawdzić wsparcie biblioteki i migrację do ESP-IDF lub adaptera, w tym rzeczywisty publish QoS 1 (nie zakładać wsparcia PubSubClient). #84 zweryfikuje transport, zasięg, pobór energii, pamięć i reset. BLE tylko przez krótkie okno włączone fizycznie przez użytkownika, brak stale dostępnego parowania.

Dla typowego ESP32 Wi-Fi 2.4 GHz; sieci 5 GHz-only, captive portal, enterprise Wi-Fi, ukryte SSID i mieszane zabezpieczenia wymagają osobnego sprawdzenia. MVP zakłada zwykłe Wi-Fi domowe wspierane przez moduł; błędy są jawne. Android: uprawnienia skanowania/połączenia BLE, zależne od wersji OS; iOS: opis użycia Bluetooth i lokalnej sieci przy SoftAP, zgoda systemowa; kamera opcjonalna, ręczne wprowadzenie pełnego kodu. Windows: monitoring i symulator QA, brak deklaracji fizycznego parowania. Odmowa uprawnień nie może wymuszać niebezpiecznego fallbacku.

## 3. Tożsamość i transport

Przed pierwszym wydaniem urządzenia: kontrolowany commissioning generuje unikalny bootstrap ID, niezależny losowy sekret QR (min. 128 bitów) i klucz urządzenia; serwer dostaje publiczny klucz i weryfikator sekretu, nie wspólne hasło wszystkich urządzeń. Szczegóły procesu produkcyjnego i magazynu w #75/#76, fizyczne wykonanie #84. QR nie jest jedynym dowodem: fizyczne okno, lokalny uwierzytelniony handshake i podpis wyzwania kluczem urządzenia. Hasło Wi-Fi pozostaje tylko telefon → ESP32, poza API, chmurą, logami i backupami aplikacji. Klucze urządzenia i konfiguracja w NVS z ochroną odpowiednią do modelu, secure boot/flash encryption do zweryfikowania. Nie drukować poświadczeń.

Produkcyjny MQTT/TLS z weryfikacją CA, hostname i czasu; unikalny użytkownik/sekret na urządzenie, rotacja, cofnięcie i rozłączenie aktywnej sesji. Mosquitto Dynamic Security jako kandydat #74 do sprawdzenia, nie potwierdzony mechanizm wdrożony. ACL tylko dokładny temat publikacji urządzenia, bez wildcard i niepotrzebnych subskrypcji. Osobny klient backendu i osobny admin. Kanał HTTPS bootstrap/claim dla urządzenia oparty na podpisie wyzwania i jednorazowej sesji, nie JWT użytkownika. Nie używać MAC jako dowodu. Przed produkcją konieczna kontrola polityk haseł, limitów, sesji, logów, audytu i zarządzania sekretami. Wyłącznie izolowane loopback QA może nadal używać obecnego plaintext MQTT.

## 4. Powiadomienia i stan alarmu (#86/#87)

Krytyczny SOS/dym/CO/gaz: zapis alarmu i zadania outbox w jednej transakcji; worker próbuje zwykłego połączenia głosowego do zweryfikowanego, uprawnionego opiekuna, tylko po zatwierdzeniu dostawcy i jego warunków. Żółte zalanie/offline: odpowiedni dopuszczony kanał dźwiękowy, opcjonalne połączenie. FCM jest dodatkowym kanałem wyłącznie dla dozwolonych zastosowań, nie usługą alarmową wysokiego ryzyka. Brak gwarancji przy wyciszeniu, DND, niedostępności sieci, poczcie głosowej i awarii dostawcy. Apple Critical Alerts / Android full-screen wymagają odrębnej weryfikacji uprawnień; nie imitować rozmowy przez PushKit/CallKit. Nie dzwonić automatycznie pod 112. #87 sprawdzi dopuszczalność, ceny, SLA, PL, prywatność, podpisy webhooków i zgodę. Bez zakupu.

Interfejs koncepcyjny: NotificationChannel.submit(attempt_id, recipient_ref, alarm_ref, severity, expires_at) -> provider_ref lub błąd; verifyWebhook(raw, signature) -> status; cancel(provider_ref) jeśli provider wspiera. Recipient rozwiązywany i sprawdzany przez worker przed wysyłką (numer E.164 zweryfikowany, zgoda, nadal członek domu). Delivery: queued/sending/submitted/delivered/failed/expired/canceled (callback może być opóźniony lub powtórzony). Human reaction: unacknowledged/acknowledged; alarm: active/acknowledged/resolved. Dostarczenie/odebranie rozmowy, w tym voicemail, nie oznacza ACK. Eskalacja po braku jawnej reakcji do drugiego opiekuna; czasy i limity są polityką #87, nie parametrami zatwierdzonymi dziś. ACK kończy odpowiednie przypomnienia zgodnie z polityką, ale karta pozostaje czerwona/żółta; resolved kończy kolejne próby. Przed każdą próbą sprawdzić aktywność alarmu, zgodę i uprawnienia; wyścig z już rozpoczętą rozmową może uniemożliwić jej anulowanie. Idempotencja na alarm/odbiorca/kanał/próba; trwały outbox, retry, monitoring niedostarczeń, podpisane webhooki i audyt bez numerów/sekretów. #86 zachowuje agregację wielu domów i jawny stan niepełnych danych.

## 5. Granice bezpieczeństwa

System pomocniczy, nie certyfikowany system alarmowy, medyczny ani teleopieka zastępująca człowieka. Dym/CO/gaz wyłącznie jako dodatkowy odczyt zgodnego sygnału z niezależnego certyfikowanego urządzenia; nie własne progi stężenia i nie sterowanie wyciszeniem detektora. Nie uznawać braku alarmu za dowód bezpieczeństwa. Utrata łączności musi być widoczna; zdalna aplikacja nie może wymyślać stanu wejść. Obecny odbiór #86 jest dowodem działania software, nie sprzętu.

Źródła techniczne (do weryfikacji wersji w zadaniach wykonawczych):
- https://docs.espressif.com/projects/esp-idf/en/stable/esp32/api-reference/provisioning/provisioning.html
- https://mosquitto.org/documentation/dynamic-security/
- https://developer.android.com/develop/connectivity/bluetooth/bt-permissions
- https://firebase.google.com/terms
- źródła systemów mobilnych i kanałów w #87.
