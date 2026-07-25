# Offline Figma design-system index

Status: `OFFLINE_METADATA_INDEXED_SCOPE_RENDERS_PENDING`  
Generated: 2026-07-18T16:03:02.363Z  
Requested file key: `Q10WASJCMawTp2J1QEitGI`  
Offline source: `/Users/amirmagomedov/Desktop/NexusFigmaHandoff`

This is a read-only index of the offline handoff. No Figma mutation and no Swift/UI change was made. The metadata payload is complete enough to index pages, styles, component sets and published variants; visual renders are still pending unless a file is explicitly listed below.

## Coverage

| Metric | Count |
|---|---:|
| Nodes in global offline index | 49770 |
| Pages in global offline index | 33 |
| Components in payload | 2067 |
| Component sets in payload | 398 |
| Published styles in payload | 236 |
| Selected design-system pages | 11 |
| Descendants on selected pages | 11002 |
| Component sets on selected pages | 111 |
| Published variants on selected pages | 542 |
| Unique variable aliases referenced | 67 |
| Render files discovered in selected scope | 0 |
| Render files observed outside scope | 8 |

The export is active: eight PNGs were already present for the General/Sources pages, but none belongs to the 11 pages in this index. Every scoped page is therefore explicitly marked `PENDING_EXPORT`.

## Page summary

| Page | ID | Descendants | Top-level | Component sets | Variants | Styles mapped | Variable aliases | Render |
|---|---|---:|---:|---:|---:|---:|---:|---|
| System | `2944:26607` | 36 | 4 | 3 | 5 | 0 | 4 | `PENDING_EXPORT` |
| Materials | `6016:23662` | 256 | 18 | 7 | 39 | 0 | 21 | `PENDING_EXPORT` |
| Backgrounds | `65:2478` | 65 | 4 | 2 | 24 | 0 | 2 | `PENDING_EXPORT` |
| Buttons | `2944:26349` | 79 | 7 | 6 | 20 | 0 | 15 | `PENDING_EXPORT` |
| Folders | `2944:26351` | 61 | 5 | 2 | 4 | 0 | 13 | `PENDING_EXPORT` |
| Lists | `2944:26345` | 572 | 21 | 12 | 50 | 0 | 28 | `PENDING_EXPORT` |
| Messages | `2944:26353` | 4197 | 7 | 20 | 95 | 0 | 25 | `PENDING_EXPORT` |
| Menus | `6211:4842` | 642 | 9 | 7 | 52 | 0 | 20 | `PENDING_EXPORT` |
| Sheets | `6211:4913` | 2068 | 14 | 11 | 26 | 0 | 36 | `PENDING_EXPORT` |
| Tab Bars | `2944:26350` | 208 | 5 | 3 | 17 | 0 | 15 | `PENDING_EXPORT` |
| Toolbars | `2944:26347` | 2818 | 43 | 38 | 210 | 0 | 43 | `PENDING_EXPORT` |

## Variables

The handoff has no top-level `variables` or `variableCollections` payload. Therefore variable names, collections, modes, resolved types and values are deliberately not inferred. The index does preserve 67 unique `VARIABLE_ALIAS` IDs, their binding fields and per-page usage counts.

| Page | Bound nodes | Alias references | Unique IDs | Binding fields |
|---|---:|---:|---:|---|
| System | 44 | 47 | 4 | color (25), fills (17), strokes (5) |
| Materials | 83 | 164 | 21 | color (23), componentProperties (13), effects (13), fills (9), radius (4), rectangleCornerRadii (8), strokes (9), value (13) |
| Backgrounds | 14 | 14 | 2 | color (8), fills (6) |
| Buttons | 90 | 118 | 15 | color (41), componentProperties (8), effects (4), fills (29), strokes (6), value (8) |
| Folders | 52 | 58 | 13 | color (26), componentProperties (6), effects (1), fills (18), strokes (2), value (3) |
| Lists | 537 | 561 | 28 | color (302), componentProperties (6), fills (208), strokes (39), value (6) |
| Messages | 3750 | 3868 | 25 | color (1692), componentProperties (336), fills (1354), strokes (152), value (335) |
| Menus | 896 | 955 | 20 | color (428), componentProperties (29), effects (4), fills (402), rectangleCornerRadii (8), strokes (7), value (29) |
| Sheets | 1949 | 2475 | 36 | color (799), componentProperties (233), effects (109), fills (545), radius (9), rectangleCornerRadii (2), strokes (59), textRangeFills (1), value (216) |
| Tab Bars | 267 | 335 | 15 | color (83), componentProperties (48), effects (13), fills (75), strokes (3), value (48) |
| Toolbars | 3062 | 4081 | 43 | color (1134), componentProperties (597), effects (162), fills (790), radius (3), rectangleCornerRadii (6), strokes (66), textRangeFills (5), value (552) |

Full variable IDs are stored in the machine-readable companion JSON.

## Styles

All 236 published style definitions from `raw/styles.json` are indexed in JSON. Counts: `FILL` 188, `GRID` 2, `TEXT` 46. Their catalog IDs are not document node IDs in `index/nodes.json`, so owning-page location is reported as unresolved instead of being inferred; the zeroes in “Styles mapped” mean no safe page mapping, not an empty style system.

