BEGIN;
CREATE FUNCTION webos_surveys.admit_personal(who text) RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
BEGIN
    IF webos_files.active_subject() IS DISTINCT FROM who OR NOT webos_files.preview_available('surveys') THEN
        RAISE EXCEPTION 'Surveys preview unavailable' USING ERRCODE='42501';
    END IF;
END;
$$;

-- The editor appends responses and appends compensating void/restore entries.
-- A subsequent edition cannot replace evidence already accepted for the same file.
CREATE FUNCTION webos_surveys.preserves_history(previous jsonb, proposed jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT SET search_path=pg_catalog AS $$
    SELECT jsonb_array_length(previous->'responses')=0 OR
        (previous#>'{survey,id}'=proposed#>'{survey,id}' AND NOT EXISTS (
            SELECT FROM ROWS FROM (jsonb_array_elements(previous->'responses'),
                                   jsonb_array_elements(proposed->'responses')) AS r(before,after)
            WHERE before IS NOT NULL AND (
                (before-'corrections') IS DISTINCT FROM (after-'corrections')
                OR (before ? 'corrections' AND NOT after ? 'corrections')
                OR EXISTS (SELECT FROM ROWS FROM (jsonb_array_elements(before->'corrections'),
                                                   jsonb_array_elements(after->'corrections')) AS c(old_entry,new_entry)
                           WHERE old_entry IS NOT NULL AND old_entry IS DISTINCT FROM new_entry)
            )));
$$;

CREATE FUNCTION webos_surveys.accept_personal(who text,file_id uuid,edition bigint) RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE prior jsonb; proposed jsonb;
BEGIN

    PERFORM webos_surveys.import_native(who,file_id,edition);
    SELECT convert_from(c.bytes,'UTF8')::jsonb INTO prior
        FROM webos_surveys.snapshot k JOIN webos_surveys.design USING(snapshot)
        JOIN webos_files.revision r ON (r.subject,r.id,r.ordinal)=(k.subject,k.item,k.ordinal)
        JOIN webos_files.content c ON c.digest=r.digest
        WHERE k.subject=who AND k.item=file_id AND k.ordinal<edition ORDER BY k.ordinal DESC LIMIT 1;
    IF prior IS NOT NULL AND jsonb_array_length(prior->'responses')>0 THEN
        SELECT convert_from(c.bytes,'UTF8')::jsonb INTO STRICT proposed
            FROM webos_files.revision r JOIN webos_files.content c USING(digest)
            WHERE (r.subject,r.id,r.ordinal)=(who,file_id,edition);
        IF NOT webos_surveys.preserves_history(prior,proposed) THEN
            RAISE EXCEPTION 'Accepted survey responses and corrections must be retained' USING ERRCODE='22023';
        END IF;
    END IF;
    INSERT INTO webos_files.versioned_item VALUES(who,file_id) ON CONFLICT DO NOTHING;
    INSERT INTO webos_files.preview_item VALUES(who,file_id,'surveys') ON CONFLICT DO NOTHING;
    IF NOT EXISTS (SELECT FROM webos_files.preview_item WHERE (subject,id,app)=(who,file_id,'surveys')) THEN
        RAISE EXCEPTION 'File belongs to another native application' USING ERRCODE='22023';
    END IF;
END;
$$;

CREATE FUNCTION webos_surveys.capture_revision() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
    IF EXISTS (SELECT FROM webos_files.location WHERE subject=NEW.subject AND id=NEW.id AND lower(name) LIKE '%.survey')
        OR EXISTS (SELECT FROM webos_surveys.snapshot k JOIN webos_surveys.design USING(snapshot) WHERE k.subject=NEW.subject AND k.item=NEW.id)
    THEN
        PERFORM webos_surveys.admit_personal(NEW.subject);
        PERFORM webos_surveys.accept_personal(NEW.subject,NEW.id,NEW.ordinal);
    END IF;
    RETURN NEW;
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    RAISE EXCEPTION 'Invalid Surveys project or response history' USING ERRCODE='22023';
END;
$$;
CREATE TRIGGER surveys_native_revision AFTER INSERT ON webos_files.revision
FOR EACH ROW EXECUTE FUNCTION webos_surveys.capture_revision();

CREATE FUNCTION webos_surveys.adopt_location() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE edition bigint;
BEGIN
    IF (lower(NEW.name) NOT LIKE '%.survey' AND NOT EXISTS (
        SELECT FROM webos_surveys.snapshot k JOIN webos_surveys.design USING(snapshot) WHERE k.subject=NEW.subject AND k.item=NEW.id))
        OR EXISTS (SELECT FROM webos_files.item WHERE subject=NEW.subject AND id=NEW.id AND directory)
        THEN RETURN NEW; END IF;
    PERFORM webos_surveys.admit_personal(NEW.subject);
    SELECT max(ordinal) INTO edition FROM webos_files.revision WHERE subject=NEW.subject AND id=NEW.id;
    IF edition IS NOT NULL THEN PERFORM webos_surveys.accept_personal(NEW.subject,NEW.id,edition); END IF;
    RETURN NEW;
EXCEPTION WHEN data_exception OR integrity_constraint_violation THEN
    RAISE EXCEPTION 'Invalid Surveys project or response history' USING ERRCODE='22023';
END;
$$;
CREATE TRIGGER surveys_native_location AFTER INSERT OR UPDATE OF name,parent ON webos_files.location
FOR EACH ROW EXECUTE FUNCTION webos_surveys.adopt_location();

CREATE FUNCTION webos_surveys.open_native(names text[],file_id uuid,wanted bigint) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE who text:=webos_files.actor_for('read'); s bigint; entry record;
BEGIN
    SELECT d.snapshot INTO s FROM webos_surveys.snapshot k JOIN webos_surveys.design d USING(snapshot)
        WHERE (k.subject,k.item,k.ordinal)=(who,file_id,wanted);
    IF s IS NULL AND lower(names[cardinality(names)]) NOT LIKE '%.survey' THEN RETURN NULL; END IF;
    PERFORM webos_surveys.admit_personal(who);
    SELECT * INTO STRICT entry FROM webos_files.file_info(names);
    IF (entry.id,entry.ordinal) IS DISTINCT FROM (file_id,wanted) THEN RAISE EXCEPTION 'File revision changed' USING ERRCODE='WF409'; END IF;
    IF s IS NULL THEN RAISE EXCEPTION 'Surveys revision has not been imported' USING ERRCODE='22023'; END IF;
    RETURN webos_surveys.export_native(s)::text;
END;
$$;
DO $$
DECLARE e record;
BEGIN
    FOR e IN SELECT subject,id,ordinal FROM webos_files.current_entry WHERE NOT directory AND lower(name) LIKE '%.survey' LOOP
        PERFORM webos_surveys.accept_personal(e.subject,e.id,e.ordinal);
    END LOOP;
END;
$$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA webos_surveys FROM PUBLIC;
COMMIT;
