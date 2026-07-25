# KLIPY branding assets

Два PNG в этом каталоге — официальные горизонтальные `Powered by KLIPY`
assets. Они скопированы byte-for-byte без resize, recompress, recolor или иной
модификации из provider asset pack.

Официальный источник, на который ссылается KLIPY API Overview:

`https://drive.google.com/drive/folders/1ix5_5221kgbJHPqhCxwPsqHlHexhQP2w`

## Файлы и выбор темы

| Файл | Размер | Использование |
|---|---:|---|
| `powered_by_klipy_yellow_black_horizontal.png` | 640×137, RGBA PNG | light surface: чёрный wordmark на светлом/белом фоне |
| `powered_by_klipy_yellow_white_horizontal.png` | 640×137, RGBA PNG | dark surface: белый wordmark на тёмном/чёрном фоне |

Выбирать variant следует по фактическому background/contrast, а не только по
системной теме: light asset на светлой поверхности, dark asset на тёмной.

## Rendering contract

- Рендерить целое изображение с `aspect-fit`/`scaledToFit`.
- Сохранять исходное соотношение сторон `640:137`; нельзя crop/stretch.
- Не применять tint, template rendering, blend/color filter, recolor, mask,
  opacity gradient или собственную перерисовку wordmark.
- Не менять взаимное расположение, цвета и пропорции текста/знака.
- Не подменять PNG текстовой имитацией или неофициальным логотипом.
- Не сохранять эти assets как remote provider content: это статические bundle
  branding resources, отдельные от GIF media/cache policy.

## Accessibility

Весь горизонтальный logo должен быть одним semantic/accessibility element с
точной label:

```text
Powered by KLIPY
```

Для SwiftUI использовать semantic label `Powered by KLIPY` на `Image`; для
UIKit выставить `isAccessibilityElement=true` и
`accessibilityLabel="Powered by KLIPY"`. Не озвучивать отдельно каждую часть
изображения и не создавать дублирующий accessibility element поверх того же
logo.

Backend response `attribution` остаётся источником текстового fallback, но
release UI для KLIPY обязан показывать официальный PNG и иметь указанную
semantic label.

