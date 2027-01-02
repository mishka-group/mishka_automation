# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Library.SkillVersionForm do
  @moduledoc """
  "Upload a new version" on the page of one skill (#65): its `SKILL.md`, its other files and what
  changed, kept as the draft that waits (`MishkaAutomation.Skill :new_version`,
  `:master_new_version` for a master on All sites) as the person on the page. The page opens it with
  the texts of the draft, or of the live version when none waits, in its `defaults`; a draft is
  written over. `opened`, the version it opened on (hidden), refuses the save when a newer one was
  saved since, and the form keeps what was written.

  Its title, its category and who may use it are the skill's own and change with the save, not with
  the version. The
  answer is the skill, its `skill`, and `try`, whether the page has the examples of the workflows that use
  it try the draft at once (`MishkaAutomation.Evals.OnSkill`).
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Library.{CategoryPicker, SkillFiles, SkillVersionForm}

  mishka_gervaz do
    form do
      identity do
        name :library_skill_version
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :files do
          fields [:md, :files, :opened]
        end

        group :about do
          fields [:note, :try, :title, :category, :who, :project_ids]

          ui do
            columns 2
          end
        end
      end

      fields do
        field :opened, :hidden

        field :md, :textarea do
          required true
          max_length 100_000

          ui do
            rows 9
            label "SKILL.md"

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The name at the top is the folder's and stays. The description says when it applies: keep it to one sentence about the work."
              )
            end
          end
        end

        field :files, :nested do
          row_label fn _file, index -> dgettext("mishka_gervaz", "File {$n}", n: index + 1) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Other files") end
            add_label fn -> dgettext("mishka_gervaz", "Add a file") end
            remove_label fn -> dgettext("mishka_gervaz", "Remove") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The model may ask for one only when SKILL.md names its path. At most 20 files and 200 KB in all."
              )
            end
          end

          nested_field :path, :text do
            ui do
              label fn -> dgettext("mishka_gervaz", "Path in the folder") end
              placeholder "examples/good.md"
            end
          end

          nested_field :text, :textarea do
            ui do
              rows 4
              label fn -> dgettext("mishka_gervaz", "What it holds") end
            end
          end
        end

        field :note, :text do
          required true
          max_length 120

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "What changed") end
            placeholder fn -> dgettext("mishka_gervaz", "Adds the rule about product names") end
          end
        end

        field :try, :toggle do
          default true
          visible &SkillVersionForm.examples?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Try the examples first") end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "The workflows that use it answer their examples with the draft, each within what its suite may cost."
              )
            end
          end
        end

        field :title, :text do
          required true
          max_length 50

          ui do
            label fn -> dgettext("mishka_gervaz", "Title") end

            description fn ->
              dgettext("mishka_gervaz", "Changes at once, not with the version.")
            end
          end
        end

        field :category, :select do
          mode :search
          options &CategoryPicker.options/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Category") end
            placeholder fn -> dgettext("mishka_gervaz", "Search, or type a new name") end

            description fn ->
              dgettext("mishka_gervaz", "Where the Library lists it. Type a name to add one.")
            end

            empty_text fn ->
              dgettext(
                "mishka_gervaz",
                "Nothing to pick. A hidden category is shown again under Manage categories."
              )
            end
          end
        end

        field :who, :segmented do
          default "site"
          options &SkillFiles.who_options/0
          visible &SkillFiles.one_site?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Who may use it") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Which workflows may start to use it. One that uses it already goes on, and its Audit says so. Changes at once, not with the version."
              )
            end
          end
        end

        field :project_ids, :relation do
          resource MishkaAutomation.Project
          display_field &MishkaAutomationWeb.Pickers.project_label/2
          search_field :name
          mode :search_multi
          load_action :pick
          load &MishkaAutomationWeb.Pickers.site_projects/2
          visible &SkillFiles.names_projects?/1

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "These projects") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the projects by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No project of this site matches") end
          end
        end
      end

      layout do
        mode :tabs
        navigation :free

        step :files do
          groups [:files]

          ui do
            label fn -> dgettext("mishka_gervaz", "Files") end
          end
        end

        step :about do
          groups [:about]

          ui do
            label fn -> dgettext("mishka_gervaz", "What changed") end
          end
        end
      end

      data_loader do
        relation CategoryPicker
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
      accept [:skill_id, :opened, :md, :files, :note, :try, :title, :category, :who, :project_ids]
      manual MishkaAutomation.Library.SkillVersionForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :skill_id, :uuid, allow_nil?: false, public?: true
    attribute :opened, :uuid, public?: true

    attribute :md, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 100_000, trim?: false]

    attribute :files, {:array, :map}, public?: true, default: []

    attribute :note, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 120]

    attribute :try, :boolean, public?: true, default: false

    attribute :title, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 50]

    attribute :category, :string, public?: true
    attribute :who, :string, public?: true, default: "site"
    attribute :project_ids, {:array, :uuid}, public?: true, default: []

    attribute :skill, :struct,
      public?: true,
      constraints: [instance_of: MishkaAutomation.Skill]
  end

  @doc "Whether a workflow that uses the skill has an example, as the page read it (`examples` of its defaults)."
  @spec examples?(map()) :: boolean()
  def examples?(state), do: examples(state) > 0

  defp examples(state), do: state |> Map.get(:defaults) |> Kernel.||(%{}) |> Map.get(:examples, 0)
end

defmodule MishkaAutomation.Library.SkillVersionForm.Save do
  @moduledoc "Saves `MishkaAutomation.Library.SkillVersionForm`: the skill's draft."

  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias MishkaAutomation.Library.{CategoryPicker, SkillFiles}
  alias MishkaAutomation.{Scope, Skill}

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    form = Map.merge(changeset.data, changeset.attributes)
    files = SkillFiles.folder(form.md, form.files)

    with %{valid?: true} <- SkillFiles.check_skill_md(changeset, :md, files),
         {:ok, skill} <- Ash.get(Skill, form.skill_id, actor: actor, tenant: actor.site_id),
         {:ok, skill} <-
           Scope.update(
             skill,
             :new_version,
             Map.merge(CategoryPicker.params(form.category), %{
               files: files,
               note: form.note,
               title: form.title,
               who: form.who,
               project_ids: SkillFiles.project_ids(form),
               opened: form.opened
             }),
             actor
           ) do
      {:ok,
       struct(changeset.resource, %{
         id: Ash.UUID.generate(),
         skill_id: skill.id,
         skill: skill,
         try: form.try
       })}
    else
      %Changeset{errors: errors} -> {:error, errors}
      {:error, error} -> {:error, error}
    end
  end
end
