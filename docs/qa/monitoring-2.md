# Monitoring 2.0 — Refs #108
Źródło: przekazane przez właściciela makiety SVG Monitoring 2.0 (1440×900 i 390×844). Dane na makietach są fikcyjne; aplikacja używa istniejącego AuthService.
- Desktop >=1000 dp: sidebar, nagłówek, niezależne sekcje, kompaktowe wiersze urządzeń i zdarzeń.
- Mobile: stała dolna nawigacja, jeden widok naraz. Start: stan monitoringu, liczniki, krótka analiza rzeczywistych danych i 3 ostatnie zdarzenia. Alarm krytyczny priorytetowo. Historia: oddzielne zdarzenia i zakończone alarmy; istniejący limit API, bez nowej paginacji.
- Urządzenia: filtry, wycofane ukryte domyślnie, rozwijane szczegóły; uprawnienia owner bez zmian. Globalne gospodarstwa i konto dostępne przez powrót do dashboardu.
- Wspólny cykl odświeżania 3 s, zachowanie wybranej sekcji i filtrów, PageStorage na pozycje list. Brak danych, nieaktualność, odmowa dostępu i alarm z powiadomienia zachowane. Analiza ma osobny odczyt jak wcześniej, nie blokuje alarmów. Nie dodano fikcyjnych danych ani stanu bezpieczeństwa zdrowotnego.
- Backend, API, MQTT, firmware, systemowe push bez zmian. Nowe testy widgetów desktop/mobile, RBAC, filtr retired, refresh i deep-link. CI oraz ręczny odbiór jeszcze do wykonania. Makiety mają charakter wzorca, nie deklarujemy identyczności pikselowej przed odbiorem.

## Przegląd — korekta po odbiorze wizualnym
Ostatnia makieta: cztery rzeczywiste KPI, status domu z informacją o odczycie, szybkie działania, ostatnie trzy zdarzenia i skrót analizy. Na szerokim ekranie układ wielokolumnowy; wąski lub powiększony tekst: zawijanie i priorytet alarmu. Dolne menu na wszystkich szerokościach zgodnie z najnowszą makietą (zastępuje wcześniejszy desktopowy sidebar). Brak przykładowych urządzeń, alarmów i czasów w aplikacji; ostatnia aktywność pochodzi z ostatniego zdarzenia, nie z odczytu API. Zachowane stany stale i offline. Dotyczy ekranu monitoringu domu, nie globalnej listy gospodarstw. Testy układu 960/1440 dp i szybkich akcji; ręczne porównanie wizualne wymagane.

Korekta po zrzucie Windows: dla okna >=880 dp i <=820 dp wysokości, przy skali tekstu <=1,2, kompaktowy Przegląd (mniejsze odstępy, status z opisem obok ikony, skrócony nagłówek i menu, kompaktowe przyciski). Bez zmniejszania skalowania dostępności. Test pustego domu 960×700 dp sprawdza widoczność analizy nad nawigacją. Dłuższa historia/aktywne alarmy mogą nadal wymagać przewijania. Ręczny odbiór wymagany.

Dalsza korekta kompaktowego okna po CI: usunięto powtarzające się opisy wskaźników w krótkim oknie (nie usuwając informacji o nieaktualności), uproszczono nagłówek i status, wyrównano szerokości dolnych paneli. Pełne opisy dostępne w osobnych zakładkach; ostrzeżenia i ograniczenia analizy zachowane. Test 960×700 dp pozostaje bez zmian.

## Ujednolicenie pozostałych ekranów
Po odbiorze kompaktowego Przeglądu na Windows: globalna lista domów z krótkim nagłówkiem, panelem alarmów (priorytet), zwartymi wierszami gospodarstw i jawnym przyciskiem monitoringu; zachowane role, edycja i odświeżanie. Dolne menu zgodne z monitoringiem. Logowanie z pojedynczym obramowanym formularzem; konto z grupami danych, dostępem i wylogowaniem, dwa panele przy szerokim oknie. Aktywność/historia: spójne odstępy i promienie kart. Brak zmian AuthService, backendu, danych i firmware. CI i odbiór wizualny wymagane.

Korekta po CI: wylogowanie przeniesione do nagłówka konta. Test nawigacji wymaga teraz faktycznej klikalności bez przewijania i wywołania istniejącego callbacku; dodatkowo testy 320/390/960 dp. Bez zmian mechanizmu wylogowania.

## Odbiór mobilny i ostatnia korekta
Zrzuty emulatora Android z 03.12.2026 pokazują osiem ekranów w pustym środowisku testowym; nie stwierdzono nachodzenia elementów. Przegląd wymagał przewijania ze względu na powtórzenie dolnej nawigacji. Dla szerokości poniżej 600 dp ukryto szybkie działania; zastosowano istniejący kompaktowy wariant kart/statusu przy skali tekstu <=1,2. Przy większym tekście pozostaje pełny układ bez powielonej nawigacji. Alarmy i nieaktualność są nadal priorytetowe, zachowano rzeczywiste dane, ostatnie zdarzenia i skrót analizy. Desktop bez zmiany układu. Dwa testy 390×844 dp: nawigacja bez szybkich działań i priorytet krytycznego alarmu; dotychczasowe testy pozostają. CI i ponowny odbiór Android po korekcie wymagane; wylogowanie ręczne i iOS niepotwierdzone.
