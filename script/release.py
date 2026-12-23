"""Maintainer-only, signed distribution. Keeps staging, receipts and the previous installation."""
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess as sp
import sys
import tempfile
import time
import xml.etree.ElementTree as ET
from package import ROOT, SPARKLE, VERSION, FEED, stage, run

os.chdir(ROOT)
REPO = 'mattivilola/lean-git'
TAG = 'v'+VERSION
STAGE = ROOT/'dist'/TAG
APP = STAGE/'Lean Git.app'
ZIP = STAGE/'LeanGit.zip'
CHECKSUM = STAGE/'LeanGit.zip.sha256'
FEED_FILE = STAGE/'appcast.xml'
PROFILE = os.getenv('NOTARY_KEYCHAIN_PROFILE','lean-git')
ACCOUNT = 'LeanGit'
TOOLS = SPARKLE/'bin'
PUBLIC = (ROOT/'release/sparkle-public-key.txt').read_text().strip()
BASE = f'https://github.com/{REPO}/releases/download/{TAG}/'
NS = '{http://www.andymatuschak.org/xml-namespaces/sparkle}'

def check(condition,message):
    if not condition:
        raise SystemExit(message)

def read(*cmd):
    return sp.check_output(cmd,text=True).strip()

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def signing_identity():
    names = re.findall(r'"(Developer ID Application: [^"]+)"', read('security','find-identity','-v','-p','codesigning'))
    selected = os.getenv('CODESIGN_IDENTITY') or (names[0] if len(names)==1 else None)
    check(selected in names,'Set CODESIGN_IDENTITY to a valid Developer ID Application identity.')
    return selected

def doctor():
    for tool in ['swift','ditto','xcrun','codesign','spctl','security','gh','git']:
        check(shutil.which(tool), 'Missing '+tool)
    signing_identity()
    check(read(TOOLS/'generate_keys','--account',ACCOUNT,'-p')==PUBLIC,'Sparkle key does not match the application.')
    read('xcrun','notarytool','history','--keychain-profile',PROFILE,'--output-format','json')
    print('Signing identity, Sparkle key and notary profile verified.')

def validate_app(app,stapled=True):
    run('codesign','--verify','--strict','--deep',app)
    signature = sp.check_output(['codesign','-dvvv',app],stderr=sp.STDOUT,text=True)
    check('Authority='+signing_identity() in signature and 'runtime' in signature and 'Timestamp=' in signature,
          'Developer ID, runtime or timestamp missing')
    info = plistlib.loads((app/'Contents/Info.plist').read_bytes())
    for key,value in dict(CFBundleIdentifier='com.iloapps.LeanGit',CFBundleVersion=VERSION,
                          SUPublicEDKey=PUBLIC,SUFeedURL=FEED,SURequireSignedFeed=True,
                          SUVerifyUpdateBeforeExtraction=True,SUEnableAutomaticChecks=True).items():
        check(info.get(key)==value,'Incorrect '+key)
    check(digest(app/'Contents/Resources/LeanGit.icns')==digest(ROOT/'brand/marketing/crt-family/lean-git/LeanGit.icns'),'Icon mismatch')
    if stapled:
        run('xcrun','stapler','validate',app)
        run('spctl','--assess','--type','execute','--verbose=2',app)

def sign():
    identity=signing_identity()
    framework=APP/'Contents/Frameworks/Sparkle.framework'
    v=framework/'Versions/Current'
    for component in [v/'XPCServices/Downloader.xpc',v/'XPCServices/Installer.xpc',v/'Autoupdate',v/'Updater.app',framework,APP]:
        metadata=[] if component==APP else ['--preserve-metadata=identifier,entitlements']
        run('codesign','--force','--options','runtime','--timestamp',*metadata,'--sign',identity,component)
    validate_app(APP,False)

def notarize():
    ticket=STAGE/'notary.json'
    submission=STAGE/'submission.zip'
    args=['--keychain-profile',PROFILE,'--output-format','json']
    if not ticket.exists():
        check(not submission.exists(),'Submission already staged without a receipt. Reconcile notary history before retrying.')
        run('ditto','-c','-k','--keepParent',APP,submission)
        receipt=json.loads(read('xcrun','notarytool','submit',submission,'--no-s3-acceleration',*args))
        check(receipt.get('id'),'No submission ID')
        ticket.write_text(json.dumps(receipt,indent=2))
    receipt=json.loads(ticket.read_text())
    if receipt.get('status')!='Accepted':
        print('Waiting for notarization',receipt['id'],flush=True)
        receipt=json.loads(read('xcrun','notarytool','wait',receipt['id'],*args))
        ticket.write_text(json.dumps(receipt,indent=2))
    check(receipt.get('status')=='Accepted','Notary submission was not accepted. Inspect dist receipts.')
    run('xcrun','stapler','staple',APP)
    validate_app(APP)

