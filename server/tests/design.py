"""Generate a rollback-only replay from the editor templates and native fixtures."""
from copy import deepcopy
import json
from pathlib import Path
import sys
from zipfile import ZipFile
from owner_responses import emit

def negatives(source):
    def bad(name,change):
        doc=deepcopy(source);s=doc['survey'];pages=s['pages'];qs={q['type']:q for p in pages for q in p['questions']}
        change(s,pages,qs);return name,False,doc
    yield bad('no pages',lambda s,p,q:p.clear())
    yield bad('duplicate page',lambda s,p,q:p.append(p[0]))
    yield bad('question and page share ID',lambda s,p,q:p[0].update(id=q['single']['id']))
    yield bad('duplicate question across pages',lambda s,p,q:p[-1]['questions'].append(q['text']))
    yield bad('built-in question key',lambda s,p,q:q['text'].update(id='constructor'))
    yield bad('unsupported question',lambda s,p,q:q['text'].update(type='webcam'))
    yield bad('duplicate choice',lambda s,p,q:q['single']['choices'].append(q['single']['choices'][0]))
    yield bad('matrix row and column share ID',lambda s,p,q:q['matrix']['columns'][0].update(id=q['matrix']['rows'][0]['id']))
    yield bad('missing jump destination',lambda s,p,q:p[0].update(logic={'type':'page','pageId':'missing'}))
    yield bad('backwards page jump',lambda s,p,q:p[1].update(logic={'type':'page','pageId':p[0]['id']}))
    yield bad('backwards choice jump',lambda s,p,q:q['single']['logic'].update(yes={'type':'page','pageId':p[0]['id']}))
    yield bad('unattached choice jump',lambda s,p,q:q['single']['logic'].update(missing={'type':'end'}))
    yield bad('disabled other jump',lambda s,p,q:q['multi']['other'].update(enabled=False))
    yield bad('later condition source',lambda s,p,q:q['single'].update(display={'qid':q['text']['id'],'op':'answered','value':''}))
    yield bad('unavailable condition answer',lambda s,p,q:q['text']['display'].update(value='never'))
    yield bad('rating out of range',lambda s,p,q:q['rating'].update(scale=12))
    yield bad('invalid slider bounds',lambda s,p,q:q['slider'].update(step=0))
    yield bad('date with neither component',lambda s,p,q:q['datetime'].update(date=False,time=False))
    yield bad('options in a text question',lambda s,p,q:q['text'].update(choices=[]))
    yield bad('invalid boolean setting',lambda s,p,q:s['options'].update(numbering='yes'))
    yield bad('invalid validation bound',lambda s,p,q:q['text']['validation'].update(min='abc'))
    yield bad('malformed contact settings',lambda s,p,q:q['contact']['fields']['name'].update(enabled=[]))
    yield bad('logo reference without image',lambda s,p,q:s['theme'].update(logo='logo.png'))
    yield bad('logo media disagrees with bytes',lambda s,p,q:s['theme'].update(logo=s['theme']['logo'].replace('image/gif','image/png')))
    yield bad('invalid logo Base64',lambda s,p,q:s['theme'].update(logo='data:image/gif;base64,?'))
    yield bad('invalid SVG root',lambda s,p,q:s['theme'].update(logo='data:image/svg+xml;base64,PGh0bWwvPg=='))

if __name__=='__main__':
    cases=json.loads(Path(sys.argv[1]).read_bytes());sample=next(t['doc'] for t in cases if t['name']=='Fourteen types and branch graph')
    print('BEGIN; SET LOCAL ROLE webos_live_migrator; CREATE TEMP TABLE fixtures(label text PRIMARY KEY,valid boolean,doc jsonb);')
    for t in cases:emit(t['name'],True,t['doc'])
    for item in negatives(sample):emit(*item)
    with ZipFile(sys.argv[2]) as z:
        for n in z.namelist():
            if n.endswith('.survey'):emit(n,True,json.loads(z.read(n)))
    print(Path(__file__).with_name('design.psql').read_text())
