#!/usr/bin/env python3
"""Generate original, character-free system animation replacements.

The default writes reviewable JSON/TGS files and a manifest to /tmp only.
Use --apply explicitly to also replace the listed native bundle resources.
Canvas dimensions, frame rate and in/out points come from each existing asset.
All icons are fully recognizable at the first frame, including completion icons
whose consumers may stop playback before the original animation's out point.
"""

import argparse
import gzip
import hashlib
import json
import math
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
APP = 'telegram-ios/Telegram/Telegram-iOS/Resources'
UI = 'telegram-ios/submodules/TelegramUI/Resources/Animations'
ASSETS = {
    **{f'Delete{i}': (APP, 'delete') for i in range(1, 6)},
    'BroadcastGroup': (APP, 'broadcast'),
    'ChangePhoneNumber': (APP, 'phone'),
    'CreateStream': (UI, 'stream'),
    'GlobalAutoRemove': (UI, 'timer'),
    'MessageAutoRemove': (UI, 'timer'),
    'HistoryImport': (UI, 'import'),
    'HistoryImportDone': (UI, 'done'),
    'Invite': (APP, 'people'),
    'Requests': (APP, 'people'),
    'Passcode': (APP, 'lock'),
    'ShareProgress': (APP, 'progress'),
    'ShareDone': (APP, 'done'),
    'Style': (UI, 'style'),
    'ChatAutomation': (UI, 'automation'),
    'StoryUpgradeSheet': (UI, 'upgrade'),
}
BLUE = [0.0, 122 / 255, 1.0, 1.0]
STROKE = 14


def fixed(value):
    return {'a': 0, 'k': value}


def animated(values, times, *, linear=False):
    frames = []
    for i, (value, time) in enumerate(zip(values, times)):
        start = value if isinstance(value, list) else [value]
        frame = {'t': time, 's': start}
        if i + 1 < len(values):
            end = values[i + 1]
            frame.update({
                'e': end if isinstance(end, list) else [end],
                'o': {'x': 0 if linear else 0.33, 'y': 0},
                'i': {'x': 1 if linear else 0.67, 'y': 1},
            })
        frames.append(frame)
    return {'a': 1, 'k': frames}


def transform(*, position=None, rotation=None, opacity=None, scale=None):
    return {
        'ty': 'tr', 'a': fixed([256, 256]),
        'p': position or fixed([256, 256]),
        's': scale or fixed([100, 100]),
        'r': rotation or fixed(0), 'o': opacity or fixed(100),
        'sk': fixed(0), 'sa': fixed(0),
    }


def path(vertices, *, closed=False, incoming=None, outgoing=None):
    zeros = [[0, 0] for _ in vertices]
    return {'ty': 'sh', 'ks': fixed({
        'v': vertices, 'i': incoming or zeros, 'o': outgoing or zeros,
        'c': closed,
    })}


def arc(cx, cy, radius, start, end):
    count = max(1, math.ceil(abs(end - start) / 90))
    angles = [math.radians(start + (end - start) * i / count) for i in range(count + 1)]
    vertices = [[cx + radius * math.cos(a), cy + radius * math.sin(a)] for a in angles]
    incoming = [[0, 0] for _ in vertices]
    outgoing = [[0, 0] for _ in vertices]
    for i in range(count):
        handle = radius * 4 / 3 * math.tan((angles[i + 1] - angles[i]) / 4)
        outgoing[i] = [-math.sin(angles[i]) * handle, math.cos(angles[i]) * handle]
        incoming[i + 1] = [math.sin(angles[i + 1]) * handle, -math.cos(angles[i + 1]) * handle]
    return path(vertices, incoming=incoming, outgoing=outgoing)


def circle(x, y, radius):
    return {'ty': 'el', 'p': fixed([x, y]), 's': fixed([2 * radius, 2 * radius]), 'd': 1}


def rectangle(x, y, width, height, radius):
    return {'ty': 'rc', 'p': fixed([x + width / 2, y + height / 2]),
            's': fixed([width, height]), 'r': fixed(radius), 'd': 1}


def group(name, shapes, *, solid=False, motion=None, width=STROKE):
    paint = ({'ty': 'fl', 'c': fixed(BLUE), 'o': fixed(100), 'r': 1} if solid else
             {'ty': 'st', 'c': fixed(BLUE), 'o': fixed(100), 'w': fixed(width),
              'lc': 2, 'lj': 2, 'ml': 4})
    return {'ty': 'gr', 'nm': name, 'it': [*shapes, paint, motion or transform()]}


