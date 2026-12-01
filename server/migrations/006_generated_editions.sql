BEGIN;

-- A generated save creates the relational snapshot before it records
-- the accepted Files revision. Both still commit in the same transaction.
ALTER TABLE webos_surveys.snapshot ALTER CONSTRAINT snapshot_subject_item_ordinal_fkey
    DEFERRABLE INITIALLY DEFERRED;

-- The historical importers and the generated writer share these loaders.
-- No whole-project byte copy is needed to validate an incoming design or response.

CREATE FUNCTION webos_surveys.load_response_facts(who text,file_id uuid,edition bigint,doc jsonb) RETURNS bigint
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE
    s bigint; rr record; ans record; field_part record; rid text; v jsonb;
BEGIN
    IF jsonb_typeof(doc) IS DISTINCT FROM 'object' OR doc->'format' IS DISTINCT FROM '"webos-survey"'::jsonb
      OR doc->'version' IS DISTINCT FROM '1'::jsonb OR doc#>'{survey,v}' IS DISTINCT FROM '1'::jsonb
      OR jsonb_typeof(doc#>'{survey,id}') IS DISTINCT FROM 'string' OR jsonb_typeof(doc->'responses') IS DISTINCT FROM 'array'
      OR (doc ? 'locations' AND jsonb_typeof(doc->'locations') IS DISTINCT FROM 'array') THEN
        RAISE EXCEPTION 'Invalid Surveys file' USING ERRCODE='22023';
    END IF;
    IF ((doc->>'owner') IS NOT NULL OR jsonb_array_length(doc->'responses')>0) AND doc->'owner' IS DISTINCT FROM to_jsonb(who) THEN
        RAISE EXCEPTION 'Responses belong to the signed-in workspace owner' USING ERRCODE='42501';
    END IF;
    INSERT INTO webos_surveys.snapshot(subject,item,ordinal,survey_id,owner_field,has_locations)
      VALUES(who,file_id,edition,doc#>>'{survey,id}',CASE WHEN NOT doc ? 'owner' THEN 'absent' WHEN doc->>'owner' IS NULL THEN 'null' ELSE 'self' END,doc ? 'locations')
      ON CONFLICT(subject,item,ordinal) DO NOTHING RETURNING snapshot INTO s;
    IF s IS NULL THEN
        SELECT snapshot INTO STRICT s FROM webos_surveys.snapshot WHERE (subject,item,ordinal)=(who,file_id,edition);
        RETURN s;
    END IF;
    IF jsonb_array_length(doc->'locations')>100 THEN RAISE EXCEPTION 'Too many response locations' USING ERRCODE='22023'; END IF;
    INSERT INTO webos_surveys.location SELECT s,l->>'id',pos,l->>'name',l->>'timeZone',(l->>'archived')::boolean
      FROM jsonb_array_elements(doc->'locations') WITH ORDINALITY AS x(l,pos);
    FOR rr IN SELECT value AS row,ordinality AS pos FROM jsonb_array_elements(doc->'responses') WITH ORDINALITY LOOP
        v:=rr.row; rid:=v->>'id';
        IF jsonb_typeof(v->'answers') IS DISTINCT FROM 'object' OR jsonb_typeof(v->'fields') IS DISTINCT FROM 'array' THEN
            RAISE EXCEPTION 'Missing response answers or fields' USING ERRCODE='22023';
        END IF;
        INSERT INTO webos_surveys.response VALUES(s,rid,rr.pos,(v->>'at')::numeric,v->>'outcome',v ? 'corrections');
        IF v ? 'location' THEN
            INSERT INTO webos_surveys.recorded_location VALUES(s,rid,v#>>'{location,id}',v#>>'{location,name}',v#>>'{location,timeZone}');
        END IF;
        INSERT INTO webos_surveys.reported_field SELECT s,rid,pos,f->>'id',f->>'label',f->>'value'
          FROM jsonb_array_elements(v->'fields') WITH ORDINALITY AS x(f,pos);
        INSERT INTO webos_surveys.correction SELECT s,rid,pos,(c->>'at')::numeric,c->>'reason'
          FROM jsonb_array_elements(v->'corrections') WITH ORDINALITY AS x(c,pos);
        FOR ans IN SELECT * FROM jsonb_each(v->'answers') LOOP
            INSERT INTO webos_surveys.answer VALUES(s,rid,ans.key,CASE jsonb_typeof(ans.value)
              WHEN 'array' THEN 'ranking' WHEN 'object' THEN 'parts' ELSE 'scalar' END,
              CASE WHEN jsonb_typeof(ans.value) NOT IN ('array','object') THEN ans.value END);
            IF jsonb_typeof(ans.value)='array' THEN
                INSERT INTO webos_surveys.ranked_choice SELECT s,rid,ans.key,pos,c FROM jsonb_array_elements_text(ans.value) WITH ORDINALITY AS x(c,pos);
            ELSIF jsonb_typeof(ans.value)='object' THEN
                FOR field_part IN SELECT * FROM jsonb_each(ans.value) LOOP
                    INSERT INTO webos_surveys.answer_part VALUES(s,rid,ans.key,field_part.key,
                      CASE WHEN jsonb_typeof(field_part.value)<>'array' THEN field_part.value#>>'{}' END);
                    IF jsonb_typeof(field_part.value)='array' THEN
                        INSERT INTO webos_surveys.part_choice SELECT s,rid,ans.key,field_part.key,pos,c
                          FROM jsonb_array_elements_text(field_part.value) WITH ORDINALITY AS x(c,pos);
                    END IF;
                END LOOP;
            END IF;
        END LOOP;
    END LOOP;
    IF EXISTS (SELECT FROM (SELECT zone FROM webos_surveys.location WHERE snapshot=s
        UNION SELECT zone FROM webos_surveys.recorded_location WHERE snapshot=s) zones
        WHERE NOT EXISTS(SELECT FROM pg_timezone_names n WHERE n.name=zones.zone)) THEN
        RAISE EXCEPTION 'Unknown response time zone' USING ERRCODE='22023';
    END IF;
    IF webos_surveys.export_response_facts(s) IS DISTINCT FROM doc-ARRAY['format','version','survey'] THEN
        RAISE EXCEPTION 'Invalid Surveys response history' USING ERRCODE='22023';
    END IF;
    RETURN s;
END;
$$;

CREATE FUNCTION webos_surveys.load_native(who text,file_id uuid,edition bigint,doc jsonb) RETURNS bigint
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE
    survey jsonb; opts jsonb; theme jsonb; s bigint; pg record; qr record;
    p jsonb; q jsonb; v jsonb; fields jsonb; slot text; pn text; qid text; kind text;
BEGIN
    s:=webos_surveys.load_response_facts(who,file_id,edition,doc);
    IF EXISTS(SELECT FROM webos_surveys.design WHERE snapshot=s) THEN RETURN s; END IF;
    survey:=doc->'survey';
    IF jsonb_typeof(survey->'pages') IS DISTINCT FROM 'array' OR jsonb_array_length(survey->'pages') NOT BETWEEN 1 AND 200 THEN
        RAISE EXCEPTION 'A questionnaire needs 1 to 200 pages' USING ERRCODE='22023';
    END IF;
    INSERT INTO webos_surveys.design VALUES(s,survey-ARRAY['v','id','pages','theme','options']);
    IF survey ? 'theme' THEN
        theme:=survey->'theme';
        IF theme ? 'logo' AND jsonb_typeof(theme->'logo') IS DISTINCT FROM 'string' THEN
            RAISE EXCEPTION 'Expected an embedded logo' USING ERRCODE='22023';
        END IF;
        IF length(theme->>'logo')>0 THEN PERFORM webos_surveys.put_logo(s,theme->>'logo');theme:=theme-'logo'; END IF;
        INSERT INTO webos_surveys.design_setting VALUES(s,'theme',theme);
    END IF;
    IF survey ? 'options' THEN
        opts:=survey->'options';
        INSERT INTO webos_surveys.design_setting VALUES(s,'options',opts-ARRAY['buttons','thankYou','disqualify']);
        FOREACH slot IN ARRAY ARRAY['buttons','thankYou','disqualify'] LOOP
            IF opts ? slot THEN INSERT INTO webos_surveys.design_setting VALUES(s,slot,opts->slot); END IF;
        END LOOP;
    END IF;
    -- Insert all ordered pages and questions first so forward page targets are checkable.
    FOR pg IN SELECT value,ordinality AS pos FROM jsonb_array_elements(survey->'pages') WITH ORDINALITY LOOP
        p:=pg.value; pn:=p->>'id';
        IF jsonb_typeof(p->'questions') IS DISTINCT FROM 'array' OR jsonb_array_length(p->'questions')>500 THEN
            RAISE EXCEPTION 'Expected up to 500 questions on a page' USING ERRCODE='22023';
        END IF;
        fields:=p-ARRAY['id','questions'];
        IF jsonb_typeof(p->'logic')='object' THEN fields:=fields-'logic';
        ELSIF p ? 'logic' AND p->'logic'<>'null'::jsonb THEN RAISE EXCEPTION 'Invalid page jump' USING ERRCODE='22023'; END IF;
        INSERT INTO webos_surveys.page VALUES(s,pn,pg.pos,fields);
        FOR qr IN SELECT value,ordinality AS pos FROM jsonb_array_elements(p->'questions') WITH ORDINALITY LOOP
            q:=qr.value; qid:=q->>'id'; kind:=q->>'type';
            fields:=q-ARRAY['id','type','choices','rows','columns','fields','other','none','validation','logic','display'];
            IF q ? 'title' AND jsonb_typeof(q->'title')<>'string' OR q ? 'required' AND jsonb_typeof(q->'required')<>'boolean' THEN
                RAISE EXCEPTION 'Invalid question label or required flag' USING ERRCODE='22023';
            END IF;
            INSERT INTO webos_surveys.question VALUES(s,qid,pn,qr.pos,kind,fields);
            FOREACH slot IN ARRAY ARRAY['choices','rows','columns','fields','other','none','validation','logic'] LOOP
                IF NOT q ? slot THEN CONTINUE; END IF;
                v:=q->slot;
                IF slot IN ('other','none') AND NOT webos_surveys.scalars(v,ARRAY['label'],ARRAY['enabled']) THEN
                    RAISE EXCEPTION 'Invalid choice option' USING ERRCODE='22023';
                END IF;
                IF slot='validation' AND (NOT webos_surveys.scalars(v,ARRAY['kind','message','min','max'],'{}',ARRAY['min','max'])
                    OR v->>'kind' NOT IN ('none','email','number','integer','length') OR kind='textarea' AND v->>'kind' NOT IN ('none','length')
                    OR jsonb_typeof(v->'min')='string' AND v->>'min'<>'' OR jsonb_typeof(v->'max')='string' AND v->>'max'<>'') THEN
                    RAISE EXCEPTION 'Invalid question validation' USING ERRCODE='22023';
                END IF;
                IF NOT (CASE slot
                    WHEN 'choices' THEN kind IN ('single','multi','dropdown','ranking') WHEN 'rows' THEN kind='matrix' WHEN 'columns' THEN kind='matrix'
                    WHEN 'fields' THEN kind IN ('contact','multitext') WHEN 'other' THEN kind IN ('single','multi','dropdown')
                    WHEN 'none' THEN kind='multi' WHEN 'validation' THEN kind IN ('text','textarea')
                    ELSE kind IN ('single','multi','dropdown') END) THEN
                    RAISE EXCEPTION 'Question section % is invalid for %',slot,kind USING ERRCODE='22023';
                END IF;
                INSERT INTO webos_surveys.question_section VALUES(s,qid,slot,CASE WHEN slot IN ('other','none','validation') THEN v ELSE '{}'::jsonb END);
                IF slot='fields' AND kind='contact' THEN
                    INSERT INTO webos_surveys.contact_field SELECT s,qid,key,value FROM jsonb_each(v);
                ELSIF slot IN ('choices','rows','columns','fields') THEN
                    INSERT INTO webos_surveys.question_entry SELECT s,qid,slot,a->>'id',pos,a-'id'
                      FROM jsonb_array_elements(v) WITH ORDINALITY AS entries(a,pos);
                END IF;
            END LOOP;
        END LOOP;
    END LOOP;
    IF EXISTS(SELECT FROM webos_surveys.question qn JOIN webos_surveys.page page USING(snapshot,id) WHERE qn.snapshot=s) THEN
        RAISE EXCEPTION 'Page and question IDs overlap' USING ERRCODE='22023';
    END IF;
    FOR p IN SELECT value FROM jsonb_array_elements(survey->'pages') LOOP
        IF jsonb_typeof(p->'logic')='object' THEN
            INSERT INTO webos_surveys.page_jump VALUES(s,p->>'id',p#>>'{logic,type}',p#>>'{logic,pageId}');
        END IF;
        FOR q IN SELECT value FROM jsonb_array_elements(p->'questions') LOOP
            qid:=q->>'id';
            IF q ? 'logic' THEN
                INSERT INTO webos_surveys.choice_jump SELECT s,qid,key,value->>'type',value->>'pageId' FROM jsonb_each(q->'logic');
            END IF;
            IF q ? 'display' THEN
                v:=q->'display'; INSERT INTO webos_surveys.display_condition VALUES(s,qid,v->>'qid',v->>'op',v->>'value');
            END IF;
        END LOOP;
    END LOOP;
    PERFORM webos_surveys.check_logic(s);
    IF webos_surveys.export_native(s) IS DISTINCT FROM doc THEN RAISE EXCEPTION 'Incomplete Surveys reconstruction' USING ERRCODE='22023'; END IF;
    RETURN s;
END;
$$;

CREATE OR REPLACE FUNCTION webos_surveys.import_response_facts(who text,file_id uuid,edition bigint) RETURNS bigint
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE s bigint;
BEGIN
    SELECT snapshot INTO s FROM webos_surveys.snapshot WHERE (subject,item,ordinal)=(who,file_id,edition);
    IF FOUND THEN RETURN s; END IF;
    RETURN webos_surveys.load_response_facts(who,file_id,edition,
        convert_from(webos_files.revision_bytes(who,file_id,edition),'UTF8')::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION webos_surveys.import_native(who text,file_id uuid,edition bigint) RETURNS bigint
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE s bigint;
BEGIN
    SELECT d.snapshot INTO s FROM webos_surveys.snapshot k JOIN webos_surveys.design d USING(snapshot)
        WHERE (k.subject,k.item,k.ordinal)=(who,file_id,edition);
    IF FOUND THEN RETURN s; END IF;
    RETURN webos_surveys.load_native(who,file_id,edition,
        convert_from(webos_files.revision_bytes(who,file_id,edition),'UTF8')::jsonb);
END;
$$;

CREATE FUNCTION webos_surveys.check_history(who text,file_id uuid,edition bigint,proposed jsonb) RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE prior bigint; prior_survey_id text;
BEGIN
    SELECT k.snapshot,k.survey_id INTO prior,prior_survey_id FROM webos_surveys.snapshot k JOIN webos_surveys.design USING(snapshot)
        WHERE (k.subject,k.item)=(who,file_id) AND k.ordinal<edition ORDER BY k.ordinal DESC LIMIT 1;
    IF EXISTS(SELECT FROM webos_surveys.response WHERE snapshot=prior)
       AND NOT webos_surveys.preserves_history(webos_surveys.export_response_facts(prior)||
               jsonb_build_object('survey',jsonb_build_object('id',prior_survey_id)),
               proposed) THEN
        RAISE EXCEPTION 'Accepted survey responses and corrections must be retained' USING ERRCODE='22023';
    END IF;
END;
$$;

CREATE OR REPLACE FUNCTION webos_surveys.accept_personal(who text,file_id uuid,edition bigint) RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE s bigint;
BEGIN
    IF EXISTS(SELECT FROM webos_files.revision r WHERE (r.subject,r.id,r.ordinal)=(who,file_id,edition)
        AND r.codec IS NOT NULL AND r.codec<>'surveys/1-json-1') THEN
        RAISE EXCEPTION 'File belongs to another native application' USING ERRCODE='22023';
    END IF;
    s:=webos_surveys.import_native(who,file_id,edition);
    PERFORM webos_surveys.check_history(who,file_id,edition,webos_surveys.export_native(s));
    INSERT INTO webos_files.versioned_item VALUES(who,file_id) ON CONFLICT DO NOTHING;
    INSERT INTO webos_files.preview_item VALUES(who,file_id,'surveys') ON CONFLICT DO NOTHING;
    IF NOT EXISTS (SELECT FROM webos_files.preview_item WHERE (subject,id,app)=(who,file_id,'surveys')) THEN
        RAISE EXCEPTION 'File belongs to another native application' USING ERRCODE='22023';
    END IF;
END;
$$;

CREATE FUNCTION webos_surveys.write_edition(who text,file_id uuid,edition bigint,doc jsonb) RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog SET jit=off AS $$
BEGIN
    PERFORM webos_surveys.load_native(who,file_id,edition,doc);
    PERFORM webos_surveys.check_history(who,file_id,edition,doc);
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    RAISE EXCEPTION 'Invalid Surveys project or response history' USING ERRCODE='22023';
END;
$$;

CREATE FUNCTION webos_surveys.read_edition(who text,file_id uuid,edition bigint) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog SET jit=off AS $$
    SELECT webos_surveys.export_native(d.snapshot) FROM webos_surveys.snapshot s JOIN webos_surveys.design d USING(snapshot)
    WHERE (s.subject,s.item,s.ordinal)=(who,file_id,edition)
$$;

CREATE OR REPLACE FUNCTION webos_surveys.capture_revision() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
    IF NEW.codec='surveys/1-json-1'
        OR EXISTS (SELECT FROM webos_files.location WHERE subject=NEW.subject AND id=NEW.id AND lower(name) LIKE '%.survey')
        OR EXISTS (SELECT FROM webos_surveys.snapshot k JOIN webos_surveys.design USING(snapshot) WHERE k.subject=NEW.subject AND k.item=NEW.id)
    THEN
        IF NEW.actor=NEW.subject THEN
            PERFORM webos_surveys.admit_personal(NEW.subject);
        -- The shared generated writer already verified the proposal and its
        -- stored receipt. An earlier proposal can have a different wire digest.
        ELSIF NEW.actor IS DISTINCT FROM webos_files.active_subject()
            OR (NEW.codec IS DISTINCT FROM 'surveys/1-json-1' AND
                webos_teams.submitted_revision('surveys',NEW.subject,NEW.id,NEW.ordinal,NEW.actor,NEW.digest) IS DISTINCT FROM true) THEN
            RAISE EXCEPTION 'A confirmed questionnaire contribution is required' USING ERRCODE='42501';
        END IF;
        IF NEW.codec IS DISTINCT FROM 'surveys/1-json-1' THEN
            PERFORM webos_surveys.accept_personal(NEW.subject,NEW.id,NEW.ordinal);
        END IF;
        IF NEW.actor IS DISTINCT FROM NEW.subject AND NOT EXISTS (SELECT FROM webos_surveys.team_edition e
            WHERE (e.owner_subject,e.item,e.ordinal)=(NEW.subject,NEW.id,NEW.ordinal)) THEN
            RAISE EXCEPTION 'Only a questionnaire design may be contributed' USING ERRCODE='42501';
        END IF;
    END IF;
    RETURN NEW;
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    RAISE EXCEPTION 'Invalid Surveys project or response history' USING ERRCODE='22023';
END;
$$;

INSERT INTO webos_files.project_codec(codec,app,function_schema,writer,reader)
    VALUES('surveys/1-json-1','surveys','webos_surveys','write_edition','read_edition');
INSERT INTO webos_files.project_extension VALUES('.survey','surveys/1-json-1');
REVOKE ALL ON FUNCTION webos_surveys.load_response_facts(text,uuid,bigint,jsonb),
    webos_surveys.load_native(text,uuid,bigint,jsonb),webos_surveys.check_history(text,uuid,bigint,jsonb),
    webos_surveys.write_edition(text,uuid,bigint,jsonb),webos_surveys.read_edition(text,uuid,bigint) FROM PUBLIC;
COMMIT;
