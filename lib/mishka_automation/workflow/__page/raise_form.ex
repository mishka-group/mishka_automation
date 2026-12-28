# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Page.RaiseForm do
  @moduledoc """
  "Raise anyway" of a workflow's Trust tab as mishka_gervaz declares it: why, and the day it ends. It
  holds nothing of its own: `:raise` raises the workflow one level through its `:raise_level`, as the
  person, with the evidence as it stands and the lines that are missing kept in the ledger; every rule
  is that action's, and its refusal stands over the form.

  The page opens it with `defaults` (`MishkaAutomationWeb.Workflow.RaiseWindow.opened/2`): `workflow_id`, `to`
  (the level the window names, so a level that moved meanwhile is refused), `until`, and the first and
  last day it may end (`today`, `latest`, `days/2`). The raise runs to the end of that day on the
  site's clock (`MishkaAutomation.SiteClock`).
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Workflow.Trust

  @days 7

  mishka_gervaz do
    form do
      identity do
        name :raise_level
      end

      source do
        actions do
          create :raise
          read :read
        end

        access :update, false
      end

      fields do
        field :workflow_id, :hidden
        field :to, :hidden

        field :reason, :textarea do
          required true
          max_length 500

          ui do
            label fn ->
              dgettext("mishka_gervaz", "Why it goes up anyway (kept in the history)")
            end

            rows 3

            placeholder fn ->
              dgettext("mishka_gervaz", "A person watches every run this week")
            end
          end
        end

        field :until, :date do
          required true
          min fn state -> state.defaults[:today] end
          max fn state -> state.defaults[:latest] end
          today fn state -> state.defaults[:today] end

          ui do
            label fn -> dgettext("mishka_gervaz", "Until the end of") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Then it goes back down one level by itself. Three months is the most."
              )
            end
          end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :raise do
      accept [:workflow_id, :to, :reason, :until]

      validate present(:reason),
        message: dgettext_noop("mishka_gervaz", "Please say why, in a few words.")

      validate present(:until), message: dgettext_noop("mishka_gervaz", "Choose the day it ends.")

      manual __MODULE__.Raise
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :workflow_id, :uuid, public?: true
    attribute :to, :integer, public?: true, constraints: [min: 2, max: 4]
    attribute :reason, :string, public?: true, constraints: [max_length: 500]
    attribute :until, :date, public?: true
  end

  @doc """
  The days a raise of a workflow of `site_id` may end on, on the site's clock: the first (`today`),
  the last (`latest`) and the one the form starts with (`until`, #{@days} days ahead).
  """
  @spec days(String.t(), DateTime.t()) :: %{today: Date.t(), until: Date.t(), latest: Date.t()}
  def days(site_id, now \\ DateTime.utc_now()) do
    today = SiteClock.today(site_id, now)
    latest = SiteClock.today(site_id, now |> Trust.latest_end() |> DateTime.add(-1, :day))
    %{today: today, until: Date.add(today, @days), latest: latest}
  end

  @doc "The last second of `day` on the clock of `site_id`."
  @spec ends_at(Date.t(), String.t()) :: DateTime.t()
  def ends_at(day, site_id) do
    day
    |> Date.add(1)
    |> SiteClock.starts_at(SiteClock.zone(site_id))
    |> DateTime.add(-1, :second)
  end

  defmodule Raise do
    @moduledoc "Raises the workflow (`MishkaAutomation.Workflow`'s `:raise_level`, `:master_raise_level` for a master) as the person, with why."
    use Ash.Resource.ManualCreate

    alias Ash.Changeset
    alias Ash.Error.Changes.InvalidAttribute
    alias MishkaAutomation.{Scope, Workflow}
    alias MishkaAutomation.Workflow.Page.RaiseForm
    alias MishkaAutomation.Workflow.{RaiseBack, States, Trust}

    @impl true
    def create(changeset, _opts, %{actor: actor}) do
      with {:ok, workflow} <- workflow(Changeset.get_attribute(changeset, :workflow_id), actor),
           {:ok, raised} <-
             Scope.update(workflow, :raise_level, asked(changeset, workflow), actor) do
        {:ok,
         struct(changeset.resource, %{
           id: Ash.UUID.generate(),
           workflow_id: raised.id,
           to: raised.level,
           until: Changeset.get_attribute(changeset, :until)
         })}
      else
        {:error, error} ->
          {:error, InvalidAttribute.exception(field: :base, message: States.message(error))}
      end
    end

    defp workflow(id, actor),
      do: Ash.get(Workflow, id, action: :read_any, actor: actor, load: [:evidence])

    defp asked(changeset, workflow) do
      why = Changeset.get_attribute(changeset, :reason)
      day = Changeset.get_attribute(changeset, :until)

      %{
        level: Changeset.get_attribute(changeset, :to),
        until: RaiseForm.ends_at(day, workflow.site_id),
        reason: why,
        anyway: why,
        evidence:
          workflow.evidence
          |> Trust.snapshot(%{}, Trust.rule(workflow.site_id))
          |> RaiseBack.keep_until(workflow.level_until)
      }
    end
  end
end
