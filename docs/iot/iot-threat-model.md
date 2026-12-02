# #72 — model zagrożeń i macierz odbioru

Zakres: projekt, nie audyt bezpieczeństwa wdrożenia. Stan odniesienia d74d539. Aktywa: dostęp do domu i alarmów, historia, tożsamość urządzenia, Wi-Fi, MQTT credentials, klucze i tokeny użytkowników, numery opiekunów, dostępność systemu. Granice: lokalny transport telefonu/ESP32; publiczny Internet; ingress MQTT/HTTPS; prywatne API/DB; broker admin; provider powiadomień. Aktorzy: owner/caregiver/viewer, obcy użytkownik, nieautoryzowany klient MQTT, osoba z dostępem fizycznym, utracony telefon, operator infrastruktury/dostawca.

## Zagrożenia i kontrola (planowane, nie PASS)

| ID | Zagrożenie | Kontrola / ryzyko resztkowe | Test / TASK |
|---|---|---|---|
| T01 | Skopiowany QR, zgadnięcie kodu | losowy sekret 128+ bit, fizyczne okno, klucz bootstrap, TTL, rate limit, nie logować; kompromitacja fizyczna nadal ryzykiem | złe kody, limity, wygaśnięcie, podpis innego urządzenia #75 |
| T02 | Replay lub równoległy claim | challenge związany z sesją i urządzeniem, unique constraint, atomowa konsumpcja, idempotencja, durable saga | dwa domy konkurują, retry po utracie odpowiedzi, powtórzony podpis, awaria DB/broker #75 |
| T03 | Podszycie się przez MQTT/topic | indywidualne credentials, dokładne ACL publish/receipt, broker admin osobny, sprawdzenie rejestracji/typu przez backend | obcy topic, wildcard, inny typ, anonim, revoked po reconnect #74 |
| T04 | IDOR/eskalacja roli | JWT + aktualne membership per request, owner-only lifecycle, viewer bez ACK, polityka dla obcego domu, parametryzowany SQL | macierz ról, obcy ID, race zmiany roli, zastrzeżone pola body #73/#79/#80 |
| T05 | MITM, downgrade TLS/provisioning | weryfikacja CA/hosta/czasu, Security 2, podpisany challenge, brak plaintext fallback, trust anchor aktualizowany bezpiecznie | zły host/cert/CA, brak czasu, insecure fallback odrzucony; fizyczny BLE później #74/#76/#84 |
| T06 | Wycieki Wi-Fi/MQTT, tokenów | Wi-Fi wyłącznie lokalnie, koperta credentials tylko urządzeniu, ograniczony storage, redakcja logów/backupów, revoke | przegląd logów, API, Git, crash paths, lost phone/device #75/#76/#81 |
| T07 | Brak zasilania/Wi-Fi/brokera/API | lokalne niezależne alarmy, heartbeat i stan nieznany/offline, retry z jitter, ograniczone kolejki, health/monitoring | awaria i reconnect, restart, brak heartbeat, braki danych #76/#78/#81/#83 |
| T08 | Powtórzenie eventu, opóźniony clear, utrata kolejności | event_id i unikalność DB, serializacja per urządzenie, reconciliation, jawne luki, brak fałszywego resolve | duplikat, stary clear po nowym SOS, restart boot, overflow, replay heartbeat #74/#76/#78 |
| T09 | Reset/odwołanie nie kończy dostępu | ingest deny-first, revoke broker + disconnect, audyt, retry, nowa tożsamość przy przeniesieniu | częściowa awaria brokera, reset, stare poświadczenia i token, zachowana historia #73–#76 |
| T10 | Utrata/kradzież telefonu lub urządzenia | krótko żyjąca sesja, rewalidacja członkostwa, rotacja, secure storage, mechanizm cofnięcia sesji przed produkcją, ograniczenie ekspozycji fizycznej | logout/token, konto nieaktywne, usunięty opiekun, revocation #75/#79/#82 |
| T11 | Awaria lub nadużycie powiadomień | trwały outbox, zgoda, uprawnienie, idempotencja, podpisane webhooki, eskalacja z budżetem, brak uznania voicemail za ACK | provider fake, restart, spoof webhook, revoke/resolve w trakcie, realny telefon opt-in #87 |
| T12 | DoS i wyczerpanie zasobów | limity rozmiaru/połączeń, limit prób, kolejki bounded, metryki, backpressure, izolacja najemców, alarm niepełnego odczytu #86 | flood QA, niepoprawne payloady, więcej niż 500 alarmów, utrata stron #74/#78/#81 |
| T13 | Utrata bazy/backupów/kluczy | szyfrowane backupy, odseparowany storage i klucze, kontrolowany restore, monitoring, RPO/RTO do uzgodnienia | przywrócenie osobnej bazy i odczyt danych, failover scenariusz #81 |
| T14 | Wyciek danych QA lub aktywacja produkcyjnego kanału | osobne certyfikaty/endpointy, jawna zgoda, tmpfs, ownership guard, no Firebase/telefonia bez opt-in, syntetyczny data set | próba obcych portów/zasobów, cleanup, kontrola stanu innych kontenerów, brak sekretów #78/#83 |
| T15 | Fałszywy stan bezpieczeństwa po retire lub ACK | niezależne lifecycle, online, tested, severity i delivery; ACK nie rozwiązuje alarmu; retire nie udaje clear | regresja #86 + #73/#80/#87, stary cache i niepełny odczyt |
| T16 | Nieautoryzowane firmware/zmiana konfiguracji | podpisany firmware/secure boot/flash encryption po walidacji modułu, kontrola rollback i kanału aktualizacji; OTA nie wchodzi automatycznie do MVP | test host-native zmiany config i #84 fizyczna weryfikacja; osobne zadanie OTA przed produkcją |