def icon(kind, ip, op):
    settle_end = min(ip + 24, op - 1)
    settle = transform(position=animated([[256, 262], [256, 256]], [ip, settle_end]))
    breathe = transform(opacity=animated([72, 100, 72], [ip, (ip + op) / 2, op]))

    if kind == 'delete':
        return [
            group('Bin body', [path([[172, 191], [183, 377], [329, 377], [340, 191]]),
                               path([[227, 229], [232, 336]]), path([[285, 229], [280, 336]])]),
            group('Bin lid', [path([[153, 171], [359, 171]]),
                              path([[216, 171], [216, 137], [296, 137], [296, 171]])],
                  motion=transform(rotation=animated([-5, 0], [ip, settle_end]))),
        ]
    if kind == 'broadcast':
        return [
            group('Speaker', [path([[139, 214], [211, 214], [320, 156], [320, 340],
                                    [211, 282], [139, 282]], closed=True),
                              path([[191, 283], [216, 365], [255, 365], [231, 294]])]),
            group('Sound', [arc(321, 248, 50, -42, 42), arc(321, 248, 89, -42, 42)], motion=breathe),
        ]
    if kind == 'phone':
        return [
            group('Phone', [rectangle(154, 110, 174, 292, 25), path([[214, 364], [267, 364]])]),
            group('Number change', [path([[253, 238], [391, 238]]),
                                    path([[357, 204], [391, 238], [357, 272]])], motion=settle),
        ]
    if kind == 'stream':
        return [
            group('Broadcast mast', [path([[256, 257], [256, 364]]), path([[216, 364], [296, 364]])]),
            group('Broadcast waves', [arc(256, 224, 75, -50, 50), arc(256, 224, 118, -50, 50),
                                       arc(256, 224, 75, 130, 230), arc(256, 224, 118, 130, 230)], motion=breathe),
            group('Broadcast origin', [circle(256, 224, 13)], solid=True),
        ]
    if kind == 'timer':
        return [
            group('Timer outline', [circle(256, 276, 110), path([[232, 118], [280, 118]]),
                                    path([[256, 118], [256, 144]]), path([[334, 175], [351, 157]])]),
            group('Timer hands', [path([[256, 211], [256, 276], [301, 300]])],
                  motion=transform(rotation=animated([-4, 4, -4], [ip, (ip + op) / 2, op]))),
        ]
    if kind == 'import':
        return [
            group('Document', [path([[158, 113], [288, 113], [354, 179], [354, 399], [158, 399]], closed=True),
                               path([[288, 113], [288, 179], [354, 179]])]),
            group('Import arrow', [path([[256, 223], [256, 324]]),
                                   path([[220, 288], [256, 324], [292, 288]])], motion=settle),
        ]
    if kind == 'done':
        return [
            group('Completion ring', [circle(256, 256, 121)]),
            group('Completed', [path([[190, 254], [238, 301], [324, 208]])],
                  motion=transform(scale=animated([[94, 94], [100, 100]], [ip, settle_end]))),
        ]
    if kind == 'people':
        return [
            group('People', [circle(207, 189, 43), arc(207, 336, 79, 180, 360),
                             path([[128, 336], [128, 352], [276, 352]]),
                             arc(299, 183, 35, -100, 83), arc(299, 299, 61, -87, -15)]),
            group('Invite plus', [path([[335, 281], [335, 353]]), path([[299, 317], [371, 317]])], motion=settle),
        ]
    if kind == 'lock':
        return [
            group('Lock body', [rectangle(155, 226, 202, 159, 25),
                                path([[256, 296], [256, 327]])]),
            group('Lock shackle', [path([[193, 226], [193, 182]]), arc(256, 182, 63, 180, 360),
                                   path([[319, 182], [319, 226]])], motion=settle),
        ]
    if kind == 'progress':
        return [
            group('Progress arc', [arc(256, 256, 119, -90, 205)],
                  motion=transform(rotation=animated([0, 360], [ip, op], linear=True))),
            group('Upload', [path([[256, 316], [256, 198]]),
                            path([[216, 238], [256, 198], [296, 238]])]),
        ]
    if kind == 'style':
        # A palette with three paint wells and a brush; all shapes are original.
        return [
            group('Palette', [path([[342, 172], [306, 137], [229, 135], [167, 181], [144, 253],
                                    [162, 322], [214, 369], [272, 369], [292, 347], [281, 318],
                                    [298, 290], [344, 288], [371, 259]],
                                   incoming=[[0, 0], [22, 9], [25, -8], [16, -20], [0, -27],
                                             [-12, -21], [-19, -10], [-18, 6], [0, 9], [-2, 13],
                                             [-14, 2], [-17, 2], [1, 14]],
                                   outgoing=[[-9, -14], [-24, -10], [-25, 7], [-18, 26], [0, 26],
                                             [12, 19], [24, 11], [13, -6], [-1, -10], [2, -13],
                                             [15, -2], [17, -2], [0, 0]]),
                              circle(223, 198, 13), circle(192, 253, 13), circle(215, 310, 13)]),
            group('Brush', [path([[271, 253], [354, 152], [378, 174], [289, 269]], closed=True),
                            path([[271, 253], [249, 269], [241, 302], [274, 290], [289, 269]])], motion=settle),
        ]
    if kind == 'automation':
        # A circular automation arrow around a cog, without a mascot or monogram.
        vertices = []
        for index in range(32):
            angle = -math.pi / 2 + index * math.pi / 16
            radius = 80 if index % 4 in (1, 2) else 65
            vertices.append([256 + radius * math.cos(angle), 256 + radius * math.sin(angle)])
        return [
            group('Automation cycle', [arc(256, 256, 128, -66, 205),
                                        path([[117, 292], [140, 315], [155, 286]])], motion=breathe),
            group('Cog', [path(vertices, closed=True), circle(256, 256, 26)]),
        ]
    if kind == 'upgrade':
        vertices = []
        for index in range(10):
            angle = -math.pi / 2 + index * math.pi / 5
            radius = 127 if index % 2 == 0 else 65
            vertices.append([256 + radius * math.cos(angle), 248 + radius * math.sin(angle)])
        return [group('Upgrade star', [path(vertices, closed=True)], motion=settle)]
    raise ValueError(f'Unknown icon kind: {kind}')


