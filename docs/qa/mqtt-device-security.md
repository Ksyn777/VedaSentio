# #74 — indywidualna tożsamość MQTT i odbiór TLS

Baza: PR #90, b12a2a016f264ef79fff5b82bb036b7a2263a269. Zależność #72/#73.
Software, bez ESP32, BLE/QR, Fluttera i wdrożenia. Nie zamyka Issue.

## Broker i transport

Sprawdzany Mosquitto 2.1.2, obraz testu przypięty do digestu
sha256:38c0da4f2ef84284d47b3b3eeea1cb3bdeabe81ee10caf0cd5c5ff61ee3ea408.
Dynamic Security ma oficjalne API zmiany kont/ACL bez restartu i disableClient odłączający sesje.
Statyczny password_file/ACL wymagałby koordynacji plików/reload i osobnego rozłączania sesji.
Nie zakładamy kompatybilności nieprzetestowanych wersji pluginu.

- Admin: chroniony $CONTROL/dynamic-security/v1 i odpowiedzi; odrębny sekret.
- Backend: subscribe literalnego filtru vedasentio/+/+/event, receive tego filtru;
  future publish vedasentio/+/+/receipt. Nie publikuje eventów ani komend administracyjnych.
- Urządzenie: losowy username i identyczny przypisany client ID, sekret 256 bitów z libsodium.
  Publish tylko własnego vedasentio/{home}/{device}/event; subscribe/receive tylko własnego
  literalnego receipt. Bez wildcardów, obcych tematów, admina i publikowania receipt.
- Niedopasowane ACL send/receive/subscribe muszą odmawiać. Usługa sprawdza to przed grant.
  Domyślne ustawienia świeżego mosquitto_ctrl dynsec init nie wystarczają.
- Paho: trust store CA, weryfikacja certyfikatu serwera i hostname włączone. Biblioteka TLS
  weryfikuje ważność certyfikatu; test wymaga błędu validity dla wygasłego certyfikatu.
  Brak insecure fallback.

