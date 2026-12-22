"""Measure launch to populated native table. No screenshots or repository content."""
import os, pathlib, subprocess, sys, tempfile, time
root = pathlib.Path(__file__).resolve().parents[1]
repo = pathlib.Path(sys.argv[1]).resolve(strict=True)
assert ':' not in str(repo)
dest = pathlib.Path(tempfile.mkdtemp(dir=root/'.build',prefix='profile-'))
print(dest.name,flush=True)
for i in range(3):
    out = dest/str(i)
    args = ['/usr/bin/open','-n','-W','--env','LEANGIT_FIXTURES='+str(repo),
            '--env','LEANGIT_PROFILE='+str(out),'--env','LEANGIT_IDLE='+('30' if i == 2 else '0'),
            '--env','LEANGIT_BEGIN='+str(time.time()),root/'dist/Lean Git.app']
    subprocess.run(args,check=True)
    print(out.read_text(),flush=True)
