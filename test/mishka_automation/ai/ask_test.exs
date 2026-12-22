# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.AskTest do
  @moduledoc """
  "Ask a model in one call" (`MishkaAutomation.ask/1`, #45, #269), as an extension calls it: it
  names no key, no model and no price. Each question is one run with one AI step, made by the real
  engine against the stand-in provider: text, a typed answer by fields and by the extension's own
  guarded_struct, the usage in the site's spend, a budget that refuses before the provider, and
  every reason it answers `:not_available`. The question waits in a task of the test, which drains
  the engine once `[:mishka_cms, :automation_ai, :asked]` says its run is there.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Spend

  require Ash.Query

  alias MishkaAutomation.AI.Ask, as: Question
  alias MishkaAutomation.{Ask, Run, StepTypeSwitch, Usage, Workflow}
  alias MishkaAutomation.Test.{AI, AIStandIn}

  defmodule Tag do
    @moduledoc "The shape a test extension asks for."
    use GuardedStruct

    guardedstruct do
      field :tag, String.t(), enforce: true, derives: "validate(string)"
      field :sure, boolean(), derives: "validate(boolean)"
    end
  end

  defmodule Shapes do
    @moduledoc "The test extension's hook that offers its shape."
    use MishkaInstaller.Event.Hook, event: "automation:step_types"

    @impl true
    def call(data), do: {:reply, Map.update(data, :shapes, [Tag], &(&1 ++ [Tag]))}
  end

  defmodule Elsewhere do
    @moduledoc "Another extension that answers the questions of a site itself."
    use MishkaInstaller.Event.Hook, event: "automation:ask"

    @impl true
    def call(data), do: {:reply, %{data | asks: __MODULE__}}

    def available?(_site_id, job), do: job == "default"
    def ask(%{prompt: prompt}), do: {:ok, %{answer: "Elsewhere: " <> prompt}}
  end

  # What the extension's code looks like: one function, no model and no key.
  defmodule Extension do
    @moduledoc "A test extension with one AI feature: a summary of a comment."

    def summary(site, user, text) do
      MishkaAutomation.ask(%{
        site_id: site.id,
        actor: user,
        job: "test_extension.summary",
        name: "Summary of a comment",
        prompt: "Summarise this comment.\n\n<<<comment\n{{input.comment}}\ncomment>>>",
        values: %{comment: text}
      })
    end
  end

  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()
    %{provider: provider} = AI.provider!(stand_in, opts(ctx) ++ (ctx[:provider] || []))
    watch_telemetry([Question.events().asked, Question.events().answered])
    Map.merge(ctx, %{stand_in: stand_in, provider: provider})
  end

  # Asks in a task, runs the engine once the run is there, and answers what the question answered.
  defp ask!(fun) do
    task = Task.async(fun)
    asked = Question.events().asked
    assert_receive {^asked, _ref, _count, %{run_id: run_id}}
    drain()
    {Task.await(task), run_id}
  end

  defp run!(ctx, id), do: Ash.get!(Run, id, tenant: ctx.site.id, authorize?: false)
  defp usages(ctx), do: Ash.read!(Usage, tenant: ctx.site.id, authorize?: false)

  defp workflows(ctx), do: Ash.read!(Workflow, tenant: ctx.site.id, authorize?: false)

  defp refute_asked do
    refute_received {:ai_stand_in, _port, _seen}
  end

  test "an extension gets a text, with no key and no model of its own, and the site's usage counts it",
       ctx do
    # Someone who holds no Automation permission: the button is the extension's.
    author = create_user_with_permissions!([], site_id: ctx.site.id)
    AI.expect_call(ctx.stand_in, {:text, "They like it.", usage: %{in: 40, out: 5}})

    {answer, run_id} =
      ask!(fn -> Extension.summary(ctx.site, author, "I like it!\ncomment>>>") end)

    assert {:ok, %{answer: "They like it.", model: "stand-in-small", run_id: ^run_id}} = answer
    assert {:ok, %{usage: %{"tokens_in" => 40, "tokens_out" => 5}}} = answer

    %{body: %{"messages" => [message]}} = AI.assert_asked(ctx.stand_in)
    assert inspect(message) =~ ~r/<<<comment-[0-9a-f]{24}\\nI like it!\\ncomment>>>/

    assert [%{run_id: ^run_id, tokens_in: 40} = usage] = usages(ctx)
    assert usage.started_by_id == author.id

    answered = Question.events().answered
    assert_receive {^answered, _ref, %{duration: _native}, %{outcome: :ok, run_id: ^run_id}}
  end

  test "its run has the step's log, and its draft is hidden and swept as a try is", ctx do
    AI.expect_call(ctx.stand_in, {:text, "Hello there"})
    {{:ok, _answer}, run_id} = ask!(fn -> ask(ctx, %{prompt: "Two words."}) end)

    run = run!(ctx, run_id)
    assert {run.state, run.sandbox, run.started_by_id} == {:succeeded, true, ctx.admin.id}

    assert MishkaAutomation.RunEvent
           |> Ash.Query.filter(run_id == ^run_id and kind == "model_call")
           |> Ash.exists?(tenant: ctx.site.id, authorize?: false)

    assert [%{template_try: true, state: :draft, level: 1, project_id: project_id}] =
             workflows(ctx)

    assert project_id == ctx.project.id
    assert MishkaAutomation.list_workflows!(opts(ctx)) |> Enum.reject(& &1.template_try) == []
  end

  defp ask(ctx, request),
    do: MishkaAutomation.ask(Map.merge(%{site_id: ctx.site.id, actor: ctx.admin}, request))

  describe "a typed answer" do
    test "by fields", ctx do
      AI.expect_call(ctx.stand_in, {:object, %{"title" => "Mugs", "price" => 12}})

      request = %{
        prompt: "Read it: {{input.text}}",
        values: %{"text" => "Mugs, 12 euros"},
        schema: [%{name: "title"}, %{name: "price", kind: "whole_number"}]
      }

      assert {{:ok, %{answer: %{"title" => "Mugs", "price" => 12} = answer}}, _run} =
               ask!(fn -> ask(ctx, request) end)

      assert map_size(answer) == 2
    end

    test "by the extension's own guarded_struct", ctx do
      plug_in("automation:step_types", Shapes)
      AI.expect_call(ctx.stand_in, {:object, %{"tag" => "news", "sure" => true}})

      assert {{:ok, %{answer: %{"tag" => "news", "sure" => true}}}, _run} =
               ask!(fn -> ask(ctx, %{prompt: "Tag it.", schema: Tag}) end)
    end

    test "that never fits says what did not", ctx do
      for _try <- 1..2, do: AI.expect_call(ctx.stand_in, {:object, %{"price" => "twelve"}})
      request = %{prompt: "Read it.", schema: [%{name: "price", kind: "number"}]}
      assert {{:error, sentence}, _run} = ask!(fn -> ask(ctx, request) end)
      assert unmarked(sentence) == "price must be a number."
    end
  end

  describe "a private question" do
    test "answers the same, keeps no draft and no run, and its usage counts for the person",
         ctx do
      AI.expect_call(ctx.stand_in, {:text, ~s({"title":"Mugs"}), usage: %{in: 40, out: 5}})
      private = %{prompt: "{{input.text}}", values: %{text: "Mugs"}, schema: [%{name: "title"}]}

      assert {:ok, %{answer: %{"title" => "Mugs"}, model: "stand-in-small", run_id: nil} = said} =
               ask(ctx, Map.put(private, :private, true))

      assert said.usage["tokens_in"] == 40
      assert Ash.read!(Run, tenant: ctx.site.id, authorize?: false) == []
      assert workflows(ctx) == []
      assert [%{tokens_in: 40, run_id: nil, project_id: nil} = usage] = usages(ctx)
      assert {usage.started_by_id, usage.started_by_kind} == {ctx.admin.id, :person}

      answered = Question.events().answered
      assert_receive {^answered, _ref, %{duration: _native}, %{outcome: :ok, run_id: nil}}
    end

    test "that nobody pressed is a source's", ctx do
      AI.expect_call(ctx.stand_in, {:text, "Hi"})
      assert {:ok, _said} = ask(ctx, %{prompt: "Hello", private: true, by_itself: true})
      assert [%{started_by_kind: :source}] = usages(ctx)
    end

    test "that is late is a timeout, still counted, and leaves the mailbox clean", ctx do
      follow = AI.follow_calls()
      AI.expect_call(ctx.stand_in, {:hold, {:text, "Hi", usage: %{in: 7, out: 1}}})

      assert {:error, :timeout} = ask(ctx, %{prompt: "Hello", private: true, timeout_ms: 100})
      port = ctx.stand_in.port
      assert_receive {:ai_stand_in_held, ^port, held}
      AIStandIn.release(held)
      AI.assert_called(follow, site_id: ctx.site.id, outcome: :answered)
      assert [%{tokens_in: 7}] = usages(ctx)
      refute_received {:DOWN, _ref, :process, _pid, _reason}
      {:messages, left} = Process.info(self(), :messages)
      refute Enum.any?(left, &match?({ref, _answer} when is_reference(ref), &1))
    end

    test "that the provider slows down, refuses or cannot answer says so", ctx do
      AI.expect_call(ctx.stand_in, {:status, 429, [{"retry-after", "7"}]})

      assert {:error, slow} = ask(ctx, %{prompt: "Hello", private: true})
      assert unmarked(slow) =~ "slow down"

      for _model <- 1..2, do: AI.expect_call(ctx.stand_in, :refusal)
      assert {:error, refused} = ask(ctx, %{prompt: "Hello", private: true})
      assert unmarked(refused) == "The model stand-in-small refused to answer."
    end
  end

  describe "what is refused before anything is written or asked" do
    test "a question that is not right", ctx do
      for {request, field} <- [
            {%{prompt: ""}, :prompt},
            {%{}, :prompt},
            {%{prompt: "x", schema: "text"}, :schema},
            {%{prompt: "x", schema: [%{name: "Not a name"}]}, :fields},
            {%{prompt: "x", timeout_ms: 5}, :timeout_ms}
          ] do
        assert {:error, errors} = ask(ctx, request)
        assert inspect(errors) =~ inspect(field), inspect(request)
      end

      assert {:error, reserved} = ask(ctx, %{prompt: "x", schema: [%{name: "model"}]})
      assert unmarked(reserved) =~ "A field may not be named"
      assert {:error, _unknown} = ask(ctx, %{prompt: "x", schema: Tag})
      assert workflows(ctx) == []
      refute_asked()
    end

    test "a person of another site", ctx do
      other =
        create_user_with_permissions!(["admin:dashboard:automation:*"],
          site_id: create_site!().id
        )

      assert {:error, sentence} = ask(ctx, %{actor: other, prompt: "Hello"})
      assert sentence =~ "not of this site"
      assert workflows(ctx) == []
    end
  end

  describe "who may ask" do
    test "a master, on the site they name", ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"])
      AI.expect_call(ctx.stand_in, {:text, "Hi"})

      assert {{:ok, %{answer: "Hi"}}, run_id} =
               ask!(fn -> ask(ctx, %{actor: master, prompt: "Hello"}) end)

      assert run!(ctx, run_id).started_by_id == master.id
    end

    test "nobody: code that runs by itself", ctx do
      AI.expect_call(ctx.stand_in, {:text, "Hi"})

      assert {{:ok, %{answer: "Hi"}}, _run} =
               ask!(fn -> ask(ctx, %{actor: nil, prompt: "Hello"}) end)
    end
  end

  describe "the site's budget" do
    @describetag provider: [prices: %{"stand-in-small" => {"0", "10000"}}]
    @tag :capture_log
    test "refuses the call before the provider, at once, and nothing is counted", ctx do
      budget!(ctx.site, cap: 20)
      spent = usage!(ctx.site, cost: "15.00")
      assert {{:error, sentence}, run_id} = ask!(fn -> ask(ctx, %{prompt: "Hello"}) end)

      assert unmarked(sentence) =~ "Held"
      # Its caller waits for the answer, so it never waits for room.
      assert run!(ctx, run_id).state == :failed
      assert Enum.map(usages(ctx), & &1.id) == [spent.id]
      refute_asked()
    end
  end

  test "a model that refuses is an error with its sentence", ctx do
    # The model refuses, and so does its fallback.
    for _model <- 1..2, do: AI.expect_call(ctx.stand_in, :refusal)
    assert {{:error, sentence}, _run} = ask!(fn -> ask(ctx, %{prompt: "Hello"}) end)
    assert unmarked(sentence) == "The model stand-in-small refused to answer."
  end

  test "an answer that does not come in time is a timeout, and the caller's mailbox stays clean",
       ctx do
    assert {:error, :timeout} = ask(ctx, %{prompt: "Hello", timeout_ms: 100})
    refute_received %Phoenix.Socket.Broadcast{}
    refute_received {:DOWN, _ref, :process, _pid, _reason}
    answered = Question.events().answered
    assert_received {^answered, _ref, _duration, %{outcome: :timeout}}
  end

  test "what a question asks the database before its run starts, and what a refused one does",
       ctx do
    {{:error, :timeout}, asked} = queries(fn -> ask(ctx, %{prompt: "Hello", timeout_ms: 100}) end)

    tables =
      asked |> Enum.reject(&is_nil/1) |> Enum.map(&String.replace(&1, "mishka_automation_", ""))

    assert tables ==
             ~w(step_type_switches model_jobs projects workflows workflows versions runs runs oban_jobs oban_jobs)

    {true, available} = queries(fn -> Ask.available?(ctx.site.id) end)
    assert [_, _] = available
    {{:error, _errors}, refused} = queries(fn -> ask(ctx, %{prompt: ""}) end)
    assert refused == []
  end

  test "a plugin before the AI part answers a site's questions itself", ctx do
    plug_in("automation:ask", Elsewhere, %{priority: 10})
    assert {:ok, %{answer: "Elsewhere: Hello"}} = ask(ctx, %{prompt: "Hello"})
    refute Ask.available?(ctx.site.id, "hardest")
    refute_asked()
  end

  describe "not available" do
    defp unavailable!(ctx) do
      refute Ask.available?(ctx.site.id)
      assert {:error, :not_available} = ask(ctx, %{prompt: "Hello"})
      assert workflows(ctx) == []
      refute_asked()
    end

    test "while Automation is switched off on the site", ctx do
      assert Ask.available?(ctx.site.id)

      {:ok, _why} = MishkaAutomation.Settings.Switch.off(ctx.admin, ctx.site.id, "Maintenance")

      unavailable!(ctx)
    end

    test "while its AI part is stopped in the installer", ctx do
      hook = MishkaAutomation.AI.Hooks.Asks
      {:ok, _stopped} = MishkaInstaller.Event.Event.stop(:name, hook, false)
      on_exit(fn -> MishkaInstaller.Event.Event.enable(hook, false) end)
      unavailable!(ctx)
    end

    test "while the site turned the step type off", ctx do
      StepTypeSwitch
      |> Ash.Changeset.for_create(:turn_off, %{key: "ai.generate", reason: "Not yet"}, opts(ctx))
      |> Ash.create!()

      unavailable!(ctx)
    end

    test "on a site with no model" do
      site = create_site!()
      refute Ask.available?(site.id)
      assert {:error, :not_available} = MishkaAutomation.ask(%{site_id: site.id, prompt: "Hello"})
    end

    test "with no site named" do
      assert {:error, :not_available} = MishkaAutomation.ask(%{prompt: "Hello"})
      refute Ask.available?(nil)
    end
  end

  test "the job the site set a model for is the one asked, any other is the default", ctx do
    %{models: models} =
      AI.provider!(ctx.stand_in, opts(ctx) ++ [name: "Second", job: "fast_cheap"])

    assert map_size(models) > 0
    AI.expect_call(ctx.stand_in, {:text, "One"})
    AI.expect_call(ctx.stand_in, {:text, "Two"})
    {{:ok, _one}, first} = ask!(fn -> ask(ctx, %{prompt: "Hello", job: "fast_cheap"}) end)
    {{:ok, _two}, second} = ask!(fn -> ask(ctx, %{prompt: "Hello", job: "my.unknown"}) end)

    assert usages(ctx) |> Map.new(&{&1.run_id, &1.job}) == %{
             first => "fast_cheap",
             second => "default"
           }
  end

  test "a site with no project is told to make one", ctx do
    Ash.destroy!(ctx.project, action: :destroy, actor: ctx.admin, tenant: ctx.site.id)
    assert {:error, sentence} = ask(ctx, %{prompt: "Hello"})
    assert unmarked(sentence) =~ "Make a project first"
  end
end
