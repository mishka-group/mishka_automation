# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Errand do
  @moduledoc """
  What a workflow gives a team of bots with its step "Give to a team" (`MishkaAutomation.Bots.Step.GiveToTeam`): one
  `MishkaAutomation.BotItem` in the team's mailbox for each time the step comes, whatever runs it a second time.

    * **Who it is for:** the person the run acts as. The team's tools are held to what that person may use themselves
      (`MishkaAutomation.Hooks.BotGuest`), so a workflow reaches nothing through a bot that its person does not. A run
      that acts for nobody gives no team anything.
    * **From outside:** the marks of what the step read go with it (`touched`, `MishkaAutomation.Guard.Words`), so the
      team's wakes are held as any run that read such words (`MishkaAutomation.Guard.Floor`).
    * **Its place in the chain:** the team's wakes are one deeper than the run (`MishkaAutomation.Engine.Origin`), so
      a workflow and a team that start each other stop where the site says.

    * **What it may cost:** the limits of the run hold for the team too (`MishkaAutomation.Bots.Allowance`).

  The step waits outside its run (`MishkaAutomation.Engine.Outside`). An item that ended is told by its trigger
  `:tell_step`, in a job right after and each minute until the step read it.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias MishkaAutomation.{Bot, BotItem, BotTeam}
  alias MishkaAutomation.Bots.{Allowance, Handoffs, Teams}
  alias MishkaAutomation.Engine.{Lines, Origin}
  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.StepType.Helpers
  alias MishkaAutomationWeb.Routes

  require Ash.Query

  @doc "The item of the step that runs with `context`: the one it made before, else a new one of the team `team_id` with `text`."
  @spec open(String.t(), String.t(), map()) :: {:ok, BotItem.t()} | {:error, map()}
  def open(team_id, text, %{site_id: site_id} = context) do
    key = Enum.join([context.scope, context.step_id, context.visit], ":")

    case made(site_id, key) do
      nil -> make(team_id, text, key, context)
      item -> {:ok, item}
    end
  end

  defp made(site_id, key) do
    BotItem
    |> Ash.Query.filter(step_key == ^key)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  defp make(team_id, text, key, context) do
    origin = Origin.from(context[:origin])
    depth = Origin.next_depth(origin)

    with {:ok, actor} <- acts_for(context[:actor]),
         {:ok, lead_id} <- lead(team_id, context.site_id),
         :ok <- deep_enough(origin, context.site_id),
         {:ok, most} <- may_cost(context) do
      BotItem
      |> Changeset.for_create(
        :for_step,
        %{
          bot_id: lead_id,
          team_id: team_id,
          text: String.slice(text, 0, 4_000),
          from_id: actor.id,
          touched: origin |> Origin.touched() |> Words.through("team.give"),
          chain: depth,
          for_run_id: context.run_id,
          step_key: key,
          max_cost: most
        },
        tenant: context.site_id,
        authorize?: false
      )
      |> Ash.create()
      |> said()
    end
  end

  defp acts_for(%{id: id} = actor) when is_binary(id), do: {:ok, actor}

  defp acts_for(_nobody),
    do: refused(gettext("This run acts for nobody, and a team works for a person."))

  defp lead(team_id, site_id) do
    case Teams.get(team_id, site_id) do
      nil -> refused(gettext("Its team is archived or gone."))
      %{lead_id: nil} -> refused(gettext("Its team has no lead yet, so it takes no work."))
      %{lead_id: lead_id} -> {:ok, lead_id}
    end
  end

  defp deep_enough(origin, site_id) do
    case Origin.too_deep(origin, Origin.limit(site_id)) do
      :ok -> :ok
      {:too_deep, _depth, _limit} -> refused(Origin.too_deep_note())
    end
  end

  defp may_cost(context) do
    case Allowance.of_step(context) do
      {:ok, most} -> {:ok, most}
      {:error, sentence} -> refused(sentence)
    end
  end

  defp said({:ok, item}), do: {:ok, item}
  defp said({:error, error}), do: refused(Exception.message(error))

  defp refused(sentence), do: {:error, %{message: sentence, retryable: false}}

  @doc """
  How `item` stands for its step: over, with the step's outcome, or the wait outside the run the step asks for, `hours`
  from the moment it was given at most.
  """
  @spec stand(BotItem.t(), pos_integer()) :: {:over, BotItem.t(), String.t()} | {:waits, map()}
  def stand(%{ended_at: %DateTime{}} = item, _hours), do: {:over, item, outcome(item)}

  def stand(item, hours) do
    until = DateTime.add(item.inserted_at, hours, :hour)

    case DateTime.before?(DateTime.utc_now(), until) do
      true ->
        {:waits,
         %{key: item.id, for: plain("default", gettext_noop("a team of bots"), []), until: until}}

      false ->
        late(item)
    end
  end

  # It may be answered in the moment its time ends.
  defp late(item) do
    {:ok, item} =
      Handoffs.let_go(item, plain("default", gettext_noop("It had no answer in time."), []))

    {:over, item, if(item.state == :closed, do: "late", else: outcome(item))}
  end

  defp outcome(%{state: :answered}), do: "answered"
  defp outcome(%{state: :failed}), do: "failed"
  defp outcome(%{state: :closed}), do: "closed"

  @doc "What the step hands on of an item that is over; it notes that its step read it."
  @spec given(BotItem.t()) :: map()
  def given(item) do
    item = Ash.load!(item, [bot: Ash.Query.select(Bot, [:id, :name])], authorize?: false)
    read(item)

    %{
      "answer" => item.answer || "",
      "notes" => Enum.map(item.sources, & &1["address"]),
      "bot" => item.bot.name,
      "item_id" => item.id,
      "why" => item.note
    }
    |> Map.reject(fn {_name, value} -> is_nil(value) end)
  end

  defp read(item) do
    item
    |> Changeset.for_update(:step_read, %{}, tenant: item.site_id, authorize?: false)
    |> Ash.update!()
  end

  @doc "Lets go the item `id` because its run goes on without it, or ended."
  @spec drop(String.t(), String.t()) :: :ok
  def drop(id, site_id) do
    case Ash.get(BotItem, id, tenant: site_id, authorize?: false) do
      {:ok, item} ->
        {:ok, item} =
          Handoffs.let_go(item, plain("default", gettext_noop("Its run was stopped."), []))

        read(item)
        :ok

      {:error, _gone} ->
        :ok
    end
  end

  @doc "Which team has each of the items `ids`, for the page of the run that waits for them. One query."
  @spec told([String.t()], String.t()) :: %{String.t() => %{text: String.t(), path: String.t()}}
  def told(ids, site_id) do
    BotItem
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.load(team: Ash.Query.select(BotTeam, [:id, :name]))
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Map.new(&{&1.id, has_it(&1)})
  end

  defp has_it(%{team: %{id: id, name: name}}),
    do: %{
      text: gettext("The team {$name} has it.", name: name),
      path: Routes.team_path(id, "mail")
    }

  defp has_it(%{bot_id: bot_id}),
    do: %{text: gettext("A bot has it."), path: Routes.bot_path(bot_id, "mail")}

  @doc "The text a step gives, its placeholders filled from the run and the keys and passwords in it hidden."
  @spec text(String.t(), map()) :: String.t()
  def text(text, data),
    do: text |> Helpers.written(data) |> Lines.received_text() |> String.trim()
end
