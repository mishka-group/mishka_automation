# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Page.RunForm do
  @moduledoc """
  "Run every suite" for a master on All sites (#329, #448): the site whose suites run, since a run of every
  suite is one site's. With a site picked the page asks no more than a yes. Saved through
  `MishkaAutomation.EvalFullRun :start`, as the person on the page.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.SiteField

  mishka_gervaz do
    form do
      identity do
        name :eval_run_all
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :run do
          fields [:site_id]
        end
      end

      fields do
        field :site_id, :relation do
          required true
          resource MishkaCmsCore.Runtime.Site
          restricted true
          show_on :create
          display_field :name
          search_field :name
          mode :search

          ui do
            label &SiteField.label/0

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Each of its suites with a case runs, one after the other, on the models this site uses."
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
    attribute :kept, :term, public?: true
  end
end

defmodule MishkaAutomation.Evals.Page.RunForm.Save do
  @moduledoc """
  Starts what `MishkaAutomation.Evals.Page.RunForm` says. Why a site's suites cannot run now (they run
  already, none has a case) is said on the site.
  """

  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.{EvalFullRun, Scope}
  alias MishkaAutomation.Evals.Overview
  alias MishkaAutomation.Helpers.FormSite

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    with {:ok, site_id} <-
           changeset |> Ash.Changeset.get_attribute(:site_id) |> FormSite.of(actor),
         person = Scope.on_site(actor, site_id),
         {:ok, full} <- Scope.create(EvalFullRun, :start, %{}, person, site_id) do
      {:ok, struct(changeset.resource, id: Ash.UUID.generate(), site_id: site_id, kept: full)}
    else
      :error -> refused(gettext("This is not your site."))
      {:error, _error} -> changeset |> Ash.Changeset.get_attribute(:site_id) |> why(actor)
    end
  end

  defp why(site_id, actor) do
    case Overview.full(Scope.on_site(actor, site_id)) do
      %{state: :running} ->
        refused(gettext("Every suite of this site is running already."))

      _not_running ->
        refused(gettext("No suite of this site could start. One needs a case first."))
    end
  end

  defp refused(sentence),
    do: {:error, InvalidAttribute.exception(field: :site_id, message: sentence)}
end
