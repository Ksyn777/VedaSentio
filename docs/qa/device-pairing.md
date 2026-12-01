# #75 — lokalne parowanie urządzenia (prototyp akademicki)

Zależność: PR #91. Backend HTTP słucha wyłącznie na `127.0.0.1`; adapter claim jest
lokalny, przeznaczony dla symulatora lub przyszłej konfiguracji urządzenia przez USB.
Nie przekazuj sekretu ani credential przez niezabezpieczoną sieć. Nie zapisuj odpowiedzi
w logach, historii terminala ani plikach repozytorium.

1. Owner tworzy dom i urządzenie istniejącym `POST /api/homes` oraz
   `POST /api/homes/{home}/devices` (`name`, `device_type`, `room`, JWT i
   `Idempotency-Key` zgodnie z kontraktem rejestru). Urządzenie jest `pending`.
2. `POST /api/homes/{home}/devices/{device}/pairing` z JWT ownera i pustym body
   zwraca `201 {"pairing_secret":"<64 hex>","expires_in_seconds":600}`.
   Jeden aktywny kod na urządzenie. `401` oznacza brak JWT, `403` obcy dom/rolę,
   `409` nieodpowiedni stan lub istniejącą sesję. Odpowiedź ma `Cache-Control: no-store`.
3. Lokalny adapter wywołuje `POST /api/local/pairing/{home}/{device}/claim` z body
   `{"pairing_secret":"<64 hex>"}`. `200` zawiera `client_id`, `username`, `password`
   MQTT. Błędny/wygasły/zużyty kod lub obcy dom daje `409`, błędny format `400`.
   Kod ma 256 bitów entropii, 10 minut i maksymalnie pięć błędnych prób.
   W DB jest tylko hash kodu. Po częściowej awarii brokera ten sam kod można
   ponowić do końca ważności; po potwierdzonym claim nie można go użyć ponownie.
4. Symulator używa tych danych do połączenia z Mosquitto przez TLS z weryfikacją CA
   i hostname, publikuje `heartbeat` na własnym topicu, a potem event profilu.
   Dopiero heartbeat ustawia `active`; samo wydanie credential pozostawia `paired`.
   Istniejące `retire` blokuje ingest i odwołuje credential przez #74.

Odbiór PowerShell 7 w dedykowanym worktree, przy czystym working tree:

```powershell
git fetch origin
git pull --ff-only
cmake --build backend/build --config Debug --parallel 2 -- /nodeReuse:false
if ($LASTEXITCODE -ne 0) { throw 'Build failed' }
ctest --test-dir backend/build -C Debug --output-on-failure
if ($LASTEXITCODE -ne 0) { throw 'CTest failed' }
./scripts/test_mqtt_device_security.ps1 -ConfirmIsolatedEnvironment
git diff --check
```

QA wykorzystuje własny broker Mosquitto, DB tmpfs, losowe porty loopback i dokładną
kontrolę ID/etykiet własnych kontenerów przy sprzątaniu. Nie używa `docker compose down -v`
ani globalnego prune. Fizyczne ESP32, BLE, QR i Wi-Fi provisioning: NOT RUN.
