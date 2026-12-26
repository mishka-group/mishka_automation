# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Skills do
  @moduledoc """
  The skills of an AI step (#262): what its `skills` setting adds to each call it makes
  (`MishkaAutomation.AI.Step`), and the use rows it keeps.

    * `put/2` reads the live version of each named skill of the step's site
      (`MishkaAutomation.Skills.live/3`, one query) and adds them to the call's stable prefix
      (`MishkaAutomation.AI.Prompt.with_skills/2`): each `SKILL.md`'s name, description and
      instructions, sorted by name, so two runs of the step send the same bytes and the
      provider's prompt cache reads them. A skill whose `SKILL.md` names one of its other files
      also gives the call the tool `read_skill_file`. A step that names no skill sends what it
      sent before; one that names a skill its site does not have fails at once, with no retry.
    * `ask/2` makes the call. When the model asks for a file with `read_skill_file`, the file is
      sent, fenced (`MishkaAutomation.Skills.fenced/1`), as one more turn of the same call. One
      call sends at most `most_reads/0` files in all, however many it asks for in one turn or
      across turns, and each file once: a read past the limit, or of a file already sent, is
      answered with a sentence that says so. Once the limit is reached, or after `most_reads/0`
      turns, the next turn has no tool, so the model answers. Only a file the skill's `SKILL.md`
      names is read, never `SKILL.md` itself again, and nothing is run. Each turn keeps its own
      usage row (turn `t`, `t + 1`…, where `t` is the request's turn); the answer handed back is
      the last one, with the tokens and cost of every turn added up.
    * `ask/3` is the same call for a step that keeps what a slow-down stops (`ai.compare`, #277;
      the one-call steps through `MishkaAutomation.AI.Step.ask/4`, #283):
      a provider that asks to slow down after some files were read answers `{:snooze, seconds,
      so_far}`, the finished reads as plain data for the step to keep, and `ask/3` with that
      `so_far` goes on from the turn that was slowed down, its turns counted from there.
    * `read/5` and `record/3` are for a step that runs a conversation of its own (`ai.agent`,
      #275): it offers `tools/1`, reads each file with the same rules and the same fence, and
      keeps the uses itself.
    * Once the call answered (refused or not), each skill keeps one `MishkaAutomation.SkillUse`
      row for the step's visit (`loaded`, the files read, the tokens it added), written again by
      the same key when the step asks once more.

  ## Telemetry

    * `[:mishka_cms, :automation_skill, :loaded]` for each skill a call sent, with the
      measurement `:tokens` and the metadata `:site_id`, `:run_id`, `:step_id`, `:skill` (its
      name), `:version` and `:files_read` (how many);
    * `[:mishka_cms, :automation_skill, :read]` for each file the model read, with the metadata
      `:site_id`, `:run_id`, `:step_id`, `:skill` and `:path`.

  Never a skill's text.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Logger

  alias MishkaAutomation.AI.Call.Answer
  alias MishkaAutomation.AI.Prompt
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.{Skills, SkillUse}

  @tool "read_skill_file"
  @most_reads 3
  @engine %{private: %{ash_oban?: true}}
  @loaded [:mishka_cms, :automation_skill, :loaded]
  @read [:mishka_cms, :automation_skill, :read]
  @summed [:tokens_in, :tokens_out, :cache_read, :cache_write, :reasoning]

  @typedoc "A file a step read: the skill's name and the file's path."
  @type sent :: %{skill: String.t(), path: String.t()}

  @typedoc """
  What asking for a file answers: `:sent` with its text, `:again` when the step has it already,
  `:limit` past `most_reads/0` files, `:missing` when no `SKILL.md` of the step names it.
  """
  @type read :: %{
          required(:state) => :sent | :again | :limit | :missing,
          required(:skill) => String.t(),
          required(:path) => String.t(),
          optional(:text) => String.t()
        }

  @typedoc """
  The finished reads of an ask a slow-down stopped, as plain data with string keys: the
  `messages` they added, the `reads` (each `skill` and `path`) and the `usages` of their turns.
  """
  @type so_far :: %{String.t() => [map()]}

  @doc """
  How many turns one ask of `request` may take: 1, or 1 and `most_reads/0` when its skills have
  files the model may read. A step's next ask starts that many turns later, so no two calls of
  the step share a usage row's key.

      iex> MishkaAutomation.AI.Skills.turns(%{tools: []})
      1
  """
  @spec turns(map()) :: pos_integer()
  def turns(request) do
    case Enum.any?(Map.get(request, :tools) || [], &(&1.name == @tool)) do
      true -> 1 + @most_reads
      false -> 1
    end
  end

  @doc """
  `request` without its skills: no skill use is kept for it and the model is offered no file to
  read (a judge that grades the answers of the steps' candidates).
  """
  @spec drop(map()) :: map()
  def drop(request) do
    request
    |> Map.delete(:skills)
    |> Map.update(:tools, [], &Enum.reject(&1, fn tool -> tool.name == @tool end))
  end

  @doc "The most files one call may read, in all its turns: a step's next turn starts after them."
  @spec most_reads() :: pos_integer()
  def most_reads, do: @most_reads

  @doc "The telemetry event of a skill a call sent."
  @spec loaded_event() :: [atom()]
  def loaded_event, do: @loaded

  @doc "The telemetry event of a skill's file the model read."
  @spec read_event() :: [atom()]
  def read_event, do: @read

  @doc "The name of the tool a call that may read a skill's file has."
  @spec tool_name() :: String.t()
  def tool_name, do: @tool

  @doc """
  The `request` of a step with the skills `slugs`, as `ask/2` sends it: its system prompt ends
  with the skills, it holds the read tool when a skill names another file, and `:skills` holds
  them (or `{:error, sentence}` when one is missing). With no skill, the request as it was.

  Each is the version that was live when the request's run started
  (`MishkaAutomation.Skills.live/3`). A skill that is turned off stays in `:skills` for its use row
  and is left out of the prompt, so the step goes on without its rules.

  A trial of an eval suite may name a skill at one version, `"blog-post@3"`
  (`MishkaAutomation.Skills.tried/3`); in any other run that is no skill of the site.

  Skills given as `t:MishkaAutomation.Skills.live/0` in place of names are sent as they are, with
  no query: a test of a draft (`MishkaAutomation.AI.Ask`'s `skills`).
  """
  @spec put(map(), [String.t()] | [Skills.live()]) :: map()
  def put(request, []), do: request
  def put(request, [%{slug: _slug} | _more] = given), do: sent_with(request, given)

  def put(request, slugs) do
    read = if(request[:trial?], do: &Skills.tried/3, else: &Skills.live/3)

    case read.(request.site_id, slugs, Skills.started_at(request[:run_id])) do
      {:ok, skills} -> sent_with(request, skills)
      {:error, sentence} -> Map.put(request, :skills, {:error, sentence})
    end
  end

  defp sent_with(request, skills) do
    on = Enum.reject(skills, & &1.off?)

    request
    |> Map.put(:system, Prompt.with_skills(Map.get(request, :system, ""), on))
    |> Map.update(:tools, tools(skills), &(&1 ++ tools(skills)))
    |> Map.put(:skills, skills)
  end

  @doc """
  The tools a call with `skills` has: `read_skill_file` when a `SKILL.md` names another file of
  its skill, else none.
  """
  @spec tools([Skills.live()]) :: [ReqLLM.Tool.t()]
  def tools(skills) do
    case Enum.any?(skills, &(named(&1) != [])) do
      true -> [tool()]
      false -> []
    end
  end

  defp tool,
    do:
      ReqLLM.Tool.new!(
        name: @tool,
        description:
          "Reads one file of a skill whose instructions point to it, by the skill's name and the file's path.",
        parameter_schema: [
          skill: [type: :string, required: true, doc: "The skill's name."],
          path: [type: :string, required: true, doc: "The file's path, as the skill names it."]
        ],
        callback: {__MODULE__, :not_run}
      )

  @doc false
  @spec not_run(map()) :: {:error, String.t()}
  def not_run(_arguments), do: {:error, "A skill's file is read by the step, not by its tool."}

  @doc "The other files of a skill its `SKILL.md` names: the only ones the model may read."
  @spec named(Skills.live()) :: [map()]
  def named(skill), do: Enum.filter(skill.files, &Skills.named?(skill.instructions, &1.path))

  @doc """
  Makes the call `call` (`MishkaAutomation.AI.Call.text/2` or `object/2`) of a `request` from
  `put/2`, reading the skills' files the model asks for and keeping each skill's use; see the
  moduledoc. A request with no skills is sent as it is.
  """
  @spec ask(map(), (map() -> term())) :: term()
  def ask(request, call) do
    case ask(request, call, nil) do
      {stopped, why, _so_far} when stopped in [:snooze, :held] -> {stopped, why}
      other -> other
    end
  end

  @doc """
  `ask/2` for a step that keeps the finished reads of a slowed-down call: it goes on from
  `so_far` (nil for a first ask), and answers `{:snooze, seconds, so_far}` when the provider asks
  to slow down after at least one read. A slow-down before any read is `{:snooze, seconds}`. A call a
  budget holds answers the same way, `{:held, hold, so_far}` or `{:held, hold}`.
  """
  @spec ask(map(), (map() -> term()), so_far() | nil) :: term()
  def ask(%{skills: {:error, sentence}}, _call, _so_far),
    do: {:error, %{message: sentence, retryable: false}}

  def ask(%{skills: skills} = request, call, so_far) when is_list(skills) do
    {result, done} =
      request
      |> Map.delete(:skills)
      |> asked(call, skills, begun(so_far))

    kept(result, request, skills, done)
  end

  def ask(request, call, _so_far), do: call.(request)

  defp begun(nil), do: %{messages: [], reads: [], usages: []}

  defp begun(%{"messages" => messages, "reads" => reads, "usages" => usages}),
    do: %{
      messages: Enum.map(messages, &%{role: &1["role"], content: &1["content"]}),
      reads: Enum.map(reads, &%{skill: &1["skill"], path: &1["path"]}),
      usages: Enum.map(usages, &Map.new([:cost | @summed], fn key -> {key, &1["#{key}"]} end))
    }

  defp plain(done),
    do: %{
      "messages" => Enum.map(done.messages, &%{"role" => &1.role, "content" => &1.content}),
      "reads" => Enum.map(done.reads, &%{"skill" => &1.skill, "path" => &1.path}),
      "usages" =>
        Enum.map(done.usages, &Map.new([:cost | @summed], fn key -> {"#{key}", &1[key]} end))
    }

  # `done` is what the finished turns left: the messages they added, the files sent, their usages.
  defp asked(request, call, skills, done) do
    open? = length(done.usages) < @most_reads and length(done.reads) < @most_reads

    case {call.(sent(request, done, open?)), open?} do
      {{:ok, %Answer{tool_calls: [_ | _] = calls} = answer}, true} ->
        case read_all(calls, skills, request, done.reads) do
          {[], _reads} -> {{:ok, summed(answer, done.usages)}, done}
          {files, reads} -> asked(request, call, skills, read_on(done, answer, files, reads))
        end

      {{:ok, answer}, _open?} ->
        read = Enum.map(done.reads, &"#{&1.skill}/#{&1.path}")
        {{:ok, summed(%{answer | files_read: read}, done.usages)}, done}

      {other, _open?} ->
        {other, done}
    end
  end

  defp sent(request, done, open?) do
    request
    |> Map.update(:turn, length(done.usages), &(&1 + length(done.usages)))
    |> Map.update!(:messages, &(&1 ++ done.messages))
    |> offered(open?)
  end

  defp offered(request, true), do: request

  defp offered(request, false),
    do: Map.update(request, :tools, [], &Enum.reject(&1, fn tool -> tool.name == @tool end))

  defp read_all(calls, skills, request, reads) do
    calls
    |> Enum.filter(&match?(%{name: @tool}, &1))
    |> Enum.map_reduce(reads, fn call, sent ->
      read =
        read(
          skills,
          argument(call, "skill", :skill),
          argument(call, "path", :path),
          sent,
          request
        )

      {read, if(read.state == :sent, do: sent ++ [read], else: sent)}
    end)
  end

  defp argument(%{arguments: arguments}, key, atom) when is_map(arguments),
    do: to_string(Map.get(arguments, key) || Map.get(arguments, atom) || "")

  defp argument(_call, _key, _atom), do: ""

  @doc """
  Reads the file `path` of the skill named `skill` for a step whose `skills` are live
  (`MishkaAutomation.Skills.live/3`), after the files it was `sent`: only a file the skill's
  `SKILL.md` names (`named/1`), each once, at most `most_reads/0` in all. `about` holds the
  `:site_id`, `:run_id` and `:step_id` the telemetry of a file sent names. `told/1` says it to the
  model.
  """
  @spec read([Skills.live()], String.t(), String.t(), [sent()], map()) :: read()
  def read(skills, skill, path, sent, about) do
    case {file(skills, skill, path), again?(sent, skill, path), length(sent) >= @most_reads} do
      {nil, _again?, _full?} -> %{state: :missing, skill: skill, path: path}
      {_file, true, _full?} -> %{state: :again, skill: skill, path: path}
      {_file, false, true} -> %{state: :limit, skill: skill, path: path}
      {file, false, false} -> sent_now(file, skill, path, about)
    end
  end

  defp file(skills, name, path) do
    with %{} = skill <- Enum.find(skills, &(&1.slug == name)),
         do: skill |> named() |> Enum.find(&(&1.path == path))
  end

  defp again?(sent, skill, path), do: Enum.any?(sent, &(&1.skill == skill and &1.path == path))

  defp sent_now(file, skill, path, about) do
    :telemetry.execute(@read, %{}, %{
      site_id: about.site_id,
      run_id: about[:run_id],
      step_id: about[:step_id],
      skill: skill,
      path: path
    })

    %{state: :sent, skill: skill, path: path, text: file.text}
  end

  defp read_on(done, answer, files, reads) do
    asked =
      case String.trim(answer.text || "") do
        "" -> "I read the skill's files I asked for."
        text -> text
      end

    told = Enum.map_join(files, "\n\n", &told/1)

    %{
      messages:
        done.messages ++ [%{role: "assistant", content: asked}, %{role: "user", content: told}],
      reads: reads,
      usages: done.usages ++ [answer.usage]
    }
  end

  @doc """
  What the model is told for a `read` (`read/5`): the file, fenced
  (`MishkaAutomation.Skills.fenced/1`), or why it is not sent.
  """
  @spec told(read()) :: String.t()
  def told(%{state: :sent} = file),
    do: "The file #{file.path} of the skill #{file.skill}:\n\n#{Skills.fenced(file.text)}"

  def told(%{state: :again} = file),
    do: "The file #{file.path} of the skill #{file.skill} was sent above: it is not sent again."

  def told(%{state: :limit} = file),
    do:
      "The limit of #{@most_reads} skill files for this answer is reached: the file #{file.path} of the skill #{file.skill} is not sent. Go on with what you have."

  def told(file),
    do:
      "The skill #{file.skill} has no file #{file.path} that its instructions name: it cannot be read."

  defp summed(answer, []), do: answer

  defp summed(%Answer{usage: usage} = answer, before) do
    all = [usage | before]

    total =
      Enum.reduce(@summed, usage, fn key, sum ->
        Map.put(sum, key, Enum.sum_by(all, &(Map.get(&1, key) || 0)))
      end)

    %{answer | usage: Map.merge(total, %{cost: cost(all), cost_from: cost_from(all, usage)})}
  end

  # One call with no full price leaves the sum of them all without one.
  defp cost_from(usages, usage) do
    case Enum.any?(usages, &(&1[:cost_from] in [:none, :partial])) do
      true -> :partial
      false -> usage[:cost_from]
    end
  end

  defp cost(usages) do
    case Enum.reject(usages, &is_nil(Map.get(&1, :cost))) do
      [] -> nil
      priced -> Enum.sum_by(priced, & &1.cost)
    end
  end

  defp kept({stopped, why}, _request, _skills, %{usages: [_one | _more]} = done)
       when stopped in [:snooze, :held],
       do: {stopped, why, plain(done)}

  defp kept({status, _answer} = result, request, skills, done) when status in [:ok, :refused] do
    record(skills, request, done.reads)
    result
  end

  defp kept(result, _request, _skills, _done), do: result

  @doc """
  Keeps the use of each of `skills` by the step's visit `request` names (its `:site_id`,
  `:run_id`, `:step_id`, `:visit`, `:step_run_id` and `:workflow_id`), with the files it was sent
  (`reads`): one `MishkaAutomation.SkillUse` row a skill, written again by the same key when the
  step read more, and `:off` for one that was turned off. Nothing is kept for a call outside a run.
  """
  @spec record([Skills.live()], map(), [sent()]) :: :ok
  def record(skills, %{run_id: run_id} = request, reads) when is_binary(run_id),
    do:
      Enum.each(
        skills,
        &use!(&1, request, for(read <- reads, read.skill == &1.slug, do: read.path))
      )

  def record(_skills, _request, _reads), do: :ok

  defp use!(skill, request, reads) do
    paths = Enum.uniq(reads)

    tokens =
      skill.files
      |> Enum.filter(&(&1.path in ["SKILL.md" | paths]))
      |> Enum.sum_by(&(&1.tokens || 0))

    SkillUse
    |> Ash.Changeset.for_create(
      :record,
      %{
        skill_id: skill.skill_id,
        skill_slug: skill.slug,
        version: skill.version,
        run_id: request.run_id,
        step_id: request.step_id,
        step_run_id: request[:step_run_id],
        visit: request[:visit] || 1,
        workflow_id: request[:workflow_id],
        step_key: Enum.join([request[:workflow_id], request.step_id], ":"),
        state: if(skill.off?, do: :off, else: :loaded),
        files_read: paths,
        tokens: tokens
      },
      tenant: request.site_id,
      context: @engine
    )
    |> Ash.create(return_skipped_upsert?: true)
    |> case do
      {:ok, %{state: :off}} ->
        :ok

      {:ok, _use} ->
        :telemetry.execute(@loaded, %{tokens: tokens}, %{
          site_id: request.site_id,
          run_id: request.run_id,
          step_id: request.step_id,
          skill: skill.slug,
          version: skill.version,
          files_read: length(paths)
        })

      {:error, error} ->
        Logger.warning(
          "A skill's use was not kept: site #{request.site_id}, run #{request.run_id}, skill #{skill.slug}: #{Raised.kinds(error)}"
        )
    end
  end
end
