# Task sync and draft recovery rollout

## Tasks and Today

The app stores the first task-create payload, including a UUID and its original
workday, before contacting the server. An unconfirmed request is retried with
that same payload. The server keeps a receipt under the authenticated owner,
including after the task is deleted. Only a matching receipt confirms a
creation. PUT and DELETE acknowledgements only apply to the local revision that
was sent; a newer edit or queued deletion stays queued.

Today uses India Standard Time (Asia/Kolkata, UTC+05:30). Offline creation and
filtering use that workday even if the phone is set to a different timezone.
On a capable backend the workday is also returned on GET. Retrying yesterday's
creation does not move it into Today.

After an app upgrade, a pending legacy create with no durable request ID cannot
prove whether an old server already created it. Its local row is preserved
without an automatic duplicate upload. Check existing tasks online before
discarding or recreating it. Neither a refresh nor an unrecognized create
response is treated as an acknowledgement.

## Drafts and verified ownership

Patient and family drafts with server-confirmed account provenance can be
recovered when that account signs in again to the same API origin. A bearer
token, unverified claim, or similar-looking record is not proof. Older drafts
that lack a trustworthy binding or whose original proof is unavailable remain
stored without automatic reassignment; pending deletes retain separate safety
checks. Review cache and original-session behavior with synthetic examples
before testing on devices.

## Staging and compatibility

Test the mobile and backend builds together in staging before a live rollout.
New mobile builds queue creations if the server does not advertise the safe
task contract; older app builds do not gain retry safety until updated.
Legacy Spring sources are retained only as a reference under
`archive/legacy-spring-backend/`. The active root Maven build sources are in
`Backend/src/main/java/`.

The patch does not deploy, sign a mobile build, or change OCR or where Heroku
stores scans.
