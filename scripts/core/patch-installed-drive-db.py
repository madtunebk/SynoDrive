#!/usr/bin/env python3
"""Register this workspace's virtual HDD model in installed DSM databases."""
import json
import os
from pathlib import Path
import shutil
import tempfile
from datetime import datetime


def patch_database(path):
    data = json.loads(path.read_text())
    disks = data['disk_compatbility_info']
    entry = {'size_gb': 129, 'compatibility_interval': [{
        'compatibility': 'support', 'not_yet_rolling_status': 'support',
        'fw_dsm_update_status_notify': False, 'barebone_installable': True,
        'barebone_installable_v2': 'auto', 'smart_test_ignore': True,
        'smart_attr_ignore': True,
    }]}
    disks['DSMTEST-HDD'] = {'default': entry, '1.0': entry}
    payload = json.dumps(data).encode()
    json.loads(payload)
    backup = path.with_name(path.name + datetime.now().strftime('.%Y%m%d-%H%M%S.bak'))
    shutil.copy2(path, backup)
    metadata = path.stat()
    fd, temporary = tempfile.mkstemp(prefix=path.name + '.', dir=path.parent)
    try:
        with os.fdopen(fd, 'wb') as stream:
            stream.write(payload)
            stream.flush()
            os.fsync(stream.fileno())
        os.chmod(temporary, metadata.st_mode & 0o7777)
        os.chown(temporary, metadata.st_uid, metadata.st_gid)
        os.replace(temporary, path)
    finally:
        Path(temporary).unlink(missing_ok=True)
    print(f'Patched {path}; backup: {backup}')


if __name__ == '__main__':
    if os.geteuid() != 0:
        raise SystemExit('Run as root inside DSM.')
    folder = Path('/var/lib/disk-compatibility')
    files = sorted(set(folder.glob('*host*.db')) |
                   set(folder.glob('*host*.db.new')))
    if not files:
        raise SystemExit('No host drive database found; no changes made.')
    for database in files:
        patch_database(database)
    print('Restart DSM to refresh drive compatibility status.')