| Type | Style ID | Name | Owning page |
|---|---|---|---|
| `FILL` | `5:1121` | Accent | unresolved |
| `FILL` | `1852:9501` | Background | unresolved |
| `FILL` | `6022:864` | Backgrounds Grouped/Primary | unresolved |
| `FILL` | `6022:865` | Backgrounds Grouped/Secondary | unresolved |
| `FILL` | `6022:866` | Backgrounds Grouped/Tertiary | unresolved |
| `FILL` | `6022:861` | Backgrounds/Primary | unresolved |
| `FILL` | `6022:862` | Backgrounds/Secondary | unresolved |
| `FILL` | `6022:863` | Backgrounds/Tertiary | unresolved |
| `FILL` | `6022:856` | Colors/Blue | unresolved |
| `FILL` | `6022:860` | Colors/Brown | unresolved |
| `FILL` | `6022:855` | Colors/Cyan | unresolved |
| `FILL` | `6781:21861` | Colors/Gray | unresolved |
| `FILL` | `6022:852` | Colors/Green | unresolved |
| `FILL` | `6022:857` | Colors/Indigo | unresolved |
| `FILL` | `6022:853` | Colors/Mint | unresolved |
| `FILL` | `6022:850` | Colors/Orange | unresolved |
| `FILL` | `6022:859` | Colors/Pink | unresolved |
| `FILL` | `6022:858` | Colors/Purple | unresolved |
| `FILL` | `6022:849` | Colors/Red | unresolved |
| `FILL` | `6022:854` | Colors/Teal | unresolved |
| `FILL` | `6022:851` | Colors/Yellow | unresolved |
| `FILL` | `6022:867` | Fills/Primary | unresolved |
| `FILL` | `6022:870` | Fills/Quaternary | unresolved |
| `FILL` | `6022:868` | Fills/Secondary | unresolved |
| `FILL` | `6022:869` | Fills/Tertiary | unresolved |
| `FILL` | `6022:877` | Grays/Black | unresolved |
| `FILL` | `6022:871` | Grays/Gray | unresolved |
| `FILL` | `6022:872` | Grays/Gray 2 | unresolved |
| `FILL` | `6022:873` | Grays/Gray 3 | unresolved |
| `FILL` | `6022:874` | Grays/Gray 4 | unresolved |
| `FILL` | `6022:875` | Grays/Gray 5 | unresolved |
| `FILL` | `6022:876` | Grays/Gray 6 | unresolved |
| `FILL` | `6022:878` | Grays/White | unresolved |
| `FILL` | `6022:879` | Labels/Primary | unresolved |
| `FILL` | `6022:882` | Labels/Quaternary | unresolved |
| `FILL` | `6022:880` | Labels/Secondary | unresolved |
| `FILL` | `6022:881` | Labels/Tertiary | unresolved |
| `FILL` | `1985:13443` | Messages | unresolved |
| `FILL` | `291:2835` | Other/App Icons/Aqua | unresolved |
| `FILL` | `291:2805` | Other/App Icons/Blue | unresolved |
| `FILL` | `291:2834` | Other/App Icons/Mono Black | unresolved |
| `FILL` | `291:3067` | Other/App Icons/Premiuim | unresolved |
| `FILL` | `291:3066` | Other/App Icons/Purple-blue | unresolved |
| `FILL` | `291:3043` | Other/App Icons/Stars | unresolved |
| `FILL` | `291:2832` | Other/App Icons/Sunset | unresolved |
| `FILL` | `5:405` | Other/Auto Tint/Default | unresolved |
| `FILL` | `6784:3182` | Other/Auto Tint/Message | unresolved |
| `FILL` | `7028:10253` | Other/Backgrounds/Default Dark | unresolved |
| `FILL` | `1985:11059` | Other/Backgrounds/Default Light | unresolved |
| `FILL` | `1985:11068` | Other/Backgrounds/Math | unresolved |
| `FILL` | `1985:11064` | Other/Backgrounds/New Year Vibe | unresolved |
| `FILL` | `1985:11067` | Other/Backgrounds/Pony | unresolved |
| `FILL` | `1985:11063` | Other/Backgrounds/Sea Life | unresolved |
| `FILL` | `1985:11062` | Other/Backgrounds/Snowflakes | unresolved |
| `FILL` | `1985:11065` | Other/Backgrounds/Video Games | unresolved |
| `FILL` | `1985:11066` | Other/Backgrounds/Wedding | unresolved |
| `FILL` | `1985:11061` | Other/Backgrounds/Zoo | unresolved |
| `FILL` | `6594:18697` | Other/Gifts/Backdrop/Amber | unresolved |
| `FILL` | `6594:18696` | Other/Gifts/Backdrop/Aquamarine | unresolved |
| `FILL` | `6594:18692` | Other/Gifts/Backdrop/Azure Blue | unresolved |
| `FILL` | `6594:18711` | Other/Gifts/Backdrop/Battleship grey | unresolved |
| `FILL` | `6594:18680` | Other/Gifts/Backdrop/Black | unresolved |
| `FILL` | `6594:18704` | Other/Gifts/Backdrop/Burgundy | unresolved |
| `FILL` | `6594:18754` | Other/Gifts/Backdrop/Burnt Sienna | unresolved |
| `FILL` | `6594:18752` | Other/Gifts/Backdrop/Camo Green | unresolved |
| `FILL` | `6594:18708` | Other/Gifts/Backdrop/Cappuccino | unresolved |
| `FILL` | `6594:18689` | Other/Gifts/Backdrop/Caramel | unresolved |
| `FILL` | `6594:18758` | Other/Gifts/Backdrop/Carmine | unresolved |
| `FILL` | `6594:18737` | Other/Gifts/Backdrop/Carrot Juice | unresolved |
| `FILL` | `6594:18751` | Other/Gifts/Backdrop/Celtic Blue | unresolved |
| `FILL` | `6594:18725` | Other/Gifts/Backdrop/Chestnut | unresolved |
| `FILL` | `6594:18735` | Other/Gifts/Backdrop/Chocolate | unresolved |
| `FILL` | `6594:18726` | Other/Gifts/Backdrop/Cobalt Blue | unresolved |
| `FILL` | `6594:18699` | Other/Gifts/Backdrop/Cooper | unresolved |
| `FILL` | `6594:18709` | Other/Gifts/Backdrop/Coral Red | unresolved |
| `FILL` | `6594:18706` | Other/Gifts/Backdrop/Cyberpunk | unresolved |
| `FILL` | `6594:18755` | Other/Gifts/Backdrop/Dark Green | unresolved |
| `FILL` | `6594:18733` | Other/Gifts/Backdrop/Dark Lilac | unresolved |
| `FILL` | `6594:18760` | Other/Gifts/Backdrop/Deep Cyan | unresolved |
| `FILL` | `6594:18688` | Other/Gifts/Backdrop/Desert Sand | unresolved |
| `FILL` | `6594:18738` | Other/Gifts/Backdrop/Electric Indigo | unresolved |
| `FILL` | `6594:18727` | Other/Gifts/Backdrop/Electric Purple | unresolved |
| `FILL` | `6594:18719` | Other/Gifts/Backdrop/Emerald | unresolved |
| `FILL` | `6594:18741` | Other/Gifts/Backdrop/English Violet | unresolved |
| `FILL` | `6594:18718` | Other/Gifts/Backdrop/Fandango | unresolved |
| `FILL` | `6594:18756` | Other/Gifts/Backdrop/Feldgrau | unresolved |
| `FILL` | `6594:18757` | Other/Gifts/Backdrop/Fire Engine | unresolved |
| `FILL` | `6594:18724` | Other/Gifts/Backdrop/French Blue | unresolved |
| `FILL` | `6594:18761` | Other/Gifts/Backdrop/French Vibet | unresolved |
| `FILL` | `6594:18736` | Other/Gifts/Backdrop/Grape | unresolved |
| `FILL` | `6594:18744` | Other/Gifts/Backdrop/Gunmetal | unresolved |
| `FILL` | `6594:18748` | Other/Gifts/Backdrop/Gunship Green | unresolved |
| `FILL` | `6594:18742` | Other/Gifts/Backdrop/Hunter Green | unresolved |
| `FILL` | `6594:18728` | Other/Gifts/Backdrop/Indigo Dye | unresolved |
| `FILL` | `6594:18694` | Other/Gifts/Backdrop/Ivory White | unresolved |
| `FILL` | `6594:18715` | Other/Gifts/Backdrop/Jade Green | unresolved |
| `FILL` | `6594:18730` | Other/Gifts/Backdrop/Khaki Green | unresolved |
| `FILL` | `6594:18702` | Other/Gifts/Backdrop/Lavender | unresolved |
| `FILL` | `6594:18740` | Other/Gifts/Backdrop/Lemongrass | unresolved |
| `FILL` | `6594:18693` | Other/Gifts/Backdrop/Light Olive | unresolved |
| `FILL` | `6594:18720` | Other/Gifts/Backdrop/Malachite | unresolved |
| `FILL` | `6594:18749` | Other/Gifts/Backdrop/Marine Blue | unresolved |
| `FILL` | `6594:18763` | Other/Gifts/Backdrop/Mexican Pink | unresolved |
| `FILL` | `6594:18682` | Other/Gifts/Backdrop/Mindight Blue | unresolved |
| `FILL` | `6594:18707` | Other/Gifts/Backdrop/Mint Green | unresolved |
| `FILL` | `6594:18700` | Other/Gifts/Backdrop/Moonstone | unresolved |
| `FILL` | `6594:18746` | Other/Gifts/Backdrop/Mustard | unresolved |
| `FILL` | `6594:18717` | Other/Gifts/Backdrop/Mystic Pearl | unresolved |
| `FILL` | `6594:18691` | Other/Gifts/Backdrop/Navy Blue | unresolved |
| `FILL` | `6594:18701` | Other/Gifts/Backdrop/Neon Blue | unresolved |
| `FILL` | `6594:18745` | Other/Gifts/Backdrop/Old Gold | unresolved |
| `FILL` | `6594:18681` | Other/Gifts/Backdrop/Onyx Black | unresolved |
| `FILL` | `6594:18695` | Other/Gifts/Backdrop/Orange | unresolved |
| `FILL` | `6594:18723` | Other/Gifts/Backdrop/Pacific Cyan | unresolved |
| `FILL` | `6594:18698` | Other/Gifts/Backdrop/Pacific Green | unresolved |
| `FILL` | `6594:18731` | Other/Gifts/Backdrop/Peistachio | unresolved |
| `FILL` | `6594:18705` | Other/Gifts/Backdrop/Persimmon | unresolved |
| `FILL` | `6594:18732` | Other/Gifts/Backdrop/Pine Green | unresolved |
| `FILL` | `6594:18683` | Other/Gifts/Backdrop/Platitum | unresolved |
| `FILL` | `6594:18686` | Other/Gifts/Backdrop/Pure Gold | unresolved |
| `FILL` | `6594:18712` | Other/Gifts/Backdrop/Purple | unresolved |
| `FILL` | `6594:18759` | Other/Gifts/Backdrop/Ranger Green | unresolved |
| `FILL` | `6594:18703` | Other/Gifts/Backdrop/Raspberry | unresolved |
| `FILL` | `6594:18747` | Other/Gifts/Backdrop/Rifle Green | unresolved |
| `FILL` | `6594:18713` | Other/Gifts/Backdrop/Roman Silver | unresolved |
| `FILL` | `6594:18739` | Other/Gifts/Backdrop/Rosewood | unresolved |
| `FILL` | `6594:18690` | Other/Gifts/Backdrop/Sapphire | unresolved |
| `FILL` | `6594:18710` | Other/Gifts/Backdrop/Satin Gold | unresolved |
| `FILL` | `6594:18753` | Other/Gifts/Backdrop/Seal Brown | unresolved |
| `FILL` | `6594:18734` | Other/Gifts/Backdrop/Shamrock Green | unresolved |
| `FILL` | `6594:18716` | Other/Gifts/Backdrop/Silver Blue | unresolved |
| `FILL` | `6594:18714` | Other/Gifts/Backdrop/Sky Blue | unresolved |
| `FILL` | `6594:18687` | Other/Gifts/Backdrop/Steel Grey | unresolved |
| `FILL` | `6594:18729` | Other/Gifts/Backdrop/Strawberry | unresolved |
| `FILL` | `6594:18762` | Other/Gifts/Backdrop/Tomato | unresolved |
| `FILL` | `6594:18750` | Other/Gifts/Backdrop/Tractical Pine | unresolved |
| `FILL` | `6594:18743` | Other/Gifts/Backdrop/Turqquoise | unresolved |
| `FILL` | `6617:4848` | Other/Gradients/Green | unresolved |
| `FILL` | `1590:10499` | Other/Gradients/Premium | unresolved |
| `FILL` | `6024:175` | Other/Gradients/Stories Gradient | unresolved |
| `FILL` | `6061:1350` | Other/Profile Colors/Dark/Blue | unresolved |
| `FILL` | `6061:1383` | Other/Profile Colors/Dark/Blue - Gradient | unresolved |
| `FILL` | `6061:1355` | Other/Profile Colors/Dark/Cyan | unresolved |
| `FILL` | `6061:1380` | Other/Profile Colors/Dark/Cyan - Gradient | unresolved |
| `FILL` | `6061:1357` | Other/Profile Colors/Dark/Gray | unresolved |
| `FILL` | `6061:1378` | Other/Profile Colors/Dark/Gray - Gradient | unresolved |
| `FILL` | `6061:1351` | Other/Profile Colors/Dark/Green | unresolved |
| `FILL` | `6061:1382` | Other/Profile Colors/Dark/Green - Gradient | unresolved |
| `FILL` | `6061:1352` | Other/Profile Colors/Dark/Orange | unresolved |
| `FILL` | `6061:1381` | Other/Profile Colors/Dark/Orange - Gradient | unresolved |
| `FILL` | `6061:1356` | Other/Profile Colors/Dark/Pink | unresolved |
| `FILL` | `6061:1379` | Other/Profile Colors/Dark/Pink - Gradient | unresolved |
| `FILL` | `6061:1354` | Other/Profile Colors/Dark/Purple | unresolved |
| `FILL` | `6061:1384` | Other/Profile Colors/Dark/Purple - Gradient | unresolved |
| `FILL` | `6061:1353` | Other/Profile Colors/Dark/Red | unresolved |
| `FILL` | `6061:1385` | Other/Profile Colors/Dark/Red - Gradient | unresolved |
| `FILL` | `6130:2880` | Other/Profile Colors/Light/Blue | unresolved |
| `FILL` | `6130:2881` | Other/Profile Colors/Light/Blue - Gradient | unresolved |
| `FILL` | `6130:2874` | Other/Profile Colors/Light/Cyan | unresolved |
| `FILL` | `6130:2875` | Other/Profile Colors/Light/Cyan - Gradient | unresolved |
| `FILL` | `6130:2866` | Other/Profile Colors/Light/Gray | unresolved |
| `FILL` | `6130:2867` | Other/Profile Colors/Light/Gray - Gradient | unresolved |
| `FILL` | `6130:2872` | Other/Profile Colors/Light/Green | unresolved |
| `FILL` | `6130:2873` | Other/Profile Colors/Light/Green - Gradient | unresolved |
| `FILL` | `6130:2870` | Other/Profile Colors/Light/Orange | unresolved |
| `FILL` | `6130:2871` | Other/Profile Colors/Light/Orange - Gradient | unresolved |
| `FILL` | `6130:2868` | Other/Profile Colors/Light/Pink | unresolved |
| `FILL` | `6130:2869` | Other/Profile Colors/Light/Pink - Gradient | unresolved |
| `FILL` | `6130:2876` | Other/Profile Colors/Light/Purple | unresolved |
| `FILL` | `6130:2877` | Other/Profile Colors/Light/Purple - Gradient | unresolved |
| `FILL` | `6130:2878` | Other/Profile Colors/Light/Red | unresolved |
| `FILL` | `6130:2879` | Other/Profile Colors/Light/Red - Gradient | unresolved |
| `FILL` | `6022:884` | Separators/Non-opaque | unresolved |
| `FILL` | `6022:883` | Separators/Opaque | unresolved |
| `FILL` | `6022:885` | Vibrant Fills/Dark/Vibrant Primary | unresolved |
| `FILL` | `6022:886` | Vibrant Fills/Dark/Vibrant Secondary | unresolved |
| `FILL` | `6022:887` | Vibrant Fills/Dark/Vibrant Tertiary | unresolved |
| `FILL` | `6022:888` | Vibrant Fills/Light/Vibrant Primary | unresolved |
| `FILL` | `6022:889` | Vibrant Fills/Light/Vibrant Secondary | unresolved |
| `FILL` | `6022:890` | Vibrant Fills/Light/Vibrant Tertiary | unresolved |
| `FILL` | `6022:891` | Vibrant Labels/Dark/Vibrant Primary | unresolved |
| `FILL` | `6022:894` | Vibrant Labels/Dark/Vibrant Quaternary | unresolved |
| `FILL` | `6022:892` | Vibrant Labels/Dark/Vibrant Secondary | unresolved |
| `FILL` | `6022:893` | Vibrant Labels/Dark/Vibrant Tertiary | unresolved |
| `FILL` | `6022:895` | Vibrant Labels/Light/Vibrant Primary | unresolved |
| `FILL` | `6022:898` | Vibrant Labels/Light/Vibrant Quaternary | unresolved |
| `FILL` | `6022:896` | Vibrant Labels/Light/Vibrant Secondary | unresolved |
| `FILL` | `6022:897` | Vibrant Labels/Light/Vibrant Tertiary | unresolved |
| `GRID` | `293:3073` | Safe Area | unresolved |
| `GRID` | `293:3074` | Safe Area 2 | unresolved |
| `TEXT` | `6016:23452` | Body/Emphasized | unresolved |
| `TEXT` | `6023:1904` | Body/Emphasized | unresolved |
| `TEXT` | `6016:23454` | Body/Emphasized Italic | unresolved |
| `TEXT` | `6016:23453` | Body/Italic | unresolved |
| `TEXT` | `6016:23451` | Body/Regular | unresolved |
| `TEXT` | `6022:2430` | Body/Regular | unresolved |
| `TEXT` | `6800:16088` | Body/Regular | unresolved |
| `TEXT` | `6016:23456` | Callout/Emphasized | unresolved |
| `TEXT` | `6016:23458` | Callout/Emphasized Italic | unresolved |
| `TEXT` | `6016:23457` | Callout/Italic | unresolved |
| `TEXT` | `6016:23455` | Callout/Regular | unresolved |
| `TEXT` | `6016:23468` | Caption1/Emphasized | unresolved |
| `TEXT` | `6016:23470` | Caption1/Emphasized Italic | unresolved |
| `TEXT` | `6016:23469` | Caption1/Italic | unresolved |
| `TEXT` | `6016:23467` | Caption1/Regular | unresolved |
| `TEXT` | `6016:23472` | Caption2/Emphasized | unresolved |
| `TEXT` | `6016:23474` | Caption2/Emphasized Italic | unresolved |
| `TEXT` | `6016:23473` | Caption2/Italic | unresolved |
| `TEXT` | `6016:23471` | Caption2/Regular | unresolved |
| `TEXT` | `6211:5142` | Caption2/Regular | unresolved |
| `TEXT` | `6016:23464` | Footnote/Emphasized | unresolved |
| `TEXT` | `6016:23466` | Footnote/Emphasized Italic | unresolved |
| `TEXT` | `6016:23465` | Footnote/Italic | unresolved |
| `TEXT` | `6016:23463` | Footnote/Regular | unresolved |
| `TEXT` | `6016:23450` | Headline/Italic | unresolved |
| `TEXT` | `6016:23449` | Headline/Regular | unresolved |
| `TEXT` | `6023:1975` | Headline/Regular | unresolved |
| `TEXT` | `6036:4611` | Large Title/Emphasized | unresolved |
| `TEXT` | `6036:4610` | Large Title/Regular | unresolved |
| `TEXT` | `6016:23462` | Subheadline/Emphaized Italic | unresolved |
| `TEXT` | `6016:23460` | Subheadline/Emphasized | unresolved |
| `TEXT` | `6016:23461` | Subheadline/Italic | unresolved |
| `TEXT` | `6016:23459` | Subheadline/Regular | unresolved |
| `TEXT` | `6023:2011` | Subheadline/Regular | unresolved |
| `TEXT` | `6342:6473` | Symbols/12 | unresolved |
| `TEXT` | `6045:5832` | Symbols/16 | unresolved |
| `TEXT` | `6398:9396` | Symbols/18 | unresolved |
| `TEXT` | `6398:6865` | Symbols/20 | unresolved |
| `TEXT` | `6034:8824` | Symbols/22 | unresolved |
| `TEXT` | `6134:8793` | Symbols/24 | unresolved |
| `TEXT` | `6016:23444` | Title1/Emphasized | unresolved |
| `TEXT` | `6016:23443` | Title1/Regular | unresolved |
| `TEXT` | `6016:23446` | Title2/Emphasized | unresolved |
| `TEXT` | `6016:23445` | Title2/Regular | unresolved |
| `TEXT` | `6016:23448` | Title3/Emphasized | unresolved |
| `TEXT` | `6016:23447` | Title3/Regular | unresolved |

