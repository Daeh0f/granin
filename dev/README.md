# Android-среда Granin

Среда запускается на Linux x86_64 в rootless Podman и Distrobox. Для Android-эмулятора хосту нужен доступ на чтение и запись к `/dev/kvm`. Графическое окно открывается через X11 или XWayland. В режиме `--headless` экранная сессия не нужна.

## Установка

Из корня репозитория выполните команды ниже.

```bash
dev/granin create
dev/granin setup
dev/granin flutter doctor -v
```

`create` создаёт контейнер `granin-dev` на Ubuntu 24.04. `setup` принимает лицензии Android SDK и скачивает Flutter, SDK, один NDK и системный образ AOSP x86_64 для Android API 36. Прерванную установку можно продолжить той же командой. Для установки требуется 18 ГиБ свободного места. Скрипт проверяет остаток перед крупными скачиваниями и сохраняет запас для сборки.

SDK, Gradle, Pub и данные эмулятора хранятся в `~/.local/share/granin-dev`. Образ Ubuntu и системные пакеты хранятся в Podman. Репозиторий доступен внутри контейнера через обычные монтирования Distrobox. Файлы подписи релизов хранятся отдельно в домашнем каталоге хоста.

[versions.env](versions.env) фиксирует версии Flutter, Android command-line tools, Emulator, API, Build Tools, NDK и основную версию JDK. Архивы Flutter, command-line tools и Emulator проверяются по SHA-256. Перед сменой версии эмулятора остановите AVD.

Тег Ubuntu 24.04, версии пакетов apt, а также ревизии Platform-Tools, пакета платформы и образа AOSP (`default`) могут меняться в пределах стабильных каналов поставщиков. Установленные ревизии Android SDK показывает `dev/granin exec sdkmanager --list_installed`, состояние контейнера — `dev/granin status`. В среде отключена аналитика Flutter и Dart. Команда запуска эмулятора отключает отправку метрик и отчётов о сбоях.

## Локальная проверка проекта

После установки среды запустите из корня репозитория `dev/granin check`. Команда запускает `flutter analyze`, весь набор `flutter test` и JVM-тесты Android `:app:testDebugUnitTest`. Контрольные сценарии DeepSeek выполняются в офлайн-режиме. Сборка релизного APK и проверки на устройстве описаны ниже.

Проверка использует локальные кэши Pub и Gradle. Если нужных зависимостей ещё нет в кэшах, выполните `dev/granin flutter pub get --enforce-lockfile`, `dev/granin flutter build apk --debug --config-only --no-pub` и команду Gradle из примера ниже без `--offline`. Шаг `--config-only` готовит конфигурацию Android, включая Gradle Wrapper при его отсутствии. При первом запуске Wrapper может скачать дистрибутив Gradle.

Команда выводит итог анализа и счётчики пройденных, упавших и пропущенных тестов. При сбое она печатает краткую диагностику в stderr и завершается с ненулевым кодом. Для полного вывода повторите нужный шаг отдельно.

```bash
dev/granin flutter analyze --no-pub
dev/granin exec env GRANIN_LIVE_DEEPSEEK=0 flutter test --no-pub
dev/granin exec bash -c 'cd android && env -u DISTROBOX_HOST_HOME ./gradlew --offline :app:testDebugUnitTest --rerun'
```

## Проверка на эмуляторе

### Приложение Granin

Из корня репозитория запустите контейнер, анализ, тест и сборку.

```bash
dev/granin start
dev/granin flutter analyze
dev/granin flutter test
dev/granin flutter build apk --debug
```

APK появится в `build/app/outputs/flutter-apk/app-debug.apk`. Отладочная сборка использует идентификатор `dev.granin.app.debug` и стандартный отладочный ключ Android. Запустите `dev/granin emulator` в отдельном терминале, дождитесь загрузки Android и узнайте серийный номер через `dev/granin adb devices -l`. Подставьте его в переменную `serial` перед установкой.

```bash
dev/granin adb -s "$serial" install -r build/app/outputs/flutter-apk/app-debug.apk
dev/granin adb -s "$serial" shell am start -W -n dev.granin.app.debug/dev.granin.app.MainActivity
```

8 декабря 2026 анализ и виджет-тест прошли, отладочный APK 0.1.0+1 установлен и запущен на AOSP API 36 в режиме `--headless`. Android подтвердил холодный запуск, на снимке виден экран Granin.

### Демонстрационное приложение для проверки среды

Откройте эмулятор в одном терминале.

```bash
dev/granin emulator
```

В другом терминале запустите проверку сборки и запуска.

