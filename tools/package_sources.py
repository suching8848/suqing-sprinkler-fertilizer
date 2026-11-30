"""Collect the two mod variants from canonical assets and backend-specific Lua."""
from pathlib import Path, PurePosixPath
import json
import re


ROOT = Path(__file__).resolve().parent.parent
MODS = ROOT / 'mods'
WATER_PIPES = 'SuQingSprinklerFertilizer'
LIVE_WATER = 'SuQingSprinklerFertilizerLiveWater'
BACKEND_FILES = {
    '42/mod.info',
    '42/media/lua/shared/SQSF/Core.lua',
    '42/media/lua/shared/SQSF/Network.lua',
    '42/media/lua/client/SQSF/DeviceView.lua',
    'README.txt',
}
FORBIDDEN_SUFFIXES = {'.class', '.java', '.zip', '.bin', '.db', '.ini', '.log', '.partial'}


def read_package():
    metadata = json.loads((ROOT / 'publishing/workshop.json').read_text(encoding='utf-8'))
    if metadata['mod_id'] != WATER_PIPES or not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]*', metadata['version']):
        raise ValueError('Unexpected package ID or unsafe version')
    if metadata['required_workshop_ids'] != []:
        raise ValueError('The package-wide Workshop requirement list must be empty')
    if set(metadata['variants']) != {WATER_PIPES, LIVE_WATER}:
        raise ValueError('Unexpected variant IDs')
    if {p.name for p in MODS.iterdir()} != {WATER_PIPES, LIVE_WATER}:
        raise ValueError('Source mods must match the two expected variant directories')

    entries = sorted(MODS.rglob('*'))
    source_files = {}
    for path in [MODS, *entries]:
        if path.is_symlink() or getattr(path, 'is_junction', lambda: False)():
            raise ValueError(f'Unexpected link or junction: {path}')
        if path.is_file():
            if path.suffix.lower() in FORBIDDEN_SUFFIXES:
                raise ValueError(f'Unexpected development or personal file: {path}')
            source_files[path.relative_to(MODS).as_posix()] = path.read_bytes()

    water_pipes_files = {name.split('/', 1)[1]: data for name, data in source_files.items()
                         if name.startswith(WATER_PIPES + '/')}
    live_water_files = {name.split('/', 1)[1] for name in source_files
                        if name.startswith(LIVE_WATER + '/')}
    shared_files = water_pipes_files.keys() - BACKEND_FILES
    duplicates = shared_files & live_water_files
    if duplicates:
        raise ValueError(f'Shared files must come from the canonical Water Pipes source: {sorted(duplicates)}')

    for name in ('42/mod.info', '42/media/lua/shared/SQSF/Core.lua',
                 '42/media/lua/client/SQSF/DeviceView.lua', 'README.txt'):
        if name not in live_water_files:
            raise ValueError(f'Missing LiveWater variant file: {name}')
        if name not in water_pipes_files:
            raise ValueError(f'Missing Water Pipes variant file: {name}')

    packaged_files = source_files.copy()
    for name in sorted(shared_files):
        packaged_files[f'{LIVE_WATER}/{name}'] = water_pipes_files[name]
    return metadata, source_files, packaged_files


def verify_sources(source_files):
    actual_files = {p.relative_to(MODS).as_posix() for p in MODS.rglob('*') if p.is_file()}
    if actual_files != set(source_files):
        raise RuntimeError('Source file paths changed during preparation')
    for name, data in source_files.items():
        if (MODS / PurePosixPath(name)).read_bytes() != data:
            raise RuntimeError(f'Source changed during preparation: {name}')
