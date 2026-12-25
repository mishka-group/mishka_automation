# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.ShareForm do
  @moduledoc """
  "Try it on 5% of runs" on Checks and learning (#342) as mishka_gervaz declares it: on how many of a hundred
  new runs the draft answers for real, a yes to its steps that cannot be taken back, and one to a step that never
  ran in shadow, each asked only when there is one (`acts` and `steps`, handed by the page). Saving starts a
  `MishkaAutomation.VersionShare` as the person, and the saved record carries it in `kept`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Learning.{Share, ShareForm}
  alias MishkaAutomationWeb.FormState

  mishka_gervaz do
    form do
      identity do
        name :checks_share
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
        field :acts, :hidden
        field :steps, :hidden

        field :share, :select do
          required true
          options &ShareForm.shares/0

          ui do
            label fn -> dgettext("mishka_gervaz", "On how many of the new runs") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Which runs is decided by the run itself, so one that goes on later stays on its version."
              )
            end
          end
        end

        field :yes_to_acts, :toggle do
          visible &ShareForm.acts?/1

          ui do
            label fn ->
              dgettext("mishka_gervaz", "Yes, its runs may do what cannot be taken back")
            end
          end
        end

        field :yes_unshadowed, :toggle do
          visible &ShareForm.unshadowed?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Go on without running it in shadow") end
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
      description "Starts the share through `VersionShare :start`, as the person."
      accept [:workflow_id, :acts, :steps, :share, :yes_to_acts, :yes_unshadowed]
      manual __MODULE__.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :workflow_id, :uuid, public?: true, allow_nil?: false
    attribute :share, :integer, public?: true, allow_nil?: false, default: 5
    attribute :yes_to_acts, :boolean, public?: true, default: false
    attribute :yes_unshadowed, :boolean, public?: true, default: false
    attribute :acts, :boolean, public?: true, default: false
    attribute :steps, :boolean, public?: true, default: false
    attribute :kept, :term, public?: true
  end

  @doc "The shares to pick, `{label, value}`."
  @spec shares() :: [{String.t(), pos_integer()}]
  def shares,
    do:
      for(
        share <- Share.shares(),
        do: {dgettext("mishka_gervaz", "{$share}%", share: share), share}
      )

  @doc "Whether the draft has a step that cannot be taken back, so its yes is asked."
  @spec acts?(map()) :: boolean()
  def acts?(state), do: yes?(FormState.value(state, :acts, false))

  @doc "Whether a changed step did not run in shadow, so going on without is asked."
  @spec unshadowed?(map()) :: boolean()
  def unshadowed?(state), do: yes?(FormState.value(state, :steps, false))

  defp yes?(value), do: value in [true, "true"]
end

defmodule MishkaAutomation.Learning.ShareForm.Save do
  @moduledoc "Saves `MishkaAutomation.Learning.ShareForm`: a refusal is said at its field."

  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.Workflow.States

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    [id, share, acts, unshadowed] =
      Enum.map(
        [:workflow_id, :share, :yes_to_acts, :yes_unshadowed],
        &Changeset.get_attribute(changeset, &1)
      )

    given = %{share: share, acts: acts == true, unshadowed: unshadowed == true}

    case MishkaAutomation.start_share(id, given, actor: actor, tenant: actor.site_id) do
      {:ok, share} ->
        {:ok, struct(changeset.resource, %{id: share.id, workflow_id: id, kept: share})}

      {:error, error} ->
        {:error, InvalidAttribute.exception(field: field(error), message: States.message(error))}
    end
  end

  defp field(%{errors: [%{field: :acts} | _more]}), do: :yes_to_acts
  defp field(%{errors: [%{field: :unshadowed} | _more]}), do: :yes_unshadowed
  defp field(_error), do: :share
end
