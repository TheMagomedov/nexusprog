# Offline Figma handoff validation

Checkpoint: 2026-07-18T16:05:32Z  
Handoff root: `/Users/amirmagomedov/Desktop/NexusFigmaHandoff`  
Scope: read-only validation of the available `raw/*.json` and `index/*.json`.

## Checkpoint status

`STRUCTURAL_JSON_VALID_WITH_WARNINGS`

All eight available JSON files are syntactically valid, the flattened node index exactly matches the raw document tree, and page/parent/component/style references are internally consistent. The complete handoff must **not** be marked finished yet:

- binary export created new PNG files while validation was running;
- at the checkpoint only 8 PNG files existed for 246 heuristic screen candidates;
- screen SVG/PDF, component exports, image fills and manifests were still empty;
- process inspection was denied by the sandbox, so exporter termination could not be confirmed;
- `index/export-groups.json.sections` is empty although the node index contains 5 `SECTION` nodes.

The structural JSON files remained unchanged across a three-second size/mtime sample. This proves checkpoint stability only, not final export completion.

## JSON validity

| File | Bytes | Parse result |
| --- | ---: | --- |
| `raw/file.json` | 388,675,618 | PASS — streaming parse to EOF |
| `raw/components.json` | 421,321 | PASS |
| `raw/componentSets.json` | 64,873 | PASS |
| `raw/styles.json` | 44,095 | PASS |
| `index/pages.json` | 2,675 | PASS |
| `index/nodes.json` | 24,704,830 | PASS |
| `index/children-by-parent.json` | 2,751,322 | PASS |
| `index/export-groups.json` | 1,418,512 | PASS |

## Confirmed counts

| Entity | Count | Meaning |
| --- | ---: | --- |
| Pages / `CANVAS` nodes | 33 | Raw tree, pages index and nodes index agree |
| All document nodes | 49,770 | Includes the `DOCUMENT` root |
| Parent→child edges | 49,769 | Exactly one for every non-root node |
| Screen candidates | 246 | Exporter heuristic; not a curated production-screen count |
| Local `COMPONENT` nodes | 2,008 | Matches `export-groups.components` |
| Component metadata entries | 2,067 | 56 remote plus 3 unresolved metadata-only entries beyond local nodes |
| Local `COMPONENT_SET` nodes | 362 | Matches `export-groups.component_sets` |
| Component-set metadata entries | 398 | 33 remote plus 3 unresolved metadata-only entries beyond local nodes |
| `SECTION` nodes | 5 | Not present in the sections export group |
| Style metadata entries | 236 | 188 FILL, 46 TEXT, 2 GRID |
| Unique referenced style IDs | 100 | All resolve in `raw/styles.json` |
| Instance component references | 15,369 | All resolve in `raw/components.json` |

Node type distribution:

| Type | Count |
| --- | ---: |
| DOCUMENT | 1 |
| CANVAS | 33 |
| FRAME | 12,310 |
| TEXT | 10,207 |
| INSTANCE | 15,369 |
| VECTOR | 5,019 |
| RECTANGLE | 3,133 |
| SLOT | 317 |
| BOOLEAN_OPERATION | 533 |
| ELLIPSE | 410 |
| GROUP | 63 |
| COMPONENT_SET | 362 |
| COMPONENT | 2,008 |
| SECTION | 5 |

## Cover confirmation

Node/page `2:4` is confirmed as:

- name: `Cover` with the leading Figma symbol preserved in raw/index data;
- type: `CANVAS`;
- parent: document root `0:0`;
- indexed direct children: 3;
- declared `childCount`: 3;
- `is_screen_candidate`: false.

The page contains 24 nested frames selected by the current screen heuristic. This is direct evidence that `screen candidates = 246` cannot be treated as `production screens = 246` without classification.

## Schema keys

### `raw/file.json`

Top-level keys:

`componentSets`, `components`, `document`, `editorType`, `lastModified`, `linkAccess`, `name`, `role`, `schemaVersion`, `styles`, `thumbnailUrl`, `version`.

`schemaVersion` is `0`.

### `index/pages.json`

Every row has exactly:

`childCount`, `id`, `name`.

### `index/nodes.json`

Every row has exactly:

`absolute_bounds`, `component_id`, `depth`, `export_settings`, `height`, `id`, `is_screen_candidate`, `name`, `page_id`, `page_name`, `parent_id`, `type`, `visible`, `width`.

### `index/children-by-parent.json`

