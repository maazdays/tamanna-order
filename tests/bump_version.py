#!/usr/bin/env python3
"""Bump every version stamp before a deploy (run from repo root):
version.json "web", var W= in the store and rider apps, and var BUILD= (which makes
open store/rider screens auto-refresh to the new version)."""
import json, re, datetime
v = json.load(open('version.json')); v['web'] = int(v['web']) + 1
json.dump(v, open('version.json', 'w'))
build = (datetime.datetime.utcnow() + datetime.timedelta(hours=5, minutes=30)).strftime('%Y-%m-%d-%H%M')
for f in ['admin/index.html', 'partner/index.html']:
    s = open(f).read()
    s = re.sub(r"var W=\d+;", "var W=%d;" % v['web'], s, count=1)
    s = re.sub(r"var BUILD='\d{4}-\d{2}-\d{2}-\d{4}'", "var BUILD='%s'" % build, s)
    assert "var m=/var BUILD='([^']+)'/" in s, f + ': version check pattern damaged'
    open(f, 'w').write(s)
print('web', v['web'], 'build', build)
