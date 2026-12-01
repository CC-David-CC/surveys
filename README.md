# Surveys for WebOS

Build a questionnaire, preview it on different screen sizes, and record local responses. Open **Office → Surveys** and save a `.survey` project in **My files**.

A signed-in project owner can record responses and reopen them in the same project. Anon can design and preview forms, with temporary guest Files storage. Preview answers are discarded.

On ksu.codes, designated preview accounts save survey designs and response history in PostgreSQL. My files generates the editable `.survey` project on open or download. Physical-phone testing is pending. [Storage and recovery](WEBOS.md#postgresql-storage-and-recovery)

Choose **Export design** to save a separate editable questionnaire containing its questions, branches, theme and logo. Responses, corrections and saved locations stay in your original project. With a team-enabled account, open the exported file and choose **Team projects** to grant an existing member read or edit access. A worker opens a working copy in My files. An edit grant lets them submit a saved design.

With Node 24.22.3, run `npm ci`, `npm test -- --maxWorkers=2`, and `npm run build`. The JavaScript editor is packaged for the WebOS Desktop document host. [Integration and review notes](WEBOS.md)

[Original HeyPuter source revision](https://github.com/HeyPuter/everything/tree/4942b165249ac1bec4109063cee242824877309e/src/survey) · [MIT license](LICENSE) · [Third-party notices](public/legal)
