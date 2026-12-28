# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Case do
  @moduledoc """
  The test case of Automation's own suite, and of a project that writes a plugin for it: one
  `use` line gives a test the sandbox, the rows and the helpers Automation's tests use.

      defmodule MyExtension.PingTest do
        use MishkaAutomation.Test.Case, async: false

        setup :automation_site

        test "a run of my step succeeds", ctx do
          :ok = plug_in(:step_types, MyExtension.AutomationSteps)
          ...
        end
      end

  Each test runs in its own sandboxed connection of the host's repo, rolled back at the end, as
  `MishkaCmsCore.DataCase` sets it up (the repo `config :mishka_cms_core, repo: ...` names). The
  test imports:

    * `MishkaCmsCore.DataCase` and `MishkaCmsCore.Test.Factory`: the core's sites, users and
      helpers (`create_site!/0`, `create_user_with_permissions!/2`, `errors_on/1`);
    * `MishkaCmsCore.Test.Text`: `unmarked/1`, a page's words without the bidi isolates the
      core's MF2 messages put around each placeholder, for a test that compares the words;
    * `MishkaAutomation.Test.Factory`: Automation's rows (`create_project!/1`,
      `create_workflow!/1`, `published_workflow!/1`, `start_run!/1`, `live_workflow/2`);
    * `MishkaAutomation.Test.Engine`: running the engine's queued jobs (`drain/1`), reading a
      run's step runs (`step_runs/2`) and a job killed after its step acted
      (`crash_after_step/2`);
    * this module's helpers below.

  The contracts of a plugin are their own cases: `MishkaAutomation.Test.StepTypeCase` and
  `MishkaAutomation.Test.PluginCase`. The guide is `docs/testing-plugins.md`.

  ## Setting up a project's suite

  A project boots the CMS the way Automation's suite does, in its `test_helper.exs`, with its own
  hooks' prefix swept so a run killed part-way leaves none registered:

      :ok =
        MishkaCmsCore.Test.Boot.start!(
          otp_app: :my_extension,
          repo: MyExtension.Repo,
          endpoint: MyExtension.TestEndpoint,
          plugins: MishkaCmsCore.Application.plugins() ++ MishkaAutomation.Application.plugins(),
          sweep: ["Elixir.MyExtension.Test.Hooks."]
        )

  Its `config/test.exs` runs jobs only when a test drains them, and sends the step types'
  requests to `Req.Test`:

      config :mishka_automation, Oban, repo: MyExtension.Repo, testing: :manual, queues: false
      config :mishka_automation, req_options: [plug: {Req.Test, MishkaAutomation.StepType.Net}]
  """

  use ExUnit.CaseTemplate

  import MishkaCmsCore.Test.Factory, only: [create_site!: 0, create_user_with_permissions!: 2]

  alias MishkaAutomation.{Plugins, SiteClock, StepType}
  alias MishkaAutomation.Test.Factory
  alias MishkaCmsCore.Settings
  alias MishkaCmsCore.Test.Installer
  alias Phoenix.LiveViewTest

  using do
    quote do
      import MishkaCmsCore.DataCase
      import MishkaCmsCore.Test.Factory
      import MishkaCmsCore.Test.Text
      import MishkaAutomation.Test.Factory
      import MishkaAutomation.Test.Engine

      import MishkaAutomation.Test.Case,
        only: [
          automation_site: 1,
          opts: 1,
          opts: 2,
          plug_in: 2,
          plug_in: 3,
          queries: 1,
          settled: 1,
          site_zone!: 2,
          stub_net: 1,
          watch_telemetry: 1,
          words: 1
        ]
    end
  end

  setup tags do
    setup_sandbox(tags)
    :ok
  end

  @tests __MODULE__.Tests

  @doc """
  The sandbox of a test (`MishkaCmsCore.DataCase.setup_sandbox/1`), with two things more:

    * its process is kept as a test's, so `watch_telemetry/1` tells what it leaves running from what
      the watching test started;
    * a connection it shared with the node is nobody's before the next test starts. The pool learns
      a moment after the owner stopped that it did, and until then a process of the node, such as
      the settings' cache, is handed the closing connection and exits: a next test that shares none
      of its own (one of committed rows) would meet that.
  """
  @spec setup_sandbox(map()) :: term()
  def setup_sandbox(tags) do
    test = self()

    with nil <- Process.whereis(@tests), do: Agent.start(fn -> MapSet.new() end, name: @tests)
    Agent.update(@tests, &MapSet.put(&1, test))
    if !tags[:async] and !tags[:module_sandbox], do: on_exit(&share_nothing/0)
    MishkaCmsCore.DataCase.setup_sandbox(tags)
  end

  # Runs after the core's own `on_exit`, which stops the owner: the pool answers once it shares none.
  defp share_nothing do
    :ok =
      :mishka_cms_core
      |> Application.fetch_env!(:repo)
      |> Ecto.Adapters.SQL.Sandbox.mode(:manual)
  end

  @doc """
  A site, its Automation admin (`admin:dashboard:automation:*`) and a project the admin publishes
  in, for `setup :automation_site`. A `site` or an `admin` already in the context is used, so it
  follows `setup :serve_localhost!` of a page test.
  """
  @spec automation_site(map()) :: %{site: struct(), admin: struct(), project: struct()}
  def automation_site(context) do
    site = Map.get_lazy(context, :site, &create_site!/0)

    admin =
      Map.get_lazy(context, :admin, fn ->
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
      end)

    project = Factory.create_project!(actor: admin, tenant: site.id)
    %{site: site, admin: admin, project: project}
  end

  @doc """
  Gives the context's site the time zone `zone`, in the setting the core at hand keeps it in
  (`MishkaAutomation.SiteClock.setting/0`).
  """
  @spec site_zone!(map(), String.t()) :: :ok
  def site_zone!(%{site: site}, zone) do
    {:ok, _saved} = Settings.put(SiteClock.setting(), zone, site_id: site.id)
    :ok
  end

  @doc "The call options of the context's admin on its site: `[actor: admin, tenant: site.id]`."
  @spec opts(map()) :: keyword()
  def opts(%{admin: admin, site: site}), do: [actor: admin, tenant: site.id]

  @doc "The call options of `actor` on the context's site: `[actor: actor, tenant: site.id]`."
  @spec opts(map(), struct() | nil) :: keyword()
  def opts(%{site: site}, actor), do: [actor: actor, tenant: site.id]

  @doc """
  Registers `hook`, a module whose `call/1` answers the event's data, on a plugin kind's event
  (`:step_types`, `:templates`, any kind of `MishkaAutomation.Plugins`) or on an event named in
  `MishkaAutomation.Events`, for the length of the calling test, and rebuilds the event with it.
  `attrs` are the registration's own fields (`%{priority: 10}`).

  The compiled event is the node's, so a test that plugs in is `async: false`. The hook is
  unregistered when the test exits; a suite killed part-way leaves it registered until the next
  boot sweeps its prefix (`sweep:` of `MishkaCmsCore.Test.Boot.start!/1`).
  """
  @spec plug_in(Plugins.kind() | String.t(), module(), map()) :: :ok
  def plug_in(kind_or_event, hook, attrs \\ %{})

  def plug_in(event, hook, attrs) when is_binary(event),
    do: Installer.register!(hook, event, attrs)

  def plug_in(kind, hook, attrs) when is_atom(kind),
    do: Installer.register!(hook, Plugins.event(kind), attrs)

  @doc """
  Sends the test `{event, ref, measurements, metadata}` for each of `events` emitted from then on,
  until it exits; answers the `ref` to match on, as `:telemetry_test` does. It hears every process
  but another test and what that test started (its tasks, its pages: `$callers`), beside
  an async test, so an async test watches with this and never attaches a handler of its own.
  """
  @spec watch_telemetry([[atom()]]) :: reference()
  def watch_telemetry(events) do
    ref = make_ref()
    :ok = :telemetry.attach_many(ref, events, &__MODULE__.watched/4, {self(), ref})
    on_exit(fn -> :telemetry.detach(ref) end)
    ref
  end

  @doc false
  def watched(event, measurements, metadata, {test, ref}) do
    first = List.last([self() | Process.get(:"$callers", [])])

    if first == test or not another_test?(first),
      do: send(test, {event, ref, measurements, metadata})
  end

  # ExUnit keeps the process of a test while it runs, and `setup_sandbox/1` past its end. Any other
  # process that is gone may be this test's own, such as a task it killed.
  defp another_test?(pid),
    do: ExUnit.OnExitHandler.get_supervisor(pid) != :error or ended_test?(pid)

  defp ended_test?(pid) when node(pid) == node(),
    do:
      not Process.alive?(pid) and Process.whereis(@tests) != nil and
        Agent.get(@tests, &MapSet.member?(&1, pid))

  defp ended_test?(_pid), do: false

  @doc """
  Runs `fun` and answers what it answered with the table of each database query this process made
  meanwhile, in order: `{result, ["mishka_automation_runs", ...]}`. Queries of other processes,
  other tests among them, are not counted.
  """
  @spec queries((-> result)) :: {result, [String.t() | nil]} when result: term()
  def queries(fun) do
    repo = Application.fetch_env!(:mishka_cms_core, :repo)
    test = self()
    handler = "automation-queries-#{inspect(test)}"

    :ok =
      :telemetry.attach(
        handler,
        repo.config()[:telemetry_prefix] ++ [:query],
        &__MODULE__.queried/4,
        test
      )

    result =
      try do
        fun.()
      after
        :telemetry.detach(handler)
      end

    {result, received_queries([])}
  end

  @doc false
  def queried(_event, _measurements, %{source: source}, test) when test == self(),
    do: send(test, {:automation_query, source})

  def queried(_event, _measurements, _metadata, _test), do: :ok

  defp received_queries(sources) do
    receive do
      {:automation_query, source} -> received_queries([source | sources])
    after
      0 -> Enum.reverse(sources)
    end
  end

  @doc """
  Answers every request a step type sends (`MishkaAutomation.StepType.Net`) with `plug`, a
  function of a `Plug.Conn` (`&Req.Test.json(&1, %{"ok" => true})`), for the calling test and the
  processes it allows (`Req.Test.stub/2`). The request reaches the plug only when the project's
  test config sends step types' requests to `Req.Test` (see the moduledoc).
  """
  @spec stub_net((Plug.Conn.t() -> Plug.Conn.t()) | module() | {module(), term()}) :: :ok
  def stub_net(plug), do: Req.Test.stub(StepType.Net, plug)

  @looks 200

  @doc """
  Waits until the page `view` is done, and answers the page: no message waits in its mailbox, and
  neither it nor one of its components runs an async read, both seen at the same instant.

  A page's reads come in chains: a table drawn by one read starts its own, and a broadcast is read
  after a message the page sends itself. `render/1` waits for the messages before it and
  `render_async/2` for the reads that run when it is called, so a count of them passes only while
  the chain is no longer than the count. This looks from inside the page's process, between two of
  its messages: a read that runs is waited for, and a message that waits is handled before the next
  look, which comes behind it.

      view |> element("[data-testid=save]") |> render_click()
      assert view |> settled() |> has_element?("[data-testid=saved]")

  What a page does later by a timer is not waited for. A page that always has more to do raises after
  #{@looks} looks: wait there for the event itself, with `assert_receive` and a pattern. Do the same
  where a test waits for one event it can name.
  """
  @spec settled(struct()) :: struct()
  def settled(%LiveViewTest.View{} = view), do: settled(view, at_work(view), @looks)

  defp settled(view, {[], 0}, _looks) do
    _html = LiveViewTest.render(view)
    view
  end

  defp settled(view, {reads, waiting}, 0) do
    raise "#{inspect(view.module)} is not done after #{@looks} looks: #{waiting} messages waiting, " <>
            "reads running: #{inspect(reads)}. Wait for the event itself with assert_receive."
  end

  defp settled(view, {[], _waiting}, looks), do: settled(view, at_work(view), looks - 1)

  defp settled(view, {_reads, _waiting}, looks) do
    _html = LiveViewTest.render_async(view)
    settled(view, at_work(view), looks - 1)
  end

  defp at_work(%{pid: pid}) do
    test = self()
    look = make_ref()

    :sys.replace_state(pid, fn page ->
      {:message_queue_len, waiting} = Process.info(self(), :message_queue_len)
      send(test, {look, reads(page), waiting})
      page
    end)

    assert_receive {^look, reads, waiting}
    {reads, waiting}
  end

  defp reads(%{socket: socket, components: {components, _ids, _next}}) do
    parts = for {_cid, {_module, _id, _assigns, private, _prints}} <- components, do: private

    for private <- [socket.private | parts],
        {name, _task} <- Map.get(private, :live_async, %{}),
        do: name
  end

  @isolates "[\\x{2066}-\\x{2069}]*"

  @doc """
  A regex that finds `text` in a page as the CMS writes it, with or without the bidi isolates
  (U+2066 to U+2069) the core's MF2 messages put around each placeholder: for the text filter of
  `Phoenix.LiveViewTest.has_element?/3` and for `=~`, where `unmarked/1` cannot reach the page's
  words. A test about the marks themselves reads the string as it is.

      assert has_element?(view, "[data-testid=hub-client-row]", words("as " <> name))
      assert render(view) =~ words("Run started by Ada")
  """
  @spec words(String.t()) :: Regex.t()
  # sobelow_skip ["DOS.Regex"]
  def words(text) when is_binary(text) do
    text
    |> String.graphemes()
    |> Enum.map_join(@isolates, &Regex.escape/1)
    |> Regex.compile!("u")
  end
end
