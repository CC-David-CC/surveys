BEGIN;
-- Independent facts are aggregated by their own keys before building the editable file.
CREATE FUNCTION webos_surveys.flat(obj jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE SET search_path=pg_catalog AS $$
    SELECT CASE WHEN jsonb_typeof(obj)='object' THEN NOT EXISTS(SELECT FROM jsonb_each(obj) WHERE jsonb_typeof(value) IN ('object','array')) ELSE false END;
$$;
-- Missing optional keys are preserved. Present keys must be native scalars of their declared type.
CREATE FUNCTION webos_surveys.scalars(obj jsonb,st text[],bo text[] DEFAULT '{}',nu text[] DEFAULT '{}')
RETURNS boolean LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE SET search_path=pg_catalog AS $$
    SELECT CASE WHEN jsonb_typeof(obj)='object' THEN NOT EXISTS(SELECT FROM jsonb_each(obj)
       WHERE NOT CASE jsonb_typeof(value) WHEN 'string' THEN key=ANY(st) WHEN 'boolean' THEN key=ANY(bo)
                 WHEN 'number' THEN key=ANY(nu) ELSE false END) ELSE false END;
$$;
CREATE DOMAIN webos_surveys.design_id AS webos_surveys.part_id CHECK (VALUE NOT IN ('__proto__','constructor','prototype',
    'toString','toLocaleString','valueOf','hasOwnProperty','isPrototypeOf','propertyIsEnumerable',
    '__defineGetter__','__defineSetter__','__lookupGetter__','__lookupSetter__'));
CREATE TABLE webos_surveys.design (
    snapshot bigint PRIMARY KEY REFERENCES webos_surveys.snapshot, attributes jsonb NOT NULL CHECK(webos_surveys.flat(attributes)),
    CHECK (attributes ? 'title' AND webos_surveys.scalars(attributes,ARRAY['title','description'],'{}',ARRAY['createdAt','updatedAt']))
);
CREATE TABLE webos_surveys.design_setting (
    snapshot bigint REFERENCES webos_surveys.design, section text CHECK(section IN ('theme','options','buttons','thankYou','disqualify')),
    attributes jsonb NOT NULL CHECK(webos_surveys.flat(attributes)), PRIMARY KEY(snapshot,section),
    CHECK (CASE section WHEN 'theme' THEN webos_surveys.scalars(attributes,ARRAY['preset','accent','background','surface','text','font','radius','answerStyle','logo','logoAlign'])
        WHEN 'options' THEN webos_surveys.scalars(attributes,ARRAY['format','progressBar','closedMessage'],ARRAY['numbering','requiredMark','pageTitles','allowBack'])
        WHEN 'buttons' THEN webos_surveys.scalars(attributes,ARRAY['prev','next','done'])
        WHEN 'thankYou' THEN webos_surveys.scalars(attributes,ARRAY['title','message','redirect'])
        ELSE webos_surveys.scalars(attributes,ARRAY['title','message']) END)
);
CREATE TABLE webos_surveys.logo (
    snapshot bigint PRIMARY KEY REFERENCES webos_surveys.design, media text NOT NULL CHECK(media IN ('image/png','image/jpeg','image/gif','image/webp','image/svg+xml')),
    digest text NOT NULL REFERENCES webos_files.content
);
CREATE TABLE webos_surveys.page (
    snapshot bigint REFERENCES webos_surveys.design, id webos_surveys.design_id, pos integer NOT NULL CHECK(pos BETWEEN 1 AND 200),
    attributes jsonb NOT NULL CHECK(webos_surveys.flat(attributes)), PRIMARY KEY(snapshot,id), UNIQUE(snapshot,pos),
    CHECK (webos_surveys.scalars(attributes-'logic',ARRAY['title','description'],ARRAY['randomize']))
);
CREATE TABLE webos_surveys.question (
    snapshot bigint, id webos_surveys.design_id, page webos_surveys.design_id NOT NULL, pos integer NOT NULL CHECK(pos BETWEEN 1 AND 500),
    kind text NOT NULL CHECK(kind IN ('single','multi','dropdown','rating','nps','matrix','slider','ranking','text','textarea','multitext','contact','datetime','statement')),
    attributes jsonb NOT NULL CHECK(webos_surveys.flat(attributes)), PRIMARY KEY(snapshot,id), UNIQUE(snapshot,page,pos),
    CHECK (webos_surveys.scalars(attributes,
        ARRAY['title','description','requiredMessage','layout','minLabel','maxLabel','placeholder','shape'],
        ARRAY['required','randomize','multi','time','date'],ARRAY['min','max','scale','step','minSelect','maxSelect'])),
    CHECK ((kind<>'rating' OR NOT attributes ? 'scale' OR ((attributes->>'scale')::numeric BETWEEN 2 AND 10 AND (attributes->>'scale')::numeric=trunc((attributes->>'scale')::numeric)))
       AND (kind<>'slider' OR ((attributes->>'min')::numeric<(attributes->>'max')::numeric AND (attributes->>'step')::numeric>0))
       AND (kind<>'datetime' OR coalesce((attributes->>'date')::boolean,true) OR coalesce((attributes->>'time')::boolean,false))
       AND (kind<>'statement' OR NOT coalesce((attributes->>'required')::boolean,false))),
    FOREIGN KEY(snapshot,page) REFERENCES webos_surveys.page
);
CREATE TABLE webos_surveys.question_section (
    snapshot bigint, question webos_surveys.design_id, slot text CHECK(slot IN ('choices','rows','columns','fields','other','none','validation','logic')),
    attributes jsonb NOT NULL CHECK(webos_surveys.flat(attributes)),
    PRIMARY KEY(snapshot,question,slot), FOREIGN KEY(snapshot,question) REFERENCES webos_surveys.question
);
CREATE TABLE webos_surveys.question_entry (
    snapshot bigint, question webos_surveys.design_id, slot text CHECK(slot IN ('choices','rows','columns','fields')),
    id webos_surveys.design_id CHECK(id NOT IN ('_other','_none')), pos integer NOT NULL CHECK(pos BETWEEN 1 AND 500),
    attributes jsonb NOT NULL CHECK(webos_surveys.flat(attributes) AND attributes ? 'label' AND jsonb_typeof(attributes->'label')='string'),
    CHECK (webos_surveys.scalars(attributes,ARRAY['label'],'{}',CASE WHEN slot='columns' THEN ARRAY['weight'] ELSE '{}'::text[] END)),
    PRIMARY KEY(snapshot,question,id), UNIQUE(snapshot,question,slot,pos),
    FOREIGN KEY(snapshot,question,slot) REFERENCES webos_surveys.question_section
);
CREATE TABLE webos_surveys.contact_field (
    snapshot bigint, question webos_surveys.design_id, id webos_surveys.design_id, attributes jsonb NOT NULL CHECK(webos_surveys.flat(attributes)),
    CHECK(id IN ('name','company','address','address2','city','state','zip','country','email','phone')
        AND webos_surveys.scalars(attributes,ARRAY['label'],ARRAY['enabled','required'])),
    PRIMARY KEY(snapshot,question,id), FOREIGN KEY(snapshot,question) REFERENCES webos_surveys.question
);
CREATE TABLE webos_surveys.page_jump (
    snapshot bigint, page webos_surveys.design_id, kind text NOT NULL CHECK(kind IN ('page','end','disqualify')), target webos_surveys.design_id,
    PRIMARY KEY(snapshot,page), FOREIGN KEY(snapshot,page) REFERENCES webos_surveys.page,
    FOREIGN KEY(snapshot,target) REFERENCES webos_surveys.page, CHECK ((kind='page')=(target IS NOT NULL))
);
CREATE TABLE webos_surveys.choice_jump (
    snapshot bigint, question webos_surveys.design_id, choice webos_surveys.design_id, kind text NOT NULL CHECK(kind IN ('page','end','disqualify')),
    target webos_surveys.design_id, PRIMARY KEY(snapshot,question,choice),
    FOREIGN KEY(snapshot,question) REFERENCES webos_surveys.question, FOREIGN KEY(snapshot,target) REFERENCES webos_surveys.page,
    CHECK ((kind='page')=(target IS NOT NULL))
);
CREATE TABLE webos_surveys.display_condition (
    snapshot bigint, question webos_surveys.design_id, source webos_surveys.design_id NOT NULL,
    op text NOT NULL CHECK(op IN ('is','isNot','answered','notAnswered')), value text NOT NULL,
    PRIMARY KEY(snapshot,question), FOREIGN KEY(snapshot,question) REFERENCES webos_surveys.question,
    FOREIGN KEY(snapshot,source) REFERENCES webos_surveys.question, CHECK(question<>source)
);

CREATE FUNCTION webos_surveys.jump_value(kind text,target text) RETURNS jsonb LANGUAGE sql IMMUTABLE
SET search_path=pg_catalog AS $$ SELECT jsonb_strip_nulls(jsonb_build_object('type',kind,'pageId',target)) $$;
CREATE FUNCTION webos_surveys.export_question(s bigint,q text) RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
    SELECT jsonb_build_object('id',x.id,'type',x.kind)||x.attributes||
      coalesce((SELECT jsonb_object_agg(b.slot,CASE
        WHEN b.slot='fields' AND x.kind='contact' THEN (SELECT coalesce(jsonb_object_agg(f.id,f.attributes),'{}') FROM webos_surveys.contact_field f
            WHERE (f.snapshot,f.question)=(s,q))
        WHEN b.slot IN ('choices','rows','columns','fields') THEN (SELECT coalesce(jsonb_agg(jsonb_build_object('id',a.id)||a.attributes ORDER BY pos),'[]')
            FROM webos_surveys.question_entry a WHERE (a.snapshot,a.question,a.slot)=(s,q,b.slot))
        WHEN b.slot='logic' THEN (SELECT coalesce(jsonb_object_agg(j.choice,webos_surveys.jump_value(j.kind,j.target)),'{}') FROM webos_surveys.choice_jump j
            WHERE (j.snapshot,j.question)=(s,q))
        ELSE b.attributes END) FROM webos_surveys.question_section b WHERE (b.snapshot,b.question)=(s,q)),'{}')||
      coalesce((SELECT jsonb_build_object('display',jsonb_build_object('qid',c.source,'op',c.op,'value',c.value))
            FROM webos_surveys.display_condition c WHERE (c.snapshot,c.question)=(s,q)),'{}')
    FROM webos_surveys.question x WHERE (x.snapshot,x.id)=(s,q);
$$;
CREATE FUNCTION webos_surveys.export_native(s bigint) RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
    SELECT jsonb_build_object('format','webos-survey','version',1,'survey',
       d.attributes||jsonb_build_object('v',1,'id',k.survey_id,'pages',(
         SELECT jsonb_agg(p.attributes||jsonb_build_object('id',p.id,'questions',(
            SELECT coalesce(jsonb_agg(webos_surveys.export_question(s,x.id) ORDER BY pos),'[]')
            FROM webos_surveys.question x WHERE (x.snapshot,x.page)=(s,p.id)))||
            coalesce((SELECT jsonb_build_object('logic',webos_surveys.jump_value(j.kind,j.target)) FROM webos_surveys.page_jump j
                WHERE (j.snapshot,j.page)=(s,p.id)),'{}') ORDER BY p.pos)
         FROM webos_surveys.page p WHERE p.snapshot=s))||
       coalesce((SELECT jsonb_build_object('theme',t.attributes||coalesce((SELECT jsonb_build_object('logo','data:'||l.media||';base64,'||
          replace(encode(c.bytes,'base64'),chr(10),'')) FROM webos_surveys.logo l JOIN webos_files.content c USING(digest) WHERE l.snapshot=s),'{}'))
          FROM webos_surveys.design_setting t WHERE (t.snapshot,t.section)=(s,'theme')),'{}')||
       coalesce((SELECT jsonb_build_object('options',o.attributes||coalesce((SELECT jsonb_object_agg(t.section,t.attributes)
           FROM webos_surveys.design_setting t WHERE t.snapshot=s AND t.section IN ('buttons','thankYou','disqualify')),'{}'))
           FROM webos_surveys.design_setting o WHERE (o.snapshot,o.section)=(s,'options')),'{}'))||webos_surveys.export_response_facts(s)
    FROM webos_surveys.design d JOIN webos_surveys.snapshot k USING(snapshot) WHERE d.snapshot=s;
$$;

CREATE FUNCTION webos_surveys.put_logo(s bigint,url text) RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE parts text[]; data bytea; sha text; svg xml;
BEGIN
    IF length(url)>=200000 THEN RAISE EXCEPTION 'Oversized Surveys logo' USING ERRCODE='22023'; END IF;
    parts:=regexp_match(url,'^data:(image/(?:png|jpeg|gif|webp|svg\+xml));base64,([A-Za-z0-9+/]+={0,2})$');
    IF parts IS NULL THEN RAISE EXCEPTION 'Invalid embedded Surveys logo' USING ERRCODE='22023'; END IF;
    data:=decode(parts[2],'base64');
    IF replace(encode(data,'base64'),chr(10),'')<>parts[2] OR NOT (CASE parts[1]
        WHEN 'image/png' THEN substring(data FROM 1 FOR 8)=decode('89504e470d0a1a0a','hex')
        WHEN 'image/jpeg' THEN substring(data FROM 1 FOR 3)=decode('ffd8ff','hex')
        WHEN 'image/gif' THEN substring(data FROM 1 FOR 6) IN (convert_to('GIF87a','UTF8'),convert_to('GIF89a','UTF8'))
        WHEN 'image/webp' THEN substring(data FROM 1 FOR 4)=convert_to('RIFF','UTF8') AND substring(data FROM 9 FOR 4)=convert_to('WEBP','UTF8')
        ELSE xml_is_well_formed_document(convert_from(data,'UTF8')) END) THEN
        RAISE EXCEPTION 'Logo media and content disagree' USING ERRCODE='22023';
    END IF;
    IF parts[1]='image/svg+xml' THEN
        svg:=XMLPARSE(DOCUMENT convert_from(data,'UTF8'));
        IF NOT xpath_exists('/*[local-name()="svg" and namespace-uri()="http://www.w3.org/2000/svg"]',svg) THEN
            RAISE EXCEPTION 'Invalid SVG logo' USING ERRCODE='22023';
        END IF;
    END IF;
    sha:=encode(sha256(data),'hex');INSERT INTO webos_files.content(bytes) VALUES(data) ON CONFLICT(digest) DO NOTHING;
    INSERT INTO webos_surveys.logo VALUES(s,parts[1],sha);
END;
$$;

CREATE FUNCTION webos_surveys.choice_exists(s bigint,q text,c text) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
    SELECT EXISTS(SELECT FROM webos_surveys.question_entry e WHERE (e.snapshot,e.question,e.slot,e.id)=(s,q,'choices',c))
      OR EXISTS(SELECT FROM webos_surveys.question_section a WHERE (a.snapshot,a.question)=(s,q)
          AND (a.slot,c) IN (('other','_other'),('none','_none')) AND a.attributes->'enabled'='true'::jsonb);
$$;
CREATE FUNCTION webos_surveys.check_logic(s bigint) RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
    IF EXISTS(SELECT FROM webos_surveys.page_jump j JOIN webos_surveys.page p ON (p.snapshot,p.id)=(j.snapshot,j.page)
        JOIN webos_surveys.page dest ON (dest.snapshot,dest.id)=(j.snapshot,j.target) WHERE j.snapshot=s AND dest.pos<=p.pos)
      OR EXISTS(SELECT FROM webos_surveys.choice_jump j JOIN webos_surveys.question q ON (q.snapshot,q.id)=(j.snapshot,j.question)
        JOIN webos_surveys.page p ON (p.snapshot,p.id)=(s,q.page) LEFT JOIN webos_surveys.page dest ON (dest.snapshot,dest.id)=(s,j.target)
        WHERE j.snapshot=s AND (dest.pos<=p.pos OR NOT webos_surveys.choice_exists(s,q.id,j.choice))) THEN
        RAISE EXCEPTION 'Invalid survey jump source or destination' USING ERRCODE='22023';
    END IF;
    IF EXISTS(SELECT FROM webos_surveys.display_condition d
        JOIN webos_surveys.question x ON (x.snapshot,x.id)=(d.snapshot,d.question)
        JOIN webos_surveys.question src ON (src.snapshot,src.id)=(d.snapshot,d.source)
        JOIN webos_surveys.page a ON (a.snapshot,a.id)=(s,x.page) JOIN webos_surveys.page b ON (b.snapshot,b.id)=(s,src.page)
        WHERE d.snapshot=s AND ((b.pos,src.pos)>=(a.pos,x.pos) OR src.kind='statement' OR
          (d.op IN ('is','isNot') AND NOT CASE WHEN src.kind IN ('single','multi','dropdown') THEN webos_surveys.choice_exists(s,src.id,d.value)
            WHEN src.kind IN ('rating','nps') AND d.value ~ '^[0-9]+$' THEN
              d.value::numeric BETWEEN (CASE src.kind WHEN 'nps' THEN 0 ELSE 1 END) AND
                             (CASE src.kind WHEN 'nps' THEN 10 ELSE coalesce((src.attributes->>'scale')::numeric,5) END)
            ELSE false END))) THEN
        RAISE EXCEPTION 'Invalid survey display condition' USING ERRCODE='22023';
    END IF;
END;
$$;

CREATE FUNCTION webos_surveys.import_native(who text,file_id uuid,edition bigint) RETURNS bigint
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE
    doc jsonb; survey jsonb; opts jsonb; theme jsonb; s bigint; pg record; qr record;
    p jsonb; q jsonb; v jsonb; fields jsonb; slot text; pn text; qid text; kind text;
BEGIN
    -- Files supplies this exact immutable revision. A failed design import rolls back its response facts too.
    s:=webos_surveys.import_response_facts(who,file_id,edition);
    IF EXISTS(SELECT FROM webos_surveys.design WHERE snapshot=s) THEN RETURN s; END IF;
    SELECT convert_from(c.bytes,'UTF8')::jsonb INTO STRICT doc FROM webos_files.revision r JOIN webos_files.content c USING(digest)
        WHERE (r.subject,r.id,r.ordinal)=(who,file_id,edition);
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
DO $$
DECLARE rel regclass;
BEGIN
    FOR rel IN SELECT oid::regclass FROM pg_catalog.pg_class WHERE relnamespace='webos_surveys'::regnamespace AND relkind='r' AND NOT relrowsecurity LOOP
        EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY',rel);
    END LOOP;
END;
$$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA webos_surveys FROM PUBLIC;
COMMIT;
