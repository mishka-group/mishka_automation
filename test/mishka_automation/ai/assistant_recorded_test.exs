# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.AssistantRecordedTest do
  @moduledoc """
  What people ask the assistant of the workflow builder (#323), answered by a real cheap model
  (OpenCode Go's `deepseek-v4.1-flash`) and replayed: each wish of
  `MishkaAutomation.Test.AssistantWishes`, with what a good draft of it holds.

  Each is replayed twice: its tool calls against the hub's own tools, whose draft is then published
  and run, on any builder; and through the assistant itself, with the builder that has its door.

  Every run replays `test/fixtures/ai/opencode_go/openai_chat/assistant/<wish>/` with no key and no
  network. A recording run (`mix mishka_automation.ai.record`) forwards the calls, 8 a wish at most
  as the site here lets one message make, and writes them again, scrubbed; it stops at $0.05. The committed
  files leave out the model's thinking, which nothing reads. The workflow
  has the same id in every run, since the model's calls name it; the person of a recording whom they
  name has a row of their own (`recorded_person!/2`). A recording takes longer than a test may:
  give it `--timeout 600000`.
  """
  # Recording runs share one budget of real calls; editor sessions and plugins are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Receipts, only: [setting!: 3]
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.AI.Assistant
  alias MishkaAutomation.{AssistantMessage, Run, Workflow}
  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Triggers.{Events, OnlyWhen}

  alias MishkaAutomation.Test.{
    AI,
    AIStandIn,
    AssistantPage,
    AssistantWishes,
    BlogDesk,
    GoGateway,
    WorkflowAgent
  }

  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.Install.Extensions

  @fixtures "test/fixtures/ai/opencode_go/openai_chat/assistant"
  @model "deepseek-v4.1-flash"
  @workflow "01a2a000-0000-7000-8000-000000000323"
  @most 8

  setup :set_req_test_to_shared

  setup_all do
    if AI.recording?(), do: AIStandIn.real_budget(0.05)
    :ok
  end

  setup do
    site = create_site!()

    admin =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:blog:post", "admin:dashboard:media"],
        site_id: site.id
      )
      |> Ash.Seed.update!(%{confirmed_at: DateTime.utc_now()})

    setting!(site.id, "automation.assistant.max_calls", @most)
    BlogDesk.install!()
    plug_in("automation:models", GoGateway.Models)
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    :ok = Extensions.mark_installed!(site.id, :mishka_blog, "0.0.0")
    automation_site(%{site: site, admin: admin})
  end

  defp turns(wish) do
    dir = Path.join(@fixtures, wish)

    case AI.recording?() do
      true ->
        File.rm_rf!(dir)
        for call <- 1..@most, do: turn(dir, call)

      false ->
        for call <- 1..length(Path.wildcard(dir <> "/*.json")), do: turn(dir, call)
    end
  end

  defp turn(dir, call),
    do:
      AI.recorded(
        "OPENCODE_OPENAI_BASE_URL",
        "OPENCODE_API_KEY",
        Path.join(dir, "#{call}.json")
      )

  # The provider of the recordings, its model on the job of the assistant.
  defp provided!(turns, key, ctx) do
    stand_in = AI.stand_in!(turns)

    %{models: models} =
      AI.provider!(
        stand_in,
        [
          kind: "test.opencode_go",
          wire: :openai_chat,
          keys: [key],
          models: [@model],
          prices: %{@model => {"0.20", "0.80"}},
          session_header: "x-opencode-session",
          fallback: false,
          effort: :low
        ] ++ opts(ctx)
      )

    [job: Assistant.job(), model_id: models[@model].id, effort: :low]
    |> Kernel.++(opts(ctx))
    |> Generator.model_job()
    |> Generator.generate()

    %{stand_in: stand_in}
  end

  # `text` asked about a new, empty workflow that starts as `trigger` says: the answer and the draft it
  # left.
  defp wished!(ctx, wish, text, trigger \\ %{"type" => "manual"}) do
    key = (AI.recording?() && AI.real_env()["OPENCODE_API_KEY"]) || "sk-test-recorded"
    wish |> turns() |> provided!(key, ctx)
    if !AI.recording?(), do: recorded_person!(ctx, wish)
    workflow = workflow!(ctx, trigger)
    page = AssistantPage.open!(workflow, ctx.admin)
    assert {:ok, %{run_id: run_id}} = Assistant.ask(page, text, ctx.admin)
    drain()

    {AssistantMessage.of_run(run_id, ctx.site.id),
     Ash.get!(Workflow, workflow.id, action: :read_any, authorize?: false).draft}
  end

  # The draft published and run as its person, its models and the web standing in; nil when it does
  # not publish.
  defp ran!(ctx, %{run: run}, draft, stand_in) do
    stub_net(&site(&1, run[:down]))
    for turn <- run[:turns] || [], do: AI.expect_call(stand_in, turn)
    BlogDesk.post!(ctx.site.id, %{title: "One"})
    BlogDesk.post!(ctx.site.id, %{title: "Two"})
    BlogDesk.comment!(ctx.site.id, "Please fix the link")
    BlogDesk.comment!(ctx.site.id, "Thank you")

    # The person of the recording is this run's.
    draft =
      ~r/user:[0-9a-f-]{36}/
      |> Regex.replace(JSON.encode!(draft), "user:" <> ctx.admin.id)
      |> JSON.decode!()

    handed!(draft, run[:input] || %{})

    with {:ok, workflow} <- workflow(ctx, draft),
         {:ok, workflow} <- published(ctx, workflow) do
      at_level!(workflow, 4)
      asked = for %{"name" => name} <- get_in(draft, ["inputs", "fields"]) || [], do: name
      given = Map.new(asked, &{&1, "https://example.com/"})
      input = Map.merge(given, run[:input] || %{})
      started = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
      drain()
      Ash.get!(Run, started.id, tenant: ctx.site.id, authorize?: false)
    else
      {:error, _does_not_publish} -> nil
    end
  end

  # A wish's `input` stands in for the event that starts the draft, so it holds only what that event is
  # said to hand: under another name a draft would pass here that no real run would.
  defp handed!(draft, input) do
    for %{"type" => "event", "settings" => %{"event" => event}} <- draft["triggers"] || [],
        [_one | _more] = fields <- [Events.field_paths(event)],
        path <- paths(input) do
      assert Enum.any?(fields, &(path == &1 or String.starts_with?(path, &1 <> "."))),
             "#{event} hands no #{path}: #{Enum.join(fields, ", ")}"
    end

    for %{"type" => "event", "settings" => %{"only_when" => only_when}} <- draft["triggers"] || [],
        do: assert(OnlyWhen.holds?(only_when, input), "#{only_when} keeps this run from starting")
  end

  defp paths(input) do
    Enum.flat_map(input, fn
      {name, %{} = part} -> part |> paths() |> Enum.map(&"#{name}.#{&1}")
      {name, _value} -> [name]
    end)
  end

  defp workflow(ctx, draft) do
    Workflow
    |> Ash.Changeset.for_create(
      :create,
      %{name: "Tried", project_id: ctx.project.id, draft: draft},
      opts(ctx)
    )
    |> Ash.create()
  end

  defp published(ctx, workflow),
    do: workflow |> Ash.Changeset.for_update(:publish, %{}, opts(ctx)) |> Ash.update()

  # A small site of two pages; the address that is `down` answers with an error.
  defp site(conn, down) do
    case is_binary(down) and String.starts_with?("#{conn.host}#{conn.request_path}", down) do
      true ->
        Plug.Conn.send_resp(conn, 500, "")

      false ->
        conn
        |> Plug.Conn.put_resp_content_type("text/html")
        |> Plug.Conn.send_resp(200, ~s(<a href="/one">1</a> <a href="/two">2</a> Some words.))
    end
  end

  defp workflow!(ctx, trigger \\ %{"type" => "manual"}) do
    Workflow
    |> Ash.Changeset.for_create(
      :create,
      %{
        name: "New workflow",
        project_id: ctx.project.id,
        draft: %{
          "triggers" => [trigger],
          "groups" => [%{"key" => "main", "name" => "Main"}],
          "steps" => []
        }
      },
      opts(ctx)
    )
    |> Ash.Changeset.force_change_attribute(:id, @workflow)
    |> Ash.create!()
  end

  # What the model sent, given to the hub's own tools as an agent outside sends it, one recorded
  # answer after the other: the draft they leave.
  defp built!(ctx, wish) do
    recorded_person!(ctx, wish)
    workflow = workflow!(ctx)
    :ok = WorkflowAgent.open!(workflow, ctx.admin)

    # A call whose input is no map is refused before the tool, by the agent step too.
    for body <- bodies(wish),
        {tool, %{"input" => %{} = input}} <- calls(body),
        do: WorkflowAgent.call(ctx.admin, ctx.site.id, String.replace(tool, "-", "."), input)

    Ash.get!(Workflow, workflow.id, action: :read_any, authorize?: false).draft
  end

  # Whom the recorded calls name was the one who asked then: a person of the site, whom an email reaches.
  defp recorded_person!(ctx, wish) do
    named = for body <- bodies(wish), {_tool, input} <- calls(body), do: JSON.encode!(input)

    for [_all, id] <- ~r/user:([0-9a-f-]{36})/ |> Regex.scan(Enum.join(named)) |> Enum.uniq() do
      Ash.Seed.seed!(User, %{
        id: id,
        site_id: ctx.site.id,
        email: "#{id}@example.com",
        confirmed_at: DateTime.utc_now()
      })
    end
  end

  defp bodies(wish) do
    dir = Path.join(@fixtures, wish)

    for call <- 1..length(Path.wildcard(dir <> "/*.json")) do
      dir |> Path.join("#{call}.json") |> File.read!() |> JSON.decode!() |> Map.fetch!("body")
    end
  end

  # The tool calls of one streamed answer, whose names and arguments come in pieces.
  defp calls(body) do
    pieces =
      for "data: {" <> _json = line <- String.split(body, "\n"),
          %{"choices" => [%{"delta" => %{"tool_calls" => calls}} | _more]} when is_list(calls) <-
            [
              line |> String.replace_prefix("data: ", "") |> JSON.decode!()
            ],
          %{"index" => at, "function" => function} <- calls,
          do: {at, function}

    for {_at, functions} <- Enum.group_by(pieces, &elem(&1, 0), &elem(&1, 1)) do
      whole = &Enum.map_join(functions, fn piece -> piece[&1] || "" end)
      {whole.("name"), JSON.decode!(whole.("arguments"))}
    end
  end

  # On any builder: the tools take what the model sent, and a run of the draft does what was asked.
  for %{key: key, set: set, run: %{}} = wish <- AssistantWishes.all() do
    @tag draft: key
    test "the tools make the draft of #{set} \"#{wish.wish}\", and it runs", ctx do
      wish =
        AssistantWishes.all() |> Enum.find(&(&1.key == ctx.draft)) |> AssistantWishes.of_draft()

      stand_in = provided!([], "sk-test-recorded", ctx).stand_in
      draft = built!(ctx, wish.key)
      undone = AssistantWishes.undone(wish, ran!(ctx, wish, draft, stand_in))
      assert AssistantWishes.missing(wish, nil, draft) ++ undone == wish.misses
    end
  end

  # What a person picks in "Describe it" by the sound of its name, which can never ask them first.
  test "a start that answers at once gives way to the one told once a post is published", ctx do
    before = %{"type" => "event", "settings" => %{"event" => "blog:post:before_publish"}}

    {answer, draft} =
      wished!(
        ctx,
        "a_start_that_does_not_fit",
        "When a blog post is published, ask me first, and then send an email to me.",
        before
      )

    assert [%{"type" => "event", "settings" => %{"event" => "blog:post:published"}}] =
             draft["triggers"]

    assert ["approval", "cms.send_email"] = Enum.map(draft["steps"], & &1["type"])
    assert answer.state == :done
    assert answer.text =~ ~r/start/i
  end

  # The same recorded answers through `Assistant.ask/3`, with what it says it did.
  for %{key: key, set: set, wish: text} <- AssistantWishes.all() do
    @tag wish: key
    test "the assistant answers #{set} \"#{text}\" as is noted", ctx do
      wish =
        AssistantWishes.all() |> Enum.find(&(&1.key == ctx.wish)) |> AssistantWishes.of_answer()

      {answer, draft} = wished!(ctx, wish.key, wish.wish)
      assert AssistantWishes.missing(wish, answer, draft) == wish.misses
    end
  end
end
