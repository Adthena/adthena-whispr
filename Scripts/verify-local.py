"""Verify our thin macOS executable against the pinned local signing certificate.
Used during local builds where the desktop's trust service may be unavailable.
"""
import hashlib
import plistlib
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

def require(condition, message):
    if not condition:
        raise SystemExit("Signature check failed: " + message)

bundle = Path(sys.argv[1])
contents = bundle / 'Contents'
binary = (contents / 'MacOS/AdthenaWhispr').read_bytes()
certificate = Path('.signing/AdthenaWhispr/certificate.der')
require(binary[:4] == bytes.fromhex('cffaedfe'), 'expected a thin 64-bit Mach-O')
offset = 32
for _ in range(struct.unpack_from('<I', binary, 16)[0]):
    cmd, size = struct.unpack_from('<II', binary, offset)
    if cmd == 0x1D:  # LC_CODE_SIGNATURE
        start, length = struct.unpack_from('<II', binary, offset + 8)
        break
    offset += size
else:
    raise SystemExit('Missing code signature')

signature = binary[start:start + length]
magic, size, count = struct.unpack_from('>III', signature)
require(magic == 0xFADE0CC0 and size <= length, 'signature container')
blobs = {}
for i in range(count):
    kind, pos = struct.unpack_from('>II', signature, 12 + i * 8)
    size = struct.unpack_from('>I', signature, pos + 4)[0]
    blobs[kind] = signature[pos:pos + size]

directory = blobs[0]
require(directory[:4] == bytes.fromhex('fade0c02'), 'code directory')
with tempfile.TemporaryDirectory() as folder:
    temp = Path(folder)
    (temp / 'directory').write_bytes(directory)
    (temp / 'signature').write_bytes(blobs[0x10000][8:])
    subprocess.run(['/usr/bin/openssl', 'x509', '-inform', 'DER', '-in', certificate.with_name('issuer.der'), '-out', temp / 'certificate.pem'], check=True)
    subprocess.run(['/usr/bin/openssl', 'cms', '-verify', '-binary', '-inform', 'DER',
                    '-in', temp / 'signature', '-content', temp / 'directory',
                    '-CAfile', temp / 'certificate.pem', '-purpose', 'any',
                    '-signer', temp / 'signer.pem', '-out', '/dev/null'], check=True)
    signer = subprocess.check_output(['/usr/bin/openssl', 'x509', '-in', temp / 'signer.pem', '-outform', 'DER'])
    require(signer == certificate.read_bytes(), 'unexpected signing certificate')

hash_start, _, n_special, pages, limit = struct.unpack_from('>IIIII', directory, 16)
width, algorithm, _, exp = struct.unpack_from('BBBB', directory, 36)
require(algorithm == 2 and width == 32 and limit == start and n_special >= 3, 'code directory layout')
page = 1 << exp
require(pages == (limit + page - 1) // page, 'page count')

def verify_slot(slot, data):
    pos = hash_start + width * slot
    require(hashlib.sha256(data).digest() == directory[pos:pos + width], f'slot {slot}')

for i in range(pages):
    verify_slot(i, binary[i * page:min(limit, (i + 1) * page)])
verify_slot(-1, (contents / 'Info.plist').read_bytes())
verify_slot(-2, blobs[2])
seal = (contents / '_CodeSignature/CodeResources').read_bytes()
verify_slot(-3, seal)
files = plistlib.loads(seal)['files2']
for path in (contents / 'Resources').rglob('*'):
    if path.is_file():
        name = str(path.relative_to(contents))
        require(hashlib.sha256(path.read_bytes()).digest() == files[name]['hash2'], name)
print('Verified local signer, executable pages, requirements, Info.plist and resources.')
