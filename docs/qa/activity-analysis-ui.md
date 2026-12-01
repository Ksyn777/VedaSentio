# #93 — prezentacja wyników analizy aktywności

Minimalna sekcja istniejącego ekranu Monitoringu, po alarmach. Bez nowego dashboardu, nowych pakietów lub zmian reguł alarmów. GET z #92 (JWT), odświeżanie co minutę podczas życia sekcji, ręcznie z ekranu i po zmianie domu. Nie blokuje pobierania alarmów. Błędne lub obce dane, brak aktualnych danych domu i 401/403 nie zachowują poprzedniego wyniku. Stan unknown nie oznacza zera aktywności; normal nie oznacza bezpiecznej osoby. Dla anomalii żółta karta z godziną, obserwacją, typowym zakresem i uzasadnieniem. Historia do 24 okien pod rozwijanym nagłówkiem. QA bez push ma etykietę możliwych danych syntetycznych.

## Odbiór
```powershell
cd mobile
flutter pub get
flutter analyze
flutter test test/activity_analysis_section_test.dart
flutter test
```

Po #83 przeprowadzić wspólny odbiór Windows/Android z prawdziwym backendem i syntetycznym profilem #92. Wygenerować dane wyłącznie w dedykowanym QA, sprawdzić żółtą kartę, stan learning/unknown, odświeżenie oraz niezmienione alarmy SOS. Zrzut z rzeczywistej aplikacji i test na fizycznym telefonie: PENDING, nie zastępować testem widgetowym. Nie uruchamiać fixtures w zwykłej bazie. Bez fizycznych ESP32 i bez wdrożenia.
