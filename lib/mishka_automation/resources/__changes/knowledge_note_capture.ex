# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.KnowledgeNoteCapture do
  @moduledoc """
  What a `MishkaAutomation.KnowledgeNote :add` takes besides its text (#237):

    * `link` or `media_id`, "Add a note"'s A link and A file: the page or the file of the media
      library is read once through its capturing source (`MishkaAutomation.Knowledge.Capture.read/3`:
      a link through the CMS's guarded way out, a file through core's storage, up to 20 MB) when
      the note is saved, never while the form is checked; its text becomes the note's, and the
      note takes the source's kind, its source line and its tags beside the person's own. A later
      change of the page does not change the note. A note given its text keeps it as it is;
    * `again`: a link the memory keeps already (a note of the same page, as the person reads it)
      is refused with the kept note's title ("This memory keeps this link already, as …"), one
      read and no fetch, unless `again` is true, which keeps another copy. With no memory named
      it is the person's notebook that is looked at;
    * `hold`, a sentence: the note is kept waiting for a person (`:needs_approval`) with it, as a
      capture holds a note that looks private. A note the checks hold already keeps their
      sentence. `MishkaAutomation.Resources.Changes.KnowledgeNoteHeld` asks for it.

  The read happens before the transaction, so the add allows its filter policy to be checked on
  the row it wrote (`allow_post_action_authorization?`): the only thing a refused add did outside
  it was to read a page or a file, which writes nothing.

  With no text, no link and no file the add answers "Write the text.". The shape of a link or a
  file's id is checked at once ("A link starts with https:// and names a site.").
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Knowledge.Capture

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> fetched(source(changeset), context.actor)
    |> Changeset.before_action(&held/1)
  end

  defp source(changeset) do
    text = Changeset.get_argument(changeset, :text)
    link = Changeset.get_argument(changeset, :link)
    media_id = Changeset.get_argument(changeset, :media_id)

    cond do
      is_binary(text) and String.trim(text) != "" -> :text
      is_binary(link) and String.trim(link) != "" -> {"link", %{url: link}, :link}
      is_binary(media_id) -> {"file", %{media_id: media_id}, :media_id}
      true -> :none
    end
  end

  defp fetched(changeset, :text, _actor), do: changeset

  defp fetched(changeset, :none, _actor),
    do: Changeset.add_error(changeset, field: :text, message: gettext("Write the text."))

  defp fetched(changeset, {key, input, field}, actor) do
    case Capture.checked(key, input) do
      {:ok, _source} ->
        Changeset.before_transaction(changeset, &read(&1, key, input, field, actor))

      {:error, sentence} ->
        Changeset.add_error(changeset, field: field, message: sentence)
    end
  end

  defp read(changeset, key, input, field, actor) do
    site_id = changeset.tenant || Changeset.get_attribute(changeset, :site_id)

    case kept(changeset, key, input, actor, site_id) do
      nil -> fetch(changeset, key, input, field, actor, site_id)
      note -> Changeset.add_error(changeset, field: :link, message: kept_sentence(note))
    end
  end

  # A link the memory keeps already is said, with the note's title, before it is fetched again;
  # `again` keeps another copy.
  defp kept(changeset, "link", %{url: url}, actor, site_id) do
    case {Changeset.get_argument(changeset, :again),
          Changeset.get_attribute(changeset, :memory_id)} do
      {true, _memory_id} -> nil
      {_again, nil} -> Capture.kept_link(url, actor, site_id, :notebook)
      {_again, memory_id} -> Capture.kept_link(url, actor, site_id, {:memory, memory_id})
    end
  end

  defp kept(_changeset, _key, _input, _actor, _site_id), do: nil

  defp kept_sentence(note),
    do:
      gettext(
        "This memory keeps this link already, as \"{$title}\". Open it from Notes, or turn on Keep another copy to save it again.",
        title: note.title
      )

  defp fetch(changeset, key, input, field, actor, site_id) do
    case Capture.read(key, input, %{actor: actor, site_id: site_id}) do
      {:ok, read} ->
        tags = Changeset.get_attribute(changeset, :tags) || []

        changeset
        |> Changeset.set_context(%{left_out: read.left_out, dated_on: read.dated_on})
        |> Changeset.force_set_argument(:text, read.text)
        |> Changeset.put_context(:from_outside, read.words == :outside)
        |> Changeset.force_change_attribute(:kind, read.kind)
        |> Changeset.force_change_attribute(:tags, Enum.take(Enum.uniq(tags ++ read.tags), 30))
        |> keep_unless_given(:source, read.source && String.slice(read.source, 0, 300))
        |> keep_unless_given(:language, read.language)

      {:error, sentence} ->
        Changeset.add_error(changeset, field: field, message: sentence)
    end
  end

  defp keep_unless_given(changeset, field, value) do
    case Changeset.get_attribute(changeset, field) do
      nil -> Changeset.force_change_attribute(changeset, field, value)
      _given -> changeset
    end
  end

  defp held(%{valid?: false} = changeset), do: changeset

  defp held(changeset) do
    case {Changeset.get_argument(changeset, :hold), Changeset.get_attribute(changeset, :state)} do
      {sentence, state} when is_binary(sentence) and state != :needs_approval ->
        changeset
        |> AshStateMachine.transition_state(:needs_approval)
        |> Changeset.force_change_attribute(:held_reason, sentence)

      _kept ->
        changeset
    end
  end
end
