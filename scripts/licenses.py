#!/usr/bin/env python3
"""Adds to the package the license of each npm library bundled in the executable, based on Bun's metafile."""
import json
import pathlib
import re
import shutil
import sys

meta, root, out = json.loads(pathlib.Path(sys.argv[1]).read_text()), pathlib.Path(sys.argv[2]), pathlib.Path(sys.argv[3])
# Libraries published without their license text.
MISSING = {'@protontech/crypto': 'GPL-3.0.txt'}
# Any other license requires reviewing "licenses" in mkpkg.py.
KNOWN = {'MIT', 'BSD-3-Clause', 'GPL-3.0', 'LGPL-3.0+'}

folders = {}
for source in meta['inputs']:
    found = re.match(r'(.*node_modules/((?:@[^/]+/)?[^/]+))/', source)
    if found:
        folders[found[2]] = (root / 'helper' / found[1]).resolve()
if not folders:
    sys.exit('No library found in Bun\'s metafile')
for name, folder in sorted(folders.items()):
    license = json.loads((folder / 'package.json').read_text()).get('license')
    if license not in KNOWN:
        sys.exit(f'{name}: license to review ({license})')
    texts = sorted(f for f in folder.iterdir() if f.name.lower().startswith(('license', 'licence')))
    text = texts[0] if texts else root / 'licenses' / MISSING[name]
    shutil.copyfile(text, out / f"LICENSE.{name.lstrip('@').replace('/', '-')}")
    print(f'{name}: {license}')
