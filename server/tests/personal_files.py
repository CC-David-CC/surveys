"""Run against a disposable restore using the production Files entry points and role."""
from contextlib import contextmanager
from copy import deepcopy
from hashlib import sha256
import json
import secrets
import sys
import time
from uuid import uuid4

import psycopg


def run(database, generated=False):
    if not database.startswith('webos_qa_'):
        raise ValueError('A private rehearsal database is required')
    with psycopg.connect(dbname=database) as db:
        sql = db.execute
        actors = [r[0] for r in sql("""SELECT h.subject FROM webos_files.home h
            JOIN webos_identity.account a USING(subject) WHERE NOT a.disabled AND h.enabled AND h.state='ready'
            ORDER BY h.subject LIMIT 2""")]
        owner, colleague = actors
        epochs = sql('SELECT t.epoch::text,a.epoch::text FROM webos_files.tree_authority t CROSS JOIN webos_files.admission_authority a').fetchone()

        def login(subject):
            sid, x, y = str(uuid4()), secrets.token_urlsafe(32), secrets.token_urlsafe(32)
            sql("""INSERT INTO webos_identity.registered_session(token_digest,sid,subject,account_generation,deadline,key_x,key_y)
                SELECT %s,%s,subject,generation,%s,%s,%s FROM webos_identity.account WHERE subject=%s""",
                (secrets.token_urlsafe(32), sid, int(time.time())+600, x, y, subject))
            return subject, sid, x, y, *epochs

        @contextmanager
        def session(credentials):
            with db.transaction():
                sql('SET LOCAL ROLE webos_live_files')
                assert sql('SELECT rolsuper,rolbypassrls FROM pg_roles WHERE rolname=current_user').fetchone() == (False,False)
                for key, value in zip(('subject','session','key_x','key_y','tree_epoch','admission_epoch'), credentials, strict=True):
                    sql('SELECT set_config(%s,%s,true)', ('webos_files.'+key,value))
                yield
                sql('RESET ROLE')

        def denied(state, command):
            try:
                with db.transaction():
                    command()
            except psycopg.Error as err:
                if err.sqlstate != state:
                    raise
            else:
                raise AssertionError('Expected '+state)

        def save(path, doc, previous=None, confirmed=True):
            data = doc if isinstance(doc,bytes) else json.dumps(doc,ensure_ascii=False).encode()
            token = f'{previous[0]}.{previous[1]}' if previous and confirmed else None
            return sql('SELECT * FROM webos_files.accept_file(%s,%s,%s,%s,%s)',
                       (path, previous[2] if previous else None, data, sha256(data).hexdigest(), token)).fetchone()

        def read(path, revision):
            model, = sql('SELECT webos_surveys.open_native(%s,%s,%s)',(path,*revision[:2])).fetchone()
            document = json.loads(model) if model is not None else None
            if generated and document is not None:
                rendered, = sql('SELECT webos_files.open_generated(%s,%s,%s)',(path,*revision[:2])).fetchone()
                if rendered is not None:
                    assert sha256(rendered).hexdigest() == revision[2] and json.loads(rendered) == document
            return document

        def move(path, dest, revision):
            sql('SELECT webos_files.change_location(%s,%s,%s,%s)',(path,revision[2],dest,f'{revision[0]}.{revision[1]}'))

        def enroll(subject):
            sql("INSERT INTO webos_files.app_preview VALUES('surveys',%s) ON CONFLICT DO NOTHING",(subject,))

        original = {'format':'webos-survey','version':1,'survey':{'v':1,'id':'fieldlog42','title':'Fictional facilities log',
                    'pages':[{'id':'pageA','questions':[{'id':'work','type':'text','title':'Work order','required':True}]}]},
                    'responses':[],'owner':None}
        answered = deepcopy(original)
        answered['owner'] = owner
        answered['responses'].append({'id':'inspection1','at':1793496600000,'outcome':'complete','answers':{'work':'WO-17'},
                                      'fields':[{'id':'work','label':'Work order','value':'WO-17'}]})
        voided = deepcopy(answered)
        voided['responses'][0]['corrections'] = [{'at':1793496600001,'action':'void','reason':'Review requested'}]
        restored = deepcopy(voided)
        restored['responses'][0]['corrections'].append({'at':1793496600002,'action':'restore','reason':'Work slip confirmed'})
        restored['survey']['pages'][0]['questions'] = []
        path = ['Inspection-'+uuid4().hex+'.survey']
        renamed = ['Archive-'+uuid4().hex+'.survey']
        recovery = ['Recovery-'+uuid4().hex+'.survey']
        generic = ['Generic-'+uuid4().hex+'.txt']
        owner_login, colleague_login = login(owner), login(colleague)
        sql("DELETE FROM webos_files.app_preview WHERE app='surveys' AND subject IN (%s,%s)",(owner,colleague))
        enroll(owner)
        with session(owner_login):
            first = save(path,original)
            assert first[1]==1 and read(path,first)==original
            changed = deepcopy(original)
            changed['survey']['title'] += ' edited'
            second = save(path,changed,first)
            third = save(path,original,second)
            assert third[1]==3 and first[2]==third[2]
            denied('WF409',lambda:save(path,answered,first))
            denied('WF409',lambda:save(path,answered,third,False))
            denied('WF409',lambda:read(path,first))
            accept = save(path,answered,third)
            canceled = save(path,voided,accept)
            final = save(path,restored,canceled)
            assert save(path,restored,final)==final
            denied('WF409',lambda:save(path,voided,accept))
            denied('22023',lambda:save(path,original,final))
            denied('22023',lambda:save(path,voided,final))
            denied('22023',lambda:save(path,b'{"format":"another-app"}',final))
            for field,value in (('at',1793496600100),('answers',{'work':'WO-18'}),('fields',[]),('id','replacement')):
                altered = deepcopy(restored)
                altered['responses'][0][field]=value
                denied('22023',lambda:save(path,altered,final))
            altered = deepcopy(restored)
            altered['responses'][0]['corrections'][0]['reason']='Rewritten'
            denied('22023',lambda:save(path,altered,final))
            extra = deepcopy(restored)
            extra['responses'].append({'id':'inspection2','at':1793496603000,'fields':[],'answers':{},'outcome':'complete'})
            with db.transaction(force_rollback=True):
                appended = save(path,extra,final)
                assert appended[1]==7 and read(path,appended)==extra
            assert read(path,final)==restored
            move(path,renamed,final)
            denied('WF404',lambda:read(path,final))
            copy = save(recovery,voided)
            assert copy[0]!=final[0] and read(recovery,copy)==voided
            ordinary = save(generic,b'not a questionnaire')
            assert read(generic,ordinary) is None
            denied('22023',lambda:move(generic,path,ordinary))
            assert read(generic,ordinary) is None
            denied('42501',lambda:sql('SELECT * FROM webos_surveys.response'))
            denied('42501',lambda:sql('SELECT webos_surveys.export_native(1)'))
            if generated:
                denied('42501',lambda:sql('SELECT webos_surveys.read_edition(%s,%s,%s)',(owner,*final[:2])))
        with session(colleague_login):
            denied('42501',lambda:save(renamed,original))
            denied('42501',lambda:read(renamed,final))
        enroll(colleague)
        with session(colleague_login):
            denied('WF404',lambda:read(renamed,final))
            denied('42501',lambda:save(renamed,restored))
            independent = save(renamed,original)
            assert independent[0]!=final[0] and read(renamed,independent)==original
            denied('WF409',lambda:read(renamed,final))
        fresh = login(owner)
        sql('DELETE FROM webos_identity.registered_session WHERE sid=%s',(owner_login[1],))
        with session(owner_login):
            denied('42501',lambda:read(renamed,final))
        with session(fresh):
            assert read(renamed,final)==restored
        sql("DELETE FROM webos_files.app_preview WHERE app='surveys' AND subject=%s",(owner,))
        with session(fresh):
            denied('42501',lambda:read(renamed,final))
            denied('42501',lambda:save(renamed,restored,final))
            denied('42501',lambda:save(renamed,extra,final))
            denied('42501',lambda:move(renamed,generic,final))
        assert sql('SELECT count(*) FROM webos_surveys.snapshot WHERE subject=%s AND item=%s',(owner,final[0])).fetchone()==(6,)
        if generated:
            total, novel = sql("""SELECT count(*),count(*) FILTER(WHERE r.codec='surveys/1-json-1' AND r.opaque_digest IS NULL
                AND NOT EXISTS(SELECT FROM webos_files.content c WHERE c.digest=r.digest))
                FROM webos_files.revision r WHERE (r.subject,r.id)=(%s,%s)""",(owner,final[0])).fetchone()
            assert total == novel == 6
            legacy_path = ['Earlier-answers-'+uuid4().hex+'.survey']
            enroll(owner)
            sql("DELETE FROM webos_files.project_extension WHERE extension='.survey'")
            legacy_bytes = json.dumps(voided,ensure_ascii=False,indent=2).encode()
            with session(fresh):
                legacy = save(legacy_path,legacy_bytes)
            sql("INSERT INTO webos_files.project_extension VALUES('.survey','surveys/1-json-1')")
            with session(fresh):
                denied('22023',lambda:save(legacy_path,original,legacy))
                new = save(legacy_path,restored,legacy)
                assert new[1]==2 and read(legacy_path,new)==restored
            old_bytes, old_codec = sql("""SELECT webos_files.revision_bytes(r.subject,r.id,r.ordinal),r.codec
                FROM webos_files.revision r WHERE (r.subject,r.id,r.ordinal)=(%s,%s,1)""",(owner,new[0])).fetchone()
            assert old_codec is None and old_bytes==legacy_bytes
            print('PASS six generated editions without serialized blobs and one older response-bearing file converted with intact history and original bytes')
        db.rollback()
        print('PASS private Files owner Save, same-digest stale save, accepted revision, Save As, rename and fresh session reopen')
        print('PASS response, void, restore, removed design question, history immutability and failed edit rollback')
        print('PASS ordinary file routing, malformed adoption, foreign owner, different home, revoked session and enrollment, no direct SQL access')


if __name__=='__main__':
    run(sys.argv[1])
