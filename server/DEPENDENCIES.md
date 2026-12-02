# Surveys and PostgreSQL

## Owner-local response history

Migration 001 reads the bytes of a particular accepted WebOS Files revision. The caller supplies its immutable owner subject, item ID and ordinal. A response-bearing project must name that subject as its owner. Snapshot ID and the three-part Files revision key each identify the same edition. The original bytes stay in the existing Files content store. Reconstruction reads the normalized response facts.

| Relation | Candidate keys and independent facts |
| --- | --- |
| Snapshot | The snapshot ID and the Files revision key each determine the survey ID, presence of the locations list and representation of the portable owner field. The Files subject is the authority. |
| Location | Within a snapshot, a location ID, its position and its unique folded display name each identify one location. Its current name, IANA zone and archived status describe that location. |
| Response | Within a snapshot, response ID and position each identify one response with its recorded instant, optional disposition and presence of its correction history. Responses can share an instant and location. |
| Recorded location | One response determines its recorded location ID, display name and IANA zone at entry. Only the ID references the current location record. Renaming, archiving or changing that location’s zone preserves the recorded wording and local date. |
| Displayed answer field | Response and position identify its recorded label, optional historical field ID and displayed answer text. These survive deletion or renaming of a design question. |
| Correction | Response and position determine instant and reason. The native file alternates void and restore beginning with void. The action can be reconstructed from its position. Two independent corrections can have the same timestamp. |
| Answer | Response and historical question ID determine the answer shape and any scalar value. The answer keeps JSON string and numeric values distinct. A ranked answer has ordered choice rows. Each choice is unique for the question and two choices cannot occupy one rank. |
| Compound answer | Response, question and component determine a named answer part. A contact field, other-answer text or single-choice matrix row has a text value. A component listing multiple choices has its own ordered membership rows. The choice membership applies only to that component. The same column may be selected for two matrix rows. Type-constrained foreign keys enforce the allowed parent shape. |

Locations, answers, displayed fields and corrections are independent multivalued facts at different keys. The exporter aggregates each relation at its own key before building a response. Joining a response’s displayed fields directly to its corrections would multiply the independent facts. Joining a set of selected matrix columns to every row would invent selections. The test stores two selections for the roof, one for the floor, a distinct ranking, a written other answer and two corrections on a single response. It checks the relational counts and compares the full exported response portion, including optional fields and order, to its input.

The database owner installs the migration. Its functions run with the caller’s privileges. Public execution is revoked and row security is enabled. The ordinary Files role has no direct access to these relations or raw export functions. Authenticated Files admission and the questionnaire-design importer are subsequent migrations. Migration 001 alone does not enable a production application.

For a disposable rehearsal, run `python3 server/tests/owner_responses.py` and pipe its SQL into `psql -X -v ON_ERROR_STOP=1` in a test database with the WebOS schema, two fixture homes and migration 001. The optional `--story-zip` argument reads the two independent buyer-ticket survey openings. The transaction rolls back its fixture writes. The test covers two homes with the same item UUID, owner mismatch, missing owner, repeated import, empty lists, three different response outcomes/presence combinations, renamed locations, malformed history, duplicate selections and restricted-role reads.

## Editable questionnaire

Migration 002 rebuilds the complete native project. The accepted Files revision identifies one design, its single survey ID, and its optional embedded logo. The logo points to exact bytes in the existing content store. The importer checks canonical Base64, the declared media and its header, or the SVG document root. A second project can reuse those bytes. The file still exports as an editable browser project, including its embedded logo.

| Relation | Candidate keys and dependency |
| --- | --- |
| Design and settings | The revision determines the header. The revision and section name determine its settings. Attribute columns contain only whitelisted scalar properties. A section row distinguishes absence from an explicitly empty section. |
| Page and question | Page ID and page position are alternative keys within a revision. Question ID is unique across that revision. Page and question position also identify a question. Positions preserve the editor order. |
| Question section and entries | A question and section identify an optional collection. Within one question, entry ID is unique and section plus position is an alternative key. Matrix rows and columns have separate ordered entries. A contact question instead has one map entry per named component. |
| Page and choice jumps | The source page determines its page jump. A source question and one choice together determine its choice jump. A target page must exist later in the questionnaire. Special answers must be enabled on that source. |
| Display condition | A target question determines its earlier source question, operator and operand as a single predicate. Joining every choice of the source to the target would invent conditions. |
| History | Each recorded answer or displayed field retains its historical identity and wording even when the questionnaire changes. The current design can remove a question that still has recorded answers. |

