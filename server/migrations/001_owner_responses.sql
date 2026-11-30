BEGIN;
CREATE SCHEMA webos_surveys;
CREATE DOMAIN webos_surveys.part_id AS text COLLATE "C" CHECK (VALUE ~ '^[a-zA-Z_][a-zA-Z0-9_]{0,31}$');
CREATE DOMAIN webos_surveys.instant AS numeric CHECK (abs(VALUE)<=8640000000000000);
CREATE DOMAIN webos_surveys.location_id AS text COLLATE "C" CHECK (VALUE ~ '^[a-zA-Z0-9-]{6,40}$');

CREATE TABLE webos_surveys.snapshot (
    snapshot bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    subject text NOT NULL, item uuid NOT NULL, ordinal bigint NOT NULL,
    survey_id text COLLATE "C" NOT NULL CHECK (survey_id ~ '^[a-zA-Z0-9]{6,32}$'),
    owner_field text NOT NULL CHECK (owner_field IN ('absent','null','self')),
    has_locations boolean NOT NULL,
    UNIQUE(subject,item,ordinal), FOREIGN KEY(subject,item,ordinal) REFERENCES webos_files.revision
);
CREATE TABLE webos_surveys.location (
    snapshot bigint REFERENCES webos_surveys.snapshot, id webos_surveys.location_id, pos integer NOT NULL CHECK(pos>0),
    name text NOT NULL CHECK(length(name)<=100 AND trim(name)<>''), zone text NOT NULL, archived boolean,
    PRIMARY KEY(snapshot,id), UNIQUE(snapshot,pos)
);
CREATE UNIQUE INDEX surveys_location_name ON webos_surveys.location(snapshot,lower(trim(name)));
CREATE TABLE webos_surveys.response (
    snapshot bigint REFERENCES webos_surveys.snapshot, id text COLLATE "C" CHECK(length(id) BETWEEN 1 AND 128),
    pos integer NOT NULL CHECK(pos>0), recorded_at webos_surveys.instant NOT NULL,
    outcome text CHECK(outcome IN ('complete','disqualified')), has_corrections boolean NOT NULL,
    PRIMARY KEY(snapshot,id), UNIQUE(snapshot,pos)
);
CREATE TABLE webos_surveys.recorded_location (
    snapshot bigint, response text, location webos_surveys.location_id NOT NULL, name text NOT NULL CHECK(length(name)<=100 AND trim(name)<>''),
    zone text NOT NULL, PRIMARY KEY(snapshot,response), FOREIGN KEY(snapshot,response) REFERENCES webos_surveys.response,
    FOREIGN KEY(snapshot,location) REFERENCES webos_surveys.location
);
CREATE TABLE webos_surveys.reported_field (
    snapshot bigint, response text, pos integer CHECK(pos>0), field webos_surveys.part_id, label text NOT NULL, value text NOT NULL,
    PRIMARY KEY(snapshot,response,pos), FOREIGN KEY(snapshot,response) REFERENCES webos_surveys.response
);
CREATE TABLE webos_surveys.correction (
    snapshot bigint, response text, pos integer CHECK(pos>0), recorded_at webos_surveys.instant NOT NULL,
    reason text NOT NULL CHECK(length(reason)<=300),
    PRIMARY KEY(snapshot,response,pos), FOREIGN KEY(snapshot,response) REFERENCES webos_surveys.response
);
-- The question may have been removed from the current design since the answer was recorded.
CREATE TABLE webos_surveys.answer (
    snapshot bigint, response text, question webos_surveys.part_id, shape text NOT NULL CHECK(shape IN ('scalar','ranking','parts')),
    value jsonb, PRIMARY KEY(snapshot,response,question), UNIQUE(snapshot,response,question,shape),
    FOREIGN KEY(snapshot,response) REFERENCES webos_surveys.response,
    CHECK ((shape='scalar' AND value IS NOT NULL AND jsonb_typeof(value) IN ('string','number')) OR (shape<>'scalar' AND value IS NULL))
);
CREATE TABLE webos_surveys.ranked_choice (
    snapshot bigint, response text, question webos_surveys.part_id, pos integer CHECK(pos>0), choice text NOT NULL,
    PRIMARY KEY(snapshot,response,question,choice), UNIQUE(snapshot,response,question,pos),
    parent_shape text GENERATED ALWAYS AS ('ranking'::text) STORED,
    FOREIGN KEY(snapshot,response,question,parent_shape) REFERENCES webos_surveys.answer(snapshot,response,question,shape)
);
-- A named answer component is one matrix row, input field, or the choice / write-in part.
CREATE TABLE webos_surveys.answer_part (
    snapshot bigint, response text, question webos_surveys.part_id, part webos_surveys.part_id, value text,
    parent_shape text GENERATED ALWAYS AS ('parts'::text) STORED, is_list boolean GENERATED ALWAYS AS (value IS NULL) STORED,
    PRIMARY KEY(snapshot,response,question,part), UNIQUE(snapshot,response,question,part,is_list),
    FOREIGN KEY(snapshot,response,question,parent_shape) REFERENCES webos_surveys.answer(snapshot,response,question,shape)
);
CREATE TABLE webos_surveys.part_choice (
    snapshot bigint, response text, question webos_surveys.part_id, part webos_surveys.part_id, pos integer CHECK(pos>0), choice text NOT NULL,
    PRIMARY KEY(snapshot,response,question,part,choice), UNIQUE(snapshot,response,question,part,pos),
    parent_is_list boolean GENERATED ALWAYS AS (true) STORED,
    FOREIGN KEY(snapshot,response,question,part,parent_is_list) REFERENCES webos_surveys.answer_part(snapshot,response,question,part,is_list)
);

