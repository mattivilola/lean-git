"""Reproducible app staging for development and Developer ID distribution."""
from pathlib import Path
import base64, os, plistlib, re, shutil, subprocess as sp, sys, tempfile
ROOT=Path(__file__).resolve().parents[1]
SPARKLE=ROOT/'.build/artifacts/sparkle/Sparkle'
VERSION=(ROOT/'VERSION').read_text().strip()
FEED='https://github.com/mattivilola/lean-git/releases/latest/download/appcast.xml'
def run(*args):
    sp.run(args,check=True)
def stage(binary,app,release=False):
    if not re.fullmatch(r'\d+\.\d+\.\d+',VERSION):
        raise SystemExit('Expected a three-part version')
    contents=app/'Contents'
    resources=contents/'Resources'
    resources.mkdir(parents=True)
    (contents/'MacOS').mkdir()
    exe=contents/'MacOS/LeanGit'
    shutil.copy2(binary,exe)
    shutil.copy2(ROOT/'brand/marketing/crt-family/lean-git/LeanGit.icns',resources)
    shutil.copy2(ROOT/'release/SPARKLE-LICENSE.txt',resources)
    shutil.copy2(ROOT/'LICENSE',resources/'LICENSE.txt')
    framework=contents/'Frameworks/Sparkle.framework'
    shutil.copytree(SPARKLE/'Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework',framework,symlinks=True)
    if '@executable_path/../Frameworks' not in sp.check_output(['otool','-l',exe],text=True):
        run('install_name_tool','-add_rpath','@executable_path/../Frameworks',exe)
    info=dict(CFBundleExecutable='LeanGit',CFBundleIdentifier='com.iloapps.LeanGit'+('' if release else '.dev'),
              CFBundleIconFile='LeanGit.icns',CFBundleName='Lean Git',CFBundlePackageType='APPL',
              CFBundleVersion=VERSION,CFBundleShortVersionString=VERSION,LSMinimumSystemVersion='26.0',
              NSPrincipalClass='NSApplication', LeanGitRelease=release)
    if release:
        key=(ROOT/'release/sparkle-public-key.txt').read_text().strip()
        if len(base64.b64decode(key,validate=True))!=32:
            raise SystemExit('Invalid update key')
        auto=os.getenv('LEAN_GIT_LIVE_UPDATES')=='1'
        info.update(SUPublicEDKey=key,SUFeedURL=FEED,SUEnableAutomaticChecks=auto,
                    SUScheduledCheckInterval=86400, SUAutomaticallyUpdate=False,SUEnableSystemProfiling=False,
                    SUVerifyUpdateBeforeExtraction=True,SURequireSignedFeed=True)
    (contents/'Info.plist').write_bytes(plistlib.dumps(info))
    if not release: run('codesign','--force','--sign','-',app)
if __name__=='__main__':
    dest=ROOT/'dist/Lean Git.app'
    dest.parent.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=dest.parent) as tmp:
        bundle=Path(tmp)/dest.name
        stage(Path(sys.argv[1]),bundle)
        if dest.exists():
            if dest.is_symlink() or plistlib.loads((dest/'Contents/Info.plist').read_bytes()).get('CFBundleIdentifier')!='com.iloapps.LeanGit.dev':
                raise SystemExit('Unexpected development bundle')
            dest.rename(Path(tmp)/'old.app')
        bundle.rename(dest)
