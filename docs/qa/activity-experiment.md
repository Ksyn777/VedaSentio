# #94 — eksperyment akademicki

## Pytanie badawcze
Jak różnią się skuteczność i koszt obliczeniowy prostego modelu statystycznego z #92 oraz Isolation Forest w wykrywaniu syntetycznych odstępstw od rytmu otwierania drzwi?

## Metoda
- 2 syntetyczne gospodarstwa, 28 dni, 24 okna godzinowe UTC, seedy 17,42,91. Poisson z różnymi średnimi w porach aktywnych i nocnych, dzienna zmienność, losowe momenty otwarć. Scenariusze testowe: mniej/więcej otwarć, skupienie zdarzeń w pierwszych 10 min (długi odstęp), nocna aktywność. Niezależnie 4% szansy na niepełną obserwację (UNKNOWN), poza oceną obu metod. Są to etykiety konstrukcji symulatora, nie diagnozy.
- Dni 0–13 uczą oba modele dla tej samej godziny/domostwa, dni 14–20 to normalna kontrola kalibracyjna, dni 21–27 to niezależny test. Parametry z góry ustalone; kalibracja nie zmienia progów, test nie jest używany do doboru. W przeciwieństwie do runtime #92 zamrażamy historię na etapie testu, żeby porównać obie metody na dokładnie tych samych danych. Nie jest to ocena adaptacji online.
- Cechy liczba otwarć i najdłuższy odstęp (z brzegami okna) oblicza adapter z rzeczywistego ActivityProfile.h. Statystyka wywołuje bezpośrednio activity::assess z #92, bez kopii algorytmu Python. Isolation Forest: scikit-learn, 64 drzewa, contamination=0.1, max_samples=auto, jeden wątek, osobny model dla domu i godziny, seed ustalony. Mały zbiór treningowy (14 okien/grupę) i arbitralne parametry ograniczają wnioski.
- Metryki per seed: TP/FP/TN/FN, precision, recall, F1, FPR, UNKNOWN; średnia i odchylenie standardowe z 3 seedów. Niezdefiniowany iloraz = puste pole (nie zero). Każda metoda ocenia dopiero zamknięte okno; dla TP raportujemy jedno okno od początku syntetycznego scenariusza, FN osobno. Nie mierzymy opóźnienia sieci ani czasu od rzeczywistego początku anomalii. Czas C++ to łączne przeliczanie kwantyli i ocena pojedynczego okna (brak osobnej fazy fit); IF fit i średni czas predykcji w batchu. Nie są to bezpośrednio równoważne miary wydajności. Czas zależy od hosta.
- Testy: zgodność cech z prostą niezależną kontrolą, fixture progów C++, metryki, chronologia i brak treningu na teście, dwukrotne generowanie i predykcja (bez porównywania czasów). Dane i wyniki zapisywane jako CSV; raport Markdown, metadane środowiska. Nie stroimy na podstawie końcowych wyników.

## Uruchomienie (PowerShell 7, Python 3.13, z istniejącego skonfigurowanego worktree)
```powershell
cmake --build backend/build --config Debug --target vedasentio_activity_experiment
if ($LASTEXITCODE -ne 0) { throw 'Build failed' }
py -3.13 -m venv analytics/.venv
& ./analytics/.venv/Scripts/python.exe -m pip install -r analytics/requirements.txt
if ($LASTEXITCODE -ne 0) { throw 'Dependencies failed' }
& ./analytics/.venv/Scripts/python.exe analytics/activity_experiment.py --bridge backend/build/Debug/vedasentio_activity_experiment.exe --output analytics/results
```
Na Linux wystarczy kompilator C++20 i przypięte zależności; CI uruchamia skrypt i udostępnia artefakt academic-anomaly-results. Po przygotowaniu środowiska jedno polecenie skryptu odtwarza dane i badanie. Wyniki lokalne w analytics/results (ignorowane przez Git); do pracy zachować CSV, report.md i environment.json.

## Granice
Wyniki syntetyczne nie są pomiarami osoby, skutecznością kliniczną ani dowodem bezpieczeństwa. Otwieranie drzwi nie jest bezpośrednim pomiarem ruchu. Fizyczne pomiary PIR/kontaktronu i opóźnienia sieci później, raportowane oddzielnie. Brak nowej usługi, API, DB, MQTT, płatnej infrastruktury i integracji ML z aplikacją.
