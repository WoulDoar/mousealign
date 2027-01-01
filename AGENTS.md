# MouseAlign

## Сборка и установка

После любых правок кода нужно:

1. Собрать в релизе:
```bash
cd /Volumes/DATA/Projects/MouseAlign
swiftc -O -o MouseAlign main.swift EventController.swift DisplayManager.swift DisplayInfo.swift DisplayOverride.swift Config.swift SettingsWindowController.swift SettingsCard.swift MenuBarIcon.swift ArrangementView.swift Edge.swift AppDelegate.swift
```

2. Установить в систему:
```bash
mkdir -p /Applications/MouseAlign.app/Contents/MacOS
cp MouseAlign /Applications/MouseAlign.app/Contents/MacOS/
chmod +x /Applications/MouseAlign.app/Contents/MacOS/MouseAlign
```

3. Перезапустить сервис:
```bash
pkill -f MouseAlign || true
open /Applications/MouseAlign.app
```