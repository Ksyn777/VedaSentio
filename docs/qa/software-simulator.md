# #78 — symulator i odbiór SOFTWARE E2E

Nie tworzymy drugiej platformy. Rozszerzamy istniejący runner MQTT security #74/#75/#77. Uruchamia własny Mosquitto TLS, PostgreSQL, backend i testowe konta w izolowanym loopback QA. Nie podłączamy się do zwykłego brokera ani bazy. Każdy z dziewięciu demonstracyjnych profili jest rejestrowany przez API i przechodzi rzeczywisty jednorazowy claim, heartbeat, publikacje oraz odczyt REST. Dwa testowe domy, odrębne poświadczenia, odmowa cross-home i nieuprawnionego odczytu. Nie używamy native provision do demonstracji (wcześniejsze regresje awarii pozostają). Wszystkie dane syntetyczne. MQTT v5 klient testowy QoS1 nie jest firmware QoS0.

Kontaktron i PIR: dwa zdarzenia. SOS/zalanie i symulowane dym/CO/gaz: zdarzenie, alarm o właściwej ważności, ACK przez owner (obcy odmowa), clear rozwiązuje ten sam alarm. Temperatura/wilgotność: dwie liczby z jednostkami kontraktu, odmowa niepoprawnych wartości i cudzych eventów, REST/JSONB. Kontaktron dodatkowo realny timeout 2 min od ostatniego zdarzenia (bez przestawiania zegara ani UPDATE), offline alarm, heartbeat po ponownym połączeniu, kolejny event, revoke i zachowana historia. Scenariusze nie dowodzą fizycznej pracy GPIO, opóźnień sieci Wi-Fi ani skuteczności czujników.

## Uruchomienie
Po zbudowaniu backendu i probe, z głównego katalogu (PowerShell 7):
```powershell
./scripts/test_mqtt_device_security.ps1 -ConfirmIsolatedEnvironment
```
Ten sam runner uruchamia CI Linux. Opcjonalny argument Python --report wskazuje nowy plik JSON w istniejącym katalogu. CI zapisuje artefakt software-e2e po sukcesie wszystkich kontroli i cleanup. Raport zawiera QA ID, syntetyczne ID urządzeń/domów, ID zapisanych zdarzeń i alarmów, statusy, bez JWT, kodów i poświadczeń. Przy błędzie exit code !=0, brak końcowego raportu PASS. Zachowane wszystkie dotychczasowe testy bezpieczeństwa i sprawdzenie inwentarza kontenerów. Nie uruchamiać równocześnie innych operacji zmieniających inwentarz Docker. Cleanup tylko zasobów oznaczonych własnym QA ID; bez prune/global down.

Flutter korzysta z tych samych endpointów. Odbiór rzeczywistej aplikacji Windows/Android, zrzuty, fizyczne ESP32 i rzeczywisty FCM pozostają osobno #82/#83/#84. Nie jest to dowód end-to-end rzeczywistego telefonu ani certyfikowanej ochrony ludzi.
