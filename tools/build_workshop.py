"""Prepare a local Workshop folder only; never deploy, upload or contact Steam."""
from datetime import datetime, timezone
from pathlib import Path
import hashlib
import json
import re
import struct
from tempfile import TemporaryDirectory

from package_sources import read_package, verify_sources

root = Path(__file__).resolve().parent.parent
publishing = root / 'publishing'
meta, source_files, contents = read_package()
mod_id = meta['mod_id']
version = meta['version']
if meta.get('visibility') != 'private':
    raise ValueError('Local release preparation requires visibility=private')
if meta.get('preview') != 'publishing/preview.png':
    raise ValueError('Expected preview at publishing/preview.png')

output = root / 'releases' / 'Workshop' / (mod_id + '-' + version)
if output.exists():
    raise FileExistsError('Refusing to overwrite existing output: ' + str(output))

preview_path = publishing / 'preview.png'
preview = preview_path.read_bytes()
if (len(preview) < 33 or preview[:8] != b'\x89PNG\r\n\x1a\n'
        or preview[12:16] != b'IHDR' or struct.unpack('>II', preview[16:24]) != (512, 512)):
    raise ValueError('Workshop preview must be a 512 x 512 PNG')
if len(preview) >= 1_000_000:
    raise ValueError('Workshop preview must be smaller than 1 MB (1,000,000 bytes)')

title = meta['title']
tags = meta['tags']
if not isinstance(title, str) or any(c in title for c in '\r\n'):
    raise ValueError('Workshop title must be a single line')
if not isinstance(tags, list) or any(not isinstance(tag, str) or any(c in tag for c in ';\r\n') for tag in tags):
    raise ValueError('Workshop tags must be separate single-line strings')
lines = ['version=1']
workshop_id = meta.get('workshop_id')
if workshop_id is not None:
    if not re.fullmatch(r'[0-9]+', str(workshop_id)):
        raise ValueError('Workshop ID must be numeric or null')
    lines.append('id=' + str(workshop_id))
lines.append('title=' + title)
description = (publishing / 'description.bbcode.txt').read_text(encoding='utf-8')
lines.extend('description=' + line for line in description.splitlines())
lines.extend(['tags=' + ';'.join(tags), 'visibility=private'])
workshop_text = ('\n'.join(lines) + '\n').encode('utf-8')
changenote = (publishing / 'changenote.txt').read_bytes()

output_files = {f'Contents/mods/{relative}': data for relative, data in contents.items()}
output_files.update({'preview.png': preview, 'workshop.txt': workshop_text, 'changenote.txt': changenote})

sha256 = lambda data: hashlib.sha256(data).hexdigest()
manifest = {
    'created_at_utc': datetime.now(timezone.utc).isoformat(),
    'status': 'local_preparation_only_not_uploaded',
    'version': version,
    'mod_id': mod_id,
    'workshop_id': workshop_id,
    'required_workshop_ids': meta['required_workshop_ids'],
    'variants': meta['variants'],
    'requirements_note': 'When releasing, remove Water Pipes from the Workshop-wide required items. Each mod.info declares its own prerequisite.',
    'source_mod_files': {f'mods/{relative}': {
        'bytes': len(data), 'sha256': sha256(data)} for relative, data in source_files.items()},
    'source_preview': {'path': meta['preview'], 'bytes': len(preview), 'sha256': sha256(preview)},
    'output_files': {relative: {'bytes': len(data), 'sha256': sha256(data)}
                     for relative, data in output_files.items()},
}
manifest_path = output / 'manifest.json'
output.parent.mkdir(parents=True, exist_ok=True)
with TemporaryDirectory(prefix='.workshop-', suffix='.partial', dir=output.parent) as temporary:
    staged = Path(temporary) / output.name
    for relative, data in output_files.items():
        destination = staged / relative
        destination.parent.mkdir(parents=True, exist_ok=True)
        destination.write_bytes(data)
    actual_files = {p.relative_to(staged).as_posix() for p in staged.rglob('*') if p.is_file()}
    if actual_files != set(output_files):
        raise RuntimeError('Output file paths differ from the expected package')
    for relative, data in output_files.items():
        if (staged / relative).read_bytes() != data:
            raise RuntimeError('Output content verification failed: ' + relative)
    verify_sources(source_files)
    if preview_path.read_bytes() != preview:
        raise RuntimeError('Preview changed during preparation')
    staged_manifest = staged / 'manifest.json'
    staged_manifest.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    if json.loads(staged_manifest.read_text(encoding='utf-8')) != manifest:
        raise RuntimeError('Manifest read-back verification failed')
    staged.rename(output)
print(json.dumps({'output': str(output), 'variants': list(meta['variants']),
                  'verified_mod_files': len(contents),
                  'manifest': str(manifest_path), 'uploaded': False}, ensure_ascii=False))
