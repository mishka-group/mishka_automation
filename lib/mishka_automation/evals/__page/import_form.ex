# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Page.ImportForm do
  @moduledoc """
  "Import cases" on the Settings of an eval suite's page (#330, design board Suite): one JSON file of
  cases (`MishkaAutomation.Evals.CasesFile`), and whether a case of the same name is replaced. Saving
  adds them as the person on the page, all of them or none, and answers what it did as `kept`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.CasesFile

  mishka_gervaz do
    form do
      identity do
        name :eval_cases_import
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :file do
          fields [:upload, :replace]
        end
      end

      uploads do
        upload :upload do
          field :upload
          accept [".json"]
          max_entries 1
          max_file_size CasesFile.bytes()
          auto_upload true
          style :file_input

          ui do
            label fn -> dgettext("mishka_gervaz", "A JSON file of cases") end
          end
        end
      end

      fields do
        field :upload, :upload do
          ui do
            label fn -> dgettext("mishka_gervaz", "A JSON file of cases") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The kind \"Export the cases\" gives, 2 MB at most. All its cases are added, or none."
              )
            end
          end
        end

        field :replace, :toggle do
          default false

          ui do
            label fn -> dgettext("mishka_gervaz", "Replace the cases of the same name") end

            description fn ->
              dgettext("mishka_gervaz", "Off, a case this suite has already stays as it is.")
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

    create :save do
      accept [:suite_id, :site_id, :replace]
      argument :upload, {:array, :map}
      manual __MODULE__.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :suite_id, :uuid, allow_nil?: false, public?: true
    attribute :site_id, :uuid, public?: true
    attribute :replace, :boolean, public?: true, default: false
    attribute :kept, :map, public?: true
  end
end

defmodule MishkaAutomation.Evals.Page.ImportForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Evals.Page.ImportForm`: reads the staged file, its path checked as the
  library checks a form's upload, and hands it to `MishkaAutomation.Evals.CasesFile.import/4`.
  """

  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.Evals.CasesFile
  alias MishkaAutomation.EvalSuite
  alias MishkaCmsCore.Runtime.Media

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    site_id = actor.site_id || Changeset.get_attribute(changeset, :site_id)
    suite_id = Changeset.get_attribute(changeset, :suite_id)
    replace? = Changeset.get_attribute(changeset, :replace) == true

    with {:ok, body} <- body(Changeset.get_argument(changeset, :upload), site_id),
         {:ok, suite} <- Ash.get(EvalSuite, suite_id, actor: actor, tenant: site_id),
         {:ok, kept} <- CasesFile.import(body, suite, actor, replace?) do
      {:ok, struct(changeset.resource, %{id: Ash.UUID.generate(), kept: kept})}
    else
      {:error, sentence} when is_binary(sentence) ->
        {:error, InvalidAttribute.exception(field: :upload, message: sentence)}

      {:error, error} ->
        {:error, error}
    end
  end

  # `Media.staged_upload/2` answers only a file staged for this site.
  # sobelow_skip ["Traversal.FileModule"]
  defp body([%{path: path} | _rest], site_id) when is_binary(path) do
    with {:ok, staged} <- Media.staged_upload(path, site_id),
         {:ok, body} <- File.read(staged) do
      {:ok, body}
    else
      _gone -> {:error, gettext("The file could not be read. Pick it again.")}
    end
  end

  defp body(_none, _site_id), do: {:error, gettext("Pick a file first.")}
end
