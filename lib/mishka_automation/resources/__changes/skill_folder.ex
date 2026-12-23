# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.SkillFolder do
  @moduledoc """
  Writes a skill's folder (#262) as a new draft version of a `MishkaAutomation.Skill`, for its
  `:create`, `:master_create`, `:new_version` and `:master_new_version`.

  The `files` argument is checked as one folder (`MishkaAutomation.Skills.folder/1`: one
  `SKILL.md` whose front matter fits, at most 20 files and 200 KB, no path that leaves the folder).
  A new skill takes its `slug` and `summary` from `SKILL.md` and its title from it unless given,
  and its name must be free on its site, with the global skills and the plugins'
  (`MishkaAutomation.Skills.free?/2`; the identity holds a name once a scope). A new version keeps
  its skill's name, takes the next number, and leaves the live version and the skill's summary
  as they are until it goes live (`MishkaAutomation.Resources.Changes.SkillGoLive`). A draft that
  waits is written over, and the new one takes its number, only by a writer who names it in `opened`,
  the version they started from: without it the sentence says which draft waits, and a newer one
  saved meanwhile refuses it, so nobody's text is lost. The version
  and its files are written through the skill's `:versions`, in the action's transaction, with
  the actor as its writer.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.SkillDraftDiscarded
  alias MishkaAutomation.Skills

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> attrs()
    |> Skills.folder()
    |> case do
      {:ok, folder} ->
        written(changeset, folder, context.actor)

      {:error, sentences} ->
        Enum.reduce(sentences, changeset, &Changeset.add_error(&2, field: :files, message: &1))
    end
  end

  defp attrs(changeset) do
    %{
      title: Changeset.get_attribute(changeset, :title),
      category: changeset |> Changeset.get_attribute(:category) |> category(),
      files: changeset |> Changeset.get_argument(:files) |> List.wrap()
    }
  end

  defp category(nil), do: "writing"
  defp category(category), do: to_string(category)

  defp written(%{action_type: :create} = changeset, folder, actor) do
    # A person's own create names its site by the tenant alone, a master's by `site_id`.
    site_id = Changeset.get_attribute(changeset, :site_id) || changeset.to_tenant

    changeset
    |> Changeset.force_change_attributes(%{
      slug: folder.slug,
      summary: folder.summary,
      title: folder.title
    })
    |> then(fn named ->
      case Skills.free?(folder.slug, site_id) do
        true ->
          versioned(named, folder, 1, nil, actor)

        false ->
          Changeset.add_error(named,
            field: :slug,
            message: gettext("A skill with this folder name exists.")
          )
      end
    end)
  end

  defp written(%{data: skill} = changeset, %{slug: slug} = folder, actor)
       when slug == skill.slug do
    versions =
      skill
      |> Ash.load!(:versions, authorize?: false)
      |> Map.get(:versions)

    drafts = Enum.filter(versions, &(&1.state == :draft))

    changeset
    |> still_newest(versions)
    |> SkillDraftDiscarded.discard(drafts)
    |> versioned(
      folder,
      next(versions -- drafts),
      Changeset.get_argument(changeset, :note),
      actor
    )
  end

  defp written(%{data: skill} = changeset, folder, _actor),
    do:
      Changeset.add_error(changeset,
        field: :files,
        message:
          gettext("This SKILL.md names the skill {$name}; this skill is {$slug}.",
            name: folder.slug,
            slug: skill.slug
          )
      )

  defp next(versions),
    do: versions |> Enum.map(& &1.number) |> Enum.max(fn -> 0 end) |> Kernel.+(1)

  # The versions come newest first. A writer who names no version they started from, such as an
  # agent, is told of the draft that waits, so nobody's draft is written over without a word.
  defp still_newest(changeset, versions) do
    opened = Changeset.get_argument(changeset, :opened)

    case versions do
      [%{state: :draft} = draft | _older] when is_nil(opened) ->
        refuse(
          changeset,
          gettext(
            "Version {$number} is a draft that waits. To write over it, send its id {$id} as the version you opened, or discard it first.",
            number: draft.number,
            id: draft.id
          )
        )

      [%{id: newest, number: number} | _older] when is_binary(opened) and newest != opened ->
        refuse(
          changeset,
          gettext(
            "Version {$number} was saved since you opened this. Copy what you wrote, then open the form again.",
            number: number
          )
        )

      _same ->
        changeset
    end
  end

  defp refuse(changeset, sentence),
    do: Changeset.add_error(changeset, field: :files, message: sentence)

  defp versioned(changeset, folder, number, note, actor) do
    version = %{
      number: number,
      description: folder.summary,
      note: note,
      by_id: actor && Map.get(actor, :id),
      files: Enum.map(folder.files, &Map.take(&1, [:path, :kind, :text, :tokens]))
    }

    Changeset.manage_relationship(changeset, :versions, [version],
      type: :create,
      on_no_match: {:create, :write}
    )
  end
end
