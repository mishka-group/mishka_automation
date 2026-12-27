# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.StandInRunner do
  @moduledoc """
  The site's server runner for tests of workflows: a paired machine that takes the rounds of checks
  the site has for it and says what each check answered. Nothing runs. The calls of its door are
  tested in `MishkaAutomationWeb.Coding.ChecksTest`, its program in `runner/`.

      runner = runner!(ctx)
      send_in!(ctx, hand_in!(ctx.agent, id), dir)
      check!(runner, dir)
  """

  import ExUnit.Assertions, only: [assert: 1]
  import MishkaAutomation.Dev.Generator, only: [generate: 1, coding_machine: 1]

  alias MishkaAutomation.Coding.{Checks, Machines}
  alias MishkaAutomation.Coding.Machines.Hello
  alias MishkaAutomation.Test.HandedIn
  alias MishkaCmsCore.Install.Extensions

  @doc "The server runner of the test's `:site`, paired by its `:admin`, with the sandboxes `boxes`."
  @spec runner!(map(), [String.t()]) :: struct()
  def runner!(ctx, boxes \\ ["container"]) do
    asked =
      [kind: :server, name: "Server runner", at_once: 5, project_ids: [ctx.project.id]]
      |> Keyword.merge(actor: ctx.admin, tenant: ctx.site.id)
      |> coding_machine()
      |> generate()

    {:ok, machine} =
      Machines.pair_runner(ctx.site.id, "192.0.2.7", asked.__metadata__.code, hello(boxes))

    machine
  end

  @doc """
  A machine of the test's `:site` whose runner starts agents: paired, with a sandbox that has a way out and an
  agent with a model and its key. `opts` as for `MishkaAutomation.Dev.Generator.coding_machine/1`.
  """
  @spec ready_machine!(map(), keyword()) :: struct()
  def ready_machine!(ctx, opts \\ []) do
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")

    [kind: :runner, project_ids: [ctx.project.id], actor: ctx.admin, tenant: ctx.site.id]
    |> Keyword.merge(opts)
    |> coding_machine()
    |> generate()
    |> Ash.Seed.update!(%{
      key_hash: Machines.Code.key_hash(Machines.Code.key()),
      paired_at: DateTime.utc_now(),
      last_seen_at: DateTime.utc_now(),
      version: "0.0.1",
      agents: ["claude_code"],
      boxes: ["container"],
      reach: [%{"box" => "container", "to" => "listed"}],
      programs: [
        %{
          "agent" => "claude_code",
          "version" => "2.1.352",
          "model" => "claude-haiku-5-5",
          "key" => true
        }
      ]
    })
  end

  @doc "Sends the commits of `dir` with the command `answer` of `tasks.submit` holds, as its agent does."
  @spec send_in!(map(), map(), Path.t()) :: struct()
  def send_in!(ctx, %{result: "send", command: command}, dir) do
    assert [_all, token] = Regex.run(~r{/submits/([^/']+)'\z}, command)
    assert {:ok, submit} = Checks.arrive(ctx.site.id, token, HandedIn.patch!(dir))
    submit
  end

  @doc """
  Takes the rounds that wait and answers the first, of the commits of `dir`: every check passed but
  those `states` names, `%{"test" => "failed"}` or with what it printed, `{"failed", lines}`. The tests fail on the first commit, as they should.
  Answers the work it was given.
  """
  @spec check!(struct(), Path.t(), map()) :: map()
  def check!(runner, dir, states \\ %{}) do
    %{work: [%{body: body} | _more]} = Checks.Runner.todo(runner, hello(runner.boxes))
    %{"checks" => checks, "first" => first} = work = JSON.decode!(body)
    first = if first, do: [answer(first, "first", "failed")], else: []
    heads = for %{"key" => key} <- checks, do: answer(key, "head", Map.get(states, key, "passed"))
    count = dir |> HandedIn.git!(["rev-list", "--count", HandedIn.base(dir) <> "..HEAD"])

    {:ok, told} =
      work
      |> Map.take(~w(task attempt round))
      |> Map.merge(%{
        "tree" => HandedIn.tree(dir),
        "commits" => count |> String.trim() |> String.to_integer(),
        "checks" => first ++ heads,
        "ended" => "done"
      })
      |> Checks.Told.builder()

    [] = Checks.Runner.checked(runner, told)
    work
  end

  defp answer(key, at, {state, lines}),
    do: %{"key" => key, "at" => at, "state" => state, "lines" => lines}

  defp answer(key, at, state),
    do: %{"key" => key, "at" => at, "state" => state, "lines" => ["#{key}: #{state}"]}

  defp hello(boxes) do
    {:ok, hello} = Hello.builder(%{"version" => "0.0.1", "boxes" => boxes})
    hello
  end
end
