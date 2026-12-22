"""Temporary release QA only. Disposable builds, keys, profiles and localhost on fresh Actions runners."""
import base64, functools, hashlib, http.server, os, platform, plistlib, shutil, subprocess as sp
import tempfile, threading, time
from pathlib import Path
import rs_macos_update as mac
import sign_rs_macos as signer
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

assert os.getenv('GITHUB_ACTIONS') == 'true' and platform.system() == 'Darwin'
w = Path(tempfile.mkdtemp())
source = Path.cwd()
profile = w / 'private-profile'
profile.mkdir()
shutil.copytree(source/'packs/standalone-audio/sound',profile/'imported-sound')
shutil.copyfile(source/'game/tests/fixtures/cities/generated-256.sc2x',profile/'test.sc2x')
def hashes():
    return {f.name: hashlib.sha256(f.read_bytes()).digest() for f in profile.rglob('*') if f.is_file()}
prior = hashes()
served = w/'downloads'
folder = served/'v1.0.0'
folder.mkdir(parents=True)
requested=[]
class Handler(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        requested.append(self.path)
        super().do_GET()
httpd=http.server.ThreadingHTTPServer(('127.0.0.1',0),functools.partial(Handler,directory=str(served)))
threading.Thread(target=httpd.serve_forever,daemon=True).start()
mac.DOWNLOADS='http://127.0.0.1:'+str(httpd.server_port)
key=Ed25519PrivateKey.generate()
mac.public_key=lambda:base64.b64encode(key.public_key().public_bytes_raw()).decode()
def run(*cmd,**kwargs):
    sp.run(list(map(str,cmd)),check=True,timeout=140,**kwargs)
# Preserve the host lookup, updater delegate, URL and version matching, signature settings
# and installation path. Supply the clicks via Sparkle's user driver and a local test feed.
driver=r'''
@interface CIUser : NSObject <SPUUserDriver>
@end
@implementation CIUser
- (void)showUpdateFoundWithAppcastItem:(SUAppcastItem *)item state:(SPUUserUpdateState *)state reply:(void (^)(SPUUserUpdateChoice))reply {
    fprintf(stderr,"RS_FOUND\n");
    reply(getenv("RS_CANCEL") ? SPUUserUpdateChoiceDismiss : SPUUserUpdateChoiceInstall);
}
- (void)showUserInitiatedUpdateCheckWithCancellation:(void (^)(void))callback {}
- (void)showUpdateReleaseNotesWithDownloadData:(SPUDownloadData *)data {}
- (void)showUpdateReleaseNotesFailedToDownloadWithError:(NSError *)error {}
- (void)showDownloadInitiatedWithCancellation:(void (^)(void))callback {}
- (void)showDownloadDidReceiveExpectedContentLength:(uint64_t)n {}
- (void)showDownloadDidReceiveDataOfLength:(uint64_t)n {}
- (void)showDownloadDidStartExtractingUpdate {fprintf(stderr,"RS_EXTRACT\n");}
- (void)showExtractionReceivedProgress:(double)progress {}
- (void)showReadyToInstallAndRelaunch:(void (^)(SPUUserUpdateChoice))reply {reply(SPUUserUpdateChoiceInstall);}
- (void)showInstallingUpdateWithApplicationTerminated:(BOOL)terminated retryTerminatingApplication:(void (^)(void))retry {}
- (void)showUpdateInstalledAndRelaunched:(BOOL)ok acknowledgement:(void (^)(void))reply {fprintf(stderr,"RS_INSTALLED %d\n",ok);reply();}
- (void)showUpdaterError:(NSError *)error acknowledgement:(void (^)(void))reply {NSLog(@"RS_ERROR %@",error);reply();}
- (void)showUpdateNotFoundWithError:(NSError *)error acknowledgement:(void (^)(void))reply {NSLog(@"RS_NONE %@",error);reply();}
- (void)dismissUpdateInstallation {}
@end
'''
text=(mac.SOURCE/'RSUpdater.m').read_text()
text=text.replace('@interface RSUpdater',driver+'\n@interface RSUpdater').replace(
 'SPUStandardUserDriver *driver = [[SPUStandardUserDriver alloc] initWithHostBundle:game delegate:nil];',
 'CIUser *driver = [CIUser new];').replace('https://github.com/Realm667/Reticulating-Splines/releases/download',mac.DOWNLOADS)
assert 'CIUser *driver' in text and mac.DOWNLOADS in text
mac.SOURCE=w
(w/'RSUpdater.m').write_text(text)
marker=w/'launch.txt'
(w/'host.m').write_text('''#import <Cocoa/Cocoa.h>
int main(void) {
 @autoreleasepool {
  [NSApplication sharedApplication];
  NSString *value = NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"];
  [value writeToFile:@"'''+str(marker)+'''" atomically:YES encoding:NSUTF8StringEncoding error:nil];
  [NSApp run];
 }
 return 0;
}''')
location=Path.home()/'Applications'
location.mkdir(exist_ok=True)
app=location/'ReticulatingSplinesReleaseQA.app'
assert not app.exists()
content=app/'Contents'
(content/'MacOS').mkdir(parents=True)
(content/'Resources').mkdir()
run('xcrun','clang','-fobjc-arc','-framework','Cocoa',w/'host.m','-o',content/'MacOS/ReleaseQA')
def versioned(root,v):
    info=dict(CFBundleName='RS Release QA',CFBundleExecutable='ReleaseQA',CFBundlePackageType='APPL',
              CFBundleIdentifier=mac.BUNDLE,LSUIElement=True,**mac.settings(v))
    (root/'Contents/Info.plist').write_bytes(plistlib.dumps(info))
    run('codesign','--force','--sign','-',root)
    run('codesign','--verify','--deep','--strict',root)
start='1.0.0-rc.1'
mac.embed(app,w,'-',start)
versioned(app,start)
next_app=w/'new'/app.name
shutil.copytree(app,next_app,symlinks=True)
versioned(next_app,'1.0.0')
dmg=folder/mac.DMG.format('1.0.0')
run('hdiutil','create','-quiet','-fs','HFS+','-volname','RS QA','-srcfolder',next_app.parent,dmg)
data=dmg.read_bytes()
feed=signer.signed_feed(key,'1.0.0',data,'Disposable update')
signer.verify(key.public_key(),'1.0.0',data,feed)
(folder/mac.FEED).write_bytes(feed)
run('open','-n',app)
def launched(version):
    for _ in range(120):
        if marker.is_file() and marker.read_text()==mac.build_number(version):return
        time.sleep(.5)
    raise RuntimeError('No launch of '+version)
launched(start)
for phase in ('cancel','corrupt','install'):
    print(platform.machine(),phase)
    requested.clear()
    dmg.write_bytes(data if phase!='corrupt' else data[:201]+bytes([data[201]^1])+data[202:])
    env=os.environ.copy()
    if phase=='cancel':env['RS_CANCEL']='1'
    p=sp.Popen([app/mac.EXECUTABLE,'1.0.0'],env=env,stdout=sp.PIPE,stderr=sp.STDOUT,text=True)
    try:out=p.communicate(timeout=125)[0]
    except sp.TimeoutExpired:
        p.terminate()
        print(p.communicate(timeout=10)[0][-2200:])
        raise
    print(out[-1800:])
    assert 'RS_FOUND' in out and p.returncode==0
    assert any('.dmg' in x for x in requested)==(phase!='cancel')
    assert hashes()==prior
    if phase=='corrupt':
        assert 'RS_ERROR' in out and 'RS_INSTALLED' not in out
    if phase=='install':
        launched('1.0.0')
        assert hashes()==prior
    else:
        assert marker.read_text()==mac.build_number(start)
        assert plistlib.loads((content/'Info.plist').read_bytes())['CFBundleVersion']==mac.build_number(start)
    print('PASS',phase)
    time.sleep(2)
run('codesign','--verify','--deep','--strict',app)
print('PASS signed Sparkle transition, relaunch and unchanged city and sound pack',platform.machine())
