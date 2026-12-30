# Friendsheet

**Prywatny dziennik znajomości jednej osoby, na Androida.** Spotkanie zapisujesz w minutę, a po latach szybko wracasz do tego,
kto był, co się działo i jak to wyglądało.

<p>
  <img src="docs/screenshots/01-lista.png" width="260" alt="Ekran startowy: liczba spotkań, pole szukania i lista ostatnich spotkań">
  <img src="docs/screenshots/02-nowe-spotkanie.png" width="260" alt="Nowe spotkanie: dzień, trzy wybrane osoby, aktywność i nazwa">
  <img src="docs/screenshots/03-szukanie.png" width="260" alt="Szukanie: wybrana osoba i słowo z nazwy znajdują spotkania z kilku lat">
</p>

Start z listą spotkań · nowe spotkanie · szukanie po osobie i słowie z nazwy. *Zrzuty z emulatora; osoby i spotkania są wymyślone.*

> **Stan:** budowa przed przejściem z pierwszej wersji; aplikacji nie ma jeszcze w sklepie. Działa: import z pierwszej wersji
> z kontrolą liczb, zaszyfrowana kopia zapasowa ze stanami z 30 dni i odtworzenie z niej, ekran „Stan danych”, dodawanie spotkania
> oraz lista spotkań z szukaniem, poprawianiem i usuwaniem z „Cofnij”, w jasnym i ciemnym motywie. Co dalej:
> [backlog w vaulcie](https://github.com/aleksanderginalski/friendsheet-vault/blob/main/backlog/BACKLOG.md).

## Dlaczego nowa wersja

[Pierwsza wersja](https://github.com/aleksanderginalski/Friendsheet-App) powstała jako produkt dla wielu osób: konta, chmura Firebase,
abonament. Druga wersja ma inną wizję: dziennik jednej osoby, budowany wyłącznie dla niej.

- **Telefon jest jedynym źródłem prawdy.** Baza leży w telefonie. Nie ma serwera, kont ani analityki.
- **Dane przeżywają aplikację.** Spotkania, notatki, ludzie i zdjęcia trafiają do zaszyfrowanej kopii w otwartym formacie, czytelnej
  bez aplikacji.
- **Z pierwszej wersji przechodzą reguły** (pary, ksywki, drzewo aktywności), a nie ekrany. Stara aplikacja zostaje nietknięta.

## Zasady

- **Bez dostępu do internetu.** Aplikacja nie prosi o to uprawnienie. Kopię wysyła na Dysk Google aplikacja Dysku, nie Friendsheet.
  Pilnuje tego test.
- **Dane osobowe nigdy w repozytorium.** Repozytorium jest publiczne, więc testy, przykłady i zrzuty pokazują wyłącznie wymyślone
  osoby. Każdy commit sprawdza blokada
  ([reguła](https://github.com/aleksanderginalski/friendsheet-agents/blob/main/.claude/rules/personal-data.md)).
  Jedyne obrazy poza ikonami to zrzuty w `docs/screenshots/` (patrz *Zrzuty w README*).
- **Na telefon z danymi tylko wersje z Google Play** (patrz *Podpis wydania*).

## Jak powstaje

Trzy repozytoria obok siebie:

| Repo | Co w nim jest |
|---|---|
| `friendsheet-code` | ta aplikacja: Flutter, tylko Android |
| [`friendsheet-vault`](https://github.com/aleksanderginalski/friendsheet-vault) | dokumentacja i źródło prawdy: po co, zakres, zadania, decyzje |
| [`friendsheet-agents`](https://github.com/aleksanderginalski/friendsheet-agents) | agenci Claude Code (`pm`, `ui`, `planning`, `dev`, `qa`, `docs`), reguły i blokada danych osobowych |

Jedno zadanie to jedna sesja. Autor zatwierdza plan przed budową i sprawdza gotowy ekran. Resztę łańcuch agentów robi sam.

## Wersja Fluttera — przypięta

Flutter na maszynie autora jest **wspólny z innymi jego aplikacjami**, więc globalnego SDK nie aktualizuje się bez jego decyzji.

- **Jeden sposób:** `pubspec.yaml` → `environment.flutter: 3.41.1`. Każde `flutter pub get`, a więc także `run`, `test` i `build`,
  na innej wersji **odmawia** z komunikatem o wersji SDK.
- Zadeklarowana wartość jest też w `../friendsheet-agents/.claude/rules/project-config.example.md` (`flutter_version_pinned`).
  **Zmiana wersji = obie linie w jednej paczce.**
- Czego to nie daje: dwóch wersji obok siebie. Gdy inna aplikacja będzie potrzebowała nowszego Fluttera, zapada decyzja: podbić wersję
  albo dołożyć menedżer wersji (FVM).

## Uruchomienie

```sh
flutter pub get
flutter analyze
flutter test
flutter run            # debug — tylko emulator
```

Reguły widgetu urodzin są w Kotlinie i mają własne testy: `cd android`, potem `./gradlew :app:testDebugUnitTest`.

## Baza danych

SQLite przez `drift`. Model, mapa pól pierwszej wersji i decyzje są w vaulcie:
[`04_ARCHITECTURE/data-model.md`](https://github.com/aleksanderginalski/friendsheet-vault/blob/main/04_ARCHITECTURE/data-model.md).
Schemat w kodzie: `lib/data/database.dart`.

- **`sqlite3` dołącza własny SQLite** (build hooks), więc wersja SQLite nie zależy od Androida w telefonie. Przy pierwszym budowaniu
  hook pobiera gotową bibliotekę z wydań `sqlite3.dart` na GitHubie i sprawdza jej SHA-256 zapisane w paczce. Uprawnienie `INTERNET`
  dla aplikacji nie jest do tego potrzebne: pobiera komputer, nie telefon.
- **`drift` i `drift_dev` są przypięte parą** (`pubspec.yaml`, komentarz): przypięty Flutter trzyma `analyzer` na 10.x. Zmiana jednej bez
  drugiej psuje generowanie kodu i weryfikator migracji.
- **Czas:** chwile to tekst ISO-8601 w UTC z mikrosekundami (`build.yaml`), a dzień spotkania to data `RRRR-MM-DD`. Zapisuj zawsze
  `DateTime` w UTC: lokalny `drift` zapisze z przesunięciem strefy i odczyta jako lokalny.
- **Po każdej zmianie tabel:**

  ```sh
  dart run build_runner build      # database.g.dart — commitujesz razem ze zmianą
  ```

- **Zmiana schematu = migracja, nigdy „usuń i stwórz od nowa”:**
  1. podbij `currentSchemaVersion` w `FriendsheetDatabase`;
  2. `dart run build_runner build`, potem `dart run drift_dev make-migrations`: zapisuje schemat nowej wersji
     w `drift_schemas/friendsheet/`, kroki w `lib/data/database.steps.dart` i pomocnicze klasy testów w `test/drift/friendsheet/`;
  3. dopisz krok w `_steps` (wykonuje się w jednej transakcji z `PRAGMA user_version`) i przypadek w `migration_test.dart`;
  4. nową tabelę dopisz do `tablesAddedIn`: zapis ostatniego importu (`import.json`) trzyma odcisk ze swojej wersji schematu, a porównanie
     pomija puste tabele dodane później. Bez tego po aktualizacji następne wczytanie kopii odmówi.

  Dziś jest wersja 2 (awatary). Baza nowsza niż aplikacja kończy się błędem przy otwarciu i zostaje bez zmian. **Schemat v1
  (`drift_schemas/friendsheet/drift_schema_v1.json`) jest punktem odniesienia** dla testów każdej następnej wersji.
- **Migawka przed zmianą bazy** (`lib/data/pre_update_snapshot.dart`, wzór Grobinga): zanim nowa wersja aplikacji zmigruje bazę, start
  zapisuje jej kopię w starej wersji jako `pre-update/friendsheet-vN.db` obok bazy (`VACUUM INTO` do pliku `.partial`, potem zmiana
  nazwy). Zostają 3 najnowsze. W logach jedna linia bez danych: `FRIENDSHEET_SNAPSHOT vN -> vM <bajty> B`. Migawka nie wchodzi do kopii,
  odcisku ani znacznika zmian, a odtworzenie jej nie rusza. Poprawiona wersja aplikacji może z niej odzyskać dane po nieudanej migracji.
- **Kształt kopii pierwszej wersji:** `dart run tool/copy_shape.dart <plik kopii>` wypisuje ścieżki pól, typy i liczby, nigdy wartości.
  Kopia leży poza repozytorium i tam zostaje.
- **Gdzie leży baza:** `friendsheet.db` w prywatnym folderze aplikacji (`lib/data/data_location.dart`). Aplikacja otwiera ją przy każdym
  starcie. Starszą wersję schematu przenosi na bieżącą, a nowsza zatrzymuje start i zostaje bez zmian.
- **Odcisk danych** (`lib/data/data_state.dart`, definicja z Grobinga bez zmian): SHA-256 z treści wszystkich tabel, razem z `id`,
  i plików zdjęć. Ten sam odcisk znaczy te same dane. Zmiana definicji unieważnia każdy odcisk zapisany wcześniej.
- **Ekran „Stan danych”** (⋮ na ekranie startowym, `lib/app/data_state_screen.dart`) pokazuje osiem liczb, wersję bazy, pierwsze
  16 znaków odcisku, liczby wszystkich tabel i stan kopii zapasowej (niżej). Uwaga wraca, gdy kopii nie było, gdy ma ponad 7 dni
  i gdy ostatnia próba się nie udała.

## Kopia zapasowa

Jeden zaszyfrowany plik w Dysku Google autora, nadpisywany przy każdej kopii, a w nim także **stany bazy z 30 ostatnich dni, w których
była kopia** (`lib/backup/`, moduł z Grobinga plus historia). Decyzja i format w vaulcie:
[`ADR-004`](https://github.com/aleksanderginalski/friendsheet-vault/blob/main/04_ARCHITECTURE/decisions/ADR-004-backup-format-and-history.md),
[`backup-format.md`](https://github.com/aleksanderginalski/friendsheet-vault/blob/main/04_ARCHITECTURE/backup-format.md).

- **Trzy rzeczy otwierają kopię:** plik kopii (`friendsheet-kopia.age`), plik klucza (`friendsheet-klucz.age`) i hasło. W telefonie jest
  tylko klucz publiczny, więc kopia w tle nie potrzebuje hasła. Utrata hasła albo pliku klucza = utrata kopii.
- **Konfiguracja raz:** ⋮ → „Stan danych” → „Skonfiguruj kopię” → hasło dwa razy → dwa systemowe okna „Zapisz jako” (plik klucza, plik
  kopii) → pierwsza kopia. Okna to Storage Access Framework (`BackupDocuments.kt`): bez wtyczki, bez kluczy API, bez `INTERNET`.
- **Potem sama:** każdy zapis do bazy, udany import i start aplikacji zamawiają kopię w tle (`BackgroundBackup.kt`, Jetpack WorkManager).
  Rusza po 10 minutach ciszy, najpóźniej godzinę po pierwszej zmianie, a dokładny termin wyznacza Android. Przycisk „Zrób kopię teraz”
  robi ją od razu. Kopia, konfiguracja i wczytanie kopii pierwszej wersji mają wspólną blokadę danych, więc nigdy nie idą naraz.
- **Stany dni** leżą w telefonie w `history/` obok bazy, poza odciskiem. Każda kopia zapisuje dzisiejszy stan (zastępuje wcześniejszy
  z tego samego dnia) i zabiera wszystkie. Zostaje 30 najnowszych dni.
- **Kopia systemowa Androida jest wyłączona** (`allowBackup="false"` i `res/xml/data_extraction_rules.xml`): dane aplikacji nie trafiają
  na konto Google ani na nowy telefon bez szyfrowania. WorkManager dokłada do manifestu `WAKE_LOCK`, `ACCESS_NETWORK_STATE`,
  `RECEIVE_BOOT_COMPLETED` i `FOREGROUND_SERVICE`; żadne z nich nie daje dostępu do sieci.
- **Odtworzenie** (⋮ na ekranie startowym → „Odtwórz z kopii”, `lib/app/restore_screen.dart`, `lib/backup/restore_service.dart`) ma dwa
  kroki:
  1. **„Otwórz kopię”**: plik kopii i plik klucza z systemowego okna „Otwórz” i hasło. Kopia jest odszyfrowana i rozpakowana do
     `restore-staging/` w prywatnym folderze aplikacji i sprawdzona: sumy i rozmiary z manifestem, `integrity_check`, wersja, liczby,
     odcisk, a każdy stan dnia `quick_check` i liczby. Dane w telefonie nie są ruszane. Nowsza kopia (schemat albo format) jest odrzucana
     z prośbą o aktualizację.
  2. **„Odtwórz stan z …”**: wybrany stan (najnowszy albo dzień ze stanów, sprawdzony odciskiem z manifestu) przechodzi zwykłe migracje
     w katalogu tymczasowym. Potem zastępuje `friendsheet.db`, `media/` i `history/` (`lib/backup/restore_swap.dart`).

  - **Podmiana ze znacznikiem:** `restore.json` to punkt zatwierdzenia. Start aplikacji (`main.dart`) najpierw dokańcza podmianę
    z czekającym znacznikiem, a bez znacznika usuwa resztki. Przerwanie w dowolnym miejscu zostawia stare dane albo nowe, nigdy żadne.
    Kopia w tle przy znaczniku nic nie robi.
  - **Stany dni po odtworzeniu:** stany z telefonu i z kopii razem (w tym samym dniu wygrywa kopia), 30 najnowszych. Następna kopia
    nie zetrze więc historii z Dysku.
  - **Kopia po odtworzeniu:** telefon z konfiguracją zostaje przy swojej. Świeży telefon pisze dalej tym samym kluczem do pliku,
    z którego odtworzono, jeśli dostawca pozwala na zapis. Jeśli nie, kopia zostaje nieskonfigurowana.
  - **Miejsce:** budżet odczytu i rozpakowania liczy się z wolnego miejsca minus 200 MB, nie z rozmiaru od dostawcy, bo ten bywa
    nieaktualny.
  - Blokada danych jest brana w każdym kroku osobno.
- **Otwarcie na komputerze bez aplikacji** — oficjalne [`age`](https://github.com/FiloSottile/age), zwykły `tar` (w Windows wbudowany)
  i dowolny SQLite. Tylko poza repozytoriami; po obejrzeniu usuń:

  ```sh
  age -d -i friendsheet-klucz.age -o kopia.tar.gz friendsheet-kopia.age   # pyta o hasło do pliku klucza
  mkdir kopia && tar -xzf kopia.tar.gz -C kopia                            # friendsheet.db, history/, manifest.json
  ```

  W PowerShellu wynik `age` zapisuj przez `-o`, nie przez `>`: przekierowanie zmienia plik binarny w tekst.
- **Sprawdzenie na prawdziwej kopii — tylko na tym komputerze, w folderze poza repozytoriami:**

  ```sh
  dart run tool/backup_check.dart write  <plik kopii pierwszej wersji> <folder>   # kopia z TESTOWYM kluczem
  age -d -i <folder>/test-tozsamosc.txt -o <folder>/kopia.tar.gz <folder>/friendsheet-kopia.age
  tar -xzf <folder>/kopia.tar.gz -C <rozpakowany folder>
  dart run tool/backup_check.dart verify <rozpakowany folder>                     # manifest, integrity_check, liczby, odciski
  ```

  Narzędzie wypisuje same liczby, rozmiary i odciski. `measure` liczy rozmiar kopii z 31 stanami. Z trzecim argumentem, **testowym**
  hasłem, `write` zapisuje też `friendsheet-klucz.age`, więc kopię otwiera ekran odtworzenia. Folder usuń po sprawdzeniu: leżą w nim dane
  i klucz, który je otwiera.
- **Wymyślona kopia z 12 dniami** do sprawdzania odtworzenia na emulatorze:
  `dart run tool/write_fake_copy.dart <kopia.json> --full`, potem
  `dart run tool/backup_check.dart fake <kopia.json> <folder> <testowe hasło>`. W najnowszym dniu brakuje 17 spotkań, a dzień wcześniej
  ma je wszystkie.

## Zdjęcia

Zdjęcia przy spotkaniu i przy osobie (ISSUE-017). Decyzja w vaulcie:
[`ADR-005`](https://github.com/aleksanderginalski/friendsheet-vault/blob/main/04_ARCHITECTURE/decisions/ADR-005-photo-access-copy-and-consistency.md),
wzór: Grobing (jego ADR-008).

- **Wybór bez uprawnień:** systemowe okno wyboru zdjęć (Android Photo Picker przez `image_picker`, wersje przypięte), do 20 naraz.
  Manifest nie dostaje żadnego `uses-permission`: ani do pamięci i zdjęć, ani do internetu.
- **Aplikacja trzyma kopię dostępową, nie oryginał:** JPEG jakości 85, dłuższy bok najwyżej 2048 px, obrót zapisany w pikselach,
  **bez EXIF**, więc bez daty, miejsca i modelu telefonu (`PhotoPreparation.kt`). Oryginał zostaje w galerii. Plik ma losową nazwę
  `media/zdjecia/<32 znaki hex>.jpg`.
- **Spójność z kopią zapasową:** przygotowane zdjęcie czeka w `photos-incoming/` obok `media/`, wchodzi do `media/` przed wierszem w bazie,
  a usunięcie kasuje tylko wiersze. Plik bez wiersza zabiera sprzątanie pod blokadą danych — przed każdą kopią i przy starcie, tylko starszy
  niż godzina (`lib/photos/photo_store.dart`).
- **Odcisk danych liczy SHA-256 każdego zdjęcia.** W aplikacji robi to kod natywny (`MessageDigest`), bo w Darcie 186 MB zdjęć liczyło się
  8,6 s na emulatorze, natywnie ok. 0,3–1 s. Kopia w tle liczy w Darcie, raz na kopię dla wszystkich stanów dni. Wartość odcisku jest ta
  sama.
- **Wymyślone zdjęcia na emulatorze:** obrazy rysowane w kodzie, nigdy zdjęcie z telefonu ani z sieci. Folder poza repozytorium:

  ```sh
  dart run tool/fake_photos.dart <folder> 8                       # 8 obrazów 3000 × 2250, co drugi pionowy
  adb shell mkdir -p /sdcard/Pictures/Wymyslone
  adb push <folder>/wymyslone-001.png /sdcard/Pictures/Wymyslone/  # każdy plik pod nową nazwą
  adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d file:///sdcard/Pictures/Wymyslone/wymyslone-001.png
  ```
- **Sprawdzenie na prawdziwej kopii — tylko na tym komputerze, w folderze poza repozytoriami:**
  `dart run tool/photo_check.dart <plik kopii pierwszej wersji> <folder>`. Każde spotkanie i każda osoba dostaje wymyślone zdjęcie, każde
  usunięcie z „Cofnij” daje ten sam odcisk, kopia zapisana i otwarta ma ten sam odcisk i te same pliki, import odmawia i znów przechodzi,
  gdy zdjęć nie ma. Narzędzie wypisuje same liczby i odciski, a na końcu usuwa swój folder.

### Zdjęcia z folderu na komputerze

Zdjęcia, które leżą na komputerze, wchodzą do dziennika jedną paczką (ISSUE-018). Decyzja o formacie w vaulcie:
[`ADR-006`](https://github.com/aleksanderginalski/friendsheet-vault/blob/main/04_ARCHITECTURE/decisions/ADR-006-package-from-the-computer.md).

1. **Na komputerze**, z folderem na wynik poza repozytoriami:

   ```sh
   dart run tool/photo_folder.dart <kopia pierwszej wersji.json> <spis.csv> <folder ze zdjęciami> <folder na wynik>
   ```

   Otwiera się strona, która działa tylko na tym komputerze. Zdjęcia oznaczone w spisie jako pewne wchodzą same, resztę zatwierdzasz:
   Enter — to spotkanie, P — pomiń, Z — cofnij. Decyzje zapisują się od razu, więc można przerwać i wrócić. „Zbuduj paczkę” tworzy plik
   `paczka-zdjec-<dzień>.tar`: zdjęcia zmniejszone do 2048 px, bez EXIF.
2. **Kablem** skopiuj plik do telefonu, na przykład do folderu Pobrane.
3. **W aplikacji:** ⋮ → „Stan danych” → „Wczytaj paczkę zdjęć”. Najpierw podsumowanie, zapis dopiero po „Dodaj”. Ta sama paczka drugi raz
   nic nie dodaje.

Paczka nie jest zaszyfrowana: nie wysyłaj jej przez chmurę, a po wczytaniu usuń z telefonu. **Sprawdzenie na prawdziwych danych**, same
liczby: `dart run tool/photo_package_check.dart <kopia> <spis> <folder ze zdjęciami> <folder poza repo>`.

## Awatary

Postać znajomego powstaje z nazwanych wyborów (fryzura, okulary, strój…), nie z obrazka: `lib/avatar/figure.dart` rysuje ją jako siatkę znaków
19 × 24 w ośmiu kierunkach i ośmiu krokach, a `lib/app/avatar_view.dart` zamienia znaki na kwadraty o całkowitej liczbie pikseli ekranu.

- **W bazie** jest jeden tekst JSON na osobę (`avatars.look`, `lib/avatar/avatar_look.dart`). Nowa fryzura albo kolor to nowa nazwa w kodzie, bez
  zmiany schematu. Nazwy raz użytej nie zmienia się ani nie daje innemu rysunkowi.
- **Na ekranach** każdą osobę rysuje `InitialDisc`: z awatarem postać, bez niego inicjał.
- **Wymyślone awatary do obejrzenia:** `dart run tool/fake_avatars.dart <plik bazy z wymyślonym dziennikiem>`.
- **Sprawdzenie zmiany bazy na prawdziwej kopii** (same liczby): `dart run tool/avatar_check.dart <kopia> <nowy folder poza repo> [odcisk z v1]`.

## Import z pierwszej wersji

Aplikacja przenosi dane z kopii konta Firebase pierwszej wersji (`lib/import/`). Mapa pól jest w
[`data-model.md`](https://github.com/aleksanderginalski/friendsheet-vault/blob/main/04_ARCHITECTURE/data-model.md) → *Map*.

- **Wszystko albo nic.** Import to jedna transakcja: usuwa to, co zapisał poprzedni import, zapisuje kopię, porównuje bazę z plikiem
  pole po polu i dopiero wtedy zatwierdza. Przerwany w dowolnym miejscu albo z jakąkolwiek różnicą zostawia bazę taką, jaka była.
- **Powtarzalny.** Każde `id` nadaje import (według `createdAt`, potem starego identyfikatora), więc ten sam plik daje ten sam odcisk.
  Do przejścia na nową aplikację import można powtarzać od zera.
- **Odmawia, zamiast zgadywać:** przy nieznanym polu, kolekcji albo dokumencie, niepełnym pliku (liczby kontrolne z nagłówka), złamanej
  regule (waga, nazwa do 50 znaków, dwa poziomy aktywności, pary wzajemne) i gdy w bazie jest coś, czego w żadnej kopii nie ma.
  Komunikat podaje rodzaj rekordu, pole i liczbę, nigdy wartość.
- **Dzień spotkania** liczy się według polskiego kalendarza (`lib/import/polish_day.dart`), nigdy według strefy urządzenia.
- **W aplikacji:** ⋮ → „Stan danych” → „Wczytaj kopię” otwiera systemowe okno „Otwórz” (bez wtyczki i bez uprawnień,
  `CopyDocuments.kt`). Aplikacja dostaje jednorazowy odczyt wybranego pliku. Plik trafia na czas importu do jej pamięci podręcznej
  i jest stamtąd usuwany, także na początku następnego importu, gdyby poprzedni przerwało zabicie aplikacji. Limit wynosi 50 MB.
  Po imporcie ekran pokazuje 17 liczb kontrolnych „w pliku” obok „w aplikacji”, nazwę pliku i czas wczytywania. Przy odmowie pokazuje
  listę problemów. Pliku kopii aplikacja nie zmienia.
- **Wymyślona kopia do wczytania na emulatorze:** `dart run tool/write_fake_copy.dart <plik> [--full | --broken | --review]`. Mała
  kopia pochodzi z testów. `--full` ma liczby i rozmiar prawdziwej (1029 spotkań, ok. 1,3 MB), `--broken` zawiera nieznane pole, więc
  import ją odrzuca, a `--review` to dziennik z ośmiu lat do oglądania ekranów (`--today=RRRR-MM-DD` ustawia urodziny wokół tego dnia). Plik zapisuj poza repozytorium i wgraj go do folderu Pobrane emulatora: `adb push <plik> /sdcard/Download/`.
- **Sprawdzenie na prawdziwej kopii — tylko na tym komputerze:**

  ```sh
  dart run tool/import_check.dart <plik kopii>
  ```

  Robi import do bazy w pamięci (plik z danymi nie powstaje) i wypisuje same liczby: liczby kontrolne „w pliku | w bazie”, wynik
  porównania pole po polu, odcisk po trzech importach, zgodność dnia z kalendarzem komputera i SHA-256 pliku kopii przed i po.
  Kończy się kodem 0 tylko wtedy, gdy wszystko się zgadza.

## Podpis wydania

Aktualizacja wchodzi na telefon tylko wtedy, gdy ma **ten sam podpis** co zainstalowana wersja
([Sign your app](https://developer.android.com/studio/publish/app-signing)). Inny podpis oznacza odinstalowanie, a **odinstalowanie
kasuje dane**.

> ⚠️ **Na telefon tylko z Google Play.** Aplikację ze sklepu podpisuje klucz Google (Play App Signing). Klucz niżej podpisuje paczkę
> wysyłaną do sklepu, czyli jest **kluczem przesyłania**: zgubiony da się zresetować w Play Console. Buildy debug, profile i APK
> release z tego klucza idą tylko na emulatory.

1. **Klucz tworzy autor sam.** `keytool` pyta o hasła, więc nie przechodzą one przez żadną sesję ani historię. Katalog to
   `release_keystore_dir` z lokalnego `../friendsheet-agents/.claude/rules/project-config.md`, poza każdym drzewem projektu:

   ```powershell
   mkdir $env:USERPROFILE\.keystores\friendsheet
   keytool -genkey -v -keystore $env:USERPROFILE\.keystores\friendsheet\upload-keystore.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
   ```

   Pytania o imię, firmę i miasto możesz zostawić puste. Certyfikat tego klucza widzi Google i każdy, kto dostanie plik nim podpisany
   (paczkę do sklepu albo APK z tego komputera). Aplikacje ze sklepu niosą certyfikat klucza Google.
2. **`android/key.properties`** (ignorowany przez git; zapisuje go autor, nie agent):

   ```properties
   storePassword=…
   keyPassword=…
   keyAlias=upload
   storeFile=C:/Users/<użytkownik>/.keystores/friendsheet/upload-keystore.jks
   ```

3. Build `release` **bez** `key.properties` kończy się błędem. Nigdy nie przechodzi po cichu na klucz debug.
4. **Kopia klucza i haseł** w zaszyfrowanym miejscu autora, poza tym komputerem.

## Tożsamość aplikacji

- **Identyfikator: `com.friendsheet.journal`. Nie zmienia się nigdy.** Inny identyfikator to dla Androida inna aplikacja, która nie
  widzi danych poprzedniej, a Google Play rezerwuje go na zawsze. Musi się różnić od pierwszej wersji (`com.friendsheet.app`), bo obie
  stoją obok siebie na telefonie. Wartość zapisana jest w `../friendsheet-agents/.claude/rules/project-config.example.md`.
- **Nazwa pod ikoną: „Friendsheet 2"**, dopóki obie aplikacje są na telefonie. Zmienia się z dowolnym wydaniem.

## Zrzuty w README

Leżą w `docs/screenshots/`. Blokada danych przepuszcza tam tylko PNG o wymiarach **540 × 1200** z nazwą z małych liter, cyfr
i łączników, bez podfolderów. Zdjęcie z galerii ani pełny zrzut z telefonu nie mają tego rozmiaru, więc nie wejdą przez pomyłkę.
**Treści obrazu blokada nie czyta:** autor ogląda każdy zrzut, zanim trafi na GitHuba.

Zrzuty robi się wyłącznie na emulatorze z wymyślonymi danymi, nigdy na telefonie:

1. Mały wymyślony dziennik, zapisany poza repozytorium: `dart run tool/write_fake_copy.dart <kopia.json> --showcase`.
2. `adb shell pm clear com.friendsheet.journal`, `adb push <kopia.json> /sdcard/Download/`, a potem „Stan danych” → „Wczytaj kopię”.
   Kopię zapasową skonfiguruj testowym hasłem, żeby start nie pokazywał uwagi o braku kopii.
3. Ekran i pasek stanu:

   ```sh
   adb shell wm size 540x1200 && adb shell wm density 210     # ten sam układ w dp co 1080 x 2400 przy 420 dpi
   adb shell settings put global sysui_demo_allowed 1
   adb shell am broadcast -a com.android.systemui.demo -e command exit            # od zera: komendy nakładają się na siebie
   adb shell am broadcast -a com.android.systemui.demo -e command enter
   adb shell am broadcast -a com.android.systemui.demo -e command clock -e hhmm 1200
   adb shell am broadcast -a com.android.systemui.demo -e command battery -e level 100 -e plugged false
   adb shell am broadcast -a com.android.systemui.demo -e command network -e wifi show -e level 4 -e fully true
   adb shell am broadcast -a com.android.systemui.demo -e command network -e mobile hide
   adb shell am broadcast -a com.android.systemui.demo -e command notifications -e visible false
   adb shell 'cmd notification list | while read k; do cmd notification snooze --for 7200000 "$k"; done'
   ```

   Na pasku zostają godzina 12:00, Wi-Fi i bateria. Tryb demonstracyjny na Androidzie 16 nie chowa ikon powiadomień, dlatego
   ostatnia linia odkłada je na dwie godziny. Aplikację uruchom od nowa po zmianie rozmiaru. Klawiaturę po szukaniu chowa Enter
   (`adb shell input keyevent 66`); „Wstecz” czyści pole szukania.
4. Zrzut: `adb shell screencap -p /sdcard/zrzut.png`, potem `adb pull /sdcard/zrzut.png docs/screenshots/<nazwa>.png`. Bez `>` w
   PowerShellu: przekierowanie zmienia plik binarny w tekst. Przed commitem obejrzyj każdy zrzut.
5. Powrót: `adb shell am broadcast -a com.android.systemui.demo -e command exit`, `adb shell wm size reset`,
   `adb shell wm density reset`.
