# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.AssistantRecordedTest do
  @moduledoc """
  What people ask the assistant of the workflow builder (#323), answered by a real cheap model
  (OpenCode Go's `deepseek-v4.1-flash`) and replayed: each wish of
  `MishkaAutomation.Test.AssistantWishes`, with what a good draft of it holds.

  Every run replays `test/fixtures/ai/opencode_go/openai_chat/assistant/<wish>/` with no key and no
  network. A recording run (`mix mishka_automation.ai.record`) forwards the calls, 8 a wish at most
  as the assistant's own limit is, and writes them again, scrubbed; it stops at $0.05. The committed
  files leave out the model's thinking, which nothing reads. The workflow
  has the same id in every run, since the model's calls name it.
  """
  # Recording runs share one budget of real calls; editor sessions and plugins are the node's.
  use MishkaAutomation.Test.Case, async: false

  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.AI.Assistant
  alias MishkaAutomation.{AssistantMessage, Run, Workflow}
  alias MishkaAutomation.Builder.Door
  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Test.{AI, AIStandIn, AssistantPage, AssistantWishes, BlogDesk, GoGateway}
  alias MishkaCmsCore.Install.Extensions

  # The assistant's door is in mishka_cms_builder 0.0.6, which Hex has not yet (TODO.md).
  @moduletag skip:
               if(!Door.there?(), do: "the installed mishka_cms_builder has no assistant's door")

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

    BlogDesk.install!()
    plug_in("automation:models", GoGateway.Models)
    AssistantPage.install!()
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

  # `text` asked about a new, empty workflow: the answer and the draft it left.
  defp wished!(ctx, wish, text) do
    key = (AI.recording?() && AI.real_env()["OPENCODE_API_KEY"]) || "sk-test-recorded"

    stand_in = wish |> turns() |> AI.stand_in!()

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

    workflow = workflow!(ctx)
    page = AssistantPage.open!(workflow, ctx.admin)
    assert {:ok, %{run_id: run_id}} = Assistant.ask(page, text, ctx.admin)
    drain()

    answer = AssistantMessage.of_run(run_id, ctx.site.id)
    draft = Ash.get!(Workflow, workflow.id, action: :read_any, authorize?: false).draft
    {answer, draft, stand_in}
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

  defp workflow!(ctx) do
    Workflow
    |> Ash.Changeset.for_create(
      :create,
      %{
        name: "New workflow",
        project_id: ctx.project.id,
        draft: %{
          "triggers" => [%{"type" => "manual"}],
          "groups" => [%{"key" => "main", "name" => "Main"}],
          "steps" => []
        }
      },
      opts(ctx)
    )
    |> Ash.Changeset.force_change_attribute(:id, @workflow)
    |> Ash.create!()
  end

  for %{key: key, set: set, misses: misses} = wish <- AssistantWishes.all() do
    held = if misses == [], do: "holds all it asks", else: "misses what is noted"

    @tag wish: key
    test "#{set}: \"#{wish.wish}\" #{held}", ctx do
      wish = Enum.find(AssistantWishes.all(), &(&1.key == ctx.wish))
      {answer, draft, stand_in} = wished!(ctx, wish.key, wish.wish)

      # A recording asks the provider for the answer only; the replay runs the draft.
      undone =
        if wish.run && not AI.recording?(),
          do: AssistantWishes.undone(wish, ran!(ctx, wish, draft, stand_in)),
          else: []

      assert AssistantWishes.missing(wish, answer, draft) ++ undone == wish.misses
    end
  end
end
