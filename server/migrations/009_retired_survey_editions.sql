BEGIN;

-- The same deletion order applies to an entire private project and to the
-- unreferenced editions of a project that has durable business history.
CREATE FUNCTION webos_surveys.purge_editions(editions bigint[]) RETURNS text[]
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE logos text[];
BEGIN
    SELECT array_agg(DISTINCT digest) INTO logos FROM webos_surveys.logo WHERE snapshot=ANY(editions);
    DELETE FROM webos_surveys.part_choice WHERE snapshot=ANY(editions);
    DELETE FROM webos_surveys.ranked_choice WHERE snapshot=ANY(editions);
    DELETE FROM webos_surveys.answer_part WHERE snapshot=ANY(editions);
    DELETE FROM webos_surveys.answer WHERE snapshot=ANY(editions);
    DELETE FROM webos_surveys.correction WHERE snapshot=ANY(editions);
    DELETE FROM webos_surveys.reported_field WHERE snapshot=ANY(editions);
    DELETE FROM webos_surveys.recorded_location WHERE snapshot=ANY(editions);
    DELETE FROM webos_surveys.response WHERE snapshot=ANY(editions);
    DELETE FROM webos_surveys.location WHERE snapshot=ANY(editions);
    DELETE FROM webos_surveys.display_condition WHERE snapshot=ANY(editions);
    DELETE FROM webos_surveys.choice_jump WHERE snapshot=ANY(editions);
    DELETE FROM webos_surveys.page_jump WHERE snapshot=ANY(editions);
    DELETE FROM webos_surveys.contact_field WHERE snapshot=ANY(editions);
    DELETE FROM webos_surveys.question_entry WHERE snapshot=ANY(editions);
    DELETE FROM webos_surveys.question_section WHERE snapshot=ANY(editions);
    DELETE FROM webos_surveys.question WHERE snapshot=ANY(editions);
    DELETE FROM webos_surveys.page WHERE snapshot=ANY(editions);
    DELETE FROM webos_surveys.logo WHERE snapshot=ANY(editions);
    DELETE FROM webos_surveys.design_setting WHERE snapshot=ANY(editions);
    DELETE FROM webos_surveys.design WHERE snapshot=ANY(editions);
    DELETE FROM webos_surveys.snapshot WHERE snapshot=ANY(editions);
    RETURN logos;
END;
$$;

CREATE OR REPLACE FUNCTION webos_surveys.purge_private_project(who text, file_id uuid) RETURNS text[]
LANGUAGE sql SET search_path=pg_catalog AS $$
    SELECT webos_surveys.purge_editions(array_agg(snapshot))
    FROM webos_surveys.snapshot WHERE (subject,item)=(who,file_id);
$$;

CREATE FUNCTION webos_surveys.purge_unreferenced_editions(who text, file_id uuid, protected bigint[])
RETURNS TABLE(ordinals bigint[], attachments text[], pending boolean)
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE editions bigint[];
BEGIN
    SELECT array_agg(r.ordinal) FILTER (WHERE s.snapshot IS NOT NULL AND NOT kept),
           array_agg(s.snapshot) FILTER (WHERE s.snapshot IS NOT NULL AND NOT kept),
           coalesce(bool_or(s.snapshot IS NULL OR (kept AND d.ordinal IS NULL)),false)
    INTO ordinals,editions,pending
    FROM webos_files.revision r
    LEFT JOIN webos_surveys.snapshot s ON (s.subject,s.item,s.ordinal)=(r.subject,r.id,r.ordinal)
    LEFT JOIN webos_surveys.team_edition d ON (d.owner_subject,d.item,d.ordinal)=(r.subject,r.id,r.ordinal)
    CROSS JOIN LATERAL (SELECT r.ordinal=ANY(protected) AS kept) scope
    WHERE (r.subject,r.id)=(who,file_id);
    attachments:=webos_surveys.purge_editions(editions);
    RETURN NEXT;
END;
$$;

REVOKE ALL ON FUNCTION webos_surveys.purge_editions(bigint[]),
    webos_surveys.purge_unreferenced_editions(text,uuid,bigint[]) FROM PUBLIC;
UPDATE webos_files.private_project_cleanup SET edition_function='purge_unreferenced_editions' WHERE app='surveys';

COMMIT;
