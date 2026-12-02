import re,os,glob,subprocess,shutil,sys
NAME=sys.argv[1] if len(sys.argv)>1 else 'TCM Rider'
PERMS=sys.argv[2].split(',') if len(sys.argv)>2 and sys.argv[2] else None
root='android/app/src/main'
m=open(f'{root}/AndroidManifest.xml').read()
perms=PERMS if PERMS is not None else ['android.permission.ACCESS_FINE_LOCATION','android.permission.ACCESS_COARSE_LOCATION','android.permission.CAMERA']
add=''.join(f'    <uses-permission android:name="{p}" />\n' for p in perms if p not in m)
m=m.replace('</manifest>',add+'    <uses-feature android:name="android.hardware.camera" android:required="false" />\n    <uses-feature android:name="android.hardware.location.gps" android:required="false" />\n</manifest>')
open(f'{root}/AndroidManifest.xml','w').write(m)
sx=f'{root}/res/values/strings.xml'
s=open(sx).read();s=re.sub(r'(<string name="app_name">)[^<]*',lambda m:m.group(1)+NAME,s);s=re.sub(r'(<string name="title_activity_main">)[^<]*',lambda m:m.group(1)+NAME,s);open(sx,'w').write(s)
shutil.rmtree(f'{root}/res/mipmap-anydpi-v26',ignore_errors=True)
sizes={'mdpi':48,'hdpi':72,'xhdpi':96,'xxhdpi':144,'xxxhdpi':192}
for d,px in sizes.items():
    for name in ['ic_launcher.png','ic_launcher_round.png','ic_launcher_foreground.png']:
        out=f'{root}/res/mipmap-{d}/{name}'
        if os.path.exists(out) or name!='ic_launcher_foreground.png':
            shutil.copyfile(f'icons/{d}.png',out)
print('patched')
