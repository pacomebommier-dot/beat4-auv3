"""Copy R6 AUM, changing only its title and the corrected M2 source.

No bank, plugin state, resource, route or MIDI mapping is reconstructed.
The source archive is private and is supplied as a local file.
"""
import argparse
import hashlib
from pathlib import Path
import plistlib

ROOT = Path(__file__).resolve().parents[1]
R6_SHA256 = '40e90c96dd4915d99c006daebd15c6a0aee87ea28c21188f55e1e7ea38f42a36'
SCRIPTS = {'M2': 4092, 'M3': 4093, 'M6': 4044}


def prepare(source, destination):
    raw = source.read_bytes()
    if hashlib.sha256(raw).hexdigest() != R6_SHA256:
        raise ValueError('Expected the original R6 AUM 15.79')
    original = plistlib.loads(raw)
    candidate = plistlib.loads(raw)
    objects = candidate['$objects']
    for name in ('M3', 'M6'):
        assert objects[SCRIPTS[name]] == (ROOT / 'Integration' / (name+'.txt')).read_text().encode()
    title = objects[1]['title'].data
    objects[title] = destination.stem
    objects[SCRIPTS['M2']] = (ROOT / 'Integration/M2.txt').read_text().encode()
    changed = [i for i, (a, b) in enumerate(zip(original['$objects'], objects)) if a != b]
    assert changed == sorted([title, SCRIPTS['M2']]), changed
    assert len(objects) == len(original['$objects'])
    assert {k:v for k,v in original.items() if k != '$objects'} == {k:v for k,v in candidate.items() if k != '$objects'}
    encoded = plistlib.dumps(candidate, fmt=plistlib.FMT_BINARY, sort_keys=False)
    assert plistlib.loads(encoded) == candidate
    with destination.open('xb') as stream:
        stream.write(encoded)
    print('AUM PASS: only title and M2 source changed; all banks, states, routes and resources preserved')
    print('SHA256', hashlib.sha256(encoded).hexdigest())


if __name__ == '__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source',type=Path)
    parser.add_argument('destination',type=Path)
    args=parser.parse_args()
    prepare(args.source,args.destination)
