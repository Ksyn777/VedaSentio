# #82 — odbiór Windows/Android i rzeczywistego FCM

## Zakres
Kontynuacja #81. Bez fizycznych ESP32, iOS i publikacji sklepowej. Nie wystawiamy HTTP w LAN; Android używa emulatora lub USB adb reverse. Bezpośrednie Android LAN HTTPS pozostaje NOT RUN, nie wyłączamy walidacji TLS. FCM wymaga Internetu telefonu i laptopa, istniejącego projektu Firebase i rzeczywistej konfiguracji użytkownika. Nie używać kont ani danych innych osób.

## 1. Odbiór bez PUSH
Uruchom w osobnym worktree, zbuduj backend jak w [#81](local-lab-server.md), następnie:
```powershell
python scripts/test_mqtt_device_security.py --confirm-isolated --binary-directory backend/build/Debug --lab
```
Zachowaj terminal. Podaj prywatnie hasło testowe. W drugim terminalu, w mobile, uruchom debug Windows lub Android emulator z VEDASENTIO_QA_DISABLE_PUSH=true i faktycznym portem API według #81. Zaloguj się jako lab@example.invalid. Dla fizycznego Androida użyj adb reverse tylko dla wybranego urządzenia/portu. W runnerze wpisz SOS, potem na aplikacji otwórz alarm o podanym ID i potwierdź go. Runner potwierdza ACK, wysyła clear, potwierdza rozwiązanie tego samego alarmu i wycofuje testowy czujnik. Sprawdź historię i wyloguj się. Zapisz zrzuty bez danych dostępowych. Powtórz osobno Windows i Android.

## 2. Prawdziwy PUSH (wyłącznie testowy telefon i projekt Firebase)
Użyj dedykowanego testowego telefonu, bez zwykłej sesji aplikacji. Sprawdź w Firebase Console, czy konfiguracja Android (google-services.json) i lokalny service account dotyczą tego samego projektu testowego. Konto serwisowe tylko poza repozytorium, w prywatnym katalogu. Nigdy nie przesyłaj klucza ani tokenów na GitHub. Nie uruchamiaj na produkcyjnych danych. W trybie FCM nie włączaj --lan-ip.

```powershell
python scripts/test_mqtt_device_security.py --confirm-isolated --binary-directory backend/build/Debug --lab --firebase-service-account "$env:APPDATA/VedaSentio/firebase-service-account.json" --confirm-real-fcm
```
Runner dopuszcza tylko Windows i jawnie przekazaną zgodną konfigurację, ignoruje odziedziczony GOOGLE_APPLICATION_CREDENTIALS. Domyślne CI i --lab nie używają Firebase. W drugim terminalu (podstaw SERIAL i PORT z runnera):
```powershell
adb devices
adb -s <SERIAL> reverse tcp:<PORT> tcp:<PORT>
cd mobile
flutter pub get
flutter run -d <SERIAL> --dart-define=VEDASENTIO_LAB_PUSH=true --dart-define=VEDASENTIO_API_BASE_URL=http://127.0.0.1:<PORT>
```
Nie łącz flagi LAB_PUSH z QA_DISABLE_PUSH. Debug ma oddzielny klucz sesji i oznaczenie TEST FCM; nie zastępuje zwykłego JWT. Zaloguj się, zezwól na powiadomienia i przenieś aplikację w tło (nie wymuszaj zatrzymania przez system). Dopiero wtedy wpisz SOS i po sprawdzeniu, że tylko Twój telefon jest zarejestrowany, SEND TEST SOS. Runner wymaga dokładnie jednego aktywnego Android tokena. Alarm pochodzi z MQTT/TLS i prawdziwego backendu, nie z Firebase Console.

Runner sprawdza akceptację FCM 1/1 w logu backendu, ale nie jest to potwierdzenie dostarczenia. Na telefonie zaobserwuj powiadomienie, kliknij, sprawdź zgodny dom i ID, ACK w ciągu 90 s, następnie historię resolved. Wyloguj się normalnie; runner potwierdzi zero aktywnych tokenów. Nie wymuszaj logout po błędzie. Po zakończeniu usuń wyłącznie swoją regułę adb reverse. Powtórz w nowej sesji dla aplikacji zamkniętej (bez force-stop). Sprawdź brak uprawnień obcego konta i błędy offline korzystając z dotychczasowych regresji. Nie deklaruj fizycznej pracy ani gwarantowanego dostarczania PUSH.

## Dowody
CI --lab-smoke sprawdza rzeczywiste API/TLS/DB, SOS/ACK/clear/revoke, bez FCM i telefonu. Testy Flutter sprawdzają rozdzielenie sesji oraz zakaz uruchomienia trybów QA/FCM lab w release; non-debug wymaga HTTPS bez loopback. Zwykła obsługa FCM pozostaje bez zmian. Ręczny odbiór: data, HEAD, platforma, urządzenie testowe, ID QA i alarmu, rzeczywiste czasy, wynik rejestracji, odebrania/otwarcia, ACK, clear, logout. Nie umieszczaj kluczy, tokenów ani hasła. Wszystkie rzeczywiste testy telefonu, FCM, Windows UI i build APK NOT RUN do lokalnego wykonania. Nie jest to system ratunkowy ani gwarantowane wezwanie pomocy.
