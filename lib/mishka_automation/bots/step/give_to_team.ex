# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Step.GiveToTeam do
  @moduledoc """
  The step type `team.give`, "Give to a team" (#58): puts one item in the mailbox of a team of bots, waits for the
  team's answer and hands it on.

  Its lead takes the item as any other, may hand parts of it to the team (`MishkaAutomation.Bots.Handoffs`), and what a
  person does with it on the team's page counts as well. The item works for the person the run acts as
  (`MishkaAutomation.Bots.Errand`). What it costs counts on the team's budget.

  | Outcome | When |
  |---|---|
  | `answered` | the team, or a person in its place, answered |
  | `failed` | the team has no answer; `why` says what happened |
  | `closed` | a person closed it without an answer |
  | `late` | there was no answer within `hours` |

  When its run is stopped, or goes on without it, the item ends and the wake that goes for it stops. A round of a loop
  is a new item. The sandbox gives nobody anything and hands on a sample.
  """

  use MishkaAutomation.StepType,
    key: "team.give",
    label: "Give to a team",
    summary: "Puts work in the mailbox of a team of bots and waits for its answer.",
    kind: :agent,
    effect: :undoable,
    repeat: :keyed,
    waits: true,
    family: "ai",
    outcomes: ["answered", "failed", "closed", "late"],
    failures: ["failed", "closed", "late"],
    settings: MishkaAutomation.Bots.Step.GiveToTeam.Settings

  alias MishkaAutomation.Bots.Errand
  alias MishkaAutomation.BotTeam

  require Ash.Query

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "bots, crew, lead, mailbox, delegate, hand over"

  defmodule Settings do
    @moduledoc "The team, what it gets, and how long the step waits."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :team_id, String.t(), enforce: true, derives: "sanitize(trim) validate(uuid)"

      field :text, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=4000)",
        doc: "What the team is to do; {{path}} takes a value of the run."

      field :hours, integer(),
        default: 24,
        derives: "validate(integer, min_len=1, max_len=168)",
        doc: "How long the step waits, in hours: 1 to 168."
    end
  end

  defmodule Output do
    @moduledoc "What a \"Give to a team\" step hands on."
    use GuardedStruct

    guardedstruct do
      field :answer, String.t(), derives: "validate(string)", doc: "What the team answered."

      field :notes, list(String.t()),
        derives: "validate(optional=[list])",
        doc: "The addresses of the notes it answered from."

      field :bot, String.t(), derives: "validate(string)", doc: "The bot that had it last."
      field :item_id, String.t(), derives: "validate(string)", doc: "The item in the mailbox."

      field :why, String.t(),
        derives: "validate(optional=[string])",
        doc: "Why there is no answer."
    end
  end

  @impl MishkaAutomation.StepType
  @doc "What the team answered, or why it did not."
  def output, do: Output

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels,
    do: %{
      team_id: gettext("Team"),
      text: gettext("What the team is to do"),
      hours: gettext("Hours it waits")
    }

  @impl MishkaAutomation.StepType
  @doc "Its Setup: the team, picked by name among those of the site that have a lead and that the person may see."
  def setup_keys(context) do
    team = [
      name: :team_id,
      type: :select,
      mode: :search,
      options: context[:site_id] |> teams(context[:actor]) |> with_held(context),
      label: gettext("Team"),
      span: 2
    ]

    rest =
      Settings
      |> MishkaCmsCoreWeb.Forms.GuardedKeys.keys()
      |> Enum.reject(&(&1[:name] == :team_id))

    [team | rest]
  end

  defp teams(site_id, actor) when is_binary(site_id) do
    BotTeam
    |> Ash.Query.filter(is_nil(archived_at) and not is_nil(lead_id))
    |> Ash.Query.select([:id, :name])
    |> Ash.Query.sort(name: :asc, id: :asc)
    |> Ash.read(tenant: site_id, actor: actor)
    |> case do
      {:ok, teams} -> Enum.map(teams, &{&1.name, &1.id})
      {:error, _not_allowed} -> []
    end
  end

  defp teams(_site_id, _actor), do: []

  # The one the step has stays in the list when it takes no work any more.
  defp with_held(options, %{held: %{"team_id" => id}}) when is_binary(id) and id != "" do
    case List.keymember?(options, id, 1) do
      true -> options
      false -> options ++ [{gettext("A team that takes no work, or that you may not see"), id}]
    end
  end

  defp with_held(options, _context), do: options

  @impl MishkaAutomation.StepType
  @doc "What a sandbox run writes down: the team and what it would get."
  @spec preview(struct(), map()) :: map()
  def preview(settings, context),
    do: %{
      "team_id" => settings.team_id,
      "text" => Errand.text(settings.text, context[:data] || %{})
    }

  @impl MishkaAutomation.StepType
  @doc "An answer like a team's, so the steps after it read its fields in the sandbox."
  @spec sample(struct(), map()) :: map()
  def sample(_settings, _context),
    do: %{
      "answer" => gettext("Sample"),
      "notes" => [],
      "bot" => gettext("Sample"),
      "item_id" => nil
    }

  @impl MishkaAutomation.StepType
  def sandbox_warnings(_settings, _context),
    do: [gettext("The team gets nothing in the sandbox. Talk to its lead to try it.")]

  @impl MishkaAutomation.StepType
  @doc "Why the team has no answer."
  def ended_text("answered", _output), do: nil
  def ended_text(_outcome, %{"why" => why}), do: why
  def ended_text("closed", _output), do: gettext("A person closed it without an answer.")
  def ended_text(_outcome, _output), do: nil

  @impl MishkaAutomation.StepType
  @doc "Its run goes on without it, so its item ends."
  defdelegate outside_closed(item_id, site_id), to: Errand, as: :drop

  @impl MishkaAutomation.StepType
  @doc "Which team has it, and that team's mailbox."
  defdelegate outside_told(item_ids, site_id), to: Errand, as: :told

  @impl Jido.Action
  def run(%{settings: settings, input: data}, context) do
    with {:ok, item} <- Errand.open(settings.team_id, Errand.text(settings.text, data), context) do
      case Errand.stand(item, settings.hours) do
        {:over, item, outcome} -> {:ok, %{outcome: outcome, output: Errand.given(item)}}
        {:waits, wait} -> {:ok, %{wait: %{outside: wait}}}
      end
    end
  end
end
