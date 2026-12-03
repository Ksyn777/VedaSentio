# VedaSentio — przykładowe dane syntetyczne, 30 dni

Stan dokumentacji: 03.12.2026. **Materiał demonstracyjny, nie pomiar fizyczny i nie wynik uruchomienia algorytmu.** Jedno fikcyjne gospodarstwo, 01–30.11.2026, 720 godzin UTC, seed 42 według arkusza Opis. Zdarzenia nie zostały pobrane z rzeczywistej bazy VedaSentio. Nie należy traktować etykiet scenariuszy jako wyników klasyfikacji.

## Dane źródłowe i odtwarzanie tabel
- [Dane godzinowe](VedaSentio_dane_godzinowe.csv) — identyczny bajtowo plik CSV przekazany w rozmowie (Git blob 7afe4cb9e52ad12f7dd710c24b0bb7e1cfb0a198). UTF-8 z BOM, separator średnik, przecinek dziesiętny.
- [Podsumowania dobowe](podsumowania_dobowe.csv) — agregacja źródła godzinowego.
- [Alarmy](alarmy.csv) — siedem wierszy wyeksportowanych z arkusza Alarmy oryginalnego VedaSentio_dane_syntetyczne_30_dni.xlsx. Daty UTC.
- Puste pola liczby otwarć i odstępu oznaczają brak obserwacji, a nie zero. Przy kompletnym oknie bez otwarć najdłuższy odstęp = 3600 s. Odstępy uwzględniają obie granice okna.
- PIR, temperatura i wilgotność mają charakter ilustracyjny; algorytm runtime analizuje zdarzenia otwarcia drzwi w oknach godzinowych, nie sumy dobowe ani pomiary środowiskowe.

## Podsumowanie ilościowe

| Parametr | Wartość |
| --- | ---: |
| Okres | 30 dni |
| Wszystkie okna | 720 |
| Pełne okna kontaktronu | 717 (99,58%) |
| Brak obserwacji kontaktronu | 3 godz. |
| Zarejestrowane w syntetycznych danych otwarcia drzwi | 514 |
| Średnia dobowa otwarć z dostępnych obserwacji (514/30) | 17,13 |
| Wykrycia PIR | 4460 |
| Średnia dobowa PIR | 148,67 |
| Zakres dobowy otwarć | 10–26 |
| Zakres dobowy PIR | 113–192 |

26.11 zawiera tylko 21 pełnych okien kontaktronu. Suma dobowa obejmuje wyłącznie dostępne obserwacje; nie imputowano braków. Średnia dobowa otwarć jest sumą obserwowaną podzieloną przez 30 dni, a nie estymacją pełnego dnia.

| Parametr | Temperatura (°C) | Wilgotność względna (%) |
| --- | ---: | ---: |
| Liczba odczytów | 720 | 720 |
| Średnia | 21,30 | 48,98 |
| Minimum | 20,0 | 44,3 |
| Maksimum | 22,4 | 53,1 |
| Odchylenie standardowe populacyjne | 0,50 | 1,57 p.p. |
| Rozstęp | 2,4 | 8,8 p.p. |

## Zdarzenia alarmowe

| Data | Typ | Potwierdzenie od początku | Rozwiązanie od początku |
| --- | --- | ---: | ---: |
| 06.11 | Zalanie | 2 min | 10 min |
| 12.11 | SOS | 1 min | 8 min |
| 19.11 | Dym | 1 min | 9 min |
| 21.11 | CO | 1 min | 10 min |
| 24.11 | Gaz | 1 min | 10 min |
| 26.11 | Utrata łączności | 3 min | 178 min |
| 30.11 | SOS | brak | brak |

Siedem alarmów, pięć krytycznych i dwa ostrzegawcze. Sześć potwierdzonych i zakończonych; jeden pozostaje aktywny. Średnia czasu potwierdzenia sześciu potwierdzonych = 90 s (wartości zadane, **nie pomiar czasu reakcji opiekuna ani opóźnienia systemu**). ACK nie oznacza rozwiązania alarmu.

## Zadane scenariusze

