BEGIN;
-- A design is eligible at a particular accepted revision. An earlier grant
-- never makes a later revision containing private facts eligible for copying.
CREATE VIEW webos_surveys.team_edition AS
    SELECT s.subject AS owner_subject,s.item,s.ordinal,s.survey_id AS document_key
    FROM webos_surveys.snapshot s JOIN webos_surveys.design d USING(snapshot)
    WHERE s.owner_field IN ('absent','null')
      AND NOT EXISTS (SELECT FROM webos_surveys.response r WHERE r.snapshot=s.snapshot)
      AND NOT EXISTS (SELECT FROM webos_surveys.location l WHERE l.snapshot=s.snapshot);
REVOKE ALL ON webos_surveys.team_edition FROM PUBLIC;
INSERT INTO webos_teams.document_format VALUES('surveys','.survey','webos_surveys.team_edition'::regclass);
INSERT INTO webos_teams.command VALUES('surveys','surveys.read-project'),('surveys','surveys.edit-project');

CREATE OR REPLACE FUNCTION webos_surveys.capture_revision() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
    IF EXISTS (SELECT FROM webos_files.location WHERE subject=NEW.subject AND id=NEW.id AND lower(name) LIKE '%.survey')
        OR EXISTS (SELECT FROM webos_surveys.snapshot k JOIN webos_surveys.design USING(snapshot) WHERE k.subject=NEW.subject AND k.item=NEW.id)
    THEN
        IF NEW.actor=NEW.subject THEN
            PERFORM webos_surveys.admit_personal(NEW.subject);
        ELSIF webos_teams.submitted_revision('surveys',NEW.subject,NEW.id,NEW.ordinal,NEW.actor,NEW.digest) IS DISTINCT FROM true THEN
            RAISE EXCEPTION 'A confirmed questionnaire contribution is required' USING ERRCODE='42501';
        END IF;
        PERFORM webos_surveys.accept_personal(NEW.subject,NEW.id,NEW.ordinal);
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
COMMIT;
