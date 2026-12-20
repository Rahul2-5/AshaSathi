# Archived Spring backend (not built or deployed)

This is the retired tree formerly at the repository root `src/main/`. It is
kept for historical reference with its Java classes and resources unchanged.
It has no Maven project of its own and is not part of either backend build.

- Current Java code: [Backend/src/main/java](../../Backend/src/main/java).
- Current Java resources: [Backend/src/main/resources](../../Backend/src/main/resources).
- Run Maven from the repository root using [pom.xml](../../pom.xml). This is
  the build used by CI and by the root Heroku release. Its tests remain in
  [src/test](../../src/test).
- `Backend/pom.xml` is a compatibility entry point for the same active Java
  tree, not this archive. It does not run the repository-root test suite.
- Keep this directory out of IDE source and resource roots.
- **Do not apply the SQL in this archive.** That SQL describes an older
  schema and is not a supported migration or release artifact. Use the
  [current release guidance](../../docs/QA_AND_RELEASE.md) and validate
  database changes in an isolated QA environment.
