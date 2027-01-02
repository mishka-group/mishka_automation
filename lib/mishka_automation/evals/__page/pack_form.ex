# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Page.PackForm do
  @moduledoc """
  "New pack" on Checks and learning (#337, design board Checks) as mishka_gervaz declares it: its
  name, what it is for, the installed checks it starts with, the projects it is offered to and the
  profile a step starts it in. Saved through `MishkaAutomation.CheckPack :make` and `:add_check` in one
  transaction, as the person. Where it runs has one answer today, inside the run.

  A master who shows every site picks the site first (`MishkaAutomation.Helpers.SiteField`); its window
  hands the site (`site_id` in the defaults) where it is known.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Page.{PackCheckForm, PackForm}
  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomation.Plugins

  mishka_gervaz do
    form do
      identity do
        name :check_pack
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      layout do
        columns 2
      end

      fields do
        field :site_id, :relation do
          resource MishkaCmsCore.Runtime.Site
          restricted true
          show_on :create
          readonly &SiteField.handed?/1
          display_field :name
          search_field :name
          mode :search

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
            placeholder fn -> dgettext("mishka_gervaz", "Legal texts") end
          end
        end

        field :runner, :select do
          default "run"
          readonly true
          options &PackForm.runners/0

          ui do
            label fn -> dgettext("mishka_gervaz", "Where it runs") end
          end
        end

        field :note, :textarea do
          max_length 160

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "What it is for") end
            rows 2

            placeholder fn ->
              dgettext("mishka_gervaz", "Checks every text that names a price or a contract.")
            end
          end
        end

        field :first, :multi_select do
          required true
          options &PackForm.first_options/0

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Start with these checks") end

            description fn ->
              dgettext("mishka_gervaz", "You can add rules of your own to it afterwards.")
            end
          end
        end

        field :project_ids, :relation do
          resource MishkaAutomation.Project
          display_field &MishkaAutomationWeb.Pickers.project_label/2
          search_field :name
          mode :search_multi
          load_action :pick
          depends_on :site_id
          load &MishkaAutomationWeb.Pickers.site_projects/2

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Offered to") end
            placeholder fn -> dgettext("mishka_gervaz", "Every project of the site") end
            empty_text fn -> dgettext("mishka_gervaz", "No project of this site matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The builder shows the pack to workflows of these projects."
              )
            end
          end
        end

        field :profile, :segmented do
          default "standard"
          options &PackCheckForm.profiles/0

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Profile it starts in") end
          end
        end
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Create the pack") end
          loading_label fn -> dgettext("mishka_gervaz", "Creating…") end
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
      description "Makes the pack the form says with its first checks through `CheckPack`, as the person."
      accept [:site_id, :name, :note, :first, :project_ids, :profile]
      manual __MODULE__.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :site_id, :uuid, public?: true
    attribute :name, :string, public?: true, allow_nil?: false, constraints: [max_length: 40]
    attribute :runner, :string, public?: true, default: "run"
    attribute :note, :string, public?: true, constraints: [max_length: 160]

    attribute :first, {:array, :string},
      public?: true,
      allow_nil?: false,
      constraints: [min_length: 1, max_length: 20]

    attribute :project_ids, {:array, :uuid}, public?: true, default: []

    attribute :profile, :atom,
      public?: true,
      default: :standard,
      constraints: [one_of: [:light, :standard, :strict]]

    attribute :kept, :term, public?: true
  end

  @doc "Where a pack runs: beside the step, today."
  @spec runners() :: [{String.t(), String.t()}]
  def runners, do: [{dgettext("mishka_gervaz", "Inside the run"), "run"}]

  @doc "The installed checks that need nothing more to be said."
  @spec first_options() :: [{String.t(), String.t()}]
  def first_options do
    for grader <- Plugins.all(:checks),
        %{key: key, runs_on: on, pack: pack} <- [Plugins.values(grader)],
        :step in on and pack != nil,
        do: {grader.info().label, key}
  end
end

defmodule MishkaAutomation.Evals.Page.PackForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Evals.Page.PackForm`: the pack and each check it starts with, all or none, as
  the person on the page, on the site of the form.
  """

  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias MishkaAutomation.{CheckPack, Scope}
  alias MishkaAutomation.Helpers.FormSite

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    typed = &Changeset.get_attribute(changeset, &1)
    said = Map.new([:name, :note, :profile], &{&1, typed.(&1)})
    # A site that is picked empties the projects, which then are none.
    said = Map.put(said, :project_ids, typed.(:project_ids) || [])

    with {:ok, there} <- FormSite.there(changeset, actor),
         {:ok, {:ok, pack}} <- made(said, typed, there),
         do: {:ok, struct(changeset.resource, %{id: pack.id, name: pack.name, kept: pack})}
  end

  defp made(said, typed, actor) do
    Ash.transact(CheckPack, fn ->
      with {:ok, pack} <- Scope.create(CheckPack, :make, said, actor, actor.site_id),
           do: added(pack, typed.(:first), typed.(:profile), actor)
    end)
  end

  # Each is on from the profile the pack starts in, as the form says it.
  defp added(pack, keys, from, actor) do
    Enum.reduce_while(keys, {:ok, pack}, fn key, {:ok, pack} ->
      case Scope.update(pack, :add_check, %{check: %{check: key, from: to_string(from)}}, actor) do
        {:ok, pack} -> {:cont, {:ok, pack}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end
end
