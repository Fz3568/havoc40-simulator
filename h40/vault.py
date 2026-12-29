"""Keeps everything that must not be readable in a public repository encrypted: the data folder, what a run is asked to do, what it found.

   python -m h40.vault pack                       data/ -> data.bin, after the data changed
   python -m h40.vault unlock                     on GitHub: data.bin -> data/, $SPEC -> spec.json
   python -m h40.vault lock <file> <folder>...    on GitHub: the files in these folders -> one encrypted file
   python -m h40.vault open <folder>              every *.bin below the folder -> the files in it, next to it

The key is the repository secret H40_KEY on GitHub and a file outside the repository on the computer that starts the runs. AES-256 by
openssl, with a checksum over the result so that a wrong key or a changed file is refused."""
import base64, glob, gzip, hashlib, hmac, io, json, os, shutil, subprocess, sys, tarfile
from . import paths
KEY_FILE = os.environ.get('H40_KEY_FILE', paths.WORK + '/key.txt')
BLOB = paths.ROOT + '/data.bin'
def _key():
    k = os.environ.get('H40_KEY') or (open(KEY_FILE).read() if os.path.exists(KEY_FILE) else '')
    if not k.strip(): raise SystemExit('no key: set H40_KEY or put it into the key file')
    return k.strip()
def _openssl():
    git = shutil.which('git'); near = [os.path.join(os.path.dirname(os.path.dirname(git)), *p) for p in (('mingw64', 'bin', 'openssl.exe'), ('usr', 'bin', 'openssl.exe'))] if git else []
    return shutil.which('openssl') or next((p for p in near if os.path.exists(p)), None) or sys.exit('openssl is missing (it comes with Git)')
def _aes(data, key, *more):
    r = subprocess.run([_openssl(), 'enc', '-aes-256-cbc', '-pbkdf2', '-iter', '100000', '-salt', '-pass', 'env:H40_KEY', *more], input=data, capture_output=True, env=dict(os.environ, H40_KEY=key))
    if r.returncode: raise SystemExit('openssl could not do it')
    return r.stdout
def _mac(data, key): return hmac.new(hashlib.sha256(b'mac' + key.encode()).digest(), data, hashlib.sha256).digest()
def seal(data): k = _key(); c = _aes(data, k); return _mac(c, k) + c
def unseal(blob):
    k = _key()
    if not hmac.compare_digest(blob[:32], _mac(blob[32:], k)): raise SystemExit('wrong key, or the file was changed')
    return _aes(blob[32:], k, '-d')
def seal_text(s): return base64.b64encode(seal(gzip.compress(s.encode()))).decode()
def unseal_text(s): return gzip.decompress(unseal(base64.b64decode(s))).decode()
def _tar(folders, keep_tree):
    b = io.BytesIO()
    with tarfile.open(fileobj=b, mode='w:gz') as t:
        for d in folders:
            for f in sorted(glob.glob(d + '/**/*', recursive=True)):
                if os.path.isfile(f): t.add(f, os.path.relpath(f, d).replace('\\', '/') if keep_tree else os.path.basename(f))
    return b.getvalue()
def _untar(data, folder):
    with tarfile.open(fileobj=io.BytesIO(data), mode='r:gz') as t: t.extractall(folder, filter='data')
def pack(): open(BLOB, 'wb').write(seal(_tar([paths.DATA], True)))
def open_all(folder):
    for f in glob.glob(folder + '/**/*.bin', recursive=True): _untar(unseal(open(f, 'rb').read()), os.path.dirname(f))
def main(a):
    if a[:1] == ['pack']: pack(); print('data.bin written')
    elif a[:1] == ['unlock']:
        _untar(unseal(open(BLOB, 'rb').read()), paths.DATA); open('spec.json', 'w', encoding='utf-8').write(unseal_text(os.environ['SPEC'])); print('unlocked')
    elif a[:1] == ['lock']: open(a[1], 'wb').write(seal(_tar(a[2:], False))); print('locked')
    elif a[:1] == ['open']: open_all(a[1]); print('opened')
    else: raise SystemExit(__doc__)
if __name__ == '__main__': main(sys.argv[1:])