CREATE FUNCTION webos_surveys.export_answers(s bigint,r text) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
    SELECT coalesce(jsonb_object_agg(a.question,CASE a.shape WHEN 'scalar' THEN a.value WHEN 'ranking' THEN
        (SELECT coalesce(jsonb_agg(c.choice ORDER BY c.pos),'[]') FROM webos_surveys.ranked_choice c
          WHERE (c.snapshot,c.response,c.question)=(s,r,a.question))
      ELSE (SELECT coalesce(jsonb_object_agg(p.part,coalesce(to_jsonb(p.value),
        (SELECT coalesce(jsonb_agg(c.choice ORDER BY c.pos),'[]') FROM webos_surveys.part_choice c
         WHERE (c.snapshot,c.response,c.question,c.part)=(s,r,a.question,p.part)))),'{}')
        FROM webos_surveys.answer_part p WHERE (p.snapshot,p.response,p.question)=(s,r,a.question)) END),'{}')
    FROM webos_surveys.answer a WHERE (a.snapshot,a.response)=(s,r);
$$;
CREATE FUNCTION webos_surveys.export_response_facts(s bigint) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
    SELECT CASE a.owner_field WHEN 'absent' THEN '{}'::jsonb WHEN 'null' THEN '{"owner":null}'::jsonb
               ELSE jsonb_build_object('owner',a.subject) END ||
      CASE WHEN a.has_locations THEN jsonb_build_object('locations',(
        SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id',l.id,'name',l.name,'timeZone',l.zone,'archived',l.archived)) ORDER BY pos),'[]')
        FROM webos_surveys.location l WHERE l.snapshot=s)) ELSE '{}'::jsonb END ||
      jsonb_build_object('responses',(SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
        'id',r.id,'at',r.recorded_at,'outcome',r.outcome,
        'location',(SELECT jsonb_build_object('id',l.location,'name',l.name,'timeZone',l.zone) FROM webos_surveys.recorded_location l
                    WHERE (l.snapshot,l.response)=(s,r.id)),
        'corrections',CASE WHEN r.has_corrections THEN (SELECT coalesce(jsonb_agg(jsonb_build_object('at',c.recorded_at,
          'action',CASE WHEN c.pos%2=1 THEN 'void' ELSE 'restore' END,'reason',c.reason) ORDER BY c.pos),'[]')
          FROM webos_surveys.correction c WHERE (c.snapshot,c.response)=(s,r.id)) END,
        'fields',(SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id',f.field,'label',f.label,'value',f.value)) ORDER BY f.pos),'[]')
                  FROM webos_surveys.reported_field f WHERE (f.snapshot,f.response)=(s,r.id)),
        'answers',webos_surveys.export_answers(s,r.id))) ORDER BY r.pos),'[]') FROM webos_surveys.response r WHERE r.snapshot=s))
    FROM webos_surveys.snapshot a WHERE a.snapshot=s;
$$;

CREATE FUNCTION webos_surveys.import_response_facts(who text,file_id uuid,edition bigint) RETURNS bigint
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE
    doc jsonb; s bigint; rr record; ans record; field_part record; rid text; v jsonb;
BEGIN
    SELECT convert_from(c.bytes,'UTF8')::jsonb INTO STRICT doc FROM webos_files.revision r JOIN webos_files.content c USING(digest)
      WHERE (r.subject,r.id,r.ordinal)=(who,file_id,edition);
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
DO $$
DECLARE rel regclass;
BEGIN
    FOR rel IN SELECT c.oid::regclass FROM pg_catalog.pg_class c WHERE c.relnamespace='webos_surveys'::regnamespace AND c.relkind='r' LOOP
        EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY',rel);
    END LOOP;
END;
$$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA webos_surveys FROM PUBLIC;
COMMIT;
