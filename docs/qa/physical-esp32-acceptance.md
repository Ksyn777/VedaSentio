# #84 — odbiór fizyczny prototypu, 02.12.2026

Refs #84, #83, #25, #27, #30. [Protokół w zadaniu](https://github.com/Ksyn777/VedaSentio/issues/84#issuecomment-7346273253).

## Stanowisko
- ESP32 DEVKIT V1, ESP32-D0WD-V3, kontaktron MC-38 (GPIO19 i GND, INPUT_PULLUP, active_high=true), zasilanie USB.
- Laptop Windows 11, lokalny izolowany broker Mosquitto MQTT/TLS, backend C++, PostgreSQL, aplikacja Flutter Windows. Wi-Fi WPA2 2,4 GHz. Konfiguracja USB i lokalne jednorazowe parowanie; indywidualne poświadczenia i publiczny CA. Bez publicznego wdrożenia.
- Bazowy commit testowanego oprogramowania: `04b0b086b49da577106c6162db030a0996ded100` (#106). Dwie lokalne zmiany diagnostyczne odtworzono w tym PR; rzeczywiste sekrety i binaria nie są publikowane. Nie deklarujemy identyczności binarnej.
- PlatformIO espressif32@9.0.0, PubSubClient 2.8, port USB COM3. Lokalna konfiguracja zawierała poświadczenia: nie należy jej dodawać do Git.

## Wyniki
| Scenariusz | Oczekiwano | Zaobserwowano | Status |
| --- | --- | --- | --- |
| GPIO | Reakcja na magnes | Fizyczna zmiana otwarcie/zamknięcie | PASS |
| Wgranie | Poprawny obraz | SUCCESS, hash flash verified | PASS |
| Claim | Indywidualne poświadczenia | Sparowano, oczekuje na heartbeat | PASS |
| Wi-Fi, NTP, TLS | IP, czas i MQTT | WiFi=3, NTP=1, MQTT=0; Polaczenie TLS zestawione | PASS |
| Heartbeat | Online | 1 z 1 urządzeń online | PASS |
| Otwarcie/zamknięcie | Widok bieżący i historia | 3 otwarcia i 3 zamknięcia w historii, 13:52 | PASS |
| Zanik zasilania | Offline po upływie limitu | Offline, ostatni kontakt 13:55 | PASS |
| Powrót zasilania | Automatyczny reconnect | Ponowny MQTT/TLS, Online, zamknięte drzwi, ostatni kontakt 13:58 | PASS |

Dowody: logi PlatformIO i zrzuty aplikacji przekazane w rozmowie z użytkownikiem 02.12.2026. Znaczniki czasu z UI nie są pomiarem opóźnienia. Zrzuty źródłowe nie zostały opublikowane w repozytorium.

## Diagnostyka
Początkowo WiFi=6, IP=0.0.0.0, NTP=0 i MQTT=-1. Kod rozłączenia 15 wskazał timeout handshake WPA. Po korekcie lokalnych danych Wi-Fi mikrokontroler uzyskał IP i zestawił TLS. Nie zmieniano walidacji CA ani uwierzytelnienia MQTT. Co 5 s sieciowe zadanie FreeRTOS wypisuje status Wi-Fi, lokalny IP, sanity check czasu (epoch >= 2024) oraz stan MQTT; zdarzenie rozłączenia wypisuje kod przyczyny. Nie wypisujemy haseł, tokenów ani CA. To diagnostyka prototypu, nie zmiana algorytmu komunikacji. NTP=1 oznacza zaliczony próg czasu, nie uwierzytelnienie NTP.

## Granice wniosków
Minimalny odbiór fizyczny jednego czujnika zaakceptowano. Pozostałe osiem profili zweryfikowano programowo (#78/#83), nie fizycznie. Nie testowano dymu/CO/gazu przez wytwarzanie zagrożenia. Nie zmierzono poboru energii, zasięgu, dokładnego opóźnienia ani długoterminowej niezawodności. FCM w odrębnym QA na emulatorze Android; iOS niezweryfikowane. Brak certyfikacji i produkcyjnego wdrożenia; analiza statystyczna nie ocenia zdrowia seniora. Użytkownik zdecydował zakończyć rozbudowę i przejść do pracy inżynierskiej.
