"""Package the device build with entitlement-bearing ad hoc signatures for re-signing."""
import hashlib
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import zipfile

import yaml

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / 'apple/ClashClient'
PRODUCTS = ROOT / '.build/ios/Build/Products/Release-iphoneos'
DIST = ROOT / '.build/export'
OUT = DIST / 'Clash-1.0.21-4.ipa'
BASE = yaml.safe_load((SRC / 'project.yml').read_text())['settings']['base']['CLASH_BUNDLE_BASE']
GROUP = 'group.' + BASE
EXTENSIONS = {
    'ClashiOSExtension.appex': ('extension', 'com.apple.networkextension.packet-tunnel', 'Extension/Extension.entitlements'),
    'ClashShareExtension.appex': ('share', 'com.apple.share-services', 'ShareExtension/ShareExtension.entitlements'),
    'ClashControlsExtension.appex': ('controls', 'com.apple.widgetkit-extension', 'ControlsExtension/ControlsExtension.entitlements')
}

def call(*args, cwd=None):
    return subprocess.check_output([str(arg) for arg in args], cwd=cwd)

def info(path):
    return plistlib.loads((path / 'Info.plist').read_bytes())

def getEntitlements(relative):
    contents = (SRC / relative).read_text().replace('$(CLASH_APP_GROUP)', GROUP)
    assert '$(' not in contents
    entitlements = plistlib.loads(contents.encode())
    assert entitlements['com.apple.security.application-groups'] == [GROUP]
    shouldTunnel = relative in ('ClashClient.entitlements','Extension/Extension.entitlements')
    expected = {'com.apple.security.application-groups': [GROUP]}
    if shouldTunnel:
        expected['com.apple.developer.networking.networkextension'] = ['packet-tunnel-provider']
    assert 'com.apple.developer.networking.wifi-info' not in entitlements
    assert entitlements == expected
    return entitlements

def sign(bundle, temp, relative=None):
    cmd = ['/usr/bin/codesign','--force','--sign','-','--timestamp=none','--generate-entitlement-der']
    if relative:
        ent = temp / (bundle.name + '.entitlements')
        ent.write_bytes(plistlib.dumps(getEntitlements(relative)))
        cmd.extend(['--entitlements',ent])
    call(*cmd,bundle)

def verify(bundle, expectedID, entitlements=None):
    data = info(bundle)
    assert data['CFBundleIdentifier'] == expectedID
    # The prebuilt framework has its own target version. App and extensions ship as build 4.
    assert data['CFBundleShortVersionString'] == '1.0.21'
    assert data['CFBundleVersion'] == ('1' if bundle.suffix == '.framework' else '4')
    assert data['CFBundleSupportedPlatforms'] == ['iPhoneOS']
    binary = bundle / data['CFBundleExecutable']
    assert call('lipo','-archs',binary).strip() == b'arm64'
    call('codesign','--verify','--strict',bundle)
    if entitlements:
        signed = call('codesign','-d','--entitlements','-','--xml',bundle)
        assert plistlib.loads(signed) == getEntitlements(entitlements)
    print(bundle.name,expectedID,'arm64, iPhoneOS, signature verified')

def package():
    DIST.mkdir(exist_ok=True, parents=True)
    assert (PRODUCTS / 'Clash.app/Clash').is_file()
    with tempfile.TemporaryDirectory(dir=DIST,prefix='package-') as name:
        work = Path(name)
        stage = work / 'Payload/Clash.app'
        stage.parent.mkdir()
        call('ditto','--norsrc','--noextattr','--noqtn',PRODUCTS / 'Clash.app',stage)
        assert {x.name for x in (stage / 'PlugIns').glob('*.appex')} == EXTENSIONS.keys()
        assert not list(stage.rglob('embedded.mobileprovision'))
        assert info(stage)['ClashSourceRevision'] == '58383bd-loop.4'
        assert set(info(stage)['NSBonjourServices']) == {'_airplay._tcp', '_raop._tcp'}
        assert not any(p.name in ('pairing.json', 'Clash-Home.json', 'server.key') for p in stage.rglob('*'))
        for framework in sorted(stage.rglob('*.framework')):
            sign(framework, work)
        for library in sorted(stage.rglob('*.dylib')):
            sign(library, work)
        for item, (_, _, relative) in EXTENSIONS.items():
            sign(stage / 'PlugIns' / item, work, relative)
        sign(stage,work,'ClashClient.entitlements')
        archive = work / 'Clash.ipa'
        call('/usr/bin/zip','-qry',archive,'Payload',cwd=work)
        with zipfile.ZipFile(archive) as z:
            assert z.testzip() is None
            names = z.namelist()
            assert all(n.startswith('Payload/Clash.app/') or n == 'Payload/' for n in names)
            shortcut_metadata = 'Payload/Clash.app/Metadata.appintents/root.ssu.yaml'
            if shortcut_metadata in names:
                assert z.read(shortcut_metadata).startswith(b'apiVersion: ssu/v1')
            assert not [n for n in names if n != shortcut_metadata and n.lower().endswith(('.mobileprovision','.pem','.key','.yaml','.yml','.p12','.cer','.pfx','.sqlite','.db','.ovpn','.conf','.ds_store'))]
            assert len(names)==len(set(names))
        extracted = work / 'extracted'
        call('ditto','-x','-k',archive,extracted)
        app = extracted / 'Payload/Clash.app'
        call('codesign','--verify','--strict','--deep',app)
        verify(app,BASE,'ClashClient.entitlements')
        verify(app / 'Frameworks/Clash.framework',BASE+'.core')
        for item,(suffix,ext,entitlement) in EXTENSIONS.items():
            plugin = app / 'PlugIns' / item
            verify(plugin,BASE+'.'+suffix,entitlement)
            assert info(plugin)['NSExtension']['NSExtensionPointIdentifier']==ext
        assert info(app)['CFBundleDisplayName'] == 'Clash'
        assert info(app)['CFBundleURLTypes'][0]['CFBundleURLSchemes'] == ['clashloop']
        strings = plistlib.loads((app / 'zh-Hans.lproj/Localizable.strings').read_bytes())
        assert strings['Loopback Addresses']=='回环地址'
        print('Chinese labels:',*[strings[k] for k in ('Tunnel & Routes','VPN Addresses','Loopback Addresses')])
        digest=hashlib.sha256(archive.read_bytes()).hexdigest()
        archive.replace(OUT)
        (DIST/'loop-4.sha256').write_text(digest+'  '+OUT.name+'\n')
        print(OUT.name, OUT.stat().st_size, 'bytes, SHA256',digest)
if __name__ == '__main__':
    package()