## System — `2944:26607`

Type: `CANVAS`; descendants: 36; hidden nodes: 2; screen candidates: 0; explicit export settings: 0. Render: `PENDING_EXPORT`.

### Top-level nodes

| ID | Name | Type | Size | Visible |
|---|---|---|---:|---|
| `790:2638` | Bezels | `COMPONENT_SET` | 502×974 | true |
| `6022:1921` | Status bar | `COMPONENT_SET` | 442×181 | true |
| `6022:1947` | Home Indicator | `COMPONENT_SET` | 440×119 | true |
| `6135:29533` | _Component Header | `INSTANCE` | 291×172 | true |

### Component sets and variant axes

| ID | Component set | Variants | Variant axes | Unparsed |
|---|---|---:|---|---:|
| `790:2638` | Bezels | 1 | Style: Iphone 17 pro | 0 |
| `6022:1921` | Status bar | 2 | Size: iPhone 16 Pro and 16 Max · iPhone 16 and 16 Plus | 0 |
| `6022:1947` | Home Indicator | 2 | Orientation: Landscape · Portrait | 0 |

### Render status

`PENDING_EXPORT`: no render for this page was present at generation time. Metadata remains indexed and can be linked to the render after export completes.

## Materials — `6016:23662`

Type: `CANVAS`; descendants: 256; hidden nodes: 5; screen candidates: 0; explicit export settings: 0. Render: `PENDING_EXPORT`.

