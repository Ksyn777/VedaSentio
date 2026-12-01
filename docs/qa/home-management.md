# #79 — zarządzanie gospodarstwami

Prototyp akademicki. Istniejący ekran Dom pozwala utworzyć gospodarstwo dla zalogowanego konta, edytować nazwę własnego domu i odświeżyć listę. Bez zaproszeń, zmian członkostwa i redesignu. Backend #73 nadal jest źródłem uprawnień; używamy POST /api/homes z UUID Idempotency-Key oraz PATCH /api/homes/{id} z cytowanym If-Match. Brak ręcznego SQL, brak migracji. Dialog nie potwierdza sukcesu bez odpowiedzi API; po niepewnym utworzeniu ponawia identyczne dane i UUID w ramach dialogu. Zamknięcie dialogu z niepewnym wynikiem wymaga odświeżenia listy. UUID nie jest utrwalany po zamknięciu/awarii aplikacji; sprawdzić listę przed kolejnym utworzeniem. Konflikt rewizji wymaga odświeżenia. Po zapisie odświeżana jest autoryzowana sesja, również dla pozostałych ekranów i obsługi powiadomień. Brak rewizji ze starszego API blokuje edycję.

## Odbiór
```powershell
cd mobile
flutter pub get
flutter analyze
flutter test test/home_management_test.dart
flutter test
```

W dedykowanym QA: zaloguj się na konto testowe, utwórz dom, sprawdź właściciela, zmień nazwę, otwórz monitoring, odśwież listę. Zweryfikuj brak edycji dla roli viewer/caregiver i brak duplikatu po ponowieniu. Dotychczasowy rzeczywisty test API #73 sprawdza uprawnienia, współbieżny create i konflikt rewizji. Odbiór rzeczywistej aplikacji i screenshot: PENDING do #83. Bez fizycznych czujników, bez zmian innych projektów.
