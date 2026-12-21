# Start a Jido project

For a Phoenix application, use [Phoenix and Jidoka](phoenix.md). Start from
the existing host app or generate a Phoenix app when the request calls for one.

1. Identify one input, expected result, and any state that must survive a
   request. Use [the system guide](system.md) to choose the first primitive.
2. Use the Elixir and OTP versions supported by the selected Jido release.
   When the request authorizes a new project and dependency setup, create a
   Mix project with `mix new NAME --sup`. Add the selected `:jido` dependency
   in `mix.exs`, resolve it, and keep the lockfile. For a disposable example,
   the [tested release](https://hex.pm/packages/jido/3.0.0-beta.3) uses
   `{:jido, "== 3.0.0-beta.3"}` and declares Elixir `~> 1.18`.
3. Implement one [Action](actions.md). Use `Jido.Exec.run/4` to check its
   contract. Add a [Signal and route](signals.md) if the goal needs an Agent.
4. Run the first Turn on an agent value. Add a named Jido child to the
   application's supervisor only if the goal needs live execution. Follow
   [execution and checks](run.md) to verify state, failure, and cleanup.

For a first local check, run the [doctor](doctor.md) or start with the
[counter example](../examples/counter/README.md). Use the
[ticket example](../examples/triage/README.md) when the goal needs a Flow.