### Top-level nodes

| ID | Name | Type | Size | Visible |
|---|---|---|---:|---|
| `6022:600` | _Materials | `COMPONENT_SET` | 620×140 | true |
| `6022:617` | _Materials/Mode Options | `COMPONENT_SET` | 620×540 | true |
| `6022:650` | Ultrathin - Dark | `FRAME` | 620×440 | true |
| `6022:669` | Thin - Dark | `FRAME` | 620×440 | true |
| `6022:688` | Regular (Default) - Dark | `FRAME` | 620×440 | true |
| `6022:709` | Thick - Dark | `FRAME` | 620×440 | true |
| `6022:730` | Ultrathin - Light | `FRAME` | 620×440 | true |
| `6022:749` | Thin - Light | `FRAME` | 620×440 | true |
| `6022:768` | Regular (Default) - Light | `FRAME` | 620×440 | true |
| `6022:789` | Thick - Light | `FRAME` | 620×440 | true |
| `6022:912` | Scroll Edge Effect - Hard | `COMPONENT_SET` | 240×460 | true |
| `6022:1563` | Liquid Glass - Large | `COMPONENT_SET` | 400×200 | true |
| `6022:1576` | Liquid Glass - Medium | `COMPONENT_SET` | 400×200 | true |
| `6022:1589` | Liquid Glass - Regular - Small | `COMPONENT_SET` | 168×168 | true |
| `6135:29521` | _Component Header | `INSTANCE` | 108×172 | true |
| `6135:29527` | _Component Header | `INSTANCE` | 332×172 | true |
| `6590:12337` | Liquid Glass - Clear/Light | `COMPONENT` | 160×160 | true |
| `6022:899` | Scroll Edge Effect - Soft | `COMPONENT_SET` | 240×900 | true |

