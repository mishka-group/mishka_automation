# Check a Jido installation

Use `$jido doctor` to check the local build for the requested Mix application
and environment. The probe uses the consolidated v3 API. Its tested release
is `3.0.0-beta.3`.

1. Find the target Mix root or umbrella child. Read `mix.exs`, `mix.lock`,
   and the project's Elixir and OTP version files. Record the declared Jido
   source and the locked version, or the revision for a Git dependency.
2. Choose the project's `MIX_ENV`. For a Mix alias named `run`, inspect what
   it executes before using it. Use a trusted local build with local or test
   configuration. For an inspection-only request, use an isolated copy if
   the project has configuration or startup code that can write data. If no
   runnable build is available, report the declaration and lock evidence.
3. From the Mix root, use the absolute path to the bundled script. Set
   `MIX_ENV` to the selected environment if it differs from the default.

   ```sh
   mix run --no-start --no-compile --no-deps-check "/path/to/skills/jido/scripts/doctor.exs"
   ```

The probe reports Elixir, OTP, `MIX_ENV`, and the Jido version loaded from the
build. It starts the Jido dependency and runs the [ticket example's](../examples/triage/README.md)
Action, Flow, and agent Turn. It then starts a temporary Jido instance, checks
the live commit and reply, and stops that instance. The script compiles the
probe in memory and uses local data. Mix can evaluate project configuration
even with `--no-start`. Use the project's own checks to verify its application,
storage adapter, integrations, or live deployment.

## Interpret the result

| Result | What to check |
| --- | --- |
| Pass | Report the declared and loaded versions, environment, and completed checks. If the lock and build disagree, report the difference. |
| No Jido application in the build | Confirm the project and environment. Check whether the dependency is declared and compiled for that environment. |
| Jido v2 detected | Report the loaded version. A v3 upgrade is a separate goal. |
| Jido application fails to start | Check the named OTP application, local configuration, and compiled dependency set. |
| Probe compile or execution fails | Check the target version's API and the installed build. Identify the first failed stage and the checks it prevents. |

The first failed stage exits with status `1`. The full check exits with
status `0`. If Mix itself stops before the probe starts, report the Mix
error. Use `mix deps` as a follow-up for dependency status when needed.
Fetch, compile, or change dependencies only when the request grants that work.
