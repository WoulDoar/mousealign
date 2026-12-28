# MouseAlign — требования к проекту

## 1. Назначение

Приложение позволяет **бесшовно перемещать курсор мыши между мониторами с разным DPI/физическим размером**, чтобы при переходе через стык экранов курсор не «прыгал» и не «съезжал» по вертикали.

Проблема: у экранов с разной плотностью пикселей и разным физическим размером система координат macOS (пункты) не совпадает по высоте/ширине. При наивном переносе позиции при пересечении границы курсор либо скачет, либо постепенно «нарастает»/смещается у стыка. MouseAlign перехватывает события мыши и пересчитывает X или Y (в зависимости от направления границы) **на основе физического размера экранов в миллиметрах**, а не пропорционально пикселям.

## 2. Область применения

- macOS (arm64), запуск как фоновый сервис (LaunchAgent).
- Работает без интерактивного UI (агент с `LSUIElement`, иконки в Dock нет).

## 3. Определение конфигурации экранов

- Параметры экранов берутся **из системы на запуске** и при переконфигурации:
  - взаиморасположение и размер — `CGDisplayBounds` в общем пространстве Quartz, в пунктах;
  - физический размер — `CGDisplayScreenSize` в миллиметрах;
  - поворот — `CGDisplayRotation` (для 90°/270° ширина и высота меняются местами).
- Активные экраны перечисляются через `CGGetActiveDisplayList`. Если экранов меньше двух — выравнивание отключается, процесс продолжает работать.
- **Fallback**: если физический размер недействителен (`<= minValidSizeMM`), вычисляется из bounds с использованием `fallbackPPI` (110 PPI) и `mmPerInch` (25.4).
- **Ручная калибровка**: поддержка `ManualCalibration` (widthMM, heightMM, offsetXMM, offsetYMM) для переопределения физических параметров конкретного экрана.
- Конфигурация экранов отслеживается через `CGDisplayRegisterReconfigurationCallback`: при изменении раскладки (подключение/отключение мониторов, изменение разрешения) список экранов перестраивается автоматически с задержкой `reconfigDelaySec` (0.3 с).
- Все данные экранов хранятся в `DisplayManager` (singleton) с потокобезопасным доступом через `NSLock`.

## 4. Пересчёт координат (ключевая специфика)

### Физико-мм пересчёт (`mapCoord`)

Пересчёт выполняется **на основе физического размера экранов в миллиметрах**, а не пропорционально пикселям:

1. Нормализация позиции на исходной оси: `sNorm = (pos - src.start) / src.length`, ограничивается `[0, 1]`.
2. Определение **якоря** (anchor):
   - `0.0` — если начала осей выровнены (`|src.start - dst.start| < anchorAlignTolerance`);
   - `1.0` — если концы осей выровнены (`|(src.start + src.length) - (dst.start + dst.length)| < anchorAlignTolerance`);
   - `0.5` — иначе (центральное выравнивание).
3. Вычисление физического смещения: `deltaMM = (sNorm - anchor) * src.physMM + src.offsetMM - dst.offsetMM`.
4. Пересчёт в нормализованную координату приёмника: `dNorm = anchor + deltaMM / dst.physMM`, клампится в `[clampMinNorm, clampMaxNorm]` (`[0.003, 0.997]`).
5. Итоговая координата: `dst.start + dNorm * dst.length`.

### Вычисление точки warp (`warpPoint`)

- **Поперечная ось** (перпендикулярная направлению перехода): пересчитывается через `mapCoord`.
- **Вдольная ось** (вдоль направления перехода): устанавливается на край приёмника с отступом `warpInsetPoints` (8 pt).

### Логика перехвата (`EventController`)

- **Детект нативного перехода**: если `lastID != cur.id` (курсор перешёл на другой экран), вычисляется направление перехода и выполняется warp с пересчётом координаты от предыдущей позиции.
- **Триггер у края экрана**: если курсор у края (`edgeTriggerMargin` = 1.5 pt) и дельта движения направлена наружу (`minDeltaThreshold` = 1.0), выполняется поиск соседнего экрана (`findNeighbor`) и warp на него.
- **Поиск соседа** (`findNeighbor`): фильтрует экраны по `edgeSnapTolerance` (6 pt) от соответствующей границы, выбирает ближайший к курсору по расстоянию до диапазона координат.
- **Cooldown**: после warp устанавливается задержка `warpCooldownSec` (0.035 с), предотвращающая повторные warp-и.
- **Warp guard**: флаг `warping` предотвращает рекурсивную обработку событий во время warp.
- **Реальный warp курсора**: используется `CGWarpMouseCursorPosition` для физического перемещения курсора, затем обновляется `event.location`.
- В обработчике сохраняется **сырая** позиция события (`lastLoc`) — скорректированная координата не должна накапливаться в последующих пересчётах.
- Все изменения глобального состояния (перехват, геометрия экранов) выполняются только в главном потоке.

