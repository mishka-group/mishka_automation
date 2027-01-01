# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Page.OwnRuleForm do
  @moduledoc """
  A workflow's own rule, of its Trust tab, as mishka_gervaz declares it: its four numbers
  (`MishkaAutomation.Workflow.TrustRule`) and why. It holds nothing of its own: `:save` sets them through the
  workflow's `:set_trust_rule`, as the person; every rule is that action's, and its refusal stands over the
  form.

  The page opens it with `defaults/2`: `workflow_id`, the numbers it goes by now, the site's (`site`), and
  `low` and `high`, the least and the most the form takes. They are the site's own number on the easier side
  for a person who may not make it easier, and the whole range for one who may.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Workflow.{Trust, TrustRule}

  mishka_gervaz do
    form do
      identity do
        name :trust_rule
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field :workflow_id, :hidden

        field :runs, :number do
          required true
          min &__MODULE__.low(&1, :runs)
          max &__MODULE__.high(&1, :runs)

          ui do
            label fn -> TrustRule.label(:runs) end
            description &__MODULE__.note(&1, :runs)
          end
        end

        field :in_a_row, :number do
          required true
          min &__MODULE__.low(&1, :in_a_row)
          max &__MODULE__.high(&1, :in_a_row)

          ui do
            label fn -> TrustRule.label(:in_a_row) end
            description &__MODULE__.note(&1, :in_a_row)
          end
        end

        field :drop_after, :number do
          required true
          min &__MODULE__.low(&1, :drop_after)
          max &__MODULE__.high(&1, :drop_after)

          ui do
            label fn -> TrustRule.label(:drop_after) end
            description &__MODULE__.note(&1, :drop_after)
          end
        end

        field :drop_checks, :number do
          required true
          min &__MODULE__.low(&1, :drop_checks)
          max &__MODULE__.high(&1, :drop_checks)

          ui do
            label fn -> TrustRule.label(:drop_checks) end
            description &__MODULE__.note(&1, :drop_checks)
          end
        end

        field :reason, :textarea do
          max_length 500

          ui do
            label fn -> dgettext("mishka_gervaz", "Why (kept in the history)") end
            rows 3
            description &__MODULE__.why_note/1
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

    create :save do
      accept [:workflow_id, :runs, :in_a_row, :drop_after, :drop_checks, :reason]
      manual __MODULE__.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :workflow_id, :uuid, public?: true
    attribute :runs, :integer, public?: true, allow_nil?: false
    attribute :in_a_row, :integer, public?: true, allow_nil?: false
    attribute :drop_after, :integer, public?: true, allow_nil?: false
    attribute :drop_checks, :integer, public?: true, allow_nil?: false
    attribute :reason, :string, public?: true, constraints: [max_length: 500]
  end

  @doc "What the form of `workflow` begins with for `actor`, see the moduledoc."
  @spec defaults(map(), map() | nil) :: map()
  def defaults(workflow, actor) do
    site = Trust.rule(workflow.site_id)
    easier? = Trust.raiser?(actor)

    workflow
    |> Trust.rule_of()
    |> Map.take(TrustRule.numbers())
    |> Map.merge(%{
      workflow_id: workflow.id,
      site: Map.take(site, TrustRule.numbers()),
      easier?: easier?,
      low: Map.new(TrustRule.numbers(), &{&1, edge(&1, :low, site, easier?)}),
      high: Map.new(TrustRule.numbers(), &{&1, edge(&1, :high, site, easier?)})
    })
  end

  defp edge(name, :low, site, false) when name in [:runs, :in_a_row],
    do: max(Map.fetch!(site, name), TrustRule.range(name).first)

  defp edge(name, :high, site, false) when name in [:drop_after, :drop_checks],
    do: min(Map.fetch!(site, name), TrustRule.range(name).last)

  defp edge(name, :low, _site, _easier?), do: TrustRule.range(name).first
  defp edge(name, :high, _site, _easier?), do: TrustRule.range(name).last

  @doc false
  def low(%{defaults: %{low: low}}, name), do: Map.fetch!(low, name)
  def low(_state, name), do: TrustRule.range(name).first

  @doc false
  def high(%{defaults: %{high: high}}, name), do: Map.fetch!(high, name)
  def high(_state, name), do: TrustRule.range(name).last

  @doc false
  def note(%{defaults: %{site: site, easier?: easier?}}, name),
    do: said(name, Map.fetch!(site, name), easier?)

  def note(_state, _name), do: nil

  defp said(_name, number, true),
    do: dgettext("mishka_gervaz", "The site's: {$number}.", number: number)

  defp said(name, number, false) when name in [:runs, :in_a_row],
    do: dgettext("mishka_gervaz", "The site's: {$number}. Use this or more.", number: number)

  defp said(_drops, number, false),
    do: dgettext("mishka_gervaz", "The site's: {$number}. Use this or fewer.", number: number)

  @doc false
  def why_note(%{defaults: %{easier?: true}}),
    do: dgettext("mishka_gervaz", "Needed when a number is easier than the site's.")

  def why_note(_state), do: nil

  defmodule Save do
    @moduledoc "Sets the workflow's own rule (`MishkaAutomation.Workflow`'s `:set_trust_rule`, `:master_set_trust_rule` for a master) as the person."
    use Ash.Resource.ManualCreate

    alias Ash.Changeset
    alias Ash.Error.Changes.InvalidAttribute
    alias MishkaAutomation.{Scope, Workflow}
    alias MishkaAutomation.Workflow.{States, TrustRule}

    @impl true
    def create(changeset, _opts, %{actor: actor}) do
      id = Changeset.get_attribute(changeset, :workflow_id)
      rule = Map.new(TrustRule.numbers(), &{&1, Changeset.get_attribute(changeset, &1)})
      why = Changeset.get_attribute(changeset, :reason)

      with {:ok, workflow} <- Ash.get(Workflow, id, action: :read_any, actor: actor),
           {:ok, _set} <-
             Scope.update(workflow, :set_trust_rule, %{rule: rule, reason: why}, actor) do
        {:ok,
         struct(changeset.resource, Map.merge(rule, %{id: Ash.UUID.generate(), workflow_id: id}))}
      else
        {:error, error} ->
          {:error, InvalidAttribute.exception(field: :base, message: States.message(error))}
      end
    end
  end
end
