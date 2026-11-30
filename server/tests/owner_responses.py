"""Emit a rollback-only PostgreSQL replay. Optionally include the two buyer-ticket ZIP openings."""
import argparse
import copy
import json
from pathlib import Path
from zipfile import ZipFile

def cases():
    survey={'v':1,'id':'survey42','title':'Facilities inspection','pages':[{'id':'pageA','questions':[]}]}
    bare={'format':'webos-survey','version':1,'survey':survey,'responses':[]}
    yield 'portable empty design without owner or locations',True,bare
    project={**bare,'owner':'@owner','locations':[
        {'id':'tokyo-01','name':'East office','timeZone':'UTC','archived':True},
        {'id':'london-1','name':'London','timeZone':'Europe/London'},
        {'id':'chicago-1','name':'Chicago','timeZone':'America/Chicago','archived':False}]}
    answers={'work':'WO-17','score':0,'metres':123.125,'rank':['cB','cA'],
             'colors':{'c':['cA','_other'],'t':'green'},'visit':{'c':'yes'},
             'conditionGrid':{'roof':['fair','wet'],'floor':['dry']},'singleGrid':{'north':'dry'},
             'contact':{'name':'Fictional tester','email':'tester@example.invalid'},'day':'2028-02-29'}
    sample={'id':'first','at':1793496600000,'outcome':'complete','answers':answers,
        'location':{'id':'tokyo-01','name':'Tokyo workshop','timeZone':'Asia/Tokyo'},
        'fields':[{'id':'work','label':'Original work order','value':'WO-17'},
                  {'id':'score','label':'Rating at submission','value':'0'},
                  {'label':'Earlier imported field','value':'kept'}],
        'corrections':[{'at':1793496600001,'action':'void','reason':'Checked twice'},
                       {'at':1793496600002,'action':'restore','reason':'First check confirmed'}]}
    project['responses']=[sample,{'id':'second','at':1793496600000,'fields':[],'answers':{},'corrections':[]},
                          {'id':'excluded','at':1793496600000,'outcome':'disqualified','fields':[],'answers':{'visit':{'c':'no'}}}]
    yield 'independent locations, complete and disqualified responses and two corrections',True,project
    def bad(name,change):
        item=copy.deepcopy(project);change(item,item['responses'][0]);return name,False,item
    yield bad('other owner',lambda p,r:p.update(owner='@other'))
    yield bad('absent response owner',lambda p,r:p.pop('owner'))
    yield bad('wrong app',lambda p,r:p.update(format='webos-other'))
    yield bad('wrong schema',lambda p,r:p.update(version=2))
    yield bad('wrong design id',lambda p,r:p['survey'].update(id='!'))
    yield bad('duplicate response',lambda p,r:p['responses'].append(r))
    yield bad('wrong response shape',lambda p,r:r.update(answers=[]))
    yield bad('missing fields',lambda p,r:r.pop('fields'))
    yield bad('unknown outcome',lambda p,r:r.update(outcome='unknown'))
    yield bad('bad timestamp',lambda p,r:r.update(at=9000000000000000))
    yield bad('unregistered response location',lambda p,r:r['location'].update(id='absent-zone'))
    yield bad('unknown zone at submission',lambda p,r:r['location'].update(timeZone='Unknown/Zone'))
    yield bad('wrong location collection type',lambda p,r:p.update(locations={}))
    yield bad('duplicate location id',lambda p,r:p['locations'].append(p['locations'][0]))
    yield bad('duplicate folded location name',lambda p,r:p['locations'][0].update(name=' LONDON '))
    yield bad('restore without void',lambda p,r:r.update(corrections=r['corrections'][1:]))
    yield bad('missing correction timestamp',lambda p,r:r['corrections'][0].pop('at'))
    yield bad('invalid correction reason',lambda p,r:r['corrections'][0].update(reason='x'*301))
    yield bad('duplicate ranked choice',lambda p,r:r['answers'].update(rank=['a','a']))
    yield bad('duplicate matrix selection within a row',lambda p,r:r['answers']['conditionGrid'].update(roof=['fair','fair']))
    yield bad('unsupported nested answer attribute',lambda p,r:r['answers']['contact'].update(name={'nested':'text'}))
    yield bad('non-string display value',lambda p,r:r['fields'][0].update(value=20))
    yield bad('non-string selected choice',lambda p,r:r['answers']['colors'].update(c=[2]))
    yield bad('wrong key for archived question',lambda p,r:r['answers'].update({'bad key':'x'}))

def emit(label,valid,project):
    payload=json.dumps(project,ensure_ascii=False).encode().hex()
    print(f"INSERT INTO fixtures VALUES(convert_from(decode('{label.encode().hex()}','hex'),'UTF8'),{str(valid).lower()},convert_from(decode('{payload}','hex'),'UTF8')::jsonb);")

if __name__=='__main__':
    parser=argparse.ArgumentParser();parser.add_argument('--story-zip',type=Path);args=parser.parse_args()
    print('BEGIN; SET LOCAL ROLE webos_live_migrator; CREATE TEMP TABLE fixtures(label text PRIMARY KEY,valid boolean NOT NULL,doc jsonb NOT NULL);')
    for example in cases():emit(*example)
    if args.story_zip:
        with ZipFile(args.story_zip) as z:
            paths=[n for n in z.namelist() if n.endswith('.survey')];assert len(paths)==2
            for n in paths:emit(n,True,json.loads(z.read(n)))
    print(Path(__file__).with_name('owner_responses.psql').read_text())
