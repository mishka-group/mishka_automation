# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Machines.PairForm do
  @moduledoc """
  "Pair a machine" (#40, board form `pair`): what the machine is and its limits, saved through
  `MishkaAutomation.CodingMachine`'s `:pair`, or `:master_pair` for a master, as the person on the
  page. The answer's `machine` carries its pairing code once, in its metadata.

  Opened for the server runner (`kind` is `"server"` in the page's defaults) it does not ask how
  work reaches it.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  import MishkaAutomationWeb.NextGervaz, only: [only_opens: 0]

  alias MishkaAutomation.Coding.Machines.PairForm.Save
  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomationWeb.Coding.MachineChoices, as: Choices
  alias MishkaAutomationWeb.Pickers

  mishka_gervaz do
    form do
      identity do
        name :coding_pair
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :machine do
          fields [:site_id, :name, :owner_id, :project_ids, :kind, :agent]

          ui do
            columns 2
          end
        end

        group :limits do
          fields [:at_once, :hours, :wait_hours, :api_after]

          ui do
            columns 2
          end
        end
      end

      layout do
        mode :tabs
        navigation :free

        step :machine do
          groups [:machine]

          ui do
            label fn -> dgettext("mishka_gervaz", "The machine") end
          end
        end

        step :limits do
          groups [:limits]

          ui do
            label fn -> dgettext("mishka_gervaz", "Limits") end
          end
        end

        notice :own_login do
          position {:after_group, :machine}
          type :info
          show_when &Choices.pulls?/1

          content fn ->
            dgettext(
              "mishka_gervaz",
              "A subscription login is used only this way: by a person who starts the agent. Runs that start by themselves use API keys."
            )
          end
        end

        notice :own_key do
          position {:after_group, :machine}
          type :warning
          show_when &Choices.runs?/1

          content fn ->
            dgettext(
              "mishka_gervaz",
              "The runner needs a key or a local model on that machine. Its secrets stay there and never reach this site."
            )
          end
        end
      end

      fields do
        field :site_id, :relation do
          resource MishkaCmsCore.Runtime.Site
          display_field :name
          search_field :name
          mode :search
          restricted true
          required true

          ui do
            span 2
            label &SiteField.label/0
          end
        end

        field :name, :text do
          required true
          max_length 40

          ui do
            label fn -> dgettext("mishka_gervaz", "Name") end
            placeholder fn -> dgettext("mishka_gervaz", "Build machine") end

            description fn ->
              dgettext("mishka_gervaz", "Shown on steps, tasks and in the activity log.")
            end
          end
        end

        field :owner_id, :relation do
          resource MishkaCmsCore.Accounts.User
          display_field &Pickers.person_label/2
          search_field :email
          mode :search
          load_action :picker_read
          load &Pickers.coders/2
          depends_on :site_id

          ui do
            label fn -> dgettext("mishka_gervaz", "Whose machine is it") end
            placeholder fn -> dgettext("mishka_gervaz", "Nobody: a shared machine") end

            empty_text fn ->
              dgettext(
                "mishka_gervaz",
                "Nobody who may use the coding agents of this site matches"
              )
            end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Only the owner's agent can pair it. The owner may unpair it and sees its tasks first."
              )
            end
          end
        end

        field :kind, :choice_cards do
          default "mcp"
          options &Choices.kinds/0
          visible &Choices.kind_asked?/1
          only_opens()

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "How does work reach it?") end
          end
        end

        field :agent, :select do
          required true
          default "claude_code"
          options &Choices.agents/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Which agent") end
          end
        end

        field :at_once, :number do
          required true
          default 1

          ui do
            label fn -> dgettext("mishka_gervaz", "Tasks at once") end
            description &Choices.most_text/1
          end
        end

        field :hours, :select do
          default "any"
          options &Choices.hours/0

          ui do
            label fn -> dgettext("mishka_gervaz", "When it may work") end
          end
        end

        field :wait_hours, :number do
          required true
          default 2

          ui do
            label fn -> dgettext("mishka_gervaz", "When it is off, a step waits (hours)") end
            description fn -> dgettext("mishka_gervaz", "0 means it does not wait at all.") end
          end
        end

        field :api_after, :toggle do
          default true

          ui do
            label fn -> dgettext("mishka_gervaz", "Then use the API model") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "When it is off, the step stops after the wait and tells its owner."
              )
            end
          end
        end

        field :project_ids, :relation do
          required true
          resource MishkaAutomation.Project
          display_field &Pickers.project_label/2
          search_field :name
          mode :search_multi
          load_action :pick
          load &Pickers.site_projects/2
          depends_on :site_id

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Which projects may send it work") end

            description fn ->
              dgettext("mishka_gervaz", "It takes no task of any other project.")
            end

            placeholder fn -> dgettext("mishka_gervaz", "Search the projects by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No project of this site matches") end
          end
        end
      end

      data_loader do
        relation MishkaAutomationWeb.PersonSearch
      end

      presentation do
        debounce 300
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [
        :site_id,
        :name,
        :owner_id,
        :kind,
        :agent,
        :at_once,
        :hours,
        :wait_hours,
        :api_after,
        :project_ids
      ]

      manual Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :site_id, :uuid, public?: true
    attribute :name, :string, allow_nil?: false, public?: true, constraints: [max_length: 40]
    attribute :owner_id, :uuid, public?: true

    attribute :kind, :atom,
      default: :mcp,
      public?: true,
      constraints: [one_of: [:mcp, :runner, :server]]

    attribute :agent, :string, default: "claude_code", allow_nil?: false, public?: true

    attribute :at_once, :integer,
      default: 1,
      allow_nil?: false,
      public?: true

    attribute :hours, :atom,
      default: :any,
      public?: true,
      constraints: [one_of: [:any, :day, :night]]

    attribute :wait_hours, :integer,
      default: 2,
      allow_nil?: false,
      public?: true,
      constraints: [min: 0, max: 72]

    attribute :api_after, :boolean, default: true, public?: true
    attribute :project_ids, {:array, :uuid}, default: [], public?: true
    attribute :machine, :struct, constraints: [instance_of: MishkaAutomation.CodingMachine]
  end
end

defmodule MishkaAutomation.Coding.Machines.PairForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Coding.Machines.PairForm` with the action of the person on the page:
  `:master_pair` for a master on All sites, else `:pair` on their own site.
  """

  use Ash.Resource.ManualCreate

  alias MishkaAutomation.CodingMachine

  @fields [:name, :owner_id, :kind, :agent, :at_once, :hours, :wait_hours, :project_ids]

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    {:ok, form} = Ash.Changeset.apply_attributes(changeset)
    params = form |> Map.take(@fields) |> Map.put(:when_off, (form.api_after && :api) || :stop)

    with {:ok, machine} <- made(params, form.site_id, actor),
         do: {:ok, %{form | machine: machine}}
  end

  defp made(params, site_id, %{site_id: nil} = actor) do
    CodingMachine
    |> Ash.Changeset.for_create(:master_pair, Map.put(params, :site_id, site_id), actor: actor)
    |> Ash.create()
  end

  defp made(params, _site_id, actor) do
    CodingMachine
    |> Ash.Changeset.for_create(:pair, params, actor: actor, tenant: actor.site_id)
    |> Ash.create()
  end
end
