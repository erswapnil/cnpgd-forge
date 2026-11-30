# Releasing a new version

1. Make the change on a branch and open a pull request (CI runs syntax and ShellCheck).
2. Bump `CNPGD_FORGE_VERSION` and `CNPGD_FORGE_RELEASED` at the top of `cnpgd-forge.sh`
   (PATCH for fixes, MINOR for new options, MAJOR for behaviour changes).
3. Add a `## [X.Y.Z] - YYYY-MM-DD` section to `CHANGELOG.md` (move items out of *Unreleased*).
4. Merge to `main`, then tag and push:

   ```sh
   git checkout main && git pull
   git tag -a vX.Y.Z -m "cnpgd-forge X.Y.Z"
   git push origin vX.Y.Z
   ```

   The *Release* workflow checks the tag matches the script version, then
   publishes a GitHub Release with `cnpgd-forge.sh` and its SHA-256.
5. Update the version shown in `README.md` and the overview deck if they changed.

## Recording test results (for example ROSA)

Add the outcome to `docs/testing.md`, update the status table in `README.md`,
and list it under *Added* or *Fixed* in the next changelog entry.