### Component sets and variant axes

| ID | Component set | Variants | Variant axes | Unparsed |
|---|---|---:|---|---:|
| `6022:600` | _Materials | 5 | Style: Chrome · Regular · Thick · Thin · Ultrathin | 0 |
| `6022:617` | _Materials/Mode Options | 20 | Mode: Dark · IC - Dark · IC - Light · Light; Style: Chrome · Regular · Thick · Thin · Ultrathin | 0 |
| `6022:912` | Scroll Edge Effect - Hard | 2 | Edge: Bottom · Top | 0 |
| `6022:1563` | Liquid Glass - Large | 2 | Mode: Dark · Light | 0 |
| `6022:1576` | Liquid Glass - Medium | 2 | Mode: Dark · Light | 0 |
| `6022:1589` | Liquid Glass - Regular - Small | 4 | Mode: Dark · Light; State: Default · Preferred | 0 |
| `6022:899` | Scroll Edge Effect - Soft | 4 | Edge: Bottom · Leading · Top · Trailing | 0 |

### Render status

`PENDING_EXPORT`: no render for this page was present at generation time. Metadata remains indexed and can be linked to the render after export completes.

## Backgrounds — `65:2478`

Type: `CANVAS`; descendants: 65; hidden nodes: 8; screen candidates: 0; explicit export settings: 0. Render: `PENDING_EXPORT`.

### Top-level nodes

| ID | Name | Type | Size | Visible |
|---|---|---|---:|---|
| `198:202` | Backgrounds | `COMPONENT_SET` | 1104×2048 | true |
| `1917:9817` | Patterns | `COMPONENT_SET` | 5980×1684 | true |
| `6135:29467` | _Component Header | `INSTANCE` | 226×172 | true |
| `6135:29473` | _Component Header | `INSTANCE` | 440×172 | true |

### Component sets and variant axes

| ID | Component set | Variants | Variant axes | Unparsed |
|---|---|---:|---|---:|
| `198:202` | Backgrounds | 4 | Theme: Dark · Light; Type: Default · Image | 0 |
| `1917:9817` | Patterns | 20 | Background: Animals · Cats In Space · Christmas · Love · Magic · Math · New Year · Night Life · Paris · Pony · Rich · Sea Life · Snowflakes · Star Wars · Sweets · Toys · Video Games · Wedding · Witch Magic · Zoo | 0 |

### Render status

`PENDING_EXPORT`: no render for this page was present at generation time. Metadata remains indexed and can be linked to the render after export completes.

## Buttons — `2944:26349`

Type: `CANVAS`; descendants: 79; hidden nodes: 12; screen candidates: 0; explicit export settings: 0. Render: `PENDING_EXPORT`.

### Top-level nodes

| ID | Name | Type | Size | Visible |
|---|---|---|---:|---|
| `6022:2837` | _Label - Text - Default | `COMPONENT_SET` | 150×132 | true |
| `6022:2860` | _Label - Text - Preferred | `COMPONENT_SET` | 150×132 | true |
| `6022:2872` | _Label - Symbol - Default | `COMPONENT_SET` | 110×132 | true |
| `6022:2882` | _Label - Symbol - Preferred | `COMPONENT_SET` | 110×132 | true |
| `6023:1580` | Button - Liquid Glass - Text | `COMPONENT_SET` | 125×156 | true |
| `6023:1765` | Button - Liquid Glass - Symbol | `COMPONENT_SET` | 88×156 | true |
| `6135:29559` | _Component Header | `INSTANCE` | 312×172 | true |

### Component sets and variant axes

| ID | Component set | Variants | Variant axes | Unparsed |
|---|---|---:|---|---:|
| `6022:2837` | _Label - Text - Default | 4 | Mode: Dark · Light; State: Default · Disabled | 0 |
| `6022:2860` | _Label - Text - Preferred | 4 | Mode: Dark · Light; State: Default · Disabled | 0 |
| `6022:2872` | _Label - Symbol - Default | 4 | Mode: Dark · Light; State: Default · Disabled | 0 |
| `6022:2882` | _Label - Symbol - Preferred | 4 | Mode: Dark · Light; State: Default · Disabled | 0 |
| `6023:1580` | Button - Liquid Glass - Text | 2 | Tinted: False · True | 0 |
| `6023:1765` | Button - Liquid Glass - Symbol | 2 | Tinted: False · True | 0 |

### Render status

`PENDING_EXPORT`: no render for this page was present at generation time. Metadata remains indexed and can be linked to the render after export completes.

## Folders — `2944:26351`

Type: `CANVAS`; descendants: 61; hidden nodes: 12; screen candidates: 0; explicit export settings: 0. Render: `PENDING_EXPORT`.

### Top-level nodes

| ID | Name | Type | Size | Visible |
|---|---|---|---:|---|
| `5:1136` | _Folder | `COMPONENT_SET` | 103×115 | true |
| `5:1141` | Folders | `COMPONENT` | 225×41 | true |
| `6135:29566` | _Component Header | `INSTANCE` | 299×172 | true |
| `6618:16560` | Sub Folders | `COMPONENT` | 204×29 | true |
| `6618:16546` | _Sub Folder | `COMPONENT_SET` | 104×118 | true |

### Component sets and variant axes

| ID | Component set | Variants | Variant axes | Unparsed |
|---|---|---:|---|---:|
| `5:1136` | _Folder | 2 | Selected: False · True | 0 |
| `6618:16546` | _Sub Folder | 2 | Selected: False · True | 0 |

### Render status

`PENDING_EXPORT`: no render for this page was present at generation time. Metadata remains indexed and can be linked to the render after export completes.

## Lists — `2944:26345`

Type: `CANVAS`; descendants: 572; hidden nodes: 99; screen candidates: 0; explicit export settings: 0. Render: `PENDING_EXPORT`.

### Top-level nodes

| ID | Name | Type | Size | Visible |
|---|---|---|---:|---|
| `6023:2012` | _Separator | `COMPONENT_SET` | 410×62 | true |
| `6023:2015` | _Swipe Actions/Large | `COMPONENT` | 52×52 | true |
| `6023:2017` | _Swipe Actions/Small | `COMPONENT` | 50×68 | true |
| `6023:2021` | _Edit Buttons/Light | `COMPONENT_SET` | 70×188 | true |
| `6023:2033` | _Images/Regular | `COMPONENT_SET` | 100×362 | true |
| `6023:2040` | _Images/Tall | `COMPONENT_SET` | 110×374 | true |
| `6023:2047` | _Trailing | `COMPONENT_SET` | 238×292 | true |
| `6023:2073` | _Grabber | `COMPONENT` | 34×25 | true |
| `6023:2077` | Row - Button | `COMPONENT_SET` | 340×236 | true |
| `6023:2087` | _Header Trailing Accessories | `COMPONENT_SET` | 294×84 | true |
| `6023:2101` | Row | `COMPONENT_SET` | 340×160 | true |
| `6023:2156` | Index Bar | `COMPONENT` | 16×700 | true |
| `6023:2183` | Row with Swipe Actions | `COMPONENT_SET` | 859×278 | true |
| `6023:2236` | Header | `COMPONENT_SET` | 440×208 | true |
| `6024:100` | Grouped Table Footer | `COMPONENT` | 300×32 | true |
| `6024:99` | Section Title | `COMPONENT` | 300×39 | true |
| `6026:2360` | _Message | `COMPONENT_SET` | 264×300 | true |
| `6027:251` | Row - Chats | `COMPONENT_SET` | 442×216 | true |
| `6045:6785` | Hint | `INSTANCE` | 256×60 | true |
| `6135:29578` | _Component Header | `INSTANCE` | 220×172 | true |
| `6423:10050` | Horizontal Row | `COMPONENT` | 78×79 | true |

