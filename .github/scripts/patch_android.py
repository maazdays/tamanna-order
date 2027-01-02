import re,os,glob,subprocess,shutil,sys
NAME=sys.argv[1] if len(sys.argv)>1 else 'TCM Rider'
PERMS=sys.argv[2].split(',') if len(sys.argv)>2 and sys.argv[2] else None
BAR=sys.argv[3] if len(sys.argv)>3 else '#3E9E1C'
LIGHT=BAR.upper() in ('#FFFFFF','#FFF')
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
# status bar: solid brand green, white icons, content never under it
vals=f'{root}/res/values'
open(f'{vals}/tcm_colors.xml','w').write('<?xml version="1.0" encoding="utf-8"?>\n<resources><color name="tcm_green">'+BAR+'</color></resources>\n')
st=open(f'{vals}/styles.xml').read()
extra='<item name="android:statusBarColor">@color/tcm_green</item><item name="android:windowLightStatusBar">'+('true' if LIGHT else 'false')+'</item><item name="android:windowBackground">@color/tcm_green</item><item name="android:windowOptOutEdgeToEdgeEnforcement" tools:targetApi="35">true</item>'
st=re.sub(r'(<style name="AppTheme.NoActionBar"[^>]*>)',lambda m:m.group(1)+extra,st,count=1)
if 'xmlns:tools' not in st: st=st.replace('<resources>','<resources xmlns:tools="http://schemas.android.com/tools">',1)
open(f'{vals}/styles.xml','w').write(st)
print('patched')