def verify_feed(folder):
    archive=folder/ZIP.name
    xml=folder/FEED_FILE.name
    run(TOOLS/'sign_update','--verify','--account',ACCOUNT,xml)
    item=ET.parse(xml).find('./channel/item')
    check(item is not None and item.findtext(NS+'version')==VERSION,'Unexpected update version')
    enclosure=item.find('enclosure')
    check(enclosure.get('url')==BASE+ZIP.name and enclosure.get('length')==str(archive.stat().st_size),'Unexpected URL or length')
    run(TOOLS/'sign_update','--verify','--account',ACCOUNT,archive,enclosure.attrib[NS+'edSignature'])
    check((folder/CHECKSUM.name).read_text()==digest(archive)+'  '+ZIP.name+'\n','Checksum mismatch')

def release():
    doctor()
    check(not read('git','status','--porcelain'),'Commit the release tree first.')
    STAGE.mkdir(exist_ok=True,parents=True)
    revision=read('git','rev-parse','HEAD')
    provenance=STAGE/'source.txt'
    if not provenance.exists():
        check(not APP.exists(),'Unexpected existing bundle')
        os.environ['LEAN_GIT_LIVE_UPDATES']='1'
        binary=ROOT/'.build/release/LeanGit'
        stage(binary,APP,release=True)
        sign()
        provenance.write_text(revision+'\n')
    check(provenance.read_text().strip()==revision,'This version was already staged at another commit.')
    validate_app(APP,False)
    if not ZIP.exists():
        notarize()
        run('ditto','-c','-k','--keepParent',APP,ZIP)
    if not CHECKSUM.exists():
        CHECKSUM.write_text(digest(ZIP)+'  '+ZIP.name+'\n')
    if not FEED_FILE.exists():
        with tempfile.TemporaryDirectory(dir=STAGE) as folder:
            source=Path(folder)
            os.link(ZIP,source/ZIP.name)
            output=STAGE/'pending-appcast.xml'
            run(TOOLS/'generate_appcast','--account',ACCOUNT,'--download-url-prefix',BASE,
                '--maximum-versions','1','--maximum-deltas','0','--versions',VERSION,'-o',output,source)
            output.rename(FEED_FILE)
    verify()

def verify():
    validate_app(APP)
    verify_feed(STAGE)
    with tempfile.TemporaryDirectory() as folder:
        run('ditto','-x','-k',ZIP,folder)
        validate_app(Path(folder)/APP.name)
    print('Verified signed, stapled application, extracted ZIP, signed feed and checksum.')

def install():
    verify()
    dest=Path('/Applications')/APP.name
    check(not dest.is_symlink(),'Unexpected install symlink')
    check(not sp.check_output(['ps','-A','-o','comm='],text=True).count(str(dest/'Contents/MacOS/LeanGit')),
          'Quit Lean Git before upgrading.')
    with tempfile.TemporaryDirectory(dir=dest.parent) as tmp:
        staged=Path(tmp)/APP.name
        run('ditto',APP,staged)
        validate_app(staged)
        previous=dest.parent/('.LeanGit-rollback-'+str(time.time_ns())+'.app')
        if dest.exists():
            info=plistlib.loads((dest/'Contents/Info.plist').read_bytes())
            check(info.get('CFBundleIdentifier')=='com.iloapps.LeanGit','Refusing to replace another application')
            run('codesign','--verify','--deep','--strict',dest)
            dest.rename(previous)
        try:
            staged.rename(dest)
            validate_app(dest)
        except BaseException:
            if dest.exists(): dest.rename(STAGE/('failed-install-'+str(time.time_ns())+'.app'))
            if previous.exists(): previous.rename(dest)
            raise
    print('Installed',dest)

def publish():
    verify()
    revision=(STAGE/'source.txt').read_text().strip()
    check(read('git','rev-parse','HEAD')==revision and not read('git','status','--porcelain'),'Source changed after staging.')
    check(read('gh','api','repos/'+REPO+'/commits/main','--jq','.sha')==revision,'Remote source differs.')
    run('gh','release','create',TAG,'--repo',REPO,'--draft','--target',revision,
        '--title','Lean Git '+VERSION,'--notes-file','release/notes.md',ZIP,FEED_FILE,CHECKSUM)
    with tempfile.TemporaryDirectory() as folder:
        run('gh','release','download',TAG,'--repo',REPO,'--dir',folder)
        verify_feed(Path(folder))
    run('gh','release','edit',TAG,'--repo',REPO,'--draft=false','--latest')

if __name__=='__main__':
    commands={'doctor':doctor,'release':release,'verify':verify,'install':install,'publish':publish}
    commands[sys.argv[1]]()