### Component sets and variant axes

| ID | Component set | Variants | Variant axes | Unparsed |
|---|---|---:|---|---:|
| `6023:2012` | _Separator | 2 | Mode: Dark · Light | 0 |
| `6023:2021` | _Edit Buttons/Light | 4 | State: Add · Remove · Selected · Unselected | 0 |
| `6023:2033` | _Images/Regular | 6 | Type: Avatar · Circular · Emoji · Fill · Rounded · Symbol | 0 |
| `6023:2040` | _Images/Tall | 5 | Type: Avatar · Circular · Fill · Rounded · Symbol | 0 |
| `6023:2047` | _Trailing | 6 | Type: Button · Default · Disclosure · Pop-up · Stepper · Toggle | 0 |
| `6023:2077` | Row - Button | 3 | Value: Default · Destructive · Disabled | 0 |
| `6023:2087` | _Header Trailing Accessories | 4 | Type: Action · Button · Disclosure Open · Image | 0 |
| `6023:2101` | Row | 2 | Height: Regular · Tall | 0 |
| `6023:2183` | Row with Swipe Actions | 6 | Height: Chats · Regular · Tall; Swipe: Left · Right | 0 |
| `6023:2236` | Header | 3 | Type: Extra Prominent · Nested · Prominent | 0 |
| `6026:2360` | _Message | 7 | Type: Album · Default · Photo · Sticker · Video · Video Message · Voice Message | 0 |
| `6027:251` | Row - Chats | 2 | Type: Default · Group | 0 |

### Render status

`PENDING_EXPORT`: no render for this page was present at generation time. Metadata remains indexed and can be linked to the render after export completes.

## Messages — `2944:26353`

Type: `CANVAS`; descendants: 4197; hidden nodes: 634; screen candidates: 0; explicit export settings: 0. Render: `PENDING_EXPORT`.

### Top-level nodes

| ID | Name | Type | Size | Visible |
|---|---|---|---:|---|
| `6133:11727` | Message | `COMPONENT_SET` | 442×706 | true |
| `6135:29584` | _Component Header | `INSTANCE` | 372×172 | true |
| `6771:7156` | Message | `COMPONENT_SET` | 864×2301 | true |
| `6784:4578` | Messages Type | `SECTION` | 780×2518 | true |
| `6787:18316` | Backgrounds | `SECTION` | 620×988 | true |
| `6785:4615` | Messages Accessories | `SECTION` | 474×2006 | true |
| `6785:4922` | Other | `SECTION` | 640×1146 | true |

### Component sets and variant axes

| ID | Component set | Variants | Variant axes | Unparsed |
|---|---|---:|---|---:|
| `6133:11727` | Message | 4 | Type: Capsule · Default · Gift · Greeting | 0 |
| `6771:7156` | Message | 24 | Message Type: Call · Contact · File · Map · Media · Message + Caption Above · Message + Caption Bottom · Poll · Sticker - Emoji · Text · Video · Voice; Sender: False · True | 0 |
| `2027:11046` | _Map Message | 2 | Mode: Dark · Light | 0 |
| `6121:6093` | _Voice Message | 3 | Lenght: Large · Medium · Short | 0 |
| `6123:6217` | _File Message | 3 | Type: Audio · Default · Media | 0 |
| `6130:16901` | Media Message | 2 | Type: Photo · Video | 0 |
| `6133:18080` | _Sticker/Emoji | 2 | Type: Emoji · Sticker | 0 |
| `6775:2797` | Poll Row | 4 | Results: False · True; Selected: False · True | 0 |
| `6775:15945` | Poll | 2 | Type: Default · Results | 0 |
| `6414:6638` | _Bubble Background | 16 | Mode: Dark · Light; Sender: False · True; Type: Bottom · Mid · Single · Top | 0 |
| `6782:13300` | _Fill | 2 | Mode: Dark · Light | 0 |
| `6782:13302` | _Backing | 6 | Mode: Dark · Light; Type: Accent · Default · Vibrant | 0 |
| `6131:1526` | _Link Preview | 2 | Type: Channel · Default | 0 |
| `6131:1169` | _Message Reply | 3 | Type: Default · Media · Video Message | 0 |
| `6619:24549` | _Role | 3 | Type: Admin · Default · Owner | 0 |
| `6131:3079` | Reaction | 9 | Liked: False · True; Recipter: False · True; Type: Counter · Default · Stars | 0 |
| `6133:13671` | _Comments | 2 | Type: Default · Video Messages | 0 |
| `6414:6629` | _Time | 2 | Media: False · True | 0 |
| `6258:7805` | _Greeting | 2 | Type: Bot · Default | 0 |
| `6758:6094` | Message Gift | 2 | Type: Default · Other | 0 |

### Render status

`PENDING_EXPORT`: no render for this page was present at generation time. Metadata remains indexed and can be linked to the render after export completes.

## Menus — `6211:4842`

Type: `CANVAS`; descendants: 642; hidden nodes: 127; screen candidates: 0; explicit export settings: 0. Render: `PENDING_EXPORT`.

### Top-level nodes

| ID | Name | Type | Size | Visible |
|---|---|---|---:|---|
| `6211:5241` | _Edit Menu Item | `COMPONENT_SET` | 230×96 | true |
| `6211:5254` | Edit Menu | `COMPONENT_SET` | 1070×90 | true |
| `6211:5275` | _Shortcuts | `COMPONENT` | 29×20 | true |
| `6211:5281` | Separator - iPhone | `COMPONENT_SET` | 200×102 | true |
| `6211:5286` | Section Title - iPhone | `COMPONENT_SET` | 200×118 | true |
| `6211:5291` | Items - iPhone | `COMPONENT_SET` | 1160×680 | true |
| `6211:5568` | Quick Action - iPhone | `COMPONENT_SET` | 400×90 | true |
| `6211:5585` | Menu - iPhone | `COMPONENT_SET` | 540×620 | true |
| `6794:19765` | _Component Header | `INSTANCE` | 285×172 | true |

### Component sets and variant axes

| ID | Component set | Variants | Variant axes | Unparsed |
|---|---|---:|---|---:|
| `6211:5241` | _Edit Menu Item | 4 | Mode: Dark · Light; State: Default · Destructive | 0 |
| `6211:5254` | Edit Menu | 2 | Mode: Dark · Light | 0 |
| `6211:5281` | Separator - iPhone | 2 | Mode: Dark · Light | 0 |
| `6211:5286` | Section Title - iPhone | 2 | Mode: Dark · Light | 0 |
| `6211:5291` | Items - iPhone | 36 | Menu has Toggles: False · True; Mode: Dark · Light; State: Default · Destructive · Disabled; Type: Action · Submenu · Submenu Open | 0 |
| `6211:5568` | Quick Action - iPhone | 4 | Destructive: False · True; Mode: Dark · Light | 0 |
| `6211:5585` | Menu - iPhone | 2 | Mode: Dark · Light | 0 |

