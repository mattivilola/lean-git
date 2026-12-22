"""Regenerate the distribution sizes from the original Lean Git artwork on macOS."""
import base64, hashlib, json, shutil, struct, subprocess as sp
from pathlib import Path
base = Path(__file__).resolve().parent
out = base/'crt-family'/'lean-git'
iconset = out/'AppIcon.iconset'
iconset.mkdir(parents=True,exist_ok=True)
source = base/'source'/'lean-git-crt.png'
brand = json.loads((base/'tokens.json').read_text())['brand']
glyphs = json.loads((base/'source'/'wordmark-outlines.json').read_text())['Lean Git']
def magick(*args):
    sp.run(['magick',*args],check=True)
def raster(n):
    return out/f'icon-{n}.png'
for n in (16,32,48,64,128,180,192,256,512,1024):
    dest = raster(n) if n < 1024 else out/'app-icon-1024.png'
    magick(source,'-colorspace','sRGB','-resize',f'{n}x{n}','-depth','8','-strip','PNG32:'+str(dest))
for n in [16,32,128,256,512]:
    for scale, suffix in [(1,''),(2,'@2x')]:
        size = n*scale
        shutil.copyfile(raster(size) if size < 1024 else out/'app-icon-1024.png',iconset/f'icon_{n}x{n}{suffix}.png')
# Package the existing PNG frames directly into the standard macOS ICNS container.
def chunk(tag, data):
    return tag.encode('ascii') + struct.pack('>I',len(data)+8) + data
frames={'icp4':16,'icp5':32,'icp6':64,'ic07':128,'ic08':256,'ic09':512,
        'ic10':1024,'ic11':32,'ic12':64,'ic13':256,'ic14':512}
payload = b''.join(chunk(tag,(raster(n) if n < 1024 else out/'app-icon-1024.png').read_bytes()) for tag,n in frames.items())
(out/'LeanGit.icns').write_bytes(chunk('icns',payload))
def mark(n):
    encoded = base64.b64encode(raster(n*2).read_bytes()).decode()
    return f'<image width="{n}" height="{n}" xlink:href="data:image/png;base64,{encoded}"/>'
def svg(name,w,h,body):
    (out/name).write_text(f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 {w} {h}" role="img" aria-label="Lean Git"><title>Lean Git</title>{body}</svg>\n')
svg('logo-mark.svg',128,128,mark(128))
for theme,ink in brand['wordmark'].items():
    width=round(82+glyphs['width'],3)
    wordmark='wordmark-on-'+theme
    svg(wordmark+'.svg',width,64,mark(64)+f'<path fill="{ink}" transform="translate(78 44) scale(1 -1)" d="{glyphs["path"]}"/>')
    magick('-background','none','-density','384','MSVG:'+str(out/(wordmark+'.svg')),'-resize','50%',out/(wordmark+'@2x.png'))
shutil.copyfile(raster(180),out/'apple-touch-icon.png')
magick(raster(16),raster(32),raster(48),out/'favicon.ico')
files=[source,base/'tokens.json',base/'source'/'wordmark-outlines.json',*sorted(out.rglob('*'))]
manifest={str(f.relative_to(base)): hashlib.sha256(f.read_bytes()).hexdigest() for f in files if f.is_file()}
(base/'manifest.json').write_text(json.dumps(manifest,indent=2)+'\n')
print(f'Exported and recorded {len(manifest)} source and distribution files.')
