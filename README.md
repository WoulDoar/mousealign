# mousealign
Do you have two or more monitors connected to your Mac, and they have different DPI? Then, perhaps, like me, you are dissatisfied with the fact that the mouse doesn't move from one screen to another in a straight line — it crawls to the neighboring coordinates. MouseAlign is designed to solve this problem. With MouseAlign, the cursor will move from monitor to monitor in a straight line, regardless of the size of the screens, the arrangement of the monitors, or the selected resolution.

К Вашему Mac подключено два или более мониторов и у них разный DPI? Тогда, возможно, вы, как и я, недовольны тем, что мышь не переходит с одного экрана на другой по прямой - она ползет на соседние координаты. MouseAlign призвано решить эту проблему. С MouseAlign курсор будет перемещаться с монитора на монитор по прямой вне зависимости от размера экранов, расстановки мониторов, выбранного разрешения.

## Курсор по прямой / Straight-line cursor

The animation shows the author's own setup: a 5K landscape display (LS37D80xU, 5120×2880) next to a 5K portrait display (Kuycon P10, 3414×5120). Despite the different DPI, the cursor crosses the seam in a straight line.

На анимации — конфигурация автора: 5K-ландшафт (LS37D80xU, 5120×2880) рядом с 5K-портретом (Kuycon P10, 3414×5120). Несмотря на разный DPI, курсор переходит между экранами по прямой.

![Курсор переходит с одного экрана на другой по прямой](assets/cursor-transition.gif)

## Драг-н-дроп расстановки / Drag-and-drop arrangement

Screens can be rearranged by dragging in the settings window; the screens snap to each other and the offsets in the cards are recalculated automatically.

Экраны можно переставлять драг-н-дропом в окне настроек: экраны притягиваются друг к другу, а смещения в карточках пересчитываются автоматически.

![Настройка экранов драг-н-дропом в окне настроек](assets/drag-arrange.gif)

GIF-анимации генерируются скриптом: `swiftc -O Tools/GenerateGifs.swift -o GenerateGifs && ./GenerateGifs assets`.