Run `node server/tests/questionnaires.mjs > questionnaires.json` from an installed app checkout to generate all 27 templates and a 14-type design. Run `python3 -B server/tests/design.py questionnaires.json /path/to/08-buyer-ticket.zip` and pipe the result to psql on a disposable database with migration 002 and two fixture homes. It checks the independent matrix dimensions, one conditional display, six jumps, logo deduplication, unrelated homes and atomic rollback of rejected documents. The JSON comparison covers the whole project and its ordered lists.

## Private WebOS Files

Install Storage migration 025 and Surveys migrations 001 through 004. Migration 004 takes the existing restricted Files runtime as the psql variable `files_role`. Only the path-bound native reader is callable by that role. Save uses the signed Files writer and the current enrolled subject. The accepted revision and digest must agree, including on same-byte retries. Revocation closes both reads and writes. The Files gateway matches the SQL reconstruction to the original wire shape and verifies its digest before returning it.

An accepted response stays in its original position with its recorded time, answers, displayed fields, location and outcome. A later edition may append a response or an alternating void or restore. A subsequent correction preserves every earlier reason. A copied response-bearing file still requires its immutable owner. A portable response-free design can be independently adopted into a different enrolled user's home. A shared team questionnaire and its distribution rules require separate qualification.

Run `python3 -B server/tests/personal_files.py webos_qa_surveys_native_01` under a rehearsal owner with psycopg. The test binds two independent test subjects to scoped sessions and switches to the actual non-owner Files role for the normal file operations. It checks revision checks, rejected writes, fresh and revoked sessions, histories and independent copies. All test writes roll back.

## Team design editions

Migration 005 registers a relational view over the accepted designs. Its candidate key is the existing Files owner, item and ordinal. That key determines the questionnaire ID. Eligibility depends on the absence of an owner binding, recorded responses and location rows in that edition. The query uses independent existence checks and never joins the combinations of responses and locations. The view contains no answers, corrections, labels or private site names. The native importer checks complete reconstruction of all supplied fields before an edition can qualify.

The existing business membership, per-project command grants, working-copy identities, accepted base ordinals and contribution receipts remain in Storage. Share, listing, copy, contribution and receipt retries recheck the current edition. A new private fact immediately removes the manager's edition from the shared view. A contribution must also be an eligible worker edition with the same questionnaire ID. The revision writer verifies the existing contribution receipt for the actual worker and checks the accepted result again. An owner may keep recording responses or editing privately. There is no second permission or membership store in Surveys.

The restricted-role test exercises three synthetic actors, private owner and worker responses, private locations, clean exports, capability revocation, changing a previously shared file, stale edits and retries. Run `python3 -B server/tests/team_designs.py webos_qa_surveys_native_01` as a rehearsal administrator. Test writes roll back.

## Generated editions

Migration 006 registers the existing `.survey` format with the generated Files contract from Storage migrations 026 and 029. Files ties the browser's save to the authenticated subject and current accepted revision. The questionnaire and response loaders write the normalized relations and validate that they reconstruct the complete submitted project. The registered reader generates the editable project from those relations. Uploaded logo bytes and previously accepted opaque revisions retain their exact digests.

The history guard reads earlier response facts by snapshot and preserves each response's position, identifiers, recorded wording, values and corrections. The team submission still requires a design with no response, saved location or owner binding. For a working copy accepted before conversion, the shared writer checks the same facts under the existing grant and receipt. Only the new manager edition uses the generated representation. The worker's stored proposal and earlier manager edition keep their original digests. The generated reader, writer and underlying relations remain private to the server.

Migration 007 adds the signed-in app directory using the same codec and normalized writer. The project owner and item identify the current catalog entry. Each accepted revision identifies the same independent questionnaire, response, correction and logo facts described above. Listing or opening is scoped to the authenticated owner. Team access still uses membership, grants and eligible response-free editions. The catalog stores no separate serialized project.