def document(name, kind, original):
    ip, op = original['ip'], original['op']
    return {
        'v': '5.5.2', 'tgs': 1, 'nm': f'Nexus system {kind}',
        **{key: original[key] for key in ('w', 'h', 'fr', 'ip', 'op')},
        'assets': [], 'layers': [{
            'ddd': 0, 'ind': 1, 'ty': 4, 'nm': name, 'sr': 1,
            'ks': {'a': fixed([0, 0, 0]), 'p': fixed([0, 0, 0]),
                   's': fixed([original['w'] / 512 * 100, original['h'] / 512 * 100, 100]),
                   'r': fixed(0), 'o': fixed(100)},
            'ao': 0, 'bm': 0, 'ip': ip, 'op': op, 'st': 0,
            # Lottie groups are stored front-to-back; these scenes are authored
            # back-to-front. rlottie reverses the JSON order before painting.
            'shapes': list(reversed(icon(kind, ip, op))),
        }],
    }


def validate(data, original):
    for key in ('w', 'h', 'fr', 'ip', 'op'):
        if data[key] != original[key]:
            raise ValueError(f'Changed intrinsic animation field: {key}')
    if data['op'] <= data['ip'] or data['assets']:
        raise ValueError('Animation must have positive duration and no external assets')
    # JSON itself rejects non-finite geometry before compression.
    raw = json.dumps(data, ensure_ascii=False, separators=(',', ':'), allow_nan=False).encode()
    compressed = gzip.compress(raw, mtime=0)
    if len(compressed) > 64 * 1024:
        raise ValueError('TGS exceeds the 64 KiB size limit')
    if json.loads(gzip.decompress(compressed)) != data:
        raise ValueError('TGS round trip failed')
    return raw, compressed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, default=Path('/tmp/nexus-neutral-ui-assets'))
    parser.add_argument('--apply', action='store_true', help='Also replace the explicitly listed native resources.')
    options = parser.parse_args()
    output = options.output.resolve()
    if output.is_relative_to(ROOT / 'telegram-ios'):
        parser.error('--output must be outside the native source tree; use --apply to install assets')
    output.mkdir(parents=True, exist_ok=True)
    prepared = []
    manifest = []
    for name, (directory, kind) in ASSETS.items():
        source = ROOT / directory / f'{name}.tgs'
        original_bytes = source.read_bytes()
        original = json.loads(gzip.decompress(original_bytes))
        data = document(name, kind, original)
        raw, compressed = validate(data, original)
        prepared.append((source, compressed))
        (output / f'{name}.json').write_bytes(raw)
        (output / f'{name}.tgs').write_bytes(compressed)
        manifest.append({
            'name': name, 'icon': kind, 'resource': str(source.relative_to(ROOT)),
            **{key: data[key] for key in ('w', 'h', 'fr', 'ip', 'op')},
            'sourceSHA256': hashlib.sha256(original_bytes).hexdigest(),
            'generatedSHA256': hashlib.sha256(compressed).hexdigest(),
            'bytes': len(compressed),
        })
    (output / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
    if options.apply:
        # Validate every resource before any native file is replaced.
        for source, compressed in prepared:
            source.write_bytes(compressed)
    print(f'Generated {len(prepared)} neutral animations in {output}')
    print('Native resources updated.' if options.apply else 'Preview only; native resources unchanged. Use --apply to install.')


if __name__ == '__main__':
    main()