- top-level type: object keyed by parent node ID;
- 23,417 parent entries;
- every value is a flat array of child node IDs.

### `index/export-groups.json`

Top-level keys and counts:

- `screens`: 246;
- `components`: 2,008;
- `component_sets`: 362;
- `sections`: 0.

Rows in the first three groups use the same schema as `index/nodes.json`.

### Metadata maps

- `raw/components.json`: object keyed by component ID; values contain `key`, `name`, `description`, `documentationLinks`, optional `remote`, optional `componentSetId`.
- `raw/componentSets.json`: object keyed by component-set ID; values contain `key`, `name`, `description`, and either `documentationLinks` or `remote` depending on source metadata.
- `raw/styles.json`: object keyed by style ID; every value contains `key`, `name`, `description`, `remote`, `styleType`.

The three extracted metadata files exactly match their corresponding top-level maps inside `raw/file.json`: 2,067 components, 398 component sets and 236 styles, with zero missing or extra IDs.

## Reference integrity

All of the following checks passed with zero errors:

- page index rows missing a `CANVAS` node;
- `CANVAS` nodes missing a page index row;
- node `page_id` references missing a page;
- node `page_name` disagreement with the page index;
- node `parent_id` references missing a node;
- self-parent references;
- parent keys missing from the node index;
- child IDs missing from the node index;
- duplicate child within one parent;
- child referenced by multiple parents;
- `node.parent_id` disagreement with `children-by-parent`;
- non-root node absent from the edge index;
- child depth not equal to parent depth + 1;
- page-boundary disagreement along an edge;
- local component/component-set node missing metadata;
- component `componentSetId` missing its target;
- instance `component_id` missing component metadata;
- referenced style ID missing style metadata;
- missing/extra screen, component or component-set ID in export groups.

All 33 page `childCount` values agree with `children-by-parent`; together they declare and index 259 top-level page children.

## Duplicate IDs

| Namespace | Duplicate groups |
| --- | ---: |
| Raw document node IDs | 0 |
| `index/nodes.json` IDs | 0 |
| `index/pages.json` IDs | 0 |
| Component metadata IDs | 0 |
| Component-set metadata IDs | 0 |
| Style metadata IDs | 0 |

Raw document node scan found 49,770 total IDs and 49,770 unique IDs.

## Warnings and unresolved items

### HOFF-W001 — sections export group incomplete

`index/nodes.json` contains 5 nodes with `type = SECTION`, while `index/export-groups.json.sections` contains 0 rows. The five section IDs are therefore absent from that group. This does not corrupt the node graph, but the group cannot be called complete.

### HOFF-W002 — screen count is heuristic

All 246 screen-group rows exactly match `is_screen_candidate = true`, but candidates occur at depths 2–7 and include nested frames such as content areas, sheets, backgrounds and component internals. Candidate depths:

- depth 2: 59;
- depth 3: 57;
- depth 4: 70;
- depth 5: 48;
- depth 6: 7;
- depth 7: 5.

Production-screen count remains `UNCLASSIFIED`; do not use 246 as a Definition-of-Done denominator.

### HOFF-W003 — six non-remote metadata-only records

Three component metadata IDs have no local `COMPONENT` node and no explicit `remote = true`:

- `6798:13933` — `Mode=Light`;
- `6022:1609` — `State=Default`;
- `1852:9500` — `Gradient=Custom`.

Three component-set metadata IDs have no local `COMPONENT_SET` node and no explicit `remote = true`:

- `6798:13934` — `FIjndknsa dsa`;
- `6022:1602` — `Liquid Glass - Small (BG Context = Dim)`;
- `1695:40140` — `BG Gradients`.

No instance or component-set link is broken by these records. They should be classified as detached/deleted/library metadata before final manifest publication.

### HOFF-W004 — export still incomplete at checkpoint

Observed artifact counts at checkpoint:

| Directory/class | Files |
| --- | ---: |
| `screens/png` | 8 |
| `screens/svg` | 0 |
| `screens/pdf` | 0 |
| `components/*` | 0 |
| `assets/*` | 0 |
| `manifests/*` | 0 |

New PNG artifacts appeared after the initial directory read, so the export was active during this validation even though a later three-second sample was stable.

## Safe consumer decision

- Structural discovery/index consumers may use this checkpoint after honoring HOFF-W001–W003.
- Screenshot/component/asset consumers must wait for a final manifest or a subsequent stable completed checkpoint.
- Production screen classification and Figma parity work remain separate from the exporter’s `is_screen_candidate` heuristic.

