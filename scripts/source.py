"""Fetch one exact commit per component. Never run upstream installers or update a user checkout."""
import json
from pathlib import Path
import os
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
LOCK = json.loads((ROOT / 'wing.lock.json').read_text(encoding='utf8'))
CACHE = Path(os.environ.get('WING_SOURCES', ROOT / 'vendor')).resolve()

def git(repo, *args):
    return subprocess.run(['git', '-C', str(repo), *args], text=True, stdout=subprocess.PIPE,
                          check=True, env={**os.environ, 'GIT_TERMINAL_PROMPT': '0'}).stdout.strip()

def verify(repo, revision, patch=None):
    # Compare the current checkout to the exact expected patched Git tree.
    # A reverse patch alone would miss unrelated edits.
    with tempfile.TemporaryDirectory() as tmp:
        env = {**os.environ, 'GIT_INDEX_FILE': str(Path(tmp) / 'index')}
        def run(*args):
            return subprocess.check_output(['git', '-C', str(repo), *args], env=env)
        run('read-tree', revision)
        if patch:
            run('apply', '--cached', str(patch))
        diff = run('diff', '--no-ext-diff', '--name-only')
        others = run('ls-files', '--others', '--exclude-standard')
        if diff or others:
            raise RuntimeError('Unexpected files in ' + str(repo) + ': ' + repr((diff + others)[:512]))

def checkout(name, patch=True):
    item = LOCK['sources'][name]
    revision = item['commit']
    path = CACHE / name
    url = 'https://github.com/' + item['repo'] + '.git'
    if not path.is_dir():
        path.mkdir(parents=True)
        git(path, 'init', '-q')
        git(path, 'config', 'core.autocrlf', 'false')
        git(path, 'config', 'core.longpaths', 'true')
        git(path, 'remote', 'add', 'origin', url)
    if git(path, 'remote', 'get-url', 'origin') != url:
        raise RuntimeError('Unexpected remote in ' + str(path))
    if not (path / '.git' / 'index').exists():
        git(path, 'fetch', '--quiet', '--depth=1', '--no-tags', 'origin', revision)
        git(path, 'checkout', '-q', '--detach', revision)
    if git(path, 'rev-parse', 'HEAD') != revision:
        raise RuntimeError('Use a fresh WING_SOURCES folder for the new revision')
    changes = ROOT / 'patches' / (name + '.patch')
    if patch and changes.is_file():
        if git(path,'status','--porcelain'):
            git(path, 'apply', '--reverse', '--check', str(changes))
        else:
            git(path, 'apply', '--check', str(changes))
            git(path, 'apply', str(changes))
    verify(path, revision, changes if patch and changes.is_file() else None)
    print(name, revision, flush=True)
    return path

if __name__ == '__main__':
    for name in (a for a in sys.argv[1:] if not a.startswith('--')):
        checkout(name, '--pristine' not in sys.argv)