### Render status

`PENDING_EXPORT`: no render for this page was present at generation time. Metadata remains indexed and can be linked to the render after export completes.

## Sheets — `6211:4913`

Type: `CANVAS`; descendants: 2068; hidden nodes: 221; screen candidates: 25; explicit export settings: 0. Render: `PENDING_EXPORT`.

### Top-level nodes

| ID | Name | Type | Size | Visible |
|---|---|---|---:|---|
| `6211:5038` | Overlay | `COMPONENT_SET` | 140×260 | true |
| `6211:5041` | Sheet - Full Screen | `COMPONENT_SET` | 890×890 | true |
| `6211:5049` | Sheet - Inspector | `COMPONENT` | 402×387 | true |
| `6595:18524` | Sheet - Gift | `COMPONENT_SET` | 1250×1420 | true |
| `6601:18913` | _Table Row | `COMPONENT_SET` | 240×142 | true |
| `6607:8348` | _Table | `COMPONENT_SET` | 776×335 | true |
| `6612:21397` | _Craft Slider | `COMPONENT_SET` | 88×156 | true |
| `6617:4809` | _Craft Gift | `COMPONENT_SET` | 112×204 | true |
| `6619:11565` | Send Gift Card | `COMPONENT_SET` | 428×225 | true |
| `6794:19547` | _Component Header | `INSTANCE` | 271×172 | true |
| `6971:30050` | Media Player | `COMPONENT_SET` | 864×914 | true |
| `6971:30606` | Sheet - Bot | `COMPONENT_SET` | 864×892 | true |
| `6342:11890` | Attach Sheet Content | `COMPONENT` | 402×842 | true |
| `7016:15909` | Sheet - Attach | `COMPONENT_SET` | 864×914 | true |

### Component sets and variant axes

| ID | Component set | Variants | Variant axes | Unparsed |
|---|---|---:|---|---:|
| `6211:5038` | Overlay | 2 | Mode: Dark · Light | 0 |
| `6211:5041` | Sheet - Full Screen | 2 | Stacked: False · True | 0 |
| `6595:18524` | Sheet - Gift | 5 | Owner: False · True; Type: Craft · Default · Other | 0 |
| `6601:18913` | _Table Row | 2 | Show Fill: False · True | 0 |
| `6607:8348` | _Table | 2 | Type: Default · Other | 0 |
| `6612:21397` | _Craft Slider | 2 | Type: Backdrop · Symbol | 0 |
| `6617:4809` | _Craft Gift | 2 | Type: Default · New | 0 |
| `6619:11565` | Send Gift Card | 3 | Property 1: Default · Variant2 · Variant3 | 0 |
| `6971:30050` | Media Player | 2 | Type: Photo · Video | 0 |
| `6971:30606` | Sheet - Bot | 2 | Type: App · Web | 0 |
| `7016:15909` | Sheet - Attach | 2 | Type: Inspector · Stacked | 0 |

### Render status

`PENDING_EXPORT`: no render for this page was present at generation time. Metadata remains indexed and can be linked to the render after export completes.

## Tab Bars — `2944:26350`

Type: `CANVAS`; descendants: 208; hidden nodes: 2; screen candidates: 0; explicit export settings: 0. Render: `PENDING_EXPORT`.

### Top-level nodes

| ID | Name | Type | Size | Visible |
|---|---|---|---:|---|
| `6028:1987` | Tab Bar | `COMPONENT_SET` | 443×1122.5 | true |
| `6028:2108` | _Tab Bar Button - Search | `COMPONENT_SET` | 160×164 | true |
| `6028:2119` | _Tab Bar Button - Text | `COMPONENT_SET` | 200×164 | true |
| `6424:11384` | Tabs | `COMPONENT` | 402×84 | true |
| `6135:29597` | _Component Header | `INSTANCE` | 322×172 | true |

### Component sets and variant axes

| ID | Component set | Variants | Variant axes | Unparsed |
|---|---|---:|---|---:|
| `6028:1987` | Tab Bar | 9 | Separate Search: False · True; Tabs: 2 · 3 · 4 · 5 · 5+ | 0 |
| `6028:2108` | _Tab Bar Button - Search | 4 | Mode: Dark · Light; State: Default · Selected | 0 |
| `6028:2119` | _Tab Bar Button - Text | 4 | Mode: Dark · Light; State: Default · Selected | 0 |

### Render status

`PENDING_EXPORT`: no render for this page was present at generation time. Metadata remains indexed and can be linked to the render after export completes.

## Toolbars — `2944:26347`

Type: `CANVAS`; descendants: 2818; hidden nodes: 126; screen candidates: 10; explicit export settings: 0. Render: `PENDING_EXPORT`.

### Top-level nodes

| ID | Name | Type | Size | Visible |
|---|---|---|---:|---|
| `6033:3270` | _Button - Text - BG Context=Bright | `COMPONENT_SET` | 174×244 | true |
| `6033:3279` | _Button - Symbol | `COMPONENT_SET` | 132×244 | true |
| `6033:6413` | _Button - Bottom | `COMPONENT_SET` | 184×428 | true |
| `6033:6563` | _Search - Bottom | `COMPONENT_SET` | 440×240 | true |
| `6033:7854` | Toolbar - Bottom | `COMPONENT_SET` | 442×414 | true |
| `6035:2423` | Write Bar | `COMPONENT_SET` | 440×648 | true |
| `6036:778` | _Write Bar - Reply | `COMPONENT_SET` | 240×428 | true |
| `6036:3334` | _Button - Back | `COMPONENT_SET` | 132×132 | true |
| `6036:3342` | _Button - Top | `COMPONENT_SET` | 228×564 | true |
| `6036:3685` | _Search - Top | `COMPONENT_SET` | 450×230 | true |
| `6036:4375` | Toobar - Top | `COMPONENT_SET` | 442×461 | true |
| `6036:5490` | _Buttons - Top - Sheets | `COMPONENT_SET` | 150×154 | true |
| `6036:5540` | Toobar - Top - Sheet | `COMPONENT_SET` | 442×566 | true |
| `6041:1607` | _Story | `COMPONENT_SET` | 348×173 | true |
| `6041:4663` | Toobar - Top - Chats | `COMPONENT_SET` | 442×265 | true |
| `6045:10062` | Toobar - Top - Settings | `COMPONENT_SET` | 442×1158 | true |
| `6064:8151` | _Profile ToolBar Button | `COMPONENT_SET` | 88×240 | true |
| `6064:8770` | Toobar - Top - Profile | `COMPONENT_SET` | 442×1519 | true |
| `6078:7330` | Story | `COMPONENT` | 133.33334350585938×163.40853881835938 | true |
| `6135:29610` | _Component Header | `INSTANCE` | 333×172 | true |
| `6258:14206` | _Action | `COMPONENT` | 100×42 | true |
| `6302:6529` | Action Bar | `COMPONENT` | 402×162 | true |
| `6342:6513` | Under Toolbar Items | `COMPONENT_SET` | 408×211 | true |
| `6342:8596` | _Under ToolBar | `COMPONENT` | 368×131 | true |
| `6426:20317` | _Stickers Option | `COMPONENT_SET` | 216×69 | true |
| `6438:20564` | Sticker | `COMPONENT_SET` | 192×106 | true |
| `6438:20727` | GIFs Emoji Stickers Selector | `COMPONENT_SET` | 1283×798 | true |
| `6474:3008` | _Search Bar | `COMPONENT_SET` | 814×76 | true |
| `6474:4080` | _Emoji | `COMPONENT_SET` | 179×73 | true |
| `6479:13942` | _Bot Button | `COMPONENT_SET` | 122×144 | true |
| `6791:6337` | _Page control | `COMPONENT_SET` | 1110×510 | true |
| `6791:6636` | _Page Dots | `COMPONENT_SET` | 70×70 | true |
| `6793:20439` | _Write Bar | `COMPONENT_SET` | 560×82 | true |
| `6794:12736` | _Title - Large Title | `COMPONENT_SET` | 109×141 | true |
| `6794:12741` | _Title - Body | `COMPONENT_SET` | 76×102 | true |
| `6795:1154` | _Title - Title 1 | `COMPONENT_SET` | 100×123 | true |
| `6794:12746` | _Title - Subheadline | `COMPONENT_SET` | 72×98 | true |
| `6794:12751` | _Subtitle - Subheadline | `COMPONENT_SET` | 95×100 | true |
| `6794:12756` | _Subtitle - Caption | `COMPONENT_SET` | 86×84 | true |
| `6794:12761` | Grabber | `COMPONENT_SET` | 76×65 | true |
| `6791:9838` | _Action Fill | `COMPONENT_SET` | 260×140 | true |
| `6794:22891` | _Profile Color | `COMPONENT_SET` | 260×2060 | true |
| `6799:7203` | _Profile ToolBar Button BG | `COMPONENT_SET` | 260×140 | true |

