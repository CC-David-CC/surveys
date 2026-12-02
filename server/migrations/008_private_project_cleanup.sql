BEGIN;

-- Files invokes this writer only for a retiring subject's unshared item and
-- owns the item, revision and content deletion in the same transaction.
CREATE FUNCTION webos_surveys.purge_private_project(who text, file_id uuid) RETURNS text[]
LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE editions bigint[]; logos text[];
BEGIN
    SELECT array_agg(snapshot) INTO editions FROM webos_surveys.snapshot WHERE (subject,item)=(who,file_id);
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

REVOKE ALL ON FUNCTION webos_surveys.purge_private_project(text,uuid) FROM PUBLIC;
INSERT INTO webos_files.private_project_cleanup VALUES ('surveys','webos_surveys','purge_private_project');

COMMIT;
