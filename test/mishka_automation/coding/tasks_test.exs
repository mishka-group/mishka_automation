# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.TasksTest do
  @moduledoc """
  The coding tasks and the tools of an agent (#40), each called through the hub's door: one
  machine holds a task, silence frees it, a machine takes only what it may, a request is one card
  whose answer is the tool's, and a stop answers every later call.
  """

  # The hub counts its calls on a table of the node.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase, module: MishkaAutomation.Hooks.CodingTools

  import MishkaAutomation.Test.Factory, only: [create_project!: 2]

  import MishkaAutomation.Test.StandInAgent,
    only: [agent!: 1, call!: 2, call!: 3, refused: 3]

  import MishkaAutomation.Dev.Generator,
    only: [generate: 1, coding_message: 1, coding_task: 1]

  import MishkaCmsCore.Test.Factory, only: [create_user_with_permissions!: 2]

  alias MishkaAutomation.Coding
  alias MishkaAutomation.Coding.Tasks
  alias MishkaAutomation.Coding.Tasks.Ask
  alias MishkaAutomation.{CodingFile, CodingLine, CodingMachine, CodingMessage, CodingTask}
  alias MishkaAutomation.{Topics, Wait}

  require Ash.Query

  doctest Tasks, import: true

  @agents "admin:dashboard:automation:agents"

  setup do
    people = people!(["admin:dashboard:automation:*"])
    project = create_project!([name: "Shop"], actor: people.admin, tenant: people.site.id)
    ctx = Map.merge(people, %{project: project})
    Map.merge(ctx, agent!(ctx))
  end

  defp task!(ctx, opts \\ []) do
    [project_id: ctx.project.id, actor: ctx.admin, tenant: ctx.site.id]
    |> Keyword.merge(opts)
    |> coding_task()
    |> generate()
  end

  defp claimed!(ctx, opts \\ []) do
    task = task!(ctx, opts)
    call!(ctx.agent, "tasks.claim", %{"task_id" => task.id})
    read(task)
  end

  defp read(%{id: id, site_id: site_id}),
    do: Ash.get!(CodingTask, id, tenant: site_id, authorize?: false)

  defp lines(task) do
    CodingLine
    |> Ash.Query.filter(task_id == ^task.id)
    |> Ash.Query.sort(number: :asc)
    |> Ash.read!(tenant: task.site_id, authorize?: false)
  end

  defp last_line(task),
    do: task |> lines() |> List.last() |> Map.fetch!(:text) |> MishkaCmsCore.Test.Text.unmarked()

  defp files(task) do
    CodingFile
    |> Ash.Query.filter(task_id == ^task.id)
    |> Ash.read!(tenant: task.site_id, authorize?: false)
  end

  defp cards(ctx) do
    Wait
    |> Ash.Query.filter(purpose == :extension and state == :open)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  defp answer!(card, actor, answer) do
    card
    |> Ash.Changeset.for_update(:answer, %{answer: answer},
      actor: actor,
      tenant: card.site_id
    )
    |> Ash.update!()
  end

  defp listen(ctx) do
    [topic] = Topics.coding(ctx.site.id)
    :ok = Application.fetch_env!(:mishka_cms_core, :endpoint).subscribe(topic)
  end

  # The row's own times are its actions', so a test that needs an earlier hour writes them.
  defp quiet!(task),
    do: Ash.Seed.update!(task, %{last_call_at: DateTime.add(DateTime.utc_now(), -31, :minute)})

  defp sweep(task) do
    AshOban.run_trigger(task, :quiet)
    Oban.drain_queue(queue: :automation)
  end

  describe "a new task" do
    test "gets its branch from the site, plain letters only, and the site's fix rounds", ctx do
      task = task!(ctx, number: 341, title: "--Force; Ünïcode & \"quotes\" --help", rounds: nil)
      assert task.branch =~ ~r/\Aauto\/341-[a-z0-9]+(-[a-z0-9]+)*\z/
      assert task.rounds == Coding.settings(ctx.site.id).rounds
      assert task.state == :ready
      assert task!(ctx, title: "شكرا").branch =~ ~r/\Aauto\/[a-z0-9]+(-[a-z0-9]+)*\z/
    end

    test "is a writer's to make, on a project of the site", ctx do
      reader =
        create_user_with_permissions!(["admin:dashboard:automation:agents"], site_id: ctx.site.id)

      assert_raise Ash.Error.Forbidden, fn -> task!(ctx, actor: reader) end
      assert task!(ctx, actor: ctx.master, tenant: nil, site_id: ctx.site.id).made_by_id
      assert {:ok, _read} = ctx |> task!() |> Map.fetch!(:id) |> CodingTask.of(ctx.master)
    end
  end

  describe "tasks.list and tasks.claim" do
    test "a key that only reads is told so, since it finds no other tool", ctx do
      reads = %{ctx.agent | read_only: true}
      assert refused(reads, "tasks.list", %{}) =~ "a key that may change things"
    end

    test "say themselves that a task is found by their own list, never through the workflows" do
      told = Map.new(MishkaAutomation.Hooks.CodingTools.tools(), &{&1.name, &1.summary})
      assert told["tasks.list"] =~ "found here, by its title"
      assert told["tasks.list"] =~ "Never look for it in the workflows"
      assert told["tasks.claim"] =~ "of tasks.list"
    end

    test "a key that is no machine any more reads one plain sentence", ctx do
      kept = %{why: "Sold", keep_key: true}
      {:ok, _gone} = CodingMachine.change(ctx.machine, :unpair, kept, ctx.admin)

      for {tool, input} <- [
            {"tasks.list", %{}},
            {"tasks.claim", %{"task_id" => Ash.UUIDv7.generate()}}
          ] do
        said = refused(ctx.agent, tool, input)
        assert said =~ ~s("This machine is not paired with this site yet.)
      end
    end

    test "offer what fits the machine, the oldest first, and what it has", ctx do
      first = task!(ctx, title: "First")
      second = task!(ctx, title: "Second", repository: "mishka-group/blog")
      theirs = create_project!([name: "Other"], actor: ctx.admin, tenant: ctx.site.id)
      task!(ctx, title: "Of a project it has not", project_id: theirs.id)
      task!(ctx, title: "For another agent", agent: "codex")
      task!(ctx, title: "From outside", outside: true)

      assert %{ready: ready, yours: [], more: false, why: nil} = call!(ctx.agent, "tasks.list")
      assert Enum.map(ready, & &1.task_id) == [first.id, second.id]

      assert %{ready: [%{title: "Second"}]} =
               call!(ctx.agent, "tasks.list", %{"repository" => "mishka-group/blog"})

      # A site with more ready tasks than one answer holds still gives the one a person named.
      assert %{ready: [%{title: "Second"}]} =
               call!(ctx.agent, "tasks.list", %{"title" => "sec"})

      assert %{ready: []} = call!(ctx.agent, "tasks.list", %{"title" => "%"})

      assert %{branch: branch} = call!(ctx.agent, "tasks.claim", %{"task_id" => second.id})
      assert branch == second.branch

      assert %{yours: [%{title: "Second"}], ready: [], why: why} = call!(ctx.agent, "tasks.list")
      assert why =~ "as many tasks as it may"
    end

    test "say why a task is not for this machine, as far as its person may read", ctx do
      by = [actor: ctx.admin, tenant: ctx.site.id]
      commerce = create_project!([name: "Commerce"], by)
      task = task!(ctx, project_id: commerce.id, title: "Say hello")

      assert %{ready: [], why: why} = call!(ctx.agent, "tasks.list")
      why = MishkaCmsCore.Test.Text.unmarked(why)

      assert why =~
               ~s(The task "Say hello" waits: This machine does not work for the project "Commerce".)

      claim = fn actor, id -> Tasks.claim(ctx.machine, id, actor: actor) end
      assert {:error, said} = claim.(ctx.admin, task.id)
      assert MishkaCmsCore.Test.Text.unmarked(said) =~ ~s(the project "Commerce")

      # May read the tasks, and is no member of the project.
      coder = create_user_with_permissions!([@agents], site_id: ctx.site.id)
      assert {:error, said} = claim.(coder, task.id)
      assert said =~ "does not work for its project"
      refute said =~ "Commerce"
      assert %{ready: [], why: listed} = Tasks.offered(ctx.machine, %{}, coder)
      refute listed =~ "Commerce"

      # May read no task, so hears of none.
      nobody = create_user_with_permissions!(["admin:dashboard"], site_id: ctx.site.id)
      assert claim.(nobody, task.id) == claim.(ctx.admin, Ash.UUIDv7.generate())
      assert %{ready: [], why: nil} = Tasks.offered(ctx.machine, %{}, nobody)
    end

    test "say that another has it, that it is over, or that they gave it back", ctx do
      other = agent!(ctx)
      claim = fn task -> Tasks.claim(ctx.machine, task.id, actor: ctx.admin) end

      task = task!(ctx)
      {:ok, _held} = Tasks.claim(other.machine, task.id)
      assert {:error, "Another machine has this task." <> _more} = claim.(task)

      mine = claimed!(ctx)
      {:ok, _ready} = Tasks.give_back(mine, "No access")
      assert {:error, "You gave this task back." <> _more} = claim.(mine)

      named = task!(ctx, agent: "codex")
      assert {:error, "This machine has another agent."} = claim.(named)
    end

    test "give a task to one of two machines that ask at once", ctx do
      task = task!(ctx)
      other = agent!(ctx)

      answers =
        [ctx.machine, other.machine]
        |> Task.async_stream(&Tasks.claim(&1, task.id))
        |> Enum.map(fn {:ok, answer} -> answer end)

      assert [ok: %{machine_id: held}] = Enum.filter(answers, &match?({:ok, _task}, &1))
      assert [error: sentence] = Enum.filter(answers, &match?({:error, _why}, &1))
      assert sentence =~ "not ready for you"
      assert read(task).machine_id == held
      assert [%{number: 1, tag: :ready}] = lines(task)
    end

    test "take the oldest that fits when none is named, and say when there is none", ctx do
      task!(ctx, agent: "codex")
      [first, second] = [task!(ctx), task!(ctx)]
      other = agent!(ctx)

      claims =
        [ctx.machine, other.machine]
        |> Task.async_stream(&Tasks.claim(&1, nil))
        |> Enum.map(fn {:ok, {:ok, task}} -> task.id end)

      assert Enum.sort(claims) == Enum.sort([first.id, second.id])
      assert refused(agent!(ctx).agent, "tasks.claim", %{}) =~ "No task is ready for you"
    end

    test "never pass the machine's own limit, not even at once", ctx do
      [one, two] = [task!(ctx), task!(ctx)]

      answers =
        [one, two]
        |> Task.async_stream(&Tasks.claim(ctx.machine, &1.id))
        |> Enum.map(fn {:ok, answer} -> answer end)

      assert Enum.count(answers, &match?({:ok, _task}, &1)) == 1
    end

    test "give nothing to a machine that is paused, unpaired or not there", ctx do
      task = task!(ctx)
      {:ok, paused} = CodingMachine.change(ctx.machine, :pause, %{}, ctx.admin)
      assert %{ready: [], why: why} = call!(ctx.agent, "tasks.list")
      assert why =~ "paused"
      assert refused(ctx.agent, "tasks.claim", %{"task_id" => task.id}) =~ "paused"

      {:ok, _gone} = CodingMachine.change(paused, :unpair, %{why: "Sold"}, ctx.admin)
      assert {:error, _none} = Tasks.claim(ctx.machine, task.id)

      stranger = caller(ctx.admin, ctx.site.id, group: "dev", read_only: false)
      assert refused(stranger, "tasks.claim", %{"task_id" => task.id}) =~ "signed in to the hub"
      assert read(task).state == :ready
    end
  end

  describe "a task an agent has" do
    test "tells it what the task names and nothing else", ctx do
      task = claimed!(ctx, body: "GET /blog lists drafts.", checks: ["tests"])
      context = call!(ctx.agent, "tasks.context", %{"task_id" => task.id})

      assert context |> Map.keys() |> Enum.sort() ==
               ~w(attempt base body branch checks clone fix_rounds_left how input last_checks level number output_shape problem repository source state task_id title)a

      assert %{body: "GET /blog lists drafts.", checks: ["tests"], attempt: 1} = context
      assert context.branch == task.branch
    end

    test "hands an empty value over as empty, never as a word", ctx do
      task = claimed!(ctx, input: %{"title" => nil, "body" => ""})
      context = call!(ctx.agent, "tasks.context", %{"task_id" => task.id})
      assert %{title: nil, body: ""} = context.input
    end

    test "writes one numbered line and one message for each word, with its keys hidden", ctx do
      task = claimed!(ctx)
      listen(ctx)
      say = &call!(ctx.agent, "tasks.progress", Map.put(&1, "task_id", task.id))

      assert %{line: 3} = say.(%{"text" => "Reads the feed", "doing" => "writing"})
      assert_receive %{event: "line", payload: %{data: %{number: 3, text: "Reads the feed"}}}
      assert_receive %{event: "task", payload: %{data: %{state: :writing, stage: :fix}}}

      sample = "ghp_" <> String.duplicate("abc123", 6)
      assert %{line: 4} = say.(%{"text" => "Uses token=" <> sample})
      assert_receive %{event: "line", payload: %{data: %{number: 4, text: text}}}
      refute text =~ sample
      refute_received %{event: "task"}
    end

    test "is ready again after thirty minutes with no call, and not while a person is asked",
         ctx do
      task = ctx |> claimed!() |> quiet!()
      assert %{success: 1} = sweep(task)
      assert %{state: :ready, machine_id: nil, attempt: 1} = read(task)

      assert refused(ctx.agent, "tasks.context", %{"task_id" => task.id}) =~ "not yours"
      call!(ctx.agent, "tasks.claim", %{"task_id" => task.id})
      assert %{attempt: 2, branch: branch} = read(task)
      assert branch == task.branch

      ask!(ctx, task)
      task |> read() |> quiet!()
      sweep(task)
      assert read(task).state == :waiting
    end

    test "reads what a person wrote once, with its next call", ctx do
      task = claimed!(ctx)
      generate(coding_message(task_id: task.id, actor: ctx.admin, tenant: ctx.site.id))

      assert %{messages: ["Look at the feed first."]} =
               call!(ctx.agent, "tasks.context", %{"task_id" => task.id})

      refute ctx.agent
             |> call!("tasks.context", %{"task_id" => task.id})
             |> Map.has_key?(:messages)

      free = task!(ctx)
      assert {:error, error} = CodingMessage.say(free, "Anybody?", ctx.admin)
      assert Exception.message(error) =~ "No agent has this task"
    end

    test "that nobody can check is over when it is handed in, whatever came with it", ctx do
      task = task!(ctx)

      assert %{problem: "This site has no connection" <> _why, next: next} =
               call!(ctx.agent, "tasks.claim", %{"task_id" => task.id})

      assert next =~ "tasks.release"
      assert [_claimed, %{tag: :server, text: "Nothing can pass here yet: " <> _}] = lines(task)

      assert refused(ctx.agent, "tasks.submit", %{"task_id" => task.id, "summary" => "Filters"}) =~
               "no server runner"

      assert last_line(task) =~ "The checks have no result: This site has no server"
      assert %{state: :failed, answer: "Filters", fix_round: 0, stopped_why: why} = read(task)
      assert why =~ "no server runner"
      assert %{yours: [], why: nil} = call!(ctx.agent, "tasks.list")

      with_file = claimed!(ctx)

      assert refused(ctx.agent, "tasks.submit", %{
               "task_id" => with_file.id,
               "summary" => "Filters",
               "files" => [%{"name" => "a.md", "text" => "x"}]
             }) =~ "Nothing can pass"

      assert read(with_file).state == :failed
    end

    test "is given back with the reason: for another machine, until a person moves it", ctx do
      task = claimed!(ctx)
      other = agent!(ctx)
      given = %{"task_id" => task.id, "why" => "No access. password: hunter2-hunter2"}

      assert %{result: "released"} = call!(ctx.agent, "tasks.release", given)

      assert %{state: :ready, machine_id: nil, given_back_why: "No access. " <> hidden} =
               read(task)

      refute hidden =~ "hunter2"
      assert last_line(task) =~ "gave it back: No access."

      assert %{ready: [], yours: []} = call!(ctx.agent, "tasks.list")
      assert refused(ctx.agent, "tasks.claim", %{"task_id" => task.id}) =~ "gave this task back"
      assert refused(ctx.agent, "tasks.release", given) =~ "not yours"

      call!(other.agent, "tasks.claim")
      assert %{given_back_why: nil} = read(task)

      {:ok, _ready} = task |> read() |> CodingTask.change(:free, %{}, ctx.admin)
      assert %{task_id: id} = call!(ctx.agent, "tasks.claim")
      assert id == task.id
    end
  end

  describe "a task with no repository" do
    @shape %{
      "fields" => [
        %{"name" => "count", "type" => "integer", "label" => "Count", "required" => true}
      ]
    }

    setup ctx do
      opts = [repository: nil, input: %{"rows" => [1, 2]}, output_shape: @shape, rounds: 5]
      %{task: claimed!(ctx, opts)}
    end

    defp submit!(ctx, given) do
      given = Map.merge(%{"task_id" => ctx.task.id, "summary" => "Counted them"}, given)
      call!(ctx.agent, "tasks.submit", given)
    end

    defp not_taken(ctx, given) do
      given = Map.merge(%{"task_id" => ctx.task.id, "summary" => "Counted them"}, given)
      refused(ctx.agent, "tasks.submit", given)
    end

    test "gives its agent the input and the shape, and no branch", ctx do
      assert %{branch: nil, repository: nil, input: %{rows: [1, 2]}, output_shape: shape} =
               context = call!(ctx.agent, "tasks.context", %{"task_id" => ctx.task.id})

      assert [%{name: "count"}] = shape.fields
      assert context.how =~ "no repository"
    end

    test "is done with its answer, its checked values and its files", ctx do
      ask!(ctx, ctx.task)
      sample = "ghp_" <> String.duplicate("abc123", 6)

      assert %{result: "done"} =
               submit!(ctx, %{
                 "answer" => "Two rows. " <> sample,
                 "output" => %{"count" => "2", "other" => "x"},
                 "files" => [%{"name" => "out/report.md", "text" => "# Two\n" <> sample}]
               })

      assert %{state: :done, output: %{"count" => 2}, answer: "Two rows. [hidden]"} =
               task = read(ctx.task)

      assert %DateTime{} = task.ended_at
      refute Map.has_key?(task.output, "other")
      assert [%{name: "out/report.md", text: "# Two\n[hidden]"}] = files(task)
      assert cards(ctx) == []
      assert refused(ctx.agent, "tasks.context", %{"task_id" => task.id}) =~ "over"
    end

    test "stays with its agent while what it hands in is wrong, and says each reason", ctx do
      assert not_taken(ctx, %{}) =~ ~r/count: .* Round 1 of 5\. Put it right/

      for name <- ["../out.md", ".env", "a/.b/c"] do
        given = %{"output" => %{"count" => 1}, "files" => [%{"name" => name, "text" => "x"}]}
        assert not_taken(ctx, given) =~ "plain path"
      end

      twice = List.duplicate(%{"name" => "a.md", "text" => "x"}, 2)

      assert not_taken(ctx, %{"output" => %{"count" => 1}, "files" => twice}) =~
               "Two of your files"

      assert %{state: :claimed, fix_round: 5} = read(ctx.task)
      assert files(ctx.task) == []
    end

    test "started again, replaces the files of the first try", ctx do
      file = &%{"output" => %{"count" => 1}, "files" => [%{"name" => "a.md", "text" => &1}]}
      submit!(ctx, file.("first"))
      {:ok, _ready} = ctx.task |> read() |> CodingTask.change(:again, %{}, ctx.admin)
      call!(ctx.agent, "tasks.claim", %{"task_id" => ctx.task.id})
      submit!(ctx, file.("second"))
      assert [%{text: "second"}] = files(ctx.task)
    end
  end

  test "a shape nothing can be checked by is refused when the task is made", ctx do
    assert_raise Ash.Error.Invalid, ~r/output_shape/, fn ->
      task!(ctx, output_shape: %{"fields" => [%{"name" => "Bad name", "type" => "code"}]})
    end
  end

  defp ask!(ctx, task, opts \\ %{}) do
    call!(
      ctx.agent,
      "tasks.ask",
      Map.merge(
        %{
          "task_id" => task.id,
          "what" => "Install a package",
          "why" => "The test needs it",
          "wait_seconds" => 0
        },
        opts
      )
    )
  end

  describe "tasks.ask" do
    test "opens one card for the same words, and its answer is the tool's, once", ctx do
      task = claimed!(ctx)
      assert %{answer: "waiting"} = ask!(ctx, task)
      assert %{answer: "waiting"} = ask!(ctx, task, %{"what" => "install  a PACKAGE"})
      assert [card] = cards(ctx)
      assert read(task).state == :waiting

      assert answer!(card, ctx.admin, %{"answer" => "approved"})
      assert read(task).state == :planning
      assert %{answer: "approved"} = ask!(ctx, task)

      assert %{answer: "waiting"} = ask!(ctx, task)
      assert [second] = cards(ctx)
      answer!(second, ctx.admin, %{"answer" => "rejected", "note" => "Use what is there."})
      assert %{answer: "refused", reason: "Use what is there."} = ask!(ctx, task)
    end

    test "brings the words a person typed, when it asked for words", ctx do
      task = claimed!(ctx)
      asks = %{"what" => "Which currency are the amounts in?", "wants" => "words"}
      assert %{answer: "waiting"} = ask!(ctx, task, asks)
      assert [%{decision: %{"kind" => "question", "form" => form}} = card] = cards(ctx)
      assert %{"fields" => [%{"name" => "words", "required" => true}]} = form

      answer!(card, ctx.admin, %{"answer" => %{"words" => "Dirham"}})
      assert %{answer: "answered", words: "Dirham"} = ask!(ctx, task, asks)
      assert read(task).state == :planning
      assert "A person answered it" in Enum.map(lines(task), & &1.text)
    end

    test "gets the answer while it waits", ctx do
      task = claimed!(ctx)
      ref = :telemetry_test.attach_event_handlers(self(), [Ask.asking_event()])
      asking = Task.async(fn -> ask!(ctx, task, %{"wait_seconds" => 25}) end)
      assert_receive {_event, ^ref, _count, _meta}
      [card] = cards(ctx)
      answer!(card, ctx.admin, %{"answer" => "approved"})
      assert %{answer: "approved"} = Task.await(asking)
    end

    test "is answered by who may change the agents, not by whoever only reads them", ctx do
      task = claimed!(ctx)
      ask!(ctx, task)
      [card] = cards(ctx)

      reader =
        create_user_with_permissions!(
          ["admin:dashboard:automation:agents", "admin:dashboard:automation:decision"],
          site_id: ctx.site.id
        )

      assert_raise Ash.Error.Invalid, fn -> answer!(card, reader, %{"answer" => "approved"}) end
    end
  end

  describe "a person" do
    test "stops a task: every later call says who and why, and Undo gives it back", ctx do
      task = claimed!(ctx)
      ask!(ctx, task)

      {:ok, stopped} =
        task |> read() |> CodingTask.change(:stop, %{why: "Not wanted any more"}, ctx.admin)

      assert %{state: :stopped, stopped_by_id: by} = stopped
      assert by == ctx.admin.id
      assert cards(ctx) == []

      for {tool, more} <- [
            {"tasks.context", %{}},
            {"tasks.progress", %{"text" => "On"}},
            {"tasks.ask", %{"what" => "Go on"}},
            {"tasks.submit", %{"summary" => "Done"}}
          ],
          do:
            assert(
              refused(ctx.agent, tool, Map.put(more, "task_id", task.id)) =~ "Not wanted any more"
            )

      {:ok, back} = CodingTask.change(stopped, :undo_stop, %{}, ctx.admin)
      assert %{state: :planning, machine_id: machine_id, stopped_why: nil} = back
      assert machine_id == ctx.machine.id
      call!(ctx.agent, "tasks.context", %{"task_id" => task.id})
      assert {:error, _not_stopped} = CodingTask.change(back, :undo_stop, %{}, ctx.admin)
    end

    test "frees one, takes one over, and starts it again with a hint", ctx do
      task = claimed!(ctx)
      {:ok, freed} = CodingTask.change(task, :free, %{}, ctx.admin)
      assert %{state: :ready, machine_id: nil} = freed

      call!(ctx.agent, "tasks.claim", %{"task_id" => task.id})
      {:ok, mine} = task |> read() |> CodingTask.change(:take_over, %{}, ctx.master)
      assert %{state: :stopped, taken_over: true} = mine
      assert refused(ctx.agent, "tasks.context", %{"task_id" => task.id}) =~ "by hand"

      {:ok, again} = CodingTask.change(mine, :again, %{hint: "Start with the feed"}, ctx.admin)
      assert %{state: :ready, taken_over: false, branch: branch} = again
      assert branch == task.branch

      assert %{messages: ["Start with the feed"]} =
               call!(ctx.agent, "tasks.claim", %{"task_id" => task.id})
    end

    test "gives a ready one to an agent or a machine that may take it, and no other", ctx do
      task = task!(ctx)
      give = &CodingTask.change(task, :give, &1, ctx.admin)

      assert {:error, _nobody} = give.(%{})
      assert {:error, _another_agent} = give.(%{agent: "codex", machine_id: ctx.machine.id})
      assert {:error, _nowhere} = give.(%{machine_id: Ash.UUID.generate()})
      assert {:ok, given} = give.(%{machine_id: ctx.machine.id})
      assert %{state: :ready, agent: nil} = given

      call!(ctx.agent, "tasks.claim", %{"task_id" => task.id})
      assert {:error, _taken} = give.(%{agent: "claude_code"})
    end

    test "gives work from outside to one machine by name, and that is the person's yes for it",
         ctx do
      task = task!(ctx, outside: true)
      also = task!(ctx, outside: true, title: "Another one")
      other = agent!(ctx)

      # An agent alone is no machine, so nobody's yes, and no machine could take it.
      assert {:error, %{errors: [%{field: :machine_id}]}} =
               CodingTask.change(task, :give, %{agent: "claude_code"}, ctx.admin)

      assert %{vouched_at: nil, agent: nil} = read(task)
      assert %{ready: []} = call!(ctx.agent, "tasks.list")

      {:ok, given} = CodingTask.change(task, :give, %{machine_id: ctx.machine.id}, ctx.admin)
      assert %{outside: true, vouched_at: %DateTime{}} = given
      assert {given.vouched_machine_id, given.vouched_by_id} == {ctx.machine.id, ctx.admin.id}
      assert %{ready: []} = call!(other.agent, "tasks.list")
      assert {:error, _another_machine} = Tasks.claim(other.machine, task.id)

      assert %{ready: [%{task_id: id}]} = call!(ctx.agent, "tasks.list")
      assert id == task.id
      assert {:error, _nobody_gave_it} = Tasks.claim(ctx.machine, also.id)

      assert [%{text: text}] = lines(task)
      assert text =~ "without a strict sandbox"
      refute text =~ "takes it"
      refute text =~ to_string(ctx.admin.email)

      # The yes is for one machine: giving it to another one ends it.
      {:ok, moved} = CodingTask.change(given, :give, %{machine_id: other.machine.id}, ctx.admin)
      assert moved.vouched_machine_id == other.machine.id
      assert {:error, _it_was_given_away} = Tasks.claim(ctx.machine, task.id)
      assert {:ok, _task} = Tasks.claim(other.machine, task.id)
    end

    test "gives work of the site's own with no such yes, and takes none from a reader", ctx do
      {:ok, given} =
        ctx |> task!() |> CodingTask.change(:give, %{machine_id: ctx.machine.id}, ctx.admin)

      assert given.vouched_at == nil

      reader =
        create_user_with_permissions!(["admin:dashboard:automation:agents"], site_id: ctx.site.id)

      outside = task!(ctx, outside: true)

      assert {:error, _forbidden} =
               CodingTask.change(outside, :give, %{machine_id: ctx.machine.id}, reader)

      assert %{vouched_at: nil} = read(outside)
    end

    test "takes over one that failed, whose Undo leaves it failed and over", ctx do
      over = %{state: :failed, stage: :checks, ended_at: DateTime.utc_now()}
      failed = Ash.Seed.update!(claimed!(ctx), over)

      {:ok, mine} = CodingTask.change(failed, :take_over, %{}, ctx.admin)
      assert %{state: :stopped, taken_over: true} = mine

      assert {:ok, %{state: :failed, taken_over: false, ended_at: %DateTime{}}} =
               CodingTask.change(mine, :undo_stop, %{}, ctx.admin)
    end

    test "unpairs a machine, and what it held is ready for another", ctx do
      task = claimed!(ctx)
      {:ok, _gone} = CodingMachine.change(ctx.machine, :unpair, %{why: "Sold"}, ctx.admin)
      assert %{state: :ready, machine_id: nil} = read(task)
    end

    test "of another site reaches none of it", ctx do
      task = claimed!(ctx)
      assert {:error, _none} = CodingTask.of(task.id, ctx.stranger)
      assert {:error, _none} = CodingTask.change(task, :stop, %{why: "No"}, ctx.stranger)
      assert {:error, _none} = CodingMessage.say(task, "Hello", ctx.stranger)
    end
  end

  test "a task that was over goes with its lines once the site keeps it no more", ctx do
    old = claimed!(ctx)
    {:ok, old} = CodingTask.change(old, :stop, %{why: "No"}, ctx.admin)
    Ash.Seed.update!(old, %{ended_at: DateTime.add(DateTime.utc_now(), -5000, :day)})
    {:ok, kept} = ctx |> task!() |> CodingTask.change(:stop, %{why: "No"}, ctx.admin)

    CodingTask
    |> Ash.ActionInput.for_action(:trim, %{}, tenant: ctx.site.id, authorize?: false)
    |> Ash.run_action!()

    assert lines(old) == []
    assert read(kept).state == :stopped
  end
end
