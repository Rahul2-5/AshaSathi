# Recovering offline drafts after sign-in

New patient edits and family registrations are associated with the account ID
returned by an online sign-in to the same configured API origin. If that
account signs in again, the app can show and sync its proved drafts even though
its token changed. The local proof contains fingerprints, not passwords, token
values or patient fields. Local QA and production never share draft proof.

- A request without server-confirmed account identity is available only in the
  exact creating session and API origin. Sign in online before recording drafts
  that need to survive reauthentication.
- Drafts recorded by an older app with only a token fingerprint, and drafts
  with no ownership proof, remain on the device. This update does not read them
  into a different account, upload them, or delete them. Do not use names,
  phone numbers, shared addresses, an account email match, or a new login to
  guess their ownership. Do not clear app data to try to recover them.
- For a legacy draft, use the original trusted device and approved clinical
  records process. An authorized operator must establish independent ownership
  evidence before the owner re-enters the record or requests a reviewed
  migration. If ownership cannot be proved, keep it inaccessible. Do not send
  bearer tokens, database copies or patient data through chat or GitHub.
- Pending deletes are not recovered automatically across token rotations or
  from legacy session markers. Verify a deletion against the current server
  record as the appropriate owner and deliberately submit a new request if
  needed. Existing requests are not silently dropped or reassigned.
- Family registration retries reuse the request ID saved before the first
  attempt. Deploy the matching backend with registration idempotency and
  versioned patient writes before releasing this Flutter app. Synced roster
  caches still require a fresh, authorized roster after switching sessions;
  a recovered patient edit remains subject to the server's revision check.
