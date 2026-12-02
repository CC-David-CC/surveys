"""Exercise accepted designs and owner-private responses with the production Files role."""
from contextlib import contextmanager
from copy import deepcopy
from hashlib import sha256
import json
import secrets
import sys
import time
from uuid import uuid4

import psycopg


def verify(database, generated=False, *, catalog=False):
    if not database.startswith('webos_qa_surveys_'):
        raise ValueError('Disposable Surveys database required')
    results=[]
    items={}
    subject=None
    with psycopg.connect(dbname=database) as db:
        sql=db.execute
        epochs=sql('SELECT t.epoch::text,a.epoch::text FROM webos_files.tree_authority t CROSS JOIN webos_files.admission_authority a').fetchone()

        def account(preview=True):
            who='user:'+str(uuid4())
            sid=str(uuid4())
            x,y=secrets.token_urlsafe(32),secrets.token_urlsafe(32)
            sql('INSERT INTO webos_identity.account(subject,username,password_hash,created) VALUES(%s,%s,%s,1)',
                (who,'qasurvey'+uuid4().hex[:12],'unusable'))
            sql('INSERT INTO webos_identity.registered_session VALUES(%s,%s,%s,0,%s,%s,%s)',
                (secrets.token_urlsafe(32),sid,who,int(time.time())+600,x,y))
            sql('INSERT INTO webos_teams.enrolled VALUES(%s)',(who,))
            if preview:
                sql("INSERT INTO webos_files.app_preview VALUES('surveys',%s)",(who,))
            return (who,sid,x,y,*epochs)

        @contextmanager
        def session(creds):
            nonlocal subject
            subject=creds[0]
            with db.transaction():
                sql('SET LOCAL ROLE webos_live_files')
                assert sql('SELECT rolsuper,rolbypassrls FROM pg_roles WHERE rolname=current_user').fetchone()==(False,False)
                for k,v in zip(('subject','session','key_x','key_y','tree_epoch','admission_epoch'),creds,strict=True):
                    sql('SELECT set_config(%s,%s,true)',('webos_files.'+k,v))
                if sql('SELECT webos_files.open_home()').fetchone()==('pending',):
                    sql("SELECT webos_files.finish_tree_home(ARRAY['Documents'])")
                yield
                sql('RESET ROLE')

        def one(stmt,*args):
            return sql(stmt,args).fetchone()[0]

        def deny(label,code,operation):
            try:
                with db.transaction():
                    operation()
            except psycopg.Error as err:
                if err.sqlstate!=code:
                    raise
            else:
                raise AssertionError(label)
            results.append(label)

        def info(name):
            if catalog:
                return normalized(sql('SELECT * FROM webos_surveys.open_project(%s,NULL)',(items[subject,name],)).fetchone())
            return sql('SELECT * FROM webos_files.file_info(%s)',([name],)).fetchone()

        def token(rev):
            return f'{rev[0]}.{rev[1]}'

        def normalized(row):
            item,name,revision,digest,size=row[:5]
            items[subject,name]=item
            assert revision.startswith(f'{item}.')
            return item,int(revision.split('.')[1]),digest,size

        def save(name,doc,prev=None):
            b=json.dumps(doc,ensure_ascii=False).encode()
            if catalog:
                return normalized(sql('SELECT * FROM webos_surveys.save_project(%s,%s,%s,%s)',
                    (prev[0] if prev else uuid4(),name,token(prev) if prev else None,b)).fetchone())
            return sql("SELECT * FROM webos_files.accept_file(%s,%s,%s,%s,%s)",
                ([name],prev[2] if prev else None,b,sha256(b).hexdigest(),token(prev) if prev else None)).fetchone()

        def share(name,permission,rev):
            if catalog:
                return one("SELECT webos_teams.share_app_document('surveys',%s,%s,%s,%s,%s)",team,rev[0],token(rev),worker[0],permission)
            return one("SELECT webos_teams.share_document('surveys',%s,%s,%s,%s,%s)",team,[name],token(rev),worker[0],permission)

        def take(target,name,key):
            if catalog:
                item=one("SELECT webos_teams.take_app_document('surveys',%s,%s,%s,%s)",team,target,name,key)
                items[subject,name]=item
                return item
            return one("SELECT webos_teams.take_document('surveys',%s,%s,%s,%s)",team,target,name,key)

        def submit(target,name,rev,base):
            if catalog:
                return one("SELECT webos_teams.submit_app_document('surveys',%s,%s,%s,%s,%s)",team,target,rev[0],token(rev),token(base))
            return one("SELECT webos_teams.submit_document('surveys',%s,%s,%s,%s,%s)",team,target,[name],token(rev),token(base))

        def projects():
            if catalog:
                return sql("SELECT name,permission FROM webos_teams.document_sources('surveys') WHERE catalog").fetchall()
            return sql("SELECT name,permission FROM webos_teams.documents('surveys')").fetchall()

        def read(name,rev):
            if catalog:
                rendered=sql('SELECT * FROM webos_surveys.open_project(%s,%s)',(rev[0],token(rev))).fetchone()[5]
                assert sha256(rendered).hexdigest()==rev[2] and len(rendered)==rev[3]
                return json.loads(rendered)
            model = json.loads(one('SELECT webos_surveys.open_native(%s,%s,%s)',[name],*rev[:2]))
            if generated:
                rendered = one('SELECT webos_files.open_generated(%s,%s,%s)',[name],*rev[:2])
                if rendered is not None:
                    assert sha256(rendered).hexdigest() == rev[2] and json.loads(rendered) == model
            return model

        manager,worker,other=account(),account(),account()
        team=uuid4()
        name='Bench questionnaire.survey'
        local='Bench working copy.survey'
        clean={'format':'webos-survey','version':1,'owner':None,'responses':[],'locations':[],
               'survey':{'v':1,'id':'benchqa01','title':'Bench inspection','pages':[{'id':'inspection','questions':[
                 {'id':'bench','type':'text','title':'Which bench?'}]}]}}
        secret={'id':'submitted','at':1793496600000,'answers':{'bench':'Private bench 42'},
                'outcome':'complete','fields':[{'id':'bench','label':'Which bench?','value':'Private bench 42'}]}
        site={'id':'site-123','name':'Private site','timeZone':'Asia/Tokyo'}
        with session(manager):
            one('SELECT webos_teams.create_business(%s,%s)',team,'Fictional facilities team')
            home=save(name,clean)
            if catalog:
                assert any(r[2]==token(home) for r in sql('SELECT * FROM webos_surveys.list_projects(NULL)').fetchall())
                deny('Catalog save has no named file','WF404',lambda:one('SELECT webos_files.file_info(%s)',[name]))
                deny('Catalog rejects the wrong project format','22023',lambda:save('Other app',{**clean,'format':'webos-records'}))
            deny('Sharing requires a current business member','42501',lambda:share(name,'read',home))
            one('SELECT webos_teams.set_worker(%s,%s,true)',team,worker[0])
            for label,extra in [('Owner-bound',dict(owner=manager[0])),('Location',dict(locations=[site])),
                                ('Answered',dict(owner=manager[0],responses=[secret]))]:
                path=label+'.survey'
                private=save(path,{**clean,**extra})
                deny(label+' file refuses read grant','22023',lambda:share(path,'read',private))
            target=share(name,'read',home)
        with session(other):
            assert projects()==[]
            deny('A different enrolled subject cannot use a known project ID','42501',lambda:take(target,local,uuid4()))
            if catalog:
                deny('Known manager register ID grants no read','WF404',lambda:read(name,home))
        with session(worker):
            assert projects()==[(name,'read')]
            deny('Raw edition view is private','42501',lambda:sql('TABLE webos_surveys.team_edition'))
            request=uuid4();item=take(target,local,request)
            assert take(target,local,request)==item
            base=info(local)
            assert base[2]==home[2] and read(local,base)==clean
            edited=deepcopy(clean);edited['survey']['title']='Worker wording'
            changed=save(local,edited,base)
            deny('Read grant cannot submit changed design','42501',lambda:submit(target,local,changed,home))
        with session(manager):
            share(name,'edit',home)
        with session(worker):
            accepted=submit(target,local,changed,home)
            assert accepted==f'{home[0]}.2' and submit(target,local,changed,home)==accepted
        with session(manager):
            latest=info(name)
            assert read(name,latest)==edited
            revised=deepcopy(edited);revised['survey']['title']='Manager wording'
            changed_owner=save(name,revised,latest)
        with session(worker):
            draft=deepcopy(edited);draft['survey']['title']='Unsubmitted wording'
            saved_draft=save(local,draft,changed)
            deny('Stale contribution preserves both editions','WF409',lambda:submit(target,local,saved_draft,latest))
            assert read(local,saved_draft)==draft
            next_local='Next.survey';take(target,next_local,uuid4());next_base=info(next_local)
            local_private=save(next_local,{**revised,'responses':[secret],'owner':worker[0]},next_base)
            deny('Worker response cannot be submitted to manager','WF409',lambda:submit(target,next_local,local_private,changed_owner))
            assert read(next_local,local_private)['responses']==[secret]
        with session(manager):
            assert read(name,changed_owner)==revised
            location=save(name,{**revised,'locations':[site]},changed_owner)
        with session(worker):
            assert projects()==[]
            deny('Old grant cannot take a revision with a private location','42501',lambda:take(target,'Location request.survey',uuid4()))
            deny('Retry cannot acknowledge an inaccessible project','42501',lambda:take(target,local,request))
        with session(manager):
            clean_again=save(name,revised,location)
        with session(worker):
            assert projects()==[(name,'edit')]
        with session(manager):
            own_answer=save(name,{**revised,'responses':[secret],'owner':manager[0]},clean_again)
        with session(worker):
            assert projects()==[]
            deny('Old grant cannot take response-bearing bytes','42501',lambda:take(target,'Answer request.survey',uuid4()))
            deny('Old submission cannot return a receipt for a now-private project','42501',lambda:submit(target,local,changed,home))
            assert read(local,saved_draft)==draft
        with session(manager):
            assert read(name,own_answer)['responses']==[secret]
            assert share(name,'none',own_answer)==target
            if catalog:
                assert one("SELECT count(*) FROM webos_teams.app_document_grants('surveys',%s,%s)",team,own_answer[0])==0
                deny('Accepted response cannot be overwritten','22023',lambda:save(name,revised,own_answer))
                deny('Stale catalog save preserves current responses','WF409',lambda:save(name,revised,clean_again))
                clone=save('Owner backup',{**revised,'responses':[secret],'owner':manager[0]})
                assert clone[0]!=own_answer[0] and read('Owner backup',clone)==read(name,own_answer)
            else:
                assert one("SELECT count(*) FROM webos_teams.document_grants('surveys',%s,%s)",team,[name])==0
        if catalog:
            with session(worker):
                deny('Worker cannot import owner-private response bytes','42501',lambda:save('Owner backup',
                     {**revised,'responses':[secret],'owner':manager[0]}))
            unenrolled=account(preview=False)
            with session(unenrolled):
                deny('An unenrolled account cannot save a response','42501',lambda:save('Unavailable',
                     {**revised,'responses':[secret],'owner':unenrolled[0]}))
                deny('An unenrolled account cannot list private projects','42501',lambda:sql('SELECT * FROM webos_surveys.list_projects(NULL)'))
            results.append('Same owner can reconstruct private history under an independent catalog ID')
        assert one("""SELECT r.actor FROM webos_files.revision r WHERE (r.subject,r.id,r.ordinal)=(%s,%s,2)""",manager[0],home[0])==worker[0]
        results.extend(['Accepted working-copy and author survive retry','Manager can withdraw the grant after making the project private',
                        'Independent private responses and worker draft survive loss of sharing'])
        if generated:
            assert one("""SELECT count(*) FROM webos_files.revision r WHERE (r.subject,r.id)=(%s,%s)
                AND r.codec='surveys/1-json-1' AND r.opaque_digest IS NULL""",manager[0],home[0])==6
        if generated and not catalog:
            legacy_name, legacy_local = 'Earlier questionnaire.survey','Earlier working copy.survey'
            sql("DELETE FROM webos_files.project_extension WHERE extension='.survey'")
            with session(manager):
                legacy_base = save(legacy_name,clean)
                legacy_project = share(legacy_name,'edit',legacy_base)
            with session(worker):
                take(legacy_project,legacy_local,uuid4())
                legacy_draft = save(legacy_local,edited,info(legacy_local))
            sql("INSERT INTO webos_files.project_extension VALUES('.survey','surveys/1-json-1')")
            with session(worker):
                legacy_receipt = submit(legacy_project,legacy_local,legacy_draft,legacy_base)
                assert legacy_receipt==f'{legacy_base[0]}.2'
                assert submit(legacy_project,legacy_local,legacy_draft,legacy_base)==legacy_receipt
            with session(manager):
                accepted_legacy = info(legacy_name)
                assert read(legacy_name,accepted_legacy)==edited
            migrated = sql("""SELECT codec,opaque_digest,actor FROM webos_files.revision
                WHERE (subject,id,ordinal)=(%s,%s,2)""",(manager[0],legacy_base[0])).fetchone()
            assert migrated==('surveys/1-json-1',None,worker[0])
            for who,revision in ((worker[0],legacy_draft),(manager[0],legacy_base)):
                assert sql("""SELECT codec,encode(sha256(webos_files.revision_bytes(subject,id,ordinal)),'hex')
                    FROM webos_files.revision WHERE (subject,id,ordinal)=(%s,%s,%s)""",(who,*revision[:2])).fetchone()==(None,revision[2])
            results.append('Earlier manager and worker projects stay byte-identical and the one accepted contribution is generated')
        db.rollback()
    return results


if __name__=='__main__':
    print(json.dumps(verify(sys.argv[1]),indent=2))
