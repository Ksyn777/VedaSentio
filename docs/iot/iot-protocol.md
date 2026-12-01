# #72 — kontrakt cyklu życia IoT v1

**Aktualizacja #77:** obowiązujące dodatkowe typy PIR, temperatury i wilgotności oraz jednostki wartości liczbowych opisuje [kontrakt profili](../qa/sensor-profiles.md). Poniższe założenia #72 zachowano jako projekt historyczny; parowanie lokalne opisuje #75.

Projekt kontraktu, nie zaimplementowane endpointy. [ADR](adr-072-central-iot.md) · [OpenAPI](iot-api-v1.json) · [model zagrożeń](iot-threat-model.md). Existing routes GET /api/homes, /devices, /events, /alarms and POST acknowledge remain compatible. New routes are additive. Existing access checks and JWT remain mandatory.

## 1. Dane, uprawnienia, stany

- home_id i device_id: niezmienne ASCII [A-Za-z0-9_-]{1,64}; serwer generuje losowe ID, klucz urządzenia (home_id,id) pozostaje. bootstrap_id globalnie unikalny, niezależny od MAC, jedno aktywne przypisanie. Przeniesienie do innego domu: wycofanie starej tożsamości i nowy rekord/ID, nie przeniesienie historii.
- owner: tworzy dom (membership atomowo), edytuje dom/urządzenia, paruje, odwołuje, zaprasza (#79), ACK. caregiver: odczyt i ACK; viewer: odczyt. Brak przypisania = 403, zasób nieistniejący w uprawnionym domu = 404. Nie zdradzać istnienia cudzego urządzenia. Kontrola roli na każdej operacji, nie tylko UI. Rola z DB, nigdy z body.
- Dane urządzenia: name 1–100, room opcjonalne 0–100, device_type z enumeracji, firmware_version opcjonalny (max 64), lifecycle, connection, test_status, last_seen_at nullable, created_at/updated_at, revision do kontroli zmian. Nie zwracamy bootstrap secret ani MQTT password w zwykłych GET.
- lifecycle: pending → paired → active → retired. Pending = rekord owner, bez uprawnień telemetrii. Paired = dowód posiadania i wystawione ACL/credentials; brak pierwszego heartbeat. Active = pierwszy uwierzytelniony heartbeat. Retired = nieodwracalna dezaktywacja tej tożsamości, historia zachowana. Revocation w toku ma osobną flagę, blokuje przyjmowanie zdarzeń natychmiast. W razie błędu brokera retry, nie sukces. Istniejące is_active zachować podczas migracji, nie utożsamiać z online.
- connection: unknown (brak potwierdzonego kontaktu lub backend niedostępny), online (świeży kontakt), offline (timeout), not_applicable (retired). Test_status: not_tested/passed/failed; zdarzenie właściwego profilu powiązane z sesją testową i ID zweryfikowanym przez serwer. Symulator/test nigdy nie udaje fizycznego testu; provenance jawne. Pierwszy heartbeat nie oznacza testu czujnika.
- Rejestracje: owner nie wybiera is_active, credential ani wyników testu. API błędy: 400 walidacja, 401 nieprawidłowa sesja, 403 dostęp, 404 brak własnego zasobu, 409 konflikt/replay/stan, 410 wygaśnięcie claim, 429 limit prób, 503 zależność niedostępna. JSON error/code, bez sekretów. Idempotency-Key dla operacji tworzących i komend; powiązanie z actor/home/route i hash request, inny payload = 409. Revision (If-Match) na PATCH i wycofaniu.
- Weryfikacja nowej sieci bez przeniesienia domu: owner uruchamia reconfigure, fizyczne okno, ponowne uwierzytelnienie urządzenia; Wi-Fi lokalnie. Ostatnie działające ustawienia do czasu potwierdzenia nowych, jeśli platforma pozwoli. Reset fabryczny usuwa lokalne Wi-Fi i runtime credential, nie uprawnienia po stronie serwera. Ponowne claim wymaga owner/revoke i nowej sesji; stare poświadczenia odwołane. Brak automatycznego orphan takeover. Nie odblokowywać na podstawie samego resetu.

## 2. Parowanie (plan implementacji #75)

```mermaid
sequenceDiagram
  actor U as Owner / Flutter
  participant A as HTTPS API
  participant D as ESP32
  participant M as Broker TLS
  U->>A: POST device pending (JWT, idempotency)
  U->>D: fizyczny tryb + zabezpieczony lokalny handshake QR
  U->>A: POST pairing session (bootstrap ID, dowód QR)
  A-->>U: session ID, nonce, expiry
  U->>D: sesja i nonce + Wi-Fi przez szyfrowany transport
  D->>A: HTTPS complete: podpis wyzwania
  A->>M: indywidualne ACL / credential (idempotentnie)
  A-->>D: credential tylko urządzeniu (szyfrowana koperta)
  D->>D: zapisz konfigurację trwale
  D->>M: MQTT/TLS heartbeat
  M->>A: zaufany topic urządzenia
  A->>A: paired -> active
  U->>A: GET device / pairing status
  U->>D: test wejścia
  D->>M: zdarzenie zgodne z profilem
  U->>A: GET test evidence
```

Nonce 256-bit losowy, TTL proponowane 5 min, max 5 nieudanych prób na sesję oraz limity globalne per bootstrap/account/IP (#75 zweryfikuje z testami nadużyć). QR sekret 128+ bit, osobny od runtime secret. Challenge podpisuje kanoniczne, jednoznacznie kodowane pola: wersja, purpose, session ID, nonce, bootstrap ID, home/device IDs, expiry, publiczny efemeryczny klucz odbioru credential. Weryfikacja klucza fabrycznego i dowodu posiadania, atomowe zużycie sesji w DB, unique constraint dla bootstrap. Nie wymyślać kryptografii: #75 ustali interoperacyjny profil bibliotek (np. Ed25519 i standardowy sealed box/HPKE), format kanonizacji i test vectors przed implementacją. Credential szyfrowane do zweryfikowanego klucza urządzenia; nigdy do aplikacji; ponowienie identycznego podpisanego żądania może zwrócić tę samą krótkotrwałą kopertę, nie nowy dostęp. Hash QR przechowywany z ochroną przed odczytem bazy, porównanie constant-time. Kod nie stanowi jedynej autoryzacji; nonce jest jednorazowy. Pending/processing/paired/expired/canceled/failed to stany sesji odrębne od lifecycle. Wygaśnięcie/przerwanie nie aktywuje czujnika. Operacje DB/broker jako durable saga: pending operation, retry idempotentne, kompensacja/revoke, brak aktywacji przed potwierdzeniem broker ACL. Żaden sekret w URL, logach lub telemetrii. Symulator realizuje identyczny serwerowy protokół i tylko lokalny transport zastępuje testową implementacją.

```mermaid
sequenceDiagram
  actor U as Owner
  participant A as API
  participant B as Broker
  participant D as ESP32
  U->>A: POST retire (revision + idempotency)
  A->>A: blokada ingest, zachowanie historii, pending revocation
  A->>B: revoke ACL, credential, rozłącz sesję
  B-->>A: potwierdzenie
  A->>A: retired, audyt
  D->>B: reconnect stare credential
  B-->>D: odmowa
```

Wycofanie nie kończy czerwonego alarmu jak sygnał clear. Owner widzi konsekwencje i utratę monitoringu; alarm pozostaje nierozwiązany do odrębnej audytowalnej procedury administracyjnej (osobne uzgodnienie; nie wprowadzamy manual resolve w #73). Offline alarm nie może udawać odzyskania łączności po wycofaniu; jawna przyczyna administracyjna, nie sensor.

```mermaid
sequenceDiagram
  participant D as ESP32
  participant B as Broker TLS
  participant A as Backend
  D-xB: utrata sieci
  A->>A: timeout, offline warning
  D->>D: wejścia aktywne, kolejka, backoff
  D->>B: reconnect z walidacją TLS
  B-->>D: connect
  D->>B: heartbeat i zweryfikowane zdarzenia
  B->>A: dostawa QoS 1
  A->>A: dedup, aktualny stan, resolve offline tylko świeżym kontaktem
```

## 3. MQTT: zgodność i wersjonowanie

Obecny parser ma 13 event_type, topic vedasentio/{home_id}/{device_id}/event, max 4096 B, timestamp UTC ISO 8601 z Z, boolean. Nie zmieniamy nazwy topicu ani znaczenia. Profil zarejestrowany musi pozwalać tylko na swój typ oraz heartbeat; stary parser sam nie sprawdza typu urządzenia, #74 dopina kontrolę. Tabela:

| device_type | event true | event false | alarm |
|---|---|---|---|
| wszystkie | heartbeat | — | online; offline oblicza backend |
| door_contact | door_opened | door_closed | brak |
| sos_button | sos_pressed | sos_resolved | critical |
| flood_sensor | flood_detected | flood_cleared | warning |
| smoke_detector | smoke_detected | smoke_cleared | critical |
| co_detector | co_detected | co_cleared | critical |
| gas_detector | gas_detected | gas_cleared | critical |

Przykład kompatybilnego rozszerzenia docelowego payloadu:
```json
{"timestamp":"2026-11-30T12:00:00Z","event_type":"door_opened","value":true,"schema_version":1,"event_id":"f8161348-2c2d-4ec5-8317-bf95c260540f","boot_id":"96ad519b-8c01-4fa7-ad89-09a04c185670","sequence":42}
```
Nowe pola opcjonalne dla legacy parsera, wymagane dla nowych urządzeń po migracji. event_id UUID unikalny i zapisany razem z rekordem przed wysłaniem, retry bez zmiany ID; boot_id UUID i monotoniczna sequence w ramach boot. Serwerowy received_at nie zastępuje device timestamp. Heartbeat świeży, nie odtwarzany z kolejki, bez historii. Nie wysyłać retained zdarzeń. QoS 1 oznacza co najmniej raz na poziomie MQTT, nie potwierdzenie zapisu DB; #76/#78 zapewnią ograniczoną kolejkę i uzgodniony ACK aplikacyjny po commit DB (osobny dokładny topic vedasentio/{home_id}/{device_id}/receipt, wyłącznie subscribe własnego urządzenia, publish backendu; rozszerzenie ACL #74, nie jest obecnym kontraktem). Bez ACK end-to-end nie obiecywać dostarczenia. Receipt zawiera event_id i wynik stored/duplicate/rejected, bez sekretów.

Unikalność (home_id,device_id,event_id) w DB, transakcja zapisu zdarzenia i przejścia alarmu oraz outbox, odporność na race. Duplikat nie odświeża last_seen, nie tworzy zdarzenia/połączenia. Kolejność: serializacja per urządzenie; spóźniony clear nie rozwiązuje nowszego alarmu; stary stan nie jest świeżym heartbeat. Przy utracie ciągłości (restart, luka sequence) wymagane uzgodnienie bieżącego stanu; konserwatywnie pozostawić krytyczne zagrożenie i oznaczyć stan nieznany, historia może oznaczyć spóźnione zdarzenie. #74/#76 doprecyzują testowaną politykę kolejności między bootami; nie ufać dowolnemu timestampowi klienta. Brak zegara: nie wymyślać UTC, synchronizować czas, kolejka zachowuje kolejność i sygnalizuje brak zaufanego czasu; #76 uzgodni format odroczonych zdarzeń (nie zmieniać legacy timestamp bez wersji). Błąd TLS przy braku czasu nigdy nie wyłącza weryfikacji.

MVP QA proponuje heartbeat 30 s i offline po 120 s dla stale połączonych profili (parametry testowe, nie progi bezpieczeństwa; bateria/deep sleep #84 wymaga profilu i pomiaru). Nigdy nie oznaczać online po samej rejestracji. Kolejka ograniczona (propozycja 128 wpisów, priorytet alarmowych, scalanie heartbeat, jawny overflow; krytyczne nie mogą po cichu zniknąć). Retry exponential z jitterem do 60 s w firmware, bez blokowania GPIO. Parametry wymagają testów #76 i pomiarów #84; brak gwarancji po zaniku zasilania.

Retencja: historyczne ID/relacje i audyt zachowane w migracji; proponowany do akceptacji okres testowy telemetryki 30 dni, alarmy i audyt 365 dni, backup 30 dni, wyłącznie syntetyczne dane QA. Produkcja wymaga uzgodnionej podstawy, minimalizacji, terminów i obsługi praw osób; brak automatycznego kasowania aktywnych alarmów/niezbędnych relacji. Nie zapisujemy lokalizacji osoby, haseł Wi-Fi, danych z mikrofonu; raw payload walidowany i ograniczony, nie logować dowolnego JSON od urządzeń.

## 4. API i wdrożenie etapami

OpenAPI jest projektem rozszerzeń, nie zastępuje obecnego API. #73 implementuje CRUD, #74 broker, #75 pairing, #79 zaproszenia, #80 UI. #78 symulator i #83 gate. #81 prywatna DB/HTTPS/TLS, #87 oddzielna dostawa powiadomień. Zmiany addytywne: kolumny nullable/default + backfill istniejących rekordów jako legacy, zachować klucz i historię; żaden legacy rekord nie uzyskuje automatycznie nowego credential ani dowodu parowania. Stopniowo przełączyć urządzenia, potem wyłączyć legacy w produkcji, zachowując izolowane QA. Backup/restore na osobnej bazie, test świeżej i istniejącej bazy, rollback aplikacji przy addytywnej migracji bez kasowania historii. Fizyczne urządzenia NOT RUN.
