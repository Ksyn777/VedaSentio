# Monitoring 2.0 — Refs #108
Źródło: przekazane przez właściciela makiety SVG Monitoring 2.0 (1440×900 i 390×844). Dane na makietach są fikcyjne; aplikacja używa istniejącego AuthService.
- Desktop >=1000 dp: sidebar, nagłówek, niezależne sekcje, kompaktowe wiersze urządzeń i zdarzeń.
- Mobile: stała dolna nawigacja, jeden widok naraz. Start: stan monitoringu, liczniki, krótka analiza rzeczywistych danych i 3 ostatnie zdarzenia. Alarm krytyczny priorytetowo. Historia: oddzielne zdarzenia i zakończone alarmy; istniejący limit API, bez nowej paginacji.
- Urządzenia: filtry, wycofane ukryte domyślnie, rozwijane szczegóły; uprawnienia owner bez zmian. Globalne gospodarstwa i konto dostępne przez powrót do dashboardu.
- Wspólny cykl odświeżania 3 s, zachowanie wybranej sekcji i filtrów, PageStorage na pozycje list. Brak danych, nieaktualność, odmowa dostępu i alarm z powiadomienia zachowane. Analiza ma osobny odczyt jak wcześniej, nie blokuje alarmów. Nie dodano fikcyjnych danych ani stanu bezpieczeństwa zdrowotnego.
- Backend, API, MQTT, firmware, systemowe push bez zmian. Nowe testy widgetów desktop/mobile, RBAC, filtr retired, refresh i deep-link. CI oraz ręczny odbiór jeszcze do wykonania. Makiety mają charakter wzorca, nie deklarujemy identyczności pikselowej przed odbiorem.