## 5. Запрос прав доступа (Accessibility)

- Для создания `CGEventTap` требуется право «Универсальный доступ» (Accessibility).
- Проверка: `AXIsProcessTrusted()`. Если права нет — вызывается `AXIsProcessTrustedWithOptions` с опцией prompt, который показывает системный диалог запроса.
- Ожидание выдачи права вынесено в **фоновый поток** (`DispatchQueue.global`), чтобы не блокировать главный поток. Иначе система считает запуск приложения незавершённым и лончер виснет.
- Право запрашивается при отсутствии; после выдачи tap создаётся в том же процессе.
- После получения права выполняется `CGAssociateMouseAndMouseCursorPosition(1)` — снимается задержка macOS на движение мыши сразу после программного переноса.
- **Пункт меню «Запросить права…»**: добавляется в меню статус-бара только когда права не выданы и убирается, когда выданы (состояние пересчитывается при открытии меню через `NSMenuDelegate.menuNeedsUpdate` и таймером раз в 1.5 с, чтобы ловить выдачу/отзыв на лету). Клик открывает System Settings на вкладке Privacy & Security → Accessibility через deep-link `x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility` (фолбэк — `com.apple.preference.security?Privacy_Accessibility`).

## 6. Перехват событий (CGEventTap)

- Создаётся через `CGEvent.tapCreate`:
  - `tap: .cghidEventTap`, `place: .headInsertEventTap`, `options: .defaultTap`;
  - интересующие события: `mouseMoved`, `leftMouseDragged`, `rightMouseDragged`, `otherMouseDragged`.
- Tap добавляется в главный run loop (`CFMachPortCreateRunLoopSource` + `CFRunLoopAddSource` в `.commonModes`) и включается (`CGEvent.tapEnable`).
- Если система отключила tap по таймауту или по активности пользователя (`.tapDisabledByTimeout` / `.tapDisabledByUserInput`) — tap включается обратно.
- При неудаче создания tap процесс **не завершается**: повторная попытка каждые 5 секунд (`attemptStartInterception`).
- События, не связанные с пересечением стыка, проходят без изменений.

## 7. Развёртывание как сервис

- Бинарник собирается в **.app-бандл** и размещается в `/Applications/MouseAlign.app`:
  - `Contents/MacOS/MouseAlign` — исполняемый файл;
  - `Contents/Resources/AppIcon.icns` — иконка приложения;
  - `Contents/Info.plist` — `CFBundleIdentifier = ru.wouldoar.mousealign`, `CFBundleIconFile = AppIcon`, `LSUIElement = true` (агент без иконки в Dock), `LSMinimumSystemVersion`.
- Бандл **ad-hoc подписывается** (`codesign --force --sign -`), чтобы launchd не отклонял запуск по подписи.
- Сервис — **LaunchAgent**: `~/Library/LaunchAgents/ru.wouldoar.mousealign.plist`:
  - `Label = ru.wouldoar.mousealign`;
  - `ProgramArguments` — путь к исполняемому файлу внутри бандла;
  - `RunAtLoad = true` — запуск при входе пользователя;
  - `KeepAlive = true` — автоперезапуск при падении;
  - `StandardOutPath` / `StandardErrorPath` — лог.
- Управление:
  - запуск: `launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/ru.wouldoar.mousealign.plist`;
  - остановка: `launchctl bootout gui/$(id -u)/ru.wouldoar.mousealign`.

### Размещение приложения

- **Исходный код**: разнесён по файлам в корне проекта. `main.swift` содержит только top-level bootstrap (setvbuf, создание event tap, `app.run()`); типы — в отдельных файлах: `Config.swift`, `DisplayOverride.swift`, `DisplayInfo.swift`, `Edge.swift`, `DisplayManager.swift`, `EventController.swift`, `ArrangementView.swift`, `SettingsCard.swift`, `SettingsWindowController.swift`, `MenuBarIcon.swift`, `AppDelegate.swift`.
- **Сборка**: `swiftc -O -o MouseAlign *.swift` (создаёт бинарник в текущей директории; top-level код допустим только в `main.swift`).
- **Установка в систему**:
  1. Собрать бинарник: `swiftc -O -o MouseAlign *.swift`
  2. Скопировать в бандл: `cp MouseAlign /Applications/MouseAlign.app/Contents/MacOS/MouseAlign`
  3. Установить права: `chmod +x /Applications/MouseAlign.app/Contents/MacOS/MouseAlign`
  4. Перезапустить сервис: `launchctl unload ~/Library/LaunchAgents/ru.wouldoar.mousealign.plist && launchctl load ~/Library/LaunchAgents/ru.wouldoar.mousealign.plist`