infrastructure/mosquitto/tls.conf.example jest tylko szablonem do przyszłego #81.
Nie uruchamia publicznego listenera. Admin i pliki wymagają ochrony systemowej/prywatnego
dostępu w #81; sam chroniony topic nie zastępuje firewall/VPN.
Źródła: [Dynamic Security](https://mosquitto.org/documentation/dynamic-security/),
[konfiguracja TLS](https://mosquitto.org/man/mosquitto-conf-5.html),
[kod pluginu 2.1.2](https://github.com/eclipse-mosquitto/mosquitto/tree/v2.1.2/plugins/dynamic-security).

## Poświadczenia, awarie i retire

DeviceSecurityService to wewnętrzna zdolność dla zweryfikowanego claim #75. Nie dodaje
publicznego endpointu wydającego hasła ani obejścia parowania. Sam JWT właściciela nie
uprawnia do otrzymania credential; #75 musi najpierw zweryfikować dowód posiadania.

Migracja 010 dodaje tabelę bez zmiany ID/historii. Sekret do retry szyfruje istniejący
CryptoService (XChaCha20-Poly1305), wiążąc kontekst z home/device. Nie trafia do zwykłych GET,
konsoli ani logów. Kopia umożliwia identyczne ponowienie częściowej operacji. #75 dostarczy
credential do uwierzytelnionego urządzenia. Administrator chroni klucz szyfrujący i backup DB.

1. Commit zamiaru credentials=pending i zaszyfrowanego sekretu. Urządzenie pozostaje pending,
   is_active=false. Nie dostaje last_seen ani wyniku testu.
2. Broker: konto bez hasła/praw, disable, dokładne role/ACL, hasło i binding client ID,
   enable i potwierdzenie odczytem. Retry zastępuje role/ACL, nie dopisuje uprawnień.
3. Po odpowiedziach brokera commit credentials=ready i lifecycle=paired. Dopiero pierwszy
   dozwolony heartbeat daje active. Błąd/utrata ACK po brokerze pozostawia pending.
4. Retire #73 najpierw wyłącza ingest w DB, zachowuje alarmy i ustawia revocation_pending
   także dla częściowo przygotowanego pending. Istniejąca pętla backendu ponawia disable.
   Potwierdzony disable/getClient kończy pending i usuwa kopię sekretu.
5. Retired nie jest przywracane przez reconnect/provision. Nieznane, pending, bez ready,
   revocation_pending i niezgodne profile nie zmieniają last_seen, zdarzeń ani alarmów.
   Secure odrzuca legacy.

Ta sama blokada devices FOR UPDATE serializuje grant, ingest i retire. Last_seen, aktywacja,
zapis eventu i alarm mają jeden commit. Gdy retire wygra blokadę, spóźnione clear nie zapisuje
się i nie kończy alarmu. Gdy ingest wygra, jego prawidłowy commit następuje przed retire.
Push jest po commit; jego błąd nie cofa alarmu.

Callback Paho tylko parsuje i dodaje do ograniczonej kolejki 256 eventów. Istniejąca pętla
przetwarza porcje po 32, bez nowego wątku. Callback nie czeka na blokadę DB trzymaną przez
operację czekającą na odpowiedź brokera. Przepełnienie/błąd zapisu są jawnie logowane bez
payloadu; nie oznaczają sukcesu. Kolejka jest nietrwała, QoS 1 nie potwierdza commit DB.
Receipt, replay/dedup, trwała kolejka/outbox i pełna kolejność między bootami: #76/#78/#87.
Nie obiecujemy dostarczenia po restarcie procesu bez przyszłego protokołu ACK.

Utrata pliku Dynamic Security po awarii dysku może odebrać dostęp mimo ready w DB.
Bez praw po restarcie urządzenie nie publikuje; brak automatycznego szerokiego ACL.
Backup/restore, HA, retencja, rotacja admina/CA i produkcyjny serwer pozostają #81.
Nie deklarujemy certyfikacji ani gotowości produkcyjnej infrastruktury.

## Odbiór kolejki po wznowieniu

- Pojemność: 256 oczekujących, maksymalny payload 4096 B; jeden konsument trzyma osobny mutex.
  Callbacki nie trzymają mutexu kolejki podczas DB/push/RPC. Dwa wątki producentów i dwa
  wywołania drain w teście nie gubią ani nie duplikują 100 zdarzeń, FIFO per urządzenie zachowane.
- Drain: do 32 na iterację istniejącej pętli, przerwa 100 ms, bez nowego wątku. Normalne
  rzeczywiste przyjęcie SOS ma test budżetu 5 s QA, nie gwarancję SLA.
- Reconciler wykonuje jedną operację na cykl kontroli (10 s), priorytet revoke; nie 32 długie
  operacje naraz. Nieudana operacja jest przesuwana na koniec swojej grupy retry. RPC może
  opóźnić ingest; limity/rate limiting i rozdzielenie pracy produkcyjnej wymagają #76/#81.
- Pełna kolejka ustawia trwały w pamięci błąd ciągłości. Nowe komunikaty są blokowane,
  process_pending rzuca MqttIngestOverflow przed kolejnym wpisem. Pętla emituje FATAL
  (w tym ostrzeżenie o możliwych utraconych alarmach krytycznych) i kończy cały proces
  z kodem błędu. Nie udaje sukcesu i nie przetwarza kolejnych clear po luce. To świadomy
  fail-stop: credential zdolny zalać kolejkę może spowodować DoS; ochrona tempa jest nadal
  konieczna przed produkcją. Operator musi zbadać błąd przed restartem.
- Jawne MqttClient.stop wyłącza callbacki/reconnect i raportuje liczbę niezapisanych wpisów
  przed ich odrzuceniem. Jest idempotentne. Nagły kill/zanik zasilania może utracić pamięć
  bez ostatniego logu. Brak trwałego drain/odzyskiwania i obsługi sygnałów całego backendu
  nie jest oznaczony jako PASS; pełne graceful shutdown pozostaje ograniczeniem #76/#81.
- Starszy lub równoczesny clear względem ostatniego zdarzenia aktywnego alarmu jest
  odrzucany w transakcji przed last_seen i zapisem. Zachowuje zagrożenie zamiast zgadywać.
  Przy sekundowej rozdzielczości prawidłowy clear w tej samej sekundzie może zostać
  zachowawczo odrzucony. To świadome ograniczenie do czasu numerów sequence/boot_id #76.
  Nowszy clear działa; nie obiecujemy porządkowania dowolnych sfałszowanych zegarów.
- Historyczne nazwy gas_sensor/co_sensor/smoke_sensor są jawnymi aliasami profili
  gas_detector/co_detector/smoke_detector; nie dodają nowych eventów ani uprawnień.

## Konfiguracja

Secure wymaga dotychczasowych DB/JWT/Crypto oraz:
- VEDASENTIO_MQTT_HOST: hostname certyfikatu (domyślnie 127.0.0.1);
- VEDASENTIO_MQTT_PORT: domyślnie 8883;
- VEDASENTIO_MQTT_CA_FILE: lokalne CA;
- VEDASENTIO_MQTT_USER / VEDASENTIO_MQTT_PASSWORD: backend;
- VEDASENTIO_MQTT_ADMIN_USER / VEDASENTIO_MQTT_ADMIN_PASSWORD: inne konto.

Żadnych wartości sekretów w repo. Plaintext wyłącznie po jawnym
VEDASENTIO_QA_MQTT_PLAINTEXT=true i na loopback w izolowanym launcherze. Bez CA zwykły start
ma odmówić pracy. Nie migrujemy istniejącego środowiska automatycznie; poza disposable QA
wymagane są administrator, backup/sprawdzony restore i zaplanowane okno migracji.

## Odbiór — PowerShell 7

W dedykowanym worktree gałęzi feat/74-mqtt-device-security:

    Set-Location 'C:/Users/kamil/.codex/worktrees/mqtt-device-security/VedaSentio-Git'
    git status --short
    # Tylko przy czystym working tree, bez reset/clean:
    git fetch origin
    git pull --ff-only
    cmake --build backend/build --config Debug --parallel 2 -- /nodeReuse:false
    if ($LASTEXITCODE -ne 0) { throw 'Build failed' }
    ctest --test-dir backend/build -C Debug --output-on-failure
    if ($LASTEXITCODE -ne 0) { throw 'CTest failed' }
    ./scripts/test_mqtt_device_security.ps1 -ConfirmIsolatedEnvironment
    ./scripts/test_isolated_qa_integration.ps1 -ConfirmIsolatedEnvironment -BackendPath ./backend/build/Debug/vedasentio_backend.exe
    git diff --check

Wymagania: lokalny Docker Desktop Linux, Python 3, OpenSSL z Git dla Windows, CMake/vcpkg jak #73.
Skrypt sam tworzy CA, poprawny/wygasły certyfikat, konta, własną sieć, bazę tmpfs i oznaczony
wolumen konfiguracji brokera potrzebny do restartów. Losowe porty tylko na 127.0.0.1.
Credential testowe chwilowo w prywatnym TEMP poza repo, usuwane po odczycie.
Adapter testowy nie jest zamiennikiem provisioningu #75.

Cleanup sprawdza dokładne ID/nazwy/etykiety kontenerów, sieci i wolumenu. Inwentarz wcześniejszych
kontenerów (config/mounty/czas startu) musi być identyczny. Nie uruchamiać równolegle operacji
Docker innych projektów przy porównaniu. Bez globalnego down/prune i resetu istniejących wolumenów.
Po brutalnym przerwaniu sprawdzić pełne ID/etykiety przed ręcznym sprzątaniem, nie tylko prefiks.

Testy: TLS/Paho, zły/brak CA, hostname/expiry, anonymous/password/client ID, publish/subscribe ACL,
deny-by-default, 13 eventów/profili, unknown/pending/legacy, partial failure/retry/concurrency,
revoke sesji/reconnect, outage, retire/clear race, historia/alarmy, brak sekretów/payloadów w logach.
Dokładny wynik końcowego wykonania jest w opisie PR.

CI MQTT device security uruchamia ten sam test na Ubuntu z rzeczywistym main/API/MQTT/DB/auth.
Tylko Windows-native FCM ma adapter rzucający przy każdej próbie uruchomienia; nie jest to port
produkcyjnego FCM ani test push. Windows lokalnie używa pełnego backendu, bez ustawionego FCM.
PHYSICAL ESP32, BLE, FCM i produkcja: NOT RUN. Odbiór użytkownika według #1 nadal wymagany.
