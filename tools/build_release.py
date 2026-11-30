"""Create a local install ZIP only. No Steam/Git network calls or deployment."""
import hashlib
import json
import os
import zipfile
from pathlib import Path
from tempfile import TemporaryDirectory

from package_sources import ROOT, read_package, verify_sources


meta, source_files, contents = read_package()
output = ROOT / 'releases'
output.mkdir(exist_ok=True)
archive = output / f'{meta["mod_id"]}-{meta["version"]}.zip'
if archive.exists():
    raise FileExistsError(f'Refusing to overwrite existing output: {archive}')
with TemporaryDirectory(prefix='.release-', suffix='.partial', dir=output) as temporary:
    staged = Path(temporary) / archive.name
    with zipfile.ZipFile(staged, 'x', zipfile.ZIP_DEFLATED) as package:
        for relative, data in sorted(contents.items()):
            package.writestr(relative, data)
    with zipfile.ZipFile(staged) as package:
        if package.namelist() != sorted(contents):
            raise RuntimeError('Archive paths differ from the expected package')
        for relative, data in contents.items():
            if package.read(relative) != data:
                raise RuntimeError(f'Archive content verification failed: {relative}')
    verify_sources(source_files)
    os.link(staged, archive)
print(json.dumps({'archive': str(archive), 'variants': list(meta['variants']),
                  'files': len(contents), 'sha256': hashlib.sha256(archive.read_bytes()).hexdigest()},
                 ensure_ascii=False))
