# #92 — analiza aktywności (prototyp akademicki)

## Co i dlaczego
Backend C++ oblicza osobny profil dla gospodarstwa i zestawu aktywnych kontaktronów. Wyniki opisują **obserwowane zdarzenia drzwi**, nie aktywność konkretnego człowieka ani jego stan zdrowia. PIR może zostać później dodany w zakresie firmware; ten PR nie zmienia kontraktu urządzeń. Brak danych nie jest brakiem aktywności. Nie tworzymy alarmu czerwonego, nie zmieniamy reguł SOS.

## Metoda
- Okna godzinowe UTC, czas odbioru przez serwer (received_at), nie zegar urządzenia. Jedno otwarcie to przejście closed/unknown -> open; ponowne open bez close nie jest liczone. Nie można odzyskać zdarzeń utraconych przed zapisem. Maksymalny odstęp w oknie uwzględnia jego brzegi.
- Co około 10 s jeden lekki wątek analizy próbuje zapisać próbkę obserwacji. Wszystkie aktywne kontaktrony muszą mieć świeże last_seen_at (<=60 s), strumień potwierdzony heartbeat, kolejka pusta. Zmiana zestawu drzwi, restart backendu, wykryty reconnect/błąd ingest lub odstęp próbek >25 s unieważnia okno. Próbki muszą sięgać od pierwszych 20 s do granicy końcowej. Brak czujników/danych => unknown. To konserwatywny wskaźnik pokrycia, nie dowód bezstratnego dostarczenia. Krótsza awaria pojedynczego czujnika może pozostać niezauważona. Rejected ingest również unieważnia okno; system nie gwarantuje ciągłości. Czas odbioru może różnić się od czasu fizycznego zdarzenia.
- Po zakończeniu godziny: liczba otwarć i najdłuższy odstęp w obrębie okna. Historia do 28 dni, wyłącznie wcześniejsze kompletne normal/learning okna tej samej godziny UTC i tego samego zestawu urządzeń. Co najmniej 7 okien, inaczej learning. Brak historycznych próbek => brak sztucznego zera.
- Kwantyle empiryczne: sortowanie i indeks floor((n-1)*p), p=0.1/0.9. Zakres liczby = [max(0,Q10-1),Q90+1]. Granica przerwy = min(3600,Q90_gap+300s). Kolejność: low/high count, następnie long_gap tylko jeśli dolna granica liczby >0. Progi i marginesy są założeniami eksperymentu, nie normami klinicznymi. Aktualne okno nigdy nie trafia do własnego treningu. Wykryte anomalie nie są próbkami treningowymi. W fazie uczenia nieznane anomalie mogą wpłynąć na profil; długotrwała zmiana zachowania może wymagać nowych kompletnych okien. Dni tygodnia i DST nie są modelowane.
- Wynik jest niezmienny dla home_id/window_start; brak spamowania. Po restarcie nie odtwarzamy pominiętych godzin z pustej historii; API zwraca unknown dla brakującego ostatniego okna. Próbki obserwacji starsze niż poprzednia godzina są okresowo usuwane; wyniki pozostają historią. Analiza działa w jednym wątku C++ z własnym połączeniem DB, poza pętlą ingest i alarmów; instrukcje SQL mają limit 2 s, połączenie limit 2 s. Opóźnienie analizy może unieważnić okno. Nie jest to SLA.

## API dla #93
GET /api/homes/{home_id}/activity-analysis, JWT owner/caregiver/viewer danego domu. 401/403 jak pozostałe zasoby, 503 przy błędzie DB. JSON: home_id, latest, history (maks. 24 ostatnie ocenione okna, malejąco). Każdy wynik: window_start_epoch/window_end_epoch (sekundy UTC), status unknown/learning/normal/anomaly, reason incomplete_observation/no_completed_observation/insufficient_history/within_profile/low_activity/high_activity/long_gap, model hourly_quantiles_v1, training_samples, observed_count, longest_gap_seconds, expected_count_low/high, expected_gap_high_seconds. Wartości nieznane = null. UI ma jasno rozróżniać unknown od normal; normal nie znaczy bezpieczny człowiek.

## Testy
Windows PowerShell 7 z własnego worktree (istniejący toolchain):
```powershell
cmake --build backend/build --config Debug --parallel 2 -- /nodeReuse:false
if ($LASTEXITCODE -ne 0) { throw 'Build failed' }
ctest --test-dir backend/build -C Debug --output-on-failure
if ($LASTEXITCODE -ne 0) { throw 'CTest failed' }
```
Nowy test activity_profile: cechy, zimny start, normal/low/high/gap/noc, aktualizacja profilu i różne gospodarstwa. Istniejący API access regression Linux wykonuje kontrolowaną syntetyczną historię w PostgreSQL (dwa gospodarstwa, wcześniejsze okna, powielone open, brak pokrycia, restart, epoch, wykluczenie anomalii, idempotencja, rzeczywiste API/JWT). Uruchomienie skryptu tylko w jego dedykowanym CI zgodnie z istniejącymi guardami. Nie wstawiaj fixture do zwykłej bazy. #94 wykorzysta dokładnie te cechy i parametry, a #93 ten kontrakt. Fizyczne ESP32 NOT RUN. Nie usuwaj istniejących zasobów Docker.
