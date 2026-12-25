# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Needs do
  @moduledoc """
  Why something waits for a tool that is off, or another thing it cannot run without (#348,
  `MishkaAutomation.Engine.Needs`), told the same way on every page: what waits, because of what,
  since when, who made it so and why, what happens next, and what the reader can press. A reader who
  may not bring it back reads who can.

  `of_workflow/2` and `of_run/2` read the story of a page (`MishkaAutomation.WaitReason.Said`), with no
  query while nothing is missing. `line/1` is the one line of a list's row and `story/1` draws the
  whole.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Connection.Skips
  alias MishkaAutomation.Engine.Needs
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomation.Triggers.Waiting
  alias MishkaAutomation.WaitReason.Said
  alias MishkaAutomationWeb.{Components, Design, Routes}
  alias MishkaAutomationWeb.Run.Words

  @doc "Why `workflow` waits, for `viewer`; `[]` when nothing its starts or runs need is missing. The row holds `live_needs`, `waits_for` and `needs_text`."
  @spec of_workflow(map(), map() | nil) :: [Said.t()]
  def of_workflow(%{site_id: site_id} = workflow, viewer) do
    case line(workflow) do
      nil ->
        []

      _waits ->
        workflow |> Needs.all_of() |> Needs.missing(site_id) |> Needs.said(site_id, viewer)
    end
  end

  @doc "Why `run` waits, for `viewer`; `[]` when it waits for nothing that is missing."
  @spec of_run(map(), map() | nil) :: [Said.t()]
  def of_run(%{shown_state: :needs, needs_text: text, site_id: site_id} = run, viewer)
      when is_binary(text),
      do: run |> needs() |> Needs.missing(site_id) |> Needs.said(site_id, viewer)

  def of_run(_run, _viewer), do: []

  defp needs(%{state: :held, needs: needs}), do: needs
  defp needs(%{needs_at_step: needs}), do: List.wrap(needs)

  @doc """
  How much of `workflow` waits and for what, one sentence, or nil: "5 starts wait: "Publish a post" is
  off.", or before one came to a live workflow, "New starts will wait: …".
  """
  @spec line(map()) :: String.t() | nil
  def line(%{needs_text: text} = workflow) when is_binary(text) do
    [starts(workflow.needing_starts, text), runs(workflow.needing_runs, text)]
    |> Enum.reject(&is_nil/1)
    |> case do
      [] when workflow.state == :active -> gettext("New starts will wait: {$what}.", what: text)
      [] -> nil
      sentences -> Enum.join(sentences, " ")
    end
  end

  def line(_nothing_missing), do: nil

  defp starts(count, text) when is_integer(count) and count > 0,
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 start waits: {$what}.}}\n* {{{$count} starts wait: {$what}.}}",
        count: count,
        what: text
      )

  defp starts(_none, _text), do: nil

  defp runs(count, text) when is_integer(count) and count > 0,
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 run waits at a step: {$what}.}}\n* {{{$count} runs wait at a step: {$what}.}}",
        count: count,
        what: text
      )

  defp runs(_none, _text), do: nil

  @doc """
  The design's entry of a workflow something waits in, for its pill: "Waits for a tool", or for
  another reason "Waits: something is off", also before a start came; nil when nothing is missing, or
  when what it says is more: it fails, or a person is asked. A live workflow whose version no longer builds "Starts nothing"
  (`MishkaAutomation.Workflow.Unreadable`), whatever its last run did.
  """
  @spec look(map()) :: Design.entry() | nil
  def look(%{state: :active, unreadable_since: %DateTime{}}),
    do: Design.workflow_state(:unreadable)

  def look(%{needs_text: text, shown_state: state} = workflow)
      when is_binary(text) and state in [:running, :healthy] do
    case workflow |> waited() |> Enum.all?(&String.starts_with?(&1, "tool:")) do
      true -> Design.workflow_state(:needs)
      false -> Design.run_state(:needs)
    end
  end

  def look(_workflow), do: nil

  defp waited(%{waits_for: [_one | _more] = needs}), do: needs
  defp waited(workflow), do: Needs.all_of(workflow)

  @doc "What happens to what waits, for `workflow`: in order when it is back, or ended after its hours."
  @spec then(map()) :: String.t()
  def then(workflow),
    do:
      gettext(
        "Starts go on in order when it is back, or end after {$hours} h. Nothing of them has run.",
        hours: Waiting.limits(workflow).hours
      )

  @doc """
  What a person reads when what waits came with an older version that still needs the tool, while the
  live one does not: they keep their version, and how to use the new one; else nil.
  """
  @spec older(map()) :: String.t() | nil
  def older(
        %{needing_starts: count, live_needs: %{"starts" => starts}, waits_for: waits_for} =
          workflow
      )
      when is_integer(count) and count > 0 do
    # A refused connection holds the starts of every version (`Skips.needs/1`).
    now = starts |> Map.values() |> Enum.concat() |> Enum.concat(Skips.needs(workflow))

    case Enum.any?(waits_for, &(&1 in now)) do
      true ->
        nil

      false ->
        gettext(
          "The live version runs without it, so new starts begin. The ones that wait keep the version they came with: stop one and run it again to use the live one."
        )
    end
  end

  def older(_workflow), do: nil

  @doc "Until when `run` waits at most, a `DateTime`, or nil."
  @spec until(map(), map()) :: DateTime.t() | nil
  def until(%{state: :held, inserted_at: at}, workflow),
    do: DateTime.add(at, Waiting.limits(workflow).hours, :hour)

  def until(%{waits: waits}, _workflow) when is_list(waits),
    do: Enum.find_value(waits, &(&1.purpose == :needs && &1.until))

  def until(_run, _workflow), do: nil

  @doc "The runs of the workflow `id` that wait, in the Runs page."
  @spec waiting_path(String.t()) :: String.t()
  def waiting_path(id), do: Routes.runs_path(workflow: id, state: "needs")

  @doc "Each thing that is missing: what, since when, who and why, what brings it back and who can."
  attr(:said, :list, required: true, doc: "of `of_workflow/2` or `of_run/2`")
  attr(:site_id, :string, required: true)

  attr(:what?, :boolean,
    default: true,
    doc: "whether the title around it leaves out what is missing"
  )

  @spec story(map()) :: Phoenix.LiveView.Rendered.t()
  def story(assigns) do
    assigns = assign(assigns, :zone, RunList.zone(assigns.site_id))

    ~H"""
    <ul class="m-0 mt-1 flex list-none flex-col gap-2 p-0" data-testid="needs-story">
      <li
        :for={told <- @said}
        class="text-[12.5px] font-medium leading-[1.5]"
        data-testid="needs-said"
      >
        <strong :if={@what?} class="font-bold text-[#17161a]">{capitalized(told.what)}.</strong>
        <span :if={told.since || told.by} data-testid="needs-who">{since(told, @zone)}</span>
        <span :if={told.why} data-testid="needs-why">{gettext("Why: \"{$why}\".", why: bare(told.why))}</span>
        <span :if={told.next} data-testid="needs-next">{told.next}</span>
        <span :if={!told.may && told.who} class="font-semibold" data-testid="needs-who-can">
          {told.who}
        </span>
      </li>
    </ul>
    """
  end

  @doc "The buttons to where what is missing is brought back, each page once, for a reader who may."
  attr(:said, :list, required: true)

  @spec open(map()) :: Phoenix.LiveView.Rendered.t()
  def open(assigns) do
    assigns =
      assign(
        assigns,
        :links,
        assigns.said
        |> Enum.filter(&(&1.may and &1.link))
        |> Enum.uniq_by(& &1.link)
        |> Enum.take(3)
      )

    ~H"""
    <Components.action_button
      :for={told <- @links}
      icon="arrow"
      navigate={told.link}
      title={told.what}
      data-testid="needs-open"
    >
      {told.open || gettext("Open it")}
    </Components.action_button>
    """
  end

  defp since(%{since: %DateTime{} = at, by: by}, zone) when is_binary(by),
    do: gettext("Since {$when}, by {$who}.", when: moment(at, zone), who: by)

  defp since(%{since: %DateTime{} = at}, zone),
    do: gettext("Since {$when}.", when: moment(at, zone))

  defp since(%{by: by}, _zone), do: gettext("By {$who}.", who: by)

  defp moment(at, zone),
    do: gettext("{$when} ({$zone})", when: Words.day_at(at, DateTime.utc_now(), zone), zone: zone)

  # What is missing opens a sentence here, and stands inside one everywhere else.
  defp capitalized(<<first::utf8, rest::binary>>), do: String.upcase(<<first::utf8>>) <> rest
  defp capitalized(what), do: what

  defp bare(why), do: String.trim_trailing(why, ".")
end
