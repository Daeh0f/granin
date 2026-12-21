# Проверка клавиши уменьшения громкости

Отдельный APK `dev.granin.volumeprobe` позволяет проверить на Pixel 9a, какие события клавиши уменьшения громкости получает сервис специальных возможностей. Для проверки достаточно готовой Android-среды Granin.

```bash
dev/granin start
dev/granin exec android/gradlew --offline -p dev/volume-probe assembleDebug
dev/granin stop
```

APK появится в `dev/volume-probe/build/outputs/apk/debug/volume-probe-debug.apk`. После установки включите **Granin Volume Probe** в системных настройках специальных возможностей и откройте Logcat с фильтром `GraninVolumeProbe`. Дождитесь записи `service connected`.

Сделайте короткое нажатие и удержание с отпусканием в каждом состоянии из [плана проверки](../../PLAN.TASKS/dictation.md#что-проверить-на-pixel-9a). Запишите наличие `down`, `repeat` и `up`, а также менялась ли громкость. `elapsedMs` показывает время от начала нажатия до события по часам Android. Удержание может быть видно по длительности `up` даже без `repeat`. Сервис передаёт клавиши дальше системе. По завершении выключите сервис в настройках.
