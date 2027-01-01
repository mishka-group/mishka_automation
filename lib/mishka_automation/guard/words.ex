# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Guard.Words do
  @moduledoc """
  The marks of words from outside (#389, ADR 0100): which values of a run hold what somebody outside the
  site wrote, through which door and by whom. The engine keeps them; a step's author and a plugin do
  nothing for it and cannot take one away.

  A mark is data, `%{"door" => "webhook", "writer" => nil, "step" => nil}`: the type of the start or the
  step the words came through, who wrote them when the door knows, and the id of the step that brought
  them (nil for a start).

  ## Where a mark begins

  A start type and a step type say where their words come from (`words`), or answer it for each run
  (`words_of/2`): `:ours`, `:outside`, `{:outside, writer}` or `:passes`. A start type that says nothing and
  whose runs are started by a webhook, a chat or a source of its own is a door.

  ## Where it goes

    * **A step** hands on the marks of every value it read: the paths of its settings' `{{…}}` texts and
      those its type names (`c:MishkaAutomation.StepType.reads/1`). A type that names none may have read
      anything the run holds, so it hands on every mark of it. A step that asks a model or an agent and
      that a loop or a person sent back read its own last answer and what sent it back too.
    * **The run's input, an item of a for-each and each step's answer** keep their marks beside them, in
      the run's data (`touched`), so they are stored, tried again, run again and resumed with it.
    * **Another run**: `MishkaAutomation.Engine.Origin` carries the marks of the step that writes, so a CMS
      event it causes, a call to the site's own address and a start through the hub have them; a signal and
      "Run another workflow" hand them on themselves, and a workflow that was run hands its own back.

  ## Where it ends

  At a typed answer alone (`MishkaAutomation.Guard.Typed`): a field of a step's output that its type names
  (`c:MishkaAutomation.StepType.typed/1`) and whose value the engine checked. The step's answer keeps its marks
  and the names of such fields (`typed`); a step that reads one of them by its name reads no mark. What a
  person answered on a step's own card is that person's, so those fields are typed too.

  ## A source the site trusts

  A person may trust a connection or a signed webhook of their site (`MishkaAutomation.Connection`,
  `MishkaAutomation.Trigger`, `:trust`). Words through it keep their mark, which then holds the source's name
  (`trusted`), and count as the site's own wherever something can be taken back (`strangers/1`).

  A run that holds no mark keeps none of this, and nothing here asks a query. What the marks take away is
  `MishkaAutomation.Guard.Floor`.
  """

  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Guard.Typed
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.StepType.Helpers

  @most 12
  @longest 80
  @doors [:webhook, :chat, :source]
  @ours ~w(trigger run round index)

  @typedoc "One mark: its door, its writer, the step that brought the words and the trusted source they came through."
  @type mark :: %{String.t() => String.t() | nil}

  @typedoc "What a step's answer holds of marks (`of_answer/4`)."
  @type words :: %{touched: [mark()], typed: [String.t()], brought: [mark()]}

  @typedoc "Where words come from, as a type says it."
  @type from :: :ours | :outside | :passes | {:outside, String.t() | nil}

  @doc """
  A mark of the door `door`, its `writer` and the `step` that brought it, each cut to #{@longest} letters; `trusted`
  is the name of the source a person of the site trusts, when it came through one.

      iex> MishkaAutomation.Guard.Words.mark("webhook")
      %{"door" => "webhook", "step" => nil, "writer" => nil}
  """
  @spec mark(String.t(), term(), String.t() | nil, String.t() | nil) :: mark()
  def mark(door, writer \\ nil, step \\ nil, trusted \\ nil) do
    mark = %{"door" => cut(door), "writer" => cut(writer), "step" => cut(step)}

    case cut(trusted) do
      nil -> mark
      source -> Map.put(mark, "trusted", source)
    end
  end

  @doc """
  The marks of `marks` that came through no source the site trusts. So many marks that some may be left out
  (`full?/1`) are all a stranger's.

      iex> MishkaAutomation.Guard.Words.strangers([%{"door" => "webhook", "trusted" => "Shop"}, %{"door" => "http"}])
      [%{"door" => "http"}]
  """
  @spec strangers([mark()]) :: [mark()]
  def strangers(marks),
    do: if(full?(marks), do: marks, else: Enum.reject(marks, &is_map_key(&1, "trusted")))

  defp cut(text) when is_binary(text) and text != "", do: String.slice(text, 0, @longest)
  defp cut(_none), do: nil

  @doc """
  The marks of `marks` and `more`, each once and #{@most} at most: a run that read more doors than that is
  as marked as one that read #{@most}.
  """
  @spec union([mark()], [mark()]) :: [mark()]
  def union(marks, []), do: marks
  def union(marks, more), do: (marks ++ more) |> Enum.uniq() |> Enum.take(@most)

  @doc """
  `marks` as `door` hands them to another run: with no writer and no step of the run they come from. A mark of a
  trusted source stays one.

      iex> MishkaAutomation.Guard.Words.through([MishkaAutomation.Guard.Words.mark("http", "mona", "read")], "signal")
      [%{"door" => "signal", "step" => nil, "writer" => nil}]
  """
  @spec through([mark()], String.t()) :: [mark()]
  def through(marks, door) do
    handed = marks |> Enum.map(&mark(door, nil, nil, &1["trusted"])) |> Enum.uniq()
    if full?(marks), do: union([mark(door)], handed), else: handed
  end

  @doc "Whether `marks` are as many as are kept, so that one more may have been left out."
  @spec full?([mark()]) :: boolean()
  def full?(marks), do: length(marks) >= @most

  @doc "Reads marks back out of a job's arguments, a header or a context, which hold them as data: what is none is left out."
  @spec from(term()) :: [mark()]
  def from(marks) when is_list(marks) do
    for(
      %{} = mark <- marks,
      door = cut(mark["door"]),
      do: mark(door, mark["writer"], mark["step"], mark["trusted"])
    )
    |> Enum.uniq()
    |> Enum.take(@most)
  end

  def from(_none), do: []

  @doc """
  The marks of the input of a run a start of `type` begins, from its `settings` and what it was handed
  (`payload`), with the marks that came with it (`carried`). `trusted` is the start's name when a person of the site
  trusts it.
  """
  @spec of_start(module() | nil, String.t(), map() | nil, term(), [mark()], String.t() | nil) ::
          [mark()]
  def of_start(module, type, settings, payload, carried, trusted \\ nil) do
    module |> start_words(settings || %{}, payload) |> with_own(type, nil, carried, trusted)
  end

  @doc "The marks that came with a start: those `given` hands over and those of the run that caused it."
  @spec carried(map()) :: [mark()]
  def carried(given) do
    given[:touched]
    |> from()
    |> union(given[:origin] |> Origin.from() |> Origin.touched())
  end

  @doc "The marks of words an extension hands over itself through `door`, as it says whose they are."
  @spec handed(from() | nil, String.t()) :: [mark()]
  def handed(nil, _door), do: []
  def handed(from, door), do: with_own(from, door, nil, [])

  defp start_words(nil, _settings, _payload), do: :outside

  defp start_words(module, settings, payload) do
    case said(module, settings, payload) do
      :passes -> if Plugins.values(module).started_by in @doors, do: :outside, else: :passes
      said -> said
    end
  end

  @doc "`data`, a new run's, with the marks of its input; `data` itself when there is none."
  @spec begun(map() | nil, [mark()]) :: map()
  def begun(data, []), do: data || %{}
  def begun(data, marks), do: Map.put(data || %{}, "touched", %{"input" => marks})

  @doc """
  What a step reads (`given`) with the marks of the run's input (from its `data`) and of the `item` of a
  for-each it stands in.
  """
  @spec given(map(), map() | nil, map() | nil) :: map()
  def given(given, data, item \\ nil) do
    case Map.merge((data || %{})["touched"] || %{}, of_item(item)) do
      none when none == %{} -> given
      touched -> Map.put(given, "touched", touched)
    end
  end

  defp of_item(%{"touched" => [_one | _more] = marks}), do: %{"item" => marks}
  defp of_item(_none), do: %{}

  @doc "`kept` (an item of a for-each, an answer a run hands back) with its marks beside it, when it has any."
  @spec beside(map(), [mark()]) :: map()
  def beside(kept, []), do: kept
  def beside(kept, marks), do: Map.put(kept, "touched", marks)

  @doc """
  The marks of what `step` (as data) reads of `given`, see "Where it goes". `[]` at once for a run that
  holds none.
  """
  @spec read_by(map(), map()) :: [mark()]
  def read_by(step, given) do
    case everything(given) do
      [] -> []
      all -> step |> paths(given) |> read(given, all)
    end
  end

  @doc """
  The paths of what `step` reads of `given` that hold a mark, or `:all` when its type does not say what it reads;
  `[]` when it read none.
  """
  @spec marked(map(), map()) :: [String.t()] | :all
  def marked(step, given) do
    with [_one | _more] = all <- everything(given),
         [_path | _rest] = paths <- paths(step, given) do
      paths |> Enum.uniq() |> Enum.filter(&(read([&1], given, all) != []))
    end
  end

  @doc "The marks of the values of `given` at `paths`."
  @spec at_paths([String.t()], map()) :: [mark()]
  def at_paths([], _given), do: []

  def at_paths(paths, given) do
    case everything(given) do
      [] -> []
      all -> read(paths, given, all)
    end
  end

  defp read(:all, _given, all), do: all

  defp read(paths, given, all) do
    Enum.reduce(paths, [], fn path, marks ->
      path |> String.split(".") |> at(given, all) |> then(&union(marks, &1))
    end)
  end

  @doc "Every mark `given` holds: its input's, its item's and its steps'."
  @spec everything(map()) :: [mark()]
  def everything(given) do
    own = for {_name, marks} <- given["touched"] || %{}, mark <- marks, do: mark
    steps = for {_id, %{"touched" => marks}} <- given["steps"] || %{}, mark <- marks, do: mark
    union([], Enum.uniq(own ++ steps))
  end

  defp at([name | _rest], _given, _all) when name in @ours, do: []
  defp at([name | _rest], given, _all) when name in ["input", "item"], do: kept(given, name)

  defp at(["steps", id, "output", field | _rest], given, _all) do
    case given["steps"][id] do
      %{"typed" => typed, "touched" => marks} -> if field in typed, do: [], else: marks
      %{"touched" => marks} -> marks
      _none -> []
    end
  end

  defp at(["steps", id | _rest], given, _all), do: get_in(given, ["steps", id, "touched"]) || []
  defp at(_any_other, _given, all), do: all

  defp kept(given, name), do: get_in(given, ["touched", name]) || []

  defp paths(%{"type" => type} = step, given) do
    with {:ok, module} <- Plugins.fetch(:step_types, type),
         true <- function_exported?(module, :reads, 1) do
      settings = step["settings"] || %{}

      Helpers.paths(settings) ++
        module.reads(settings) ++ sent_back(Plugins.values(module).kind, step, given)
    else
      _may_read_anything -> :all
    end
  end

  # What sent the step back, which a model and an agent are told: the step that did, or what its own checks found
  # in its last answer.
  defp sent_back(kind, %{"id" => id} = step, given) when kind in [:ai, :agent] do
    case given["back"] do
      %{^id => %{"from" => from}} -> ["steps.#{id}", "steps.#{from}"]
      %{^id => _found} -> ["steps.#{id}" | Helpers.paths(step["checks"])]
      _not_back -> []
    end
  end

  defp sent_back(_asks_nobody, _step, _given), do: []

  @typedoc "What a step says of its answer: the trusted connection it came `through`, and that words from outside are in it."
  @type told :: %{optional(:through) => String.t() | nil, optional(:from_outside) => boolean()}

  @doc "What a step's `run/2` put beside its `outcome` and `output` about whose words they are (`t:told/0`)."
  @spec told(map()) :: told()
  def told(done), do: Map.take(done, [:through, :from_outside])

  @doc """
  What the answer of `step` holds of marks: those it `read`, its own when it is a door, and the names of
  its `output`'s typed answers (see "Where it ends"). `answer` is what a person's answer woke it with.
  `brought` are the ones it did not read: its own, and those of the run it waited for. `told` is what the step said of
  its answer (`told/1`). `nil` when it holds none.
  """
  @spec of_answer(map(), [mark()], term(), map() | nil, told() | nil) :: words() | nil
  def of_answer(%{"type" => type} = step, read, output, answer \\ nil, told \\ nil) do
    settings = step["settings"] || %{}
    module = module(type)
    handed = from(answer["touched"])

    own =
      case told do
        %{from_outside: true} -> :outside
        _as_its_type_says -> step_words(module, settings, output)
      end
      |> with_own(type, step["id"], [], told[:through])

    case own |> union(read) |> union(handed) do
      [] ->
        nil

      marks ->
        %{
          touched: marks,
          typed: typed(module, settings, output, answer),
          brought: union(own, handed -- read)
        }
    end
  end

  @doc """
  Whether an answer of Knowledge, a tool or a script says that words from outside are in it: `from_outside: true` in
  it or in an entry of its lists.

      iex> MishkaAutomation.Guard.Words.from_outside?(%{"hits" => [%{"from_outside" => true}]})
      true
      iex> MishkaAutomation.Guard.Words.from_outside?(%{hits: [%{from_outside: false}], said: nil})
      false
  """
  @spec from_outside?(term()) :: boolean()
  def from_outside?(%_struct{}), do: false
  def from_outside?(%{from_outside: true}), do: true
  def from_outside?(%{"from_outside" => true}), do: true

  def from_outside?(%{} = answer),
    do: Enum.any?(answer, fn {_name, value} -> from_outside?(value) end)

  def from_outside?(answers) when is_list(answers), do: Enum.any?(answers, &from_outside?/1)
  def from_outside?(_value), do: false

  @doc "Whether `step` brings words from outside itself, or may: its type is asked before any run, with no answer."
  @spec door?(map()) :: boolean()
  def door?(%{"type" => type} = step) do
    case type |> module() |> step_words(step["settings"] || %{}, nil) do
      {:outside, _writer} -> true
      said -> said == :outside
    end
  end

  defp module(type) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> module
      :error -> nil
    end
  end

  defp step_words(nil, _settings, _output), do: :passes
  defp step_words(_module, _settings, none) when none == %{}, do: :passes
  defp step_words(module, settings, output), do: said(module, settings, output)

  defp said(module, settings, given) do
    case function_exported?(module, :words_of, 2) do
      true -> module.words_of(settings, given)
      false -> Plugins.values(module).words
    end
  end

  defp with_own(from, door, step, carried, trusted \\ nil)

  defp with_own(:outside, door, step, carried, trusted),
    do: union([mark(door, nil, step, trusted)], carried)

  defp with_own({:outside, writer}, door, step, carried, trusted),
    do: union([mark(door, writer, step, trusted)], carried)

  defp with_own(_ours_or_passes, _door, _step, carried, _trusted), do: carried

  defp typed(nil, _settings, _output, _answer), do: []

  defp typed(module, settings, output, answer) do
    by_type =
      if function_exported?(module, :typed, 1),
        do: Typed.fields(output, module.typed(settings)),
        else: []

    case Plugins.values(module).kind do
      :human -> Enum.uniq(by_type ++ persons(output, answer))
      _no_person -> by_type
    end
  end

  # What a person answered, field by field: only a value that is the answer's own.
  defp persons(output, %{} = answer) when is_map(output) do
    given = Map.merge(answer, if(is_map(answer["answer"]), do: answer["answer"], else: %{}))
    for {name, value} <- output, is_map_key(given, name), given[name] == value, do: name
  end

  defp persons(_output, _nobody), do: []

  @doc "`entry`, a step's answer in the run's data, with its marks (`of_answer/4`)."
  @spec kept_on(map(), words() | nil) :: map()
  def kept_on(entry, nil), do: entry

  def kept_on(entry, %{touched: marks, typed: []}), do: beside(entry, marks)

  def kept_on(entry, %{touched: marks, typed: typed}),
    do: Map.merge(entry, %{"touched" => marks, "typed" => typed})

  @doc "The marks of `of_answer/4`'s answer, `[]` for none."
  @spec of(words() | nil) :: [mark()]
  def of(%{touched: marks}), do: marks
  def of(nil), do: []

  @doc """
  The last answer of a step whose rounds are kept, with the marks of the rounds before it too: a step
  that reads its `rounds` reads them all.
  """
  @spec of_rounds(map(), [map()]) :: map()
  def of_rounds(entry, before) do
    before
    |> Enum.reduce(entry["touched"] || [], &union(&2, &1["touched"] || []))
    |> then(&beside(entry, &1))
  end

  @doc "The marks of every step of `steps` (the run's data, by id): what a branch of a group hands on."
  @spec of_steps(map() | nil) :: [mark()]
  def of_steps(steps), do: everything(%{"steps" => steps || %{}})

  @doc "A branch's `data` with the marks its group's join reads (`of_branches/1`)."
  @spec of_branch(map(), [mark()]) :: map()
  def of_branch(data, []), do: data
  def of_branch(data, marks), do: Map.put(data, "branch_touched", %{"marks" => marks})

  @doc "What the answer of a group holds of marks, from what each of its branches kept (`of_branch/2`)."
  @spec of_branches([map()]) :: words() | nil
  def of_branches(branches) do
    case Enum.reduce(branches, [], &union(&2, &1["marks"])) do
      [] -> nil
      marks -> %{touched: marks, typed: [], brought: Enum.filter(marks, & &1["step"])}
    end
  end
end