- **Структура бандла**:
  ```
  /Applications/MouseAlign.app/
  └── Contents/
      ├── Info.plist
      ├── MacOS/
      │   └── MouseAlign  (исполняемый файл)
      └── Resources/
          └── AppIcon.icns
  ```
- **Запуск**: автоматически через LaunchAgent при входе пользователя, либо вручную: `/Applications/MouseAlign.app/Contents/MacOS/MouseAlign`
- **Логи**: `~/Library/Logs/MouseAlign.log`

## 8. Логирование

- `stdout` переводится в **построчную буферизацию** (`setvbuf(stdout, nil, _IOLBF, 4096)`), чтобы лог-файл демона обновлялся сразу, а не только при завершении.
- Лог пишется в `~/Library/Logs/MouseAlign.log` (stdout и stderr).
- Диагностические сообщения о выдаче прав пишутся в stderr.
- **Verbose-режим**: при запуске с флагом `--verbose` `DisplayManager` логирует информацию об экранах через `os.log` Logger (subsystem: `local.mousealign`, category: `DisplayManager`).

## 9. Окно настроек (GUI)

- Приложение работает как агент (`NSApplication` с `setActivationPolicy(.accessory)`) и создаёт **статус-бар элемент** с векторной иконкой в стиле приложения (две границы мониторов `][` + курсор, template-изображение) и меню: «Запросить права…» (только пока права не выданы), «Настройки…», «Выход».
- Окно настроек в стиле системной расстановки экранов:
  - **Canvas** (`ArrangementView`): каждый экран — скруглённый прямоугольник, масштабируемый по общим bounds; перетаскивание мышью меняет смещение экрана (`offsetXMM`/`offsetYMM`) в мм (дельта пикселей пересчитывается в мм масштабом экрана).
  - **Названия экранов**: на плитках canvas отображаются человекочитаемые имена из `NSScreen.localizedName` (через `deviceDescription[NSScreenNumber]`), fallback — `"Дисплей \(id)"`.
  - **Магнитное прилипание**: при перетаскивании плитки она автоматически «прилипает» ребром к ближайшему соседнему экрану. Алгоритм: для каждого соседа вычисляются 4 кандидата контакта (лево/право/верх/низ), выбирается кандидат с минимальным расстоянием до центра перетаскиваемой плитки. Результат — невозможность создать зазор между экранами.
- **Изменение размеров (с нуля)**:
  - **Гарантия стыковки**: мониторы должны гарантированно стыковаться одной из сторон. Сторона, которой мониторы пристыкованы, **не может быть изменена** (заблокирована для изменения размера).
  - **Подсветка зон**: визуальная индикация зон, за которые размер монитора можно изменять (разрешенные зоны подсвечиваются), и запрещенных зон (подсвечиваются как запрещенные, например, красным или другим явно выделяющим цветом).
  - **Обновление в реальном времени**: лейаут (и драг-зоны) должны обновляться в процессе изменения размеров.
  - **Синхронизация с панелью**: текстовые поля в правой панели должны обновляться из лейаута при драге сразу и обновлять лейаут при вводе сразу.
  - **Боковая панель**: в стиле macOS System Settings — светлые карточки со скруглением (`SettingsCard`): строка с иконкой (скруглённый квадрат с SF Symbol), именем дисплея и шевроном справа; клик по строке раскрывает поля: кастомная **ширина/высота в мм** и смещения X/Y в мм. Фон окна — `windowBackgroundColor`, карточки — `textBackgroundColor`.
  - **Нижний бар**: кнопка «Сохранить» вынесена в нижнюю панель (высота 48pt) с разделительной линией сверху. Пишет `~/.config/mousealign/displays.json` (ключ — hwKey, формат `DisplayOverride`), затем `DisplayManager.reloadDisplays()`.
- Запуск окна при старте: флаг `--settings`.
- Пустое поле = параметр не задан (используется системное значение).

## 10. Иконки

- **Иконка приложения** (`AppIcon.icns`): концепция — две границы мониторов типа `][`, где правая граница левого монитора тоньше, а левая граница правого — толще; поверх стыка по центру — курсор. Генерируется скриптом `Tools/GenerateIcon.swift` (CoreGraphics) в PNG 16–1024, затем `iconutil -c icns` собирает `.icns`. Устанавливается в `Contents/Resources/AppIcon.icns`, в `Info.plist` прописан `CFBundleIconFile = AppIcon`.
- **Иконка статус-бара** (`makeMenuBarIcon()` в `MenuBarIcon.swift`): тот же мотив, упрощённый до monochrome template-изображения (две вертикальные полосы — тонкая слева, толстая справа — и курсор по центру), чтобы macOS красила её под светлый/тёмный бар.