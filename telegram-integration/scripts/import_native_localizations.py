#!/usr/bin/env python3
"""Explicitly import public iOS translation exports; never called by a build.

Keeps only keys used by this pinned client, records source hashes and applies
the fork's display-name replacement. Missing translations use native English.
No account, cookies, credentials or messaging API are used.
"""
import argparse
import concurrent.futures
import hashlib
import json
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[2]
RESOURCES = ROOT / 'telegram-ios/Telegram/Telegram-iOS/Resources'
CACHE = ROOT / 'telegram-integration/.local/localization-import'

FORMAT = re.compile(r'%(?:(\d+)\$)?([@df])')
def format_arguments(text):
    """Match extractArgumentRanges in the pinned GenerateStrings.py runtime.

    This is not printf: flags, widths and length modifiers are literal text,
    as is the percent in "50% of". Every recognized match advances the implicit
    index, including explicit positions. The runtime does not unescape %%.
    Keep all kinds for a repeated position so a conflicting repeat cannot hide
    a mismatch behind a later occurrence.
    """
    result = {}
    for index, match in enumerate(FORMAT.finditer(text)):
        position = int(match.group(1)) - 1 if match.group(1) else index
        result.setdefault(position, set()).add(match.group(2))
    return result

def read_strings(path):
    return json.loads(subprocess.check_output(['plutil', '-convert', 'json', '-o', '-', str(path)]))

def fetch(url, path, *, offline=False):
    if not path.exists():
        if offline:
            raise FileNotFoundError(f'Cached public export is unavailable: {path.name}')
        # macOS curl uses the system trust store, unlike some Python installs.
        subprocess.run(['curl', '--silent', '--show-error', '--fail', '--location',
                        '--max-time', '90', '--output', str(path), url], check=True)
    return path

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--offline', action='store_true',
                        help='Use only the cached catalogue and exports; never make network requests.')
    options = parser.parse_args()
    CACHE.mkdir(parents=True, exist_ok=True)
    catalogue = fetch('https://translations.telegram.org/ru/ios/', CACHE/'catalog.html', offline=options.offline).read_text()
    state = json.loads(re.search(r'ajInit\((\{.*?\})\);', catalogue).group(1))['state']
    base = read_strings(ROOT/'telegram-ios/Telegram/Telegram-iOS/en.lproj/Localizable.strings')
    def one(code):
        url = f'https://translations.telegram.org/{code}/ios/export'
        raw = fetch(url, CACHE/f'{code}.strings', offline=options.offline)
        translated = read_strings(raw)
        values = {}; rejected=[]
        for key, value in translated.items():
            if key not in base or not isinstance(value, str) or not value:
                continue
            if format_arguments(value) != format_arguments(base[key]):
                rejected.append(key)
                continue
            if not any(term in key.lower() for term in ('license', 'copyright')):
                value = value.replace('Telegram', 'Nexus').replace('TELEGRAM', 'NEXUS').replace('Телеграм', 'Nexus')
            values[key] = value
        if len(values) < 100:
            raise ValueError(f'{code}: insufficient real translation entries ({len(values)})')
        resource = f'NexusNativeLocalization-{code}'
        target = RESOURCES/f'{resource}.strings'
        target.write_text('// Imported from '+url+'; see localization provenance.\n'+''.join(
            json.dumps(key, ensure_ascii=False)+' = '+json.dumps(value, ensure_ascii=False)+';\n'
            for key,value in sorted(values.items())))
        read_strings(target)
        return {'languageCode':code,'title':state['langNames'][code],
                'localizedTitle':translated.get('Localization.LanguageName', state['langNames'][code]),
                'resource':resource,'source':url,'sourceSHA256':hashlib.sha256(raw.read_bytes()).hexdigest(),
                'translatedKeys':len(values),'baseKeys':len(base),
                'formatFallbackKeys':rejected,
                'bundledSHA256':hashlib.sha256(target.read_bytes()).hexdigest()}
    entries=[]; failures=[]
    with concurrent.futures.ThreadPoolExecutor(max_workers=3) as pool:
        jobs={pool.submit(one,c):c for c in state['langList'] if c != 'en'}
        for job in concurrent.futures.as_completed(jobs):
            try:
                entry=job.result();entries.append(entry)
                print(entry['languageCode'],entry['translatedKeys'],flush=True)
            except Exception as e:
                reason = f'Public export download failed (curl exit {e.returncode}).' if isinstance(e, subprocess.CalledProcessError) else str(e)
                failures.append({'languageCode':jobs[job],'error':reason})
                print('UNAVAILABLE',jobs[job],reason,flush=True)
    entries.sort(key=lambda v:v['title'])
    failures.sort(key=lambda v:v['languageCode'])
    metadata_keys = ('languageCode','title','localizedTitle','resource','translatedKeys','baseKeys')
    (RESOURCES/'NexusNativeLocalizations.json').write_text(json.dumps([
        {key:entry[key] for key in metadata_keys} for entry in entries
    ],ensure_ascii=False,indent=2)+'\n')
    (ROOT/'telegram-integration/localization-provenance.json').write_text(json.dumps({
        'source':'https://translations.telegram.org/','importedAt':'2026-10-06',
        'fallback':'English from the pinned upstream source', 'languages':entries,'unavailable':failures
    },ensure_ascii=False,indent=2)+'\n')
    print(f'Imported {len(entries)} packs, plus built-in English; unavailable: {len(failures)}')

if __name__ == '__main__':
    main()
