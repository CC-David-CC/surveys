# Surveys for WebOS

This repository imports src/survey and the root MIT license from HeyPuter/everything at 4942b165249ac1bec4109063cee242824877309e. npm ci uses the upstream dependency lock. npm test runs the upstream suite. npm run build produces the browser editor in dist. The WebOS assembler supplies binary-studio.mjs and workspace.css for webos/index.mjs.

A `.survey` backup contains the survey design, embedded logo and local response history. The native builder and respondent renderer support edits and preview in either session. **Record response** uses the native answer validator and adds the completed response to the signed-in owner’s project. The response command checks the live WebOS session and workspace before accepting input. A guest can complete the simulated preview and save a draft in temporary Files. Only a signed-in owner can record results or import a response-bearing project that belongs to that owner. Sharing links, collector workers, email, QR distribution and AI generation are separate service candidates.

The owner can void a test or mistaken response and restore it if needed. Add an optional correction reason. The project keeps the original answer and the correction history. The Responses menu opens Active by default and can show Voided or All responses. Export CSV downloads the selected set using UTC timestamps and the question labels at submission. Editing or deleting a question later leaves those recorded labels intact.

## Regional work and physical phone replay

1. Open **Management → Records & Reporting → Surveys** and design a short survey. Preview an answer, then close the preview. The response count should stay at zero.
2. As the signed-in owner, use **Locations** to add Los Angeles with `America/Los_Angeles` and Tokyo with `Asia/Tokyo`. Record a local response at each location. Open **Responses** and filter by location or inclusive dates. Counts and export follow the same filters. Expand **Answer counts** to count exact recorded answers for a question and its original wording. The dates use the location and time zone captured at entry. Entries without a location use UTC.
3. Rename a question or location, then open the local report. The older response keeps its original labels. Void a test record with a reason, show it with the **Voided** filter, and restore it. Export the visible selection to CSV. Save the `.survey` through My files, close, and reopen in a fresh sign-in.
4. In Anon, design and preview a small survey, then save and reopen the temporary file. Check that the Record response, Locations, and Responses controls are absent. A new guest session starts with an empty temporary Files scope.

## PostgreSQL storage and recovery

Signed-in WebOS saves commit the questionnaire and its private response history to normalized PostgreSQL tables. `webos/index.mjs` uses the viewer’s `createAppProjectStore` for projects opened in Surveys. Named files retain the existing Files path and accepted revision checks. Both readers generate the editable project for that revision. Earlier accepted file bytes and uploaded logos keep their original checksums. [Response schema, dependencies and replay](server/DEPENDENCIES.md#generated-editions)

Surveys migration 008 registers its private-project cleanup after Storage migration 043. For a disabled account in the retirement queue, cleanup removes the private questionnaire and responses, including all editions and their unreferenced logos. The shared design archive and the worker’s accepted copies keep their original revisions. A dependency that still holds the project postpones its cleanup.

Surveys migration 009 follows Storage migration 044. When a formerly shared project later records private answers, retirement removes the unreferenced editions and their unused logos. The exact design revisions named by contribution receipts or working copies remain available to those records. The original project stays closed to team recovery after its last accepted edition became private. A referenced private edition stays sealed and keeps cleanup pending.

An accepted response keeps the question wording and location captured at submission. Use **Void response** or **Restore response** to append a correction. If the project changed in another window, use **Save as** to protect your edit in a separate project. Reopen the accepted revision before applying changes to it. Team sharing applies to questionnaire designs with empty response and location lists.

The independent build writes its source commit, tree, dependency-lock digest and package checksums in `dist/component-build.json`. Build a committed checkout with Node 24.22.3.

## Team questionnaires

Export design uses the Desktop export picker and creates a new editable .survey file. It keeps unsaved question edits in the exported design and leaves the original file open. Open the exported file in My files before granting access. Each working copy belongs to the person who took it. When the owner adds a response or saved location to a shared file, that edition disappears from workers' shared-project lists. They retain their earlier local copy. Managers can still revoke the grant. If the owner wants to keep sharing design edits while collecting responses, keep the shared design and the private collection file separate. The same eligibility check prevents a worker from submitting private responses or a location directory.

The deployed gateway uses the existing WebOS team and Files services. The application registers the eligible native editions and its two project permissions in migration 005. See the SQL and the restricted-role rehearsal in [the server dependency notes](server/DEPENDENCIES.md).
