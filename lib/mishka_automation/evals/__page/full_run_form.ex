# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Page.FullRunForm do
  @moduledoc """
  "Run the eval set" for a master who shows every site, as mishka_gervaz declares it: the site whose suites
  run. Saved through `MishkaAutomation.EvalFullRun :start` as the person on that site; a site with no case to
  run is said at the field.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.SiteField

  mishka_gervaz do
    form do
      identity do
        name :eval_full_run
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field :site_id, :relation do
          resource MishkaCmsCore.Runtime.Site
          restricted true
          required true
          display_field :name
          search_field :name
          mode :search

          ui do
            label &SiteField.label/0

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Every suite of this site runs on the models in use. Nothing is published or changed by it."
              )
            end
          end
        end
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Run them") end
          loading_label fn -> dgettext("mishka_gervaz", "Starting…") end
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
      description "Runs every suite of the picked site through `EvalFullRun :start`, as the person."
      accept [:site_id]
      manual __MODULE__.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :site_id, :uuid, public?: true, allow_nil?: false
  end
end

defmodule MishkaAutomation.Evals.Page.FullRunForm.Save do
  @moduledoc "Saves `MishkaAutomation.Evals.Page.FullRunForm`: starts the run, as the person on the picked site."

  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.{EvalFullRun, Scope}
  alias MishkaAutomation.Evals.FullRuns
  alias MishkaAutomation.Helpers.FormSite

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    with {:ok, there} <- FormSite.there(changeset, actor),
         :ok <- cases(FullRuns.count(there, there.site_id)),
         {:ok, full} <- Scope.create(EvalFullRun, :start, %{}, there, there.site_id) do
      {:ok, struct(changeset.resource, %{id: full.id, site_id: full.site_id})}
    end
  end

  defp cases(%{cases: 0}),
    do:
      {:error,
       InvalidAttribute.exception(
         field: :site_id,
         message: dgettext("errors", "No suite of this site has a case to run.")
       )}

  defp cases(_some), do: :ok
end
