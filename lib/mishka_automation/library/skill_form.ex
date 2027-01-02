# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Library.SkillForm do
  @moduledoc """
  "New skill" of the Library (#65): what it is, when it applies and its rules, kept as a skill with
  one draft (`MishkaAutomation.Skill :create`, `:master_create` for a master on All sites) as the
  person on the page, so the skill's own rules and policies decide.

  The person writes no front matter: `SKILL.md` is made from the folder's name, the sentence of
  when it applies and the rules (`skill_md/3`). A master on All sites picks the site it belongs to,
  or leaves it for every site. The answer is the skill, its `skill`.

  "Who may use it" keeps it for some projects' workflows or the person's own
  (`MishkaAutomation.Skills.Access`). The design's "Tools its scripts may call" and "Check it with
  evals" are not here: its scripts are text nothing runs, and no workflow uses a skill
  before its first version is live, so no example can check it.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomation.Library.{CategoryPicker, SkillFiles}

  mishka_gervaz do
    form do
      identity do
        name :library_skill
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :what do
          fields [:site_id, :title, :slug, :applies, :category, :who, :project_ids]

          ui do
            columns 2
          end
        end

        group :rules do
          fields [:md, :files]
        end
      end

      fields do
        field :site_id, :relation do
          display_field :name
          search_field :name
          mode :search
          restricted true
          show_on :create
          load &MishkaAutomationWeb.Pickers.sites/2
          include_nil fn -> dgettext("mishka_gervaz", "Every site") end

          ui do
            span 2
            label &SiteField.label/0
            placeholder fn -> dgettext("mishka_gervaz", "Every site") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "A skill for every site can be used by the AI steps and Coding agents of all of them, and only a master changes it. One site's skill is in the Library of that site."
              )
            end
          end
        end

        field :title, :text do
          required true
          max_length 50

          ui do
            label fn -> dgettext("mishka_gervaz", "Title") end
            placeholder fn -> dgettext("mishka_gervaz", "Answer in the house voice") end

            description fn ->
              dgettext("mishka_gervaz", "Shown on its card and in the builder.")
            end
          end
        end

        field :slug, :text do
          required true
          max_length 40
          live_errors true

          ui do
            label fn -> dgettext("mishka_gervaz", "Short name") end
            placeholder "house-voice"
            description fn -> dgettext("mishka_gervaz", "It cannot be changed later.") end
          end
        end

        field :applies, :textarea do
          required true
          max_length 200

          ui do
            span 2
            rows 2
            label fn -> dgettext("mishka_gervaz", "It applies when") end

            placeholder fn ->
              dgettext("mishka_gervaz", "A step writes or edits a post for the blog.")
            end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "One sentence about the work, not about the skill. The model reads it above the rules."
              )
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
                "Which workflows may start to use it. One that uses it already goes on, and its Audit says so."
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

        field :md, :textarea do
          required true
          max_length 100_000

          ui do
            rows 9
            label fn -> dgettext("mishka_gervaz", "SKILL.md: the rules") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Plain steps a careful person would follow. At most 500 lines. They go with every call of the steps that name the skill."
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
                "Examples and reference lists. The model may ask for one only when SKILL.md names its path. At most 20 files and 200 KB in all."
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
      end

      layout do
        mode :tabs
        navigation :free

        step :what do
          groups [:what]

          ui do
            label fn -> dgettext("mishka_gervaz", "What it is") end
          end
        end

        step :rules do
          groups [:rules]

          ui do
            label fn -> dgettext("mishka_gervaz", "Its rules") end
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
      accept [
        :site_id,
        :title,
        :slug,
        :applies,
        :category,
        :who,
        :project_ids,
        :md,
        :files
      ]

      validate match(:slug, ~r/^[a-z][a-z0-9]*(-[a-z0-9]+)*$/) do
        message dgettext_noop(
                  "mishka_gervaz",
                  "Small letters, digits and \"-\" only, starting with a letter."
                )
      end

      manual MishkaAutomation.Library.SkillForm.Save
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :title, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 50]

    attribute :slug, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 40]

    attribute :applies, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 200]

    attribute :category, :string, public?: true
    attribute :who, :string, public?: true, default: "site"
    attribute :project_ids, {:array, :uuid}, public?: true, default: []

    attribute :md, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 100_000, trim?: false]

    attribute :files, {:array, :map}, public?: true, default: []

    attribute :skill, :struct,
      public?: true,
      constraints: [instance_of: MishkaAutomation.Skill]
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      public? true
      attribute_public? true
    end
  end

  @doc """
  The `SKILL.md` of a skill named `slug` that `applies` when a sentence says, with its `rules`. The
  sentence is quoted as YAML reads it, so a colon or a quote in it stays text.

      iex> MishkaAutomation.Library.SkillForm.skill_md("tone", "Any reply: \\"hello\\" too.", "Be kind.")
      "---\\nname: tone\\ndescription: \\"Any reply: \\\\\\"hello\\\\\\" too.\\"\\n---\\nBe kind."
  """
  @spec skill_md(String.t(), String.t(), String.t()) :: String.t()
  def skill_md(slug, applies, rules) do
    sentence = applies |> String.split() |> Enum.join(" ") |> JSON.encode!()
    "---\nname: #{slug}\ndescription: #{sentence}\n---\n#{rules}"
  end
end

defmodule MishkaAutomation.Library.SkillForm.Save do
  @moduledoc "Saves `MishkaAutomation.Library.SkillForm`: the skill with its first draft."

  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias MishkaAutomation.Library.{CategoryPicker, SkillFiles, SkillForm}
  alias MishkaAutomation.{Scope, Skill}

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    form = Map.merge(changeset.data, changeset.attributes)

    files =
      form.slug |> SkillForm.skill_md(form.applies, form.md) |> SkillFiles.folder(form.files)

    site_id = if Scope.master?(actor), do: form.site_id, else: actor.site_id

    with %{valid?: true} <- SkillFiles.check_skill_md(changeset, :md, files),
         {:ok, skill} <-
           Scope.create(
             Skill,
             :create,
             Map.merge(CategoryPicker.params(form.category), %{
               title: form.title,
               who: form.who,
               project_ids: SkillFiles.project_ids(form),
               files: files
             }),
             actor,
             site_id
           ) do
      {:ok, struct(changeset.resource, %{id: Ash.UUID.generate(), slug: form.slug, skill: skill})}
    else
      %Changeset{errors: errors} -> {:error, errors}
      {:error, error} -> {:error, error}
    end
  end
end
