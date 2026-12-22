"""Generate private, disposable demo checkouts under .build for screenshots and timings."""
import os,subprocess as sp,tempfile,time
from pathlib import Path
base=Path(__file__).resolve().parents[1]/'.build'
base.mkdir(exist_ok=True)
root=Path(tempfile.mkdtemp(dir=base,prefix='demo-'))
env={k:v for k,v in os.environ.items() if not k.startswith('GIT_')}
env.update(GIT_CONFIG_NOSYSTEM='1',GIT_CONFIG_GLOBAL='/dev/null',HOME=str(root))
def git(repo,*args,data=None):
    return sp.check_output(['git','-c','core.hooksPath=/dev/null','-C',repo,*args],input=data,env=env,stderr=sp.PIPE)
names=['atlas-desktop','beacon-api','ember-web','northstar','relay-ios','tide-cli','orbit-docs']
repo=root/names[0]
git(root,'init','-b','master',repo)
subjects=['Polish focus rings in the checkout sheet','Keep recent searches in the sidebar','Add keyboard shortcuts for navigation','Show a clearer empty state for new projects','Move toolbar actions into the inspector','Refresh the workspace after waking from sleep','Handle renamed project folders','Index file names in the background','Restore the last selected branch','Retain local filters across tab switches','Reduce redundant updates while scrolling','Improve contrast in the activity view','Add tests for tab selection','Group search matches by project','Cache recent workspace metadata','Fix the inspector width on compact windows','Align graph markers with labels','Reveal the active document on launch','Keep the review panel open during updates','Show pending changes in the workspace list','Update the sidebar selection indicator','Restore the open tabs in their original order','Add keyboard navigation to the file inspector']
stream=bytearray()
start=int(time.time())-336*110
def commit(i,branch,subject,parents=(),files=None):
    lines=['commit refs/heads/'+branch, 'mark :'+str(i),'committer Alex Chen <alex@example.invalid> '+str(start+i*110)+' +0000','data '+str(len(subject)),subject]
    for j,parent in enumerate(parents):
        lines.append(('from' if j==0 else 'merge')+' :'+str(parent))
    for file,content in (files or {'Sources/Workspace/Recent.swift':'let recentCount = '+str(i)+'\n'}).items():
        lines+=['M 100644 inline '+file,'data '+str(len(content)),content]
    stream.extend(('\n'.join(lines)+'\n\n').encode())
for i in range(1,326):
    commit(i,'master',subjects[i%len(subjects)],(i-1,) if i>1 else ())
commit(326,'feature/search','Match file paths with partial queries',(325,))
commit(327,'master','Update the workspace menu shortcuts',(325,))
commit(328,'master','Merge branch feature/search',(327,326))
commit(329,'agent/sidebar','Add compact spacing to the sidebar',(328,))
commit(330,'staging','Add tests for workspace restoration',(328,))
commit(331,'staging','Merge branch agent/sidebar',(330,329))
commit(332,'agent/review','Group changed files by parent directory',(331,))
commit(333,'staging','Keep review state when switching tabs',(331,))
commit(334,'staging','Merge branch agent/review',(333,332))
commit(335,'staging','Restore file selection after refreshing the workspace',(334,),{
'Sources/Workspace/Selection.swift':'import Foundation\n\nstruct Selection {\n    let file: URL\n    let revision: String\n}\n',
'Sources/Workspace/Inspector.swift':'struct Inspector {\n    var selection: Selection?\n}\n',
'Tests/Workspace/SelectionTests.swift':'import Testing\n',
'Documentation/Shortcuts.md':'# Keyboard shortcuts\n'})
git(repo,'fast-import','--quiet',data=bytes(stream))
git(repo,'switch','staging')
git(repo,'tag','v1.4.0','master')
git(repo,'tag','v1.3.9','master~5')
git(root,'init','--bare','-b','master',root/'remote.git')
git(repo,'config','user.name','Alex Chen')
git(repo,'config','user.email','alex@example.invalid')
git(repo,'config','commit.gpgSign','false')
git(repo,'config','core.hooksPath','/dev/null')
git(repo,'remote','add','origin',root/'remote.git')
git(repo,'push','--set-upstream','origin','master','staging')
git(repo,'worktree','add',root/'search','feature/search')
for name in names[1:]:
    git(root,'clone','--local',repo,root/name)
print(':'.join(str(root/name) for name in names))
