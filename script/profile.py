"""Measure launch to populated native table. No screenshots or repository content."""
import pathlib, subprocess, sys, tempfile, time
root = pathlib.Path(__file__).resolve().parents[1]
repo = pathlib.Path(sys.argv[1]).resolve(strict=True)
if ':' in str(repo) or not repo.is_dir():
    raise SystemExit('Choose a checkout directory without a colon in the path.')
seconds = int(sys.argv[2]) if len(sys.argv)>2 else 30
if not 1 <= seconds <= 900:
    raise SystemExit('Use a sample between 1 and 900 seconds.')
runs = int(sys.argv[3]) if len(sys.argv)>3 else 3
if not 1 <= runs <= 20:
    raise SystemExit('Choose between 1 and 20 launches.')
dest = pathlib.Path(tempfile.mkdtemp(dir=root/'.build',prefix='profile-'))
print(dest.name,flush=True)
for i in range(runs):
    out = dest/str(i)
    args = ['/usr/bin/open','-n','-W','--env','LEANGIT_FIXTURES='+str(repo),
            '--env','LEANGIT_PROFILE='+str(out),'--env','LEANGIT_IDLE='+(str(seconds) if i == runs-1 else '0'),
            '--env','LEANGIT_BEGIN='+str(time.time()),root/'dist/Lean Git.app']
    subprocess.run(args,check=True)
    print(out.read_text(),flush=True)
