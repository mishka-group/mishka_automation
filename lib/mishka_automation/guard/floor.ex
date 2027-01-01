# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Guard.Floor do
  @moduledoc """
  What a run may still do by itself once a step read words from outside (#390, ADR 0100): the marks of
  `MishkaAutomation.Guard.Words` take rights away, whatever the words say, and only a person gives them back.

  | What read them | What holds |
  |---|---|
  | a model step with no tools | it runs |
  | an agent step with tools | it runs, and reads what whoever asked may read (`MishkaAutomation.Guard.Visitor`); each tool that changes something or reaches outside the site asks a person, at every level |
  | a step that only reads | its level decides, unless those words choose the address it opens, or it hands them to a tool of an outside server: then it asks a person, at every level |
  | a step that changes the site and can be taken back | its level decides |
  | a step that writes only to the site's own people, whom it names itself | its level decides, unless the site always asks; only staff get it, and it says which words came from outside |
  | a step that reaches outside the site, cannot be taken back or has a risk class | it asks a person, at every level |
  | a step that reads typed answers alone | its level decides: they have no mark |
  | a step that reads words through a source the site trusts alone | its level decides, unless it cannot be taken back or has a risk class: then it asks a person, at every level |

  Where the words go is what counts, not where they came from. An address is the choice of the site's people
  when they gave its host, there or in another step of the workflow (`hosts/3`), or when it is the site's own: words in its path or its query then go to that
  host and no further, since such a request follows no redirect to another one (`MishkaAutomation.StepType.Net`).

  It is asked by the engine before a step (`way/3`), by an agent step before each call of a tool, and by the
  MCP hub's door for every call a run makes (`rules/1`, the source `:outside` of `MishkaAutomation.Hub.Rules`). It is
  only ever stricter: a tool a rule lets run alone asks, and one that is Never stays so.

  ## What lifts it

    * **An approval on the way that showed the very values** the step takes from outside (`shown?/3`), or
      whose card listed the write itself (`MishkaAutomation.Engine.CoveredWrites`).
    * **"I read it, go on"** on the card of such a step or tool (`vouched/2`): the person read those words, so the rest
      of this run goes by its level. It holds for the marks the card named, in this run alone; words the step
      that brought them fetches again are new ones. The marks stay, so a run this one starts asks again.

  Nothing here asks a query, and a run without marks is not looked at.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.Hub.{Rule, Servers}
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomation.StepType
  alias MishkaAutomation.StepType.{Helpers, Net}
  alias MishkaAutomation.Trust.Gate

  @doc """
  The marks of `marks` a stranger wrote and nobody vouched for: those of `unvouched/2` that came through no source the
  site trusts (`MishkaAutomation.Guard.Words.strangers/1`).

      iex> MishkaAutomation.Guard.Floor.unread([%{"door" => "webhook", "trusted" => "Shop"}], nil)
      []
  """
  @spec unread([Words.mark()], [Words.mark()] | nil) :: [Words.mark()]
  def unread(marks, vouched),
    do: if(Words.full?(marks), do: marks, else: marks |> unvouched(vouched) |> Words.strangers())

  @doc """
  The marks of `marks` nobody vouched for. So many marks that some may be left out (`MishkaAutomation.Guard.Words.full?/1`)
  are never vouched for.

      iex> MishkaAutomation.Guard.Floor.unvouched([%{"door" => "webhook", "trusted" => "Shop"}], nil)
      [%{"door" => "webhook", "trusted" => "Shop"}]
  """
  @spec unvouched([Words.mark()], [Words.mark()] | nil) :: [Words.mark()]
  def unvouched(marks, vouched),
    do: if(Words.full?(marks), do: marks, else: marks -- (vouched || []))

  @doc "The marks of `of_origin/1` that no source the site trusts sent: a stranger's words, which nobody vouched for."
  @spec strangers(map() | nil) :: [Words.mark()]
  def strangers(origin), do: origin |> of_origin() |> Words.strangers()

  @doc "The marks nobody vouched for of the step a write or a call comes from, by its `origin`."
  @spec of_origin(map() | nil) :: [Words.mark()]
  def of_origin(%{touched: marks} = origin), do: unvouched(marks, origin[:vouched])
  def of_origin(_no_marks), do: []

  @typedoc """
  When a step asks a person because of the words it read: `:never`, `:always` (any word of them), `:permanent` (any
  word of them, also one through a source the site trusts), or only when they choose its address or are among what it
  hands another server (`t:MishkaAutomation.StepType.reaches/0`).
  """
  @type hold :: :never | :always | :permanent | {:address, String.t()} | {:sends, [String.t()]}

  @doc """
  When `step` (as data), of `facts` (`MishkaAutomation.Trust.Gate.of/2`), asks a person because of words from
  outside on the site `site_id`. No query.
  """
  @spec hold(map(), Gate.facts(), String.t() | nil) :: hold()
  def hold(step, facts, site_id) do
    case {kind(facts), StepType.reaches(step)} do
      {"permanent", _whoever} -> :permanent
      {"outside", :own_people} -> of_own_people(site_id)
      {"outside", _anyone} -> :always
      {_stays_here, reaches} -> of_reading(reaches)
    end
  end

  defp of_own_people(site_id),
    do: if(SiteLimits.own_mail_asks?(site_id), do: :always, else: :never)

  defp of_reading({:address, text} = hold) when is_binary(text),
    do: if(Net.host_paths(text) == [], do: :never, else: hold)

  defp of_reading({:sends, [_one | _more]} = hold), do: hold
  defp of_reading(_goes_nowhere), do: :never

  # A risk class weighs as much as what cannot be taken back.
  defp kind(%{risk_class: class}) when is_binary(class), do: "permanent"
  defp kind(facts), do: Gate.kind(facts)

  @doc """
  The marks (`unread/2`, and for `:permanent` `unvouched/2`) that hold a step of `hold`, `[]` when it goes by its level. `at` is what
  it reads (`:given`), the marks it `:read`, those `:vouched` for, the `:steps` of its workflow and its `:site_id`. With
  no value to read yet (`given` of `MishkaAutomation.Guard.Ahead`, `:ahead`), an address may go anywhere.
  """
  @spec held(hold(), %{
          required(:given) => map(),
          required(:read) => [Words.mark()],
          required(:steps) => [map()],
          required(:site_id) => String.t() | nil,
          optional(:vouched) => [Words.mark()],
          optional(:ahead) => boolean()
        }) :: [Words.mark()]
  def held(:never, _at), do: []
  def held(_hold, %{read: []}), do: []
  def held(:permanent, at), do: unvouched(at.read, at[:vouched])
  def held(:always, at), do: unread(at.read, at[:vouched])
  def held({:sends, paths}, at), do: paths |> Words.at_paths(at.given) |> unread(at[:vouched])

  def held({:address, text}, at) do
    case text |> Net.host_paths() |> Words.at_paths(at.given) |> unread(at[:vouched]) do
      [] -> []
      marks -> if(at[:ahead] != true and authors?(text, at), do: [], else: marks)
    end
  end

  # The address those words make is at a host the site's people chose, or the site's own.
  defp authors?(text, %{given: given, steps: steps, site_id: site_id} = at) do
    url = text |> Helpers.written(given) |> String.trim()
    host = Net.host(url)

    is_binary(host) and
      (host in hosts(steps, given, at[:vouched]) or Origin.own_address?(url, site_id))
  end

  @doc """
  The hosts the site's own people chose: those of the addresses `steps` (as data) open that no word of `given` from
  outside chose, but for the marks `vouched` for.
  """
  @spec hosts([map()], map(), [Words.mark()] | nil) :: [String.t()]
  def hosts(steps, given, vouched) do
    for step <- steps,
        {:address, text} when is_binary(text) <- [StepType.reaches(step)],
        text |> Net.host_paths() |> Words.at_paths(given) |> unread(vouched) == [],
        host = text |> Helpers.written(given) |> String.trim() |> Net.host(),
        uniq: true,
        do: host
  end

  @doc """
  Whether a call to `text`, an address as its step wrote it, goes to its host and no further: words from outside nobody
  vouched for are in it, and no person looked at it before the step ran (`:looked` of its `context`).
  """
  @spec stays?(String.t(), map(), map()) :: boolean()
  def stays?(_text, _given, %{looked: true}), do: false

  def stays?(text, given, context) do
    vouched = context[:origin][:vouched]
    text |> Helpers.placeholders() |> Words.at_paths(given) |> unread(vouched) != []
  end

  @doc """
  The marks nobody vouched for of a step that goes only to the site's own people (`reaches`) and ran with no person
  looking at it because of them: only staff may get it then. `[]` for any other. `context` is the step's own.
  """
  @spec to_staff(StepType.reaches(), map()) :: [Words.mark()]
  def to_staff(:own_people, context) do
    if context[:looked], do: [], else: context[:origin] |> of_origin() |> Words.strangers()
  end

  def to_staff(_reaches, _context), do: []

  @doc """
  What the gate does with a step that the marks `held` (`held/2`) hold, where its level alone says `way`: it
  asks unless a person saw the very values (`shown?`, called only then).
  """
  @spec way(way, [Words.mark()], (-> boolean())) :: way | :ask | :covered
        when way: nil | :alone | :covered | :ask
  def way(way, [_one | _more], shown?) when way in [:alone, :covered],
    do: if(shown?.(), do: :covered, else: :ask)

  def way(way, _held, _shown?), do: way

  @doc """
  Whether the card of the approval step `human` showed every one of `paths` (`MishkaAutomation.Guard.Words.marked/2`) as
  it is now: it reads them itself, and none is the answer of a step that runs after the yes (`later`).
  """
  @spec shown?(map(), [String.t()], [String.t()] | :all) :: boolean()
  def shown?(_human, _later, :all), do: false

  def shown?(human, later, paths) do
    shown = Helpers.paths(human["settings"])
    Enum.all?(paths, &(&1 in shown and step_of(&1) not in later))
  end

  defp step_of(path) do
    case String.split(path, ".") do
      ["steps", id | _rest] -> id
      _of_the_run -> nil
    end
  end

  @doc """
  The vouched marks of a run's `data` with those a person just vouched for: `answer` is what the card answered,
  `"vouched"` the marks it named (`MishkaAutomation.Resources.Changes.EmitWaitEnded`).
  """
  @spec vouched(map(), map() | nil) :: map()
  def vouched(data, %{"answer" => "approved", "vouched" => [_one | _more] = marks}),
    do: Map.put(data, "vouched", Words.union(data["vouched"] || [], Words.from(marks)))

  def vouched(data, _no_vouch), do: data

  @doc "`data` once a step brought words anew, of the marks `brought`: they are not the ones a person read."
  @spec brought(map(), [Words.mark()] | nil) :: map()
  def brought(%{"vouched" => vouched} = data, [_one | _more] = brought),
    do: %{data | "vouched" => vouched -- brought}

  def brought(data, _nothing_new), do: data

  @doc """
  The marks vouched for where a cursor with `data` stands: its own, and in a branch those of its run's `data`
  (`runs`) too, but for what a step of the branch brought.
  """
  @spec vouched_at(map(), map() | nil) :: [Words.mark()]
  def vouched_at(data, nil), do: data["vouched"] || []

  def vouched_at(data, runs) do
    of_run = Enum.reject(runs["vouched"] || [], &is_map_key(data["steps"] || %{}, &1["step"]))
    Words.union(data["vouched"] || [], of_run)
  end

  @doc """
  Who started a run, for what its level asks (`MishkaAutomation.Trust.Gate.at/3`): a chat no more once a person vouched
  for what was written there, so that the rest of the run goes by its level.

      iex> MishkaAutomation.Guard.Floor.started_by(:chat, [MishkaAutomation.Guard.Words.mark("chat")])
      nil
      iex> MishkaAutomation.Guard.Floor.started_by(:chat, [])
      :chat
  """
  @spec started_by(atom() | nil, [Words.mark()]) :: atom() | nil
  def started_by(:chat, vouched),
    do: if(Enum.any?(vouched, &(&1["door"] == "chat")), do: nil, else: :chat)

  def started_by(kind, _vouched), do: kind

  @doc "The rules of a call of a run that read words from outside, by its `origin`: see \"What holds\"."
  @spec rules(map() | nil) :: [Rule.t()]
  def rules(origin) do
    marks = of_origin(origin)

    case {marks, Words.strangers(marks)} do
      {[], _none} ->
        []

      {_trusted, []} ->
        [
          %Rule{
            tool: "*",
            cap: :ask,
            risks: [:permanent],
            source: :outside,
            line: gettext_noop("The run read words from outside the site.")
          }
        ]

      _strangers ->
        [
          %Rule{
            tool: "*",
            cap: :ask,
            risks: [:outside, :permanent],
            source: :outside,
            line: gettext_noop("The run read words from outside the site.")
          },
          %Rule{
            tool: Servers.any_tool(),
            cap: :ask,
            risks: [:read],
            source: :outside,
            line: gettext_noop("The run read words from outside the site.")
          }
        ]
    end
  end

  @doc """
  What a card adds when the floor is why it asks: the sentence that says so (`:why`) and that its person may
  say "I read it, go on" (`:may_vouch`). Empty for no marks. `of` is what holds the step (`hold/2`) or `:agent`, whose
  next calls ask.
  """
  @spec card([Words.mark()], hold() | :agent) :: map()
  def card([], _of), do: %{}
  def card(_marks, of), do: %{why: why(of), may_vouch: true}

  defp why(:agent),
    do:
      gettext(
        "The agent read words that came from outside the site. So a person looks at each tool that changes something or reaches outside the site, at every level."
      )

  defp why({:address, _text}),
    do:
      gettext(
        "Words from outside the site decide where this call goes. So a person looks at the address first, at every level."
      )

  defp why({:sends, _paths}),
    do:
      gettext(
        "It hands words that came from outside the site to another server. So a person looks at them first, at every level."
      )

  defp why(_any_word),
    do:
      gettext(
        "It uses words that came from outside the site, and it reaches outside the site or cannot be taken back. So a person looks at it first, at every level."
      )

  @doc "Why a run in memory ends at `step`: nobody can be asked there."
  @spec refused(String.t()) :: String.t()
  def refused(step) do
    plain(
      "default",
      gettext_noop(
        "\"{$step}\" would send on words that came from outside the site. A person looks at that first, and a memory run cannot wait for one. Make this workflow durable."
      ),
      step: step
    )
  end
end