## Testy akceptacyjne do kolejnych PR

| TASK | Dowód |
|---|---|
| #73 | migracja pustej i istniejącej bazy bez utraty historii, API CRUD/role/revision, pending nie online, brak manual resolve przez retire |
| #74 | rzeczywisty Mosquitto TLS z odrębnymi klientami, ACL i test revoke, legacy smoke, ingest typ/event, dedup/receipt ACL po wdrożeniu |
| #75 | claim TTL, nonce, race, replay, konflikt, idempotent retry, rollback po częściowej awarii, brak sekretów |
| #76/#77 | deterministyczne host-native testy profili, zegara, reset, config, reconnect i kolejki; PlatformIO build; brak kalibracji sprzętu |
| #78 | minimum dwa domy, trzy urządzenia, rzeczywiste API/TLS/DB, symulowane lokalne parowanie, autoryzacja negatywna, izolacja Docker |
| #79/#80 | onboarding bez SQL, invites, role, kroki wizard, unknown/offline/tested, błąd sieci, brak fałszywego sukcesu, responsywność |
| #81/#82 | staging TLS, prywatna DB, restore, monitoring, buildy Android/iOS, zdalny test, rzeczywisty dozwolony push z consent |
| #87 | fake provider: brak ACK, drugi opiekun, retry i revoke/resolve, idempotencja, signed webhook; osobny test prawdziwego połączenia po akceptacji |
| #83 | wszystkie testy na spójnym SHA i akceptacja SOFTWARE READY, jawne blokery |
| #84 | rzeczywista płytka i czujnik, BLE/Wi-Fi, RF, zasilanie i baterie, certyfikowane alarmy niezależne; PHYSICAL PASS wyłącznie po pomiarze |

## Ryzyka pozostające przed produkcją

Nie znamy docelowego modelu ESP32, trybu zasilania, dostępności internetu, konkretnego certyfikowanego interfejsu dym/CO/gaz, serwera i jurysdykcji dostawcy. Nie zatwierdzono kosztów, RPO/RTO, retencji produkcyjnej ani parametrów eskalacji. Wi-Fi 2.4 GHz i zasilanie muszą działać u klienta; brak centrali oznacza brak lokalnej koordynacji i zdalne alarmowanie nie działa bez połączenia. Nie deklarować niezawodności 24/7, czasu pracy baterii ani zgodności regulacyjnej bez testów i decyzji. Ochrona fizyczna klucza na taniej płytce nie jest automatyczna. Wyjątki legacy tylko w izolowanym QA. Brak automatycznego deploy, zakupu, flash, połączeń do 112.

## Odbiór dokumentacyjny #72

Sprawdź diagramy, semantykę stanów, mapę 13 istniejących eventów, granice ról, kontrakt API, zgodność z #86/#87 oraz powiązania T01–T16. OpenAPI jest projektem; nie uruchamiać endpointów jako istniejących. Walidacja JSON i odwołań nie zastępuje testu HTTP/DB ani pełnego lint OpenAPI. Decyzje do akceptacji ownera projektu: BLE preferowany + zabezpieczony fallback, indywidualne poświadczenia, brak centrali, proponowane limity QA, retencja tylko jako propozycja, fizyczny odbiór ostatni.