| Okres UTC | Scenariusz | Dane |
| --- | --- | --- |
| 09.11 07:00–11:00 | Ograniczona aktywność poranna | 0 otwarć, 1 wykrycie PIR |
| 16.11 02:00–04:00 | Aktywność nocna | 9 otwarć, 34 wykrycia PIR |
| 23.11 14:00–15:00 | Skupione otwarcia | 8 otwarć w sekundach 2, 10, 107, 211, 315, 344, 386, 543; najdłuższy odstęp 3057 s (50 min 57 s) |
| 26.11 10:00–13:00 | Brak obserwacji kontaktronu | 3 niepełne godziny, nie interpretować jako bezczynności |

Rozkład etykiet: 710 typowych, 4 ograniczonej aktywności, 2 aktywności nocnej, 1 skupionych otwarć, 3 braku obserwacji. Łącznie 7 godzin zadanych odstępstw. Nie obliczono tutaj TP/FP/FN/TN ani skuteczności detekcji.

## Propozycja tekstu do pracy (do samodzielnej redakcji)
W celu zilustrowania możliwości systemu VedaSentio przygotowano syntetyczny zbiór danych odpowiadający trzydziestodniowemu okresowi obserwacji jednego gospodarstwa domowego. Dane podzielono na 720 jednogodzinnych przedziałów czasowych, obejmujących informacje dotyczące otwierania drzwi, wykrywania ruchu oraz wartości temperatury i wilgotności powietrza.

W zbiorze uwzględniono 514 otwarć drzwi oraz 4460 wykryć ruchu. Średnia temperatura wyniosła 21,30°C, a średnia wilgotność względna 48,98%. Oprócz typowej aktywności uwzględniono ograniczenie aktywności porannej, zwiększoną aktywność nocną i skupienie wielu otwarć w krótkim przedziale czasowym. Trzygodzinna przerwa w obserwacji kontaktronu ilustruje różnicę między brakiem aktywności a brakiem danych. Przygotowano też siedem scenariuszy alarmowych, pięć krytycznych i dwa ostrzegawcze; sześć zakończono, a jeden pozostawiono aktywny.

Dane mają charakter demonstracyjny i nie pochodzą z obserwacji rzeczywistego gospodarstwa domowego. Ich celem jest zilustrowanie informacji przetwarzanych przez system. Ocena skuteczności algorytmu wymaga odrębnego eksperymentu badawczego.

Podpis tabel/wykresów: Opracowanie własne na podstawie wygenerowanych danych syntetycznych. Tekst roboczy nie był sprawdzany w systemie antyplagiatowym.

## Odrębne dowody do pracy
- [Odbiór fizyczny ESP32 z kontaktronem](../../qa/physical-esp32-acceptance.md): wykonany 02.12.2026.
- [Metodyka eksperymentu akademickiego](../../qa/activity-experiment.md): 2 gospodarstwa, 28 dni, 3 seedy, 4032 okna, porównanie rzeczywistej implementacji statystycznej z Isolation Forest. Nie utożsamiać tego eksperymentu z niniejszym zbiorem 30-dniowym.
- [Artefakt eksperymentu](https://github.com/Ksyn777/VedaSentio/actions/runs/46614528113/artifacts/15468209432) — według GitHub dostępny do 01.03.2027; zachować kopię przed wygaśnięciem.
- [Frontend Monitoring 2.0, PR #109](https://github.com/Ksyn777/VedaSentio/pull/109), [CI](https://github.com/Ksyn777/VedaSentio/actions/runs/47088438154), merge 5dbeacaf252b0dc49d732e7023c920634eef08fa.
- Zakres akademicki: jeden fizyczny profil, pozostałe programowo, Windows i emulator Android, iOS niezweryfikowane. FCM w odrębnym teście emulatora; brak wdrożenia produkcyjnego i certyfikacji. Nie wyciągać wniosków klinicznych.

Archiwum zawiera dane tekstowe i podsumowanie, nie binarny skoroszyt XLSX ani jego wykresy. Wykresy można odtworzyć z CSV.
