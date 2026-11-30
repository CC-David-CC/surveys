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