```bash
dev/granin adb devices -l
dev/granin smoke --install
```

`smoke` проверяет наличие 5 ГиБ свободного места, создаёт тестовый Flutter-проект в `~/.local/share/granin-dev/smoke/envcheck`, запускает его тест, собирает отладочный APK для x86_64 и печатает путь к файлу. С флагом `--install` команда дожидается загрузки Android, устанавливает APK и запускает `dev.granin.envcheck` на AVD `granin-api36`. Без флага для проверки сборки эмулятор не требуется.

Проверенная конфигурация использует Android Emulator 36.6.11, KVM, программный рендеринг Lavapipe и флаг `-feature -Vulkan,-GLESDynamicVersion`, который отключает Vulkan в гостевой системе и ограничивает OpenGL ES версией 2.0. На рабочей станции без ограничения OpenGL ES процесс эмулятора завершался при первом кадре Flutter и на 37.3.10, и на 36.6.11. [Задача Flutter об ошибке в Impeller GLES](https://github.com/flutter/flutter/issues/196958)

Виртуальный раздел данных рассчитан на 2 ГиБ. Каждый запуск загружает Android с нуля, а установленные приложения и их данные сохраняются. Среда запускает отдельный ADB-сервер на локальном порту 5038. Остановить AVD можно через `dev/granin emulator-stop` или закрыв окно, контейнер — через `dev/granin stop`.

Для повседневных команд используйте `dev/granin flutter`, `dev/granin adb`, `dev/granin exec` или `dev/granin shell`. Команды начинают работу в корне репозитория. `dev/granin status` показывает состояние контейнера.

Тесты SQLite используют системную библиотеку. Новый контейнер устанавливает её автоматически. В существующем контейнере при необходимости выполните `dev/granin exec sudo apt-get install libsqlite3-dev`, затем запустите `dev/granin flutter test`.

## Релизный APK и обновления

Релиз имеет идентификатор `dev.granin.app`. Перед первой сборкой создайте постоянный ключ, если его ещё нет. Команда `signing-init` сохраняет PKCS#12-хранилище `release.p12` с псевдонимом `granin-release` и отдельный файл пароля `release-password` в `~/.local/share/granin-signing` на хосте. Она отказывается перезаписывать существующий каталог.

```bash
dev/granin signing-init
```

Сохраните оба файла в зашифрованной резервной копии и ограничьте доступ к ней. Для восстановления скопируйте исходные файлы в тот же каталог на хосте. Права доступа должны быть `700` на каталог и `600` на оба файла. Gradle требует оба файла для релиза. Новое хранилище создаст другой сертификат, поэтому Android отклонит обновление уже установленного приложения. [Документация Android о подписи приложений](https://developer.android.com/studio/publish/app-signing)

Соберите и проверьте подпись APK из корня проекта.

```bash
dev/granin flutter build apk --release
dev/granin exec bash -c '"$ANDROID_HOME/build-tools/36.0.0/apksigner" verify --print-certs "$1"' \
  _ build/app/outputs/flutter-apk/app-release.apk
```

Для нового выпуска увеличьте номер сборки в `pubspec.yaml`. Устанавливайте релиз поверх предыдущего, чтобы Android сохранил данные. Подставьте серийный номер телефона из `dev/granin adb devices -l`.

```bash
dev/granin adb -s "$serial" install -r build/app/outputs/flutter-apk/app-release.apk
dev/granin adb -s "$serial" shell am start -W -n dev.granin.app/.MainActivity
```

Для Pixel 9a или другого телефона с ARM64 соберите APK только для этой архитектуры. Флаг `force-version-code-ignoring-abi` сохраняет номер сборки из `pubspec.yaml`.

```bash
dev/granin flutter build apk --release --target-platform android-arm64 --split-per-abi \
  --android-project-arg=force-version-code-ignoring-abi=true
```

Файл появится в `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`.

Gradle по умолчанию сжимает нативные библиотеки в релизных APK. Это уменьшает размер файла для передачи. Android извлекает библиотеки при установке, поэтому для них требуется дополнительное место на устройстве.

Все APK проекта Granin, включая стенд диктовки, собираются без файлов модели. Для установки модели с локального файла подготовьте [отдельный ZIP](gigaam/README.md#локальный-архив-для-установки).

### Ручной выпуск на GitHub для Obtainium

1. Замените содержимое [RELEASE_NOTES.md](../RELEASE_NOTES.md) заметками к текущему выпуску. Описания предыдущих выпусков хранятся на их страницах GitHub Releases. Проверьте, что релизный коммит содержит все исходники, `pubspec.yaml` и заметки, включая новые файлы. Перед сборкой `git status --porcelain` должен быть пуст, а `git rev-parse HEAD` показывает коммит, на который нужно поставить тег. Для первого выпуска `version: 0.1.1+8` даёт Android `versionName=0.1.1`, `versionCode=8` и тег `v0.1.1`. Для каждого следующего выпуска повысьте `versionName` и `versionCode` в `pubspec.yaml`. Тег должен быть равен `v` + `versionName`.
2. Соберите APK из этого коммита, используя прежний ключ `granin-release`, которым подписана установленная версия. Из корня репозитория выполните команды ниже.

   ```bash
   dev/granin start
   dev/granin flutter build apk --release --target-platform android-arm64 --split-per-abi \
     --android-project-arg=force-version-code-ignoring-abi=true
   mkdir -p build/releases
   apk=build/releases/granin-0.1.1-arm64-v8a.apk
   cp build/app/outputs/flutter-apk/app-arm64-v8a-release.apk "$apk"
   dev/granin exec bash -c '"$ANDROID_HOME/build-tools/36.0.0/aapt2" dump badging "$1"' _ "$apk"
   dev/granin exec bash -c '"$ANDROID_HOME/build-tools/36.0.0/apksigner" verify --print-certs "$1"' _ "$apk"
   ```

   Убедитесь, что метаданные содержат пакет `dev.granin.app`, нужные `versionName` и `versionCode` и ABI `arm64-v8a`. Сверьте SHA-256 сертификата подписи с предыдущим рабочим APK. Проверьте, что сборка оставила рабочее дерево чистым.
3. Когда релизный коммит появится в выбранном репозитории GitHub, создайте там Release с тегом `v0.1.1`, который указывает именно на этот коммит. Используйте содержимое `RELEASE_NOTES.md` как описание выпуска и прикрепите один файл `build/releases/granin-0.1.1-arm64-v8a.apk`. После публикации добавьте URL репозитория GitHub как источник в Obtainium.

## Чтение диагностики автоучёта

Включите диагностику автоучёта в настройках Granin и выполните автоматический учёт голосом. На компьютере, которому телефон разрешил ADB, укажите серийный номер из `dev/granin adb devices -l`. Следующая команда сохраняет JSON-массив в файл на компьютере с закрытыми правами доступа.

```bash
journal=$(mktemp --suffix=.json ./granin-auto-tracking.XXXXXX)
dev/granin adb -s "$serial" exec-out content read \
  --uri content://dev.granin.app.diagnostics/journal > "$journal"
```

Отладочная сборка использует `content://dev.granin.app.debug.diagnostics/journal`. Журнал содержит расшифровки и исходные результаты успешного автоучёта, начиная с самых старых сохранённых записей. Granin хранит до 100 записей за последние 7 суток, с общим бюджетом записей 1 МиБ. Просроченные записи удаляются при обращении к журналу или настройке. При выключенной диагностике команда возвращает `[]`. Выключение очищает журнал на телефоне. Копии, сохранённые на компьютере, управляются отдельно.

## Проверка каркаса на физическом телефоне

8 декабря 2026 отладочный APK Granin 0.1.0+1 (`dev.granin.bootstrap`) установлен на Pixel 9a с Android 17. Команда `adb install -r` вернула `Success`. Холодный запуск `.MainActivity` через `am start -W` вернул `Status: ok` и `TotalTime: 1693` мс. На снимке экрана телефона виден белый экран с названием Granin. Позже в тот же день поверх установлен подписанный релиз `dev.granin.app` 0.1.0+1 с экранами амбиций и ручного учёта; актуальное состояние — в [PLAN.MD](../PLAN.MD).

## Проверенное окружение

7 декабря 2026 на Bluefin прошли `flutter doctor -v` без замечаний, тест демонстрационного проекта, сборка и установка APK на графический AVD, запуск приложения, изменение счётчика с 0 на 1 через ADB и проверка скриншотов. Интерактивный `flutter run` и hot reload также работают. После проверки артефакты демонстрационной сборки очищены через `flutter clean`; команда `smoke` создаст их заново. Эмулятор и контейнер остановлены, порт отдельного ADB-сервера освободился.

На этой машине выделенный HOME после проверки занимает около 12 ГиБ, файловая система контейнера — около 1 ГиБ сверх общего базового образа Ubuntu. Свободно 22 ГиБ. Это измерение одной установки: кэши и новые сборки будут расти. Для контроля используйте `du -sh ~/.local/share/granin-dev` и `df -h .`; общий размер контейнера можно посмотреть через `podman ps -a --size --filter 'name=^granin-dev$'`.
