# #80 — rejestr i lokalne parowanie czujników we Flutterze

W istniejącym monitoringu właściciel dodaje czujnik (typ, nazwa, opcjonalne pomieszczenie), edytuje nazwę/pomieszczenie, wydaje kod parowania lub wycofuje urządzenie po potwierdzeniu. Backend #73/#75 pozostaje źródłem uprawnień i statusów. POST z UUID, PATCH z If-Match, retire z UUID i If-Match. Niezatwierdzony create ponawia ten sam UUID i dane w obrębie dialogu; po zamknięciu/awarii odczytać listę przed kolejnym zapisem. Niepewna edycja/wycofanie wymaga odświeżenia. Nie ma fałszywego sukcesu na podstawie lokalnego stanu.

## Parowanie
Po utworzeniu pending wciśnij Paruj → Wygeneruj kod. Kod jest widoczny tymczasowo, nie zapisujemy go w logu, repozytorium ani magazynie aplikacji. Przekazanie do lokalnego adaptera #75 (docelowo #78) wykonuje użytkownik na zaufanym stanowisku; nie przekazuj przez niezabezpieczoną sieć. Wydanie kodu wyłącznie przez HTTPS lub lokalny HTTP (loopback / emulator 10.0.2.2). Nie implementujemy claim w Flutterze ani wyświetlania danych MQTT. Utracony kod wygasa zgodnie z #75, zamknięcie dialogu nie unieważnia sesji serwera. Kod ukrywany po przejściu aplikacji w tło; nie jest to gwarancja bezpiecznego schowka lub zrzutów ekranu. Nie fotografuj kodu. Po claim i heartbeat obserwuj odświeżaną listę. Pending/paired/active/retired i revocation_pending pochodzą z API, nie z lokalnej symulacji.

Dostępne typy #73/#77: kontaktron, SOS, zalanie, PIR, temperatura, wilgotność, dym/CO/gaz (te ostatnie wyłącznie symulacja akademicka). Odczyty temperatury i wilgotności w izolowanym QA są syntetyczne. Fizyczny sterownik pozostaje do #84. [Kontrakt profili](sensor-profiles.md).

## Odbiór
```powershell
cd mobile
flutter pub get
flutter analyze
flutter test test/device_management_test.dart
flutter test
```
W odizolowanym QA: utwórz dom i czujnik z UI, wydaj kod, wykonaj lokalny claim według docs/qa/device-pairing.md, połącz symulator MQTT/TLS, heartbeat i zdarzenie, zweryfikuj stan online, zmień nazwę, wycofaj urządzenie, potwierdź zachowaną historię i odmowę dla viewer. Rzeczywiste UI + symulator i fizyczne ESP32 PENDING; nie wykonywać niebezpiecznych prób dymu, CO ani gazu. Bez zmian bazy, brokera, innych projektów i wdrożenia.