### Component sets and variant axes

| ID | Component set | Variants | Variant axes | Unparsed |
|---|---|---:|---|---:|
| `6033:3270` | _Button - Text - BG Context=Bright | 8 | Mode: Dark · Light; State: Default · Disabled · Preferred · Tinted | 0 |
| `6033:3279` | _Button - Symbol | 8 | Mode: Dark · Light; State: Default · Disabled · Preferred · Tinted | 0 |
| `6033:6413` | _Button - Bottom | 6 | State: 1 Symbol · 2 Symbol · 3 Symbol · Symbol Primary · Text · Text - Primary | 0 |
| `6033:6563` | _Search - Bottom | 6 | Mode: Dark · Light; State: Placeholder · Typing · Value | 0 |
| `6033:7854` | Toolbar - Bottom | 4 | Type: Default · Search · Search + Leading Item · Search + Trailing Item | 0 |
| `6035:2423` | Write Bar | 6 | Type: Button · Channels · Idle · Typing · Video Message · Voice Message | 0 |
| `6036:778` | _Write Bar - Reply | 6 | Type: Call · Photo · Sticker · Text Message · Video Message · Voice Message | 0 |
| `6036:3334` | _Button - Back | 4 | Mode: Dark · Light; State: Default · Disabled | 0 |
| `6036:3342` | _Button - Top | 8 | Type: 1 Symbol · 2 Symbol · 3 Symbol · 4 Symbol · Back · Symbol Primary · Text · Text - Primary | 0 |
| `6036:3685` | _Search - Top | 6 | Mode: Dark · Light; State: Placeholder · Typing · Value | 0 |
| `6036:4375` | Toobar - Top | 5 | Style: Compact Large · Default · Large Title · Title 2 Line · Title 2 Line Left | 0 |
| `6036:5490` | _Buttons - Top - Sheets | 4 | Mode: Dark · Light; State: Default · Preferred | 0 |
| `6036:5540` | Toobar - Top - Sheet | 5 | Style: Compact Large · Default · Large Title · Title 2 Line · Title 2 Line Left | 0 |
| `6041:1607` | _Story | 7 | Expaned: False · True; Type: Default · LIVE · My Story · Watched | 0 |
| `6041:4663` | Toobar - Top - Chats | 2 | Type: Default · Stories Expanded | 0 |
| `6045:10062` | Toobar - Top - Settings | 4 | Type: Default · Expanded · Profile Color · Verbed | 0 |
| `6064:8151` | _Profile ToolBar Button | 3 | Type: Chrome · Thin · Ultathin | 0 |
| `6064:8770` | Toobar - Top - Profile | 6 | Type: Default · Edit · Expanded · In Chat · Profile Color · Scroll | 0 |
| `6342:6513` | Under Toolbar Items | 3 | Type: Live Location · Music · Pinned Messages | 0 |
| `6426:20317` | _Stickers Option | 4 | Selected: False · True; Type: Media · Symbol | 0 |
| `6438:20564` | Sticker | 2 | Type: Create · Default | 0 |
| `6438:20727` | GIFs Emoji Stickers Selector | 3 | Type: Emoji · GIFs · Stickers | 0 |
| `6474:3008` | _Search Bar | 2 | Mode: Dark · Light | 0 |
| `6474:4080` | _Emoji | 3 | Type: Animated · Custom · Emoji | 0 |
| `6479:13942` | _Bot Button | 2 | Expanded: False · True | 0 |
| `6791:6337` | _Page control | 35 | Dots: 2 · 3 · 4 · 5 · 6 · 7 · 8+; Selection: 1 · 2 · 3 · 4 · 5 · 6 · 7 · 8 | 0 |
| `6791:6636` | _Page Dots | 4 | Mode: Dark,Selected=False · Dark,Selected=True · Light,Selected=False · Light,Selected=True | 0 |
| `6793:20439` | _Write Bar | 2 | Mode: Dark · Light | 0 |
| `6794:12736` | _Title - Large Title | 2 | Mode: Dark · Light | 0 |
| `6794:12741` | _Title - Body | 2 | Mode: Dark · Light | 0 |
| `6795:1154` | _Title - Title 1 | 2 | Mode: Dark · Light | 0 |
| `6794:12746` | _Title - Subheadline | 2 | Mode: Dark · Light | 0 |
| `6794:12751` | _Subtitle - Subheadline | 2 | Mode: Dark · Light | 0 |
| `6794:12756` | _Subtitle - Caption | 2 | Mode: Dark · Light | 0 |
| `6794:12761` | Grabber | 2 | Mode: Dark · Light | 0 |
| `6791:9838` | _Action Fill | 2 | Mode: Dark · Light | 0 |
| `6794:22891` | _Profile Color | 34 | Mode: Dark · Light; Type: Blue · Blue Gradient · Cyan · Cyan Gradient · Gift · Gray · Gray Gradient · Green · Green Gradient · Orange · Orange Gradient · Pink · Pink Gradient · Purple · Purple Gradient · Red · Red - Gradient | 0 |
| `6799:7203` | _Profile ToolBar Button BG | 2 | Mode: Dark · Light | 0 |

### Render status

`PENDING_EXPORT`: no render for this page was present at generation time. Metadata remains indexed and can be linked to the render after export completes.

## Provenance and limitations

- Page/node geometry and hierarchy: `index/nodes.json` and `index/children-by-parent.json`.
- Published component/component-set metadata: `raw/components.json` and `raw/componentSets.json`.
- Published styles: `raw/styles.json`.
- Variable alias bindings and file metadata: `raw/file.json`.
- Variant axes are parsed only from exact `Axis=Value` segments; every unparsed variant is counted in JSON.
- Missing variable definitions and missing renders are marked unavailable/pending rather than guessed.
