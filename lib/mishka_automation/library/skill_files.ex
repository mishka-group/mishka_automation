# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Library.SkillFiles do
  @moduledoc """
  What the two forms of a skill share (#65, `MishkaAutomation.Library.SkillForm` and
  `SkillVersionForm`): a folder's files as the form's rows and back, and where a refusal is said.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Skills
  alias MishkaAutomationWeb.{FormState, Pickers}

  @doc "The categories of a skill as a form's options."
  @spec categories() :: [{String.t(), String.t()}]
  def categories do
    [
      {dgettext_noop("mishka_gervaz", "Writing"), "writing"},
      {dgettext_noop("mishka_gervaz", "Engineering"), "engineering"},
      {dgettext_noop("mishka_gervaz", "Support"), "support"}
    ]
  end

  @doc ~s(The choices of "Who may use it": every workflow of the site, those of some projects, or the person's own.)
  @spec who_options() :: [{String.t(), String.t()}]
  def who_options do
    [
      {dgettext_noop("mishka_gervaz", "Every project of this site"), "site"},
      {dgettext_noop("mishka_gervaz", "Only these projects"), "projects"},
      {dgettext_noop("mishka_gervaz", "Only workflows I own"), "owner"}
    ]
  end

  @doc "Whether the form's skill is one site's: a global one is for every workflow."
  @spec one_site?(map()) :: boolean()
  def one_site?(state), do: is_binary(Pickers.site_id(state))

  @doc ~s(Whether "Who may use it" names projects in the form, so their picker shows.)
  @spec names_projects?(map()) :: boolean()
  def names_projects?(state),
    do: one_site?(state) and to_string(FormState.value(state, :who, "site")) == "projects"

  @doc "The projects a `form` keeps the skill for: none unless it names projects."
  @spec project_ids(map()) :: [String.t()]
  def project_ids(%{who: "projects", project_ids: ids}), do: List.wrap(ids)
  def project_ids(_form), do: []

  @doc "The files beside `SKILL.md` of `files`, as the rows of a form's Other files."
  @spec rows([map()]) :: [map()]
  def rows(files),
    do:
      for(file <- files, file.path != "SKILL.md", do: %{"path" => file.path, "text" => file.text})

  @doc """
  The folder a form holds: `skill_md` and its rows of other files, line ends as `\\n` (a browser
  sends `\\r\\n`). A row with neither a path nor a text is left out.
  """
  @spec folder(String.t(), [map()] | nil) :: [%{path: String.t(), text: String.t()}]
  def folder(skill_md, rows) do
    others =
      for row <- rows || [],
          path = row |> value("path") |> String.trim(),
          text = value(row, "text"),
          path != "" or String.trim(text) != "",
          do: %{path: path, text: lines(text)}

    [%{path: "SKILL.md", text: lines(skill_md)} | others]
  end

  defp value(row, key), do: to_string(row[key] || row[String.to_existing_atom(key)] || "")
  defp lines(text), do: String.replace(text, "\r\n", "\n")

  @doc """
  Refuses `changeset` on `field` when the folder's `SKILL.md` alone does not fit
  (`MishkaAutomation.Skills.folder/1`), so the sentence stands under the text it is about; what the
  other files break is said on `:files` by the skill's own write.
  """
  @spec check_skill_md(Changeset.t(), atom(), [map()]) :: Changeset.t()
  def check_skill_md(changeset, field, [skill_md | _others]) do
    case Skills.folder(%{files: [skill_md]}) do
      {:ok, _folder} ->
        changeset

      {:error, sentences} ->
        Enum.reduce(sentences, changeset, &Changeset.add_error(&2, field: field, message: &1))
    end
  end
end
