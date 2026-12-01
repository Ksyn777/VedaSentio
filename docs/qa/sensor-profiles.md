# #77 — profile czujników (prototyp akademicki)

## Kontrakt obowiązujący po #77
Jedno urządzenie = jeden profil i indywidualne MQTT/TLS z #74/#75. Topic i heartbeat pozostają bez zmian. JSON zawiera timestamp UTC, event_type, value. Istniejące 13 typów zachowują bool i dotychczasowe reguły alarmowe. Cztery nowe typy:
- pir_sensor: motion_detected=true, motion_cleared=false. Oznacza sygnał czujnika, nie identyfikację osoby.
- temperature_sensor: temperature_reading, JSON number, °C, -50..100 (ogólny zakres walidacji prototypu, nie próg alarmu).
- humidity_sensor: humidity_reading, JSON number, %RH, 0..100. Skończone liczby, bez bool/string/null.
- heartbeat jest dozwolony dla wszystkich dziewięciu profili. Nie mieszamy profili. PIR/temperatura/wilgotność nie otwierają alarmów zagrożenia. Mogą mieć dotychczasowy alarm offline. JSONB i API latest/history są już dostępne; brak migracji. Flutter ma polskie etykiety, jednostki i wybór typów. #92/#94 nadal liczą wyłącznie otwarcia drzwi; nie zmieniamy wyników eksperymentu.

## Cyfrowy firmware (jedna płytka, jeden profil)
W lokalnym ignorowanym secrets.h ustaw profile i active_high zgodnie z rzeczywistym interfejsem. GPIO19 zgodnie z #76, dla suchych styków INPUT_PULLUP, dla cyfrowego PIR INPUT. GPIO18 to oddzielny reset SOS (aktywny niski, pullup, 2 s stabilności), tylko stanowisko testowe. Uzgodnienia elektryczne i pinout to założenia dla esp32dev, nie potwierdzone połączenia. Nie podłączaj 5 V, napięcia sieciowego ani nieznanego wyjścia bez sprawdzenia poziomów; nie zastępuj certyfikowanych alarmów.
- Kontaktron: stan otwarty/zamknięty. Zalanie: wykryto/clear z suchego styku. PIR: motion/clear; ewentualny czas rozgrzania i polaryzacja zależą od modelu.
- SOS: naciśnięcie po debounce zatrzaskuje żądanie; puszczenie nie rozwiązuje alarmu. Osobny reset świadomie przytrzymany, po zaobserwowanym zwolnieniu resetu i przy zwolnionym SOS, generuje sos_resolved. Start bez naciśnięcia nie publikuje clear. Reset trzymany przy starcie nie kasuje. ACK z Fluttera nie rozwiązuje alarmu. Latch jest w RAM; restart traci niewysłane zdarzenia. Wyraźny reset przed dostarczeniem może zastąpić oczekujące żądanie. Nie jest to gwarantowany system wezwania pomocy.
- Dym/CO/gaz tylko syntetyczny test w istniejącym QA, nie montujemy własnego detektora. Temperatura/wilgotność: obsługa kontraktu, API i aplikacji, odczyty syntetyczne przez izolowane QA. Sterownik i wybór czujnika fizycznego celowo pozostają #84; nie ma w firmware sztucznych odczytów, które mogłyby udawać realne dane.
- Pozostałe ograniczenia #76 (QoS0, najnowszy stan, brak trwałej kolejki, czas publikacji). Dla SOS/zalania minimalny odstęp 1100 ms między publikacjami stanu ogranicza niejednoznaczność sekund, bez gwarancji kolejności przy skoku zegara. Serwer odrzuca stale/equal clear. Nie osłabiamy walidacji.

## Testy
CI: istniejący host-native C++11 i PlatformIO, parser/ACL CTest, testy Fluttera (etykiety/jednostki), istniejący izolowany MQTT security QA rozszerzony o PIR i liczbowe odczyty oraz odrzucanie niepoprawnych wartości i cudzych profili. QA wyłącznie dane syntetyczne. Sprawdzić rzeczywiste API latest, JSONB, brak alarmu zagrożenia. Fizyczne czujniki, driver temperatury/wilgotności, kalibracja, rzeczywiste napięcia/piny i pełny odbiór aplikacji: NOT RUN do #84/#83. Zmiany bez nowej usługi i bez ruszania RentPark/FireControl.
