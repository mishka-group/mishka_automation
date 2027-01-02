# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.OtherDocument do
  @moduledoc """
  Another page or a layout of the site, changed by the assistant of the page editor while the person looks
  at the page they asked on (#412): a menu stands in the layout, and a link may be wanted on a second page.

  It is changed in a draft of its own, as the person who asks and by their own right to open that editor,
  through the same edits and the same checks as the open page: `on/5` opens an ask on the record as a page
  of the editor does (`MishkaCmsBuilder.Assistant.ask/3`), and `keep/5` writes what an edit made into the
  draft. The live record stays as it is until a person publishes that draft.

    * **Which draft:** the newest one an answer of the same talk made for it, while it is there, so a second
      message goes on with the first. Else a new one. Another draft of a person is never written.
    * **Which session:** the one that writes that draft, so a person who has it open sees the change arrive;
      else one of the answer's own, in no person's name, so no editor opens on it by itself. The ids an
      element has hold as long as the session, so it stays until the answer ends (`closed/1`).
    * **A component** that is there stands on many pages and its editor keeps no draft, so it is not changed
      from here, nor is an error page.

  The answer keeps each draft in `drafts`, with its name and what stood there before, for the talk's link and
  its "Take it back" (`take_back/3`): a draft the answer made is thrown away, one that was there before gets
  its old content back, and one that was changed since stays.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.AssistantMessage
  alias MishkaAutomation.Builder.{Door, OpenDraft, Subject}
  alias MishkaCmsBuilder.{Assistant, EditorSession}
  alias MishkaCmsBuilder.EditorSession.Keeper
  alias MishkaCmsBuilder.States.EditorSessionState
  alias MishkaCmsCore.Runtime.Authoring.{Drafts, Section}
  alias MishkaGervaz.Messages

  @kinds ~w(page layout)
  # The messages of the talk a draft is taken from again.
  @talk 20

  @doc "Whether the record a call names is another than the one the answer was asked on."
  @spec other?(map(), AssistantMessage.t()) :: boolean()
  def other?(%{source: kind, id: id}, %{document_kind: open, document_id: open_id}),
    do: Section.normalize(to_string(kind)) != open or id != open_id

  def other?(_no_record, _answer), do: false

  @doc """
  Calls `work` with the record `id` of the editor `kind` as a subject, opened for `person` beside the page
  of `answer`, and with an ask on it, which ends with the call. The subject holds the session's `token` and
  the `draft` it writes, nil while there is none.
  """
  @spec on(String.t() | atom(), String.t(), AssistantMessage.t(), map(), (map(), String.t() ->
                                                                            result)) ::
          result | {:error, String.t()}
        when result: term()
  def on(kind, id, %{site_id: site_id} = answer, person, work) do
    kind = Section.normalize(to_string(kind))

    with :ok <- changeable(kind),
         {:ok, %{site_id: ^site_id} = subject} <- Subject.open(kind, id, person) do
      # The builder keeps one page a process, so the ask has a process of its own.
      fn -> asked(subject, answer, person, work) end
      |> Messages.in_caller_locale()
      |> Task.async()
      |> Task.await(:infinity)
    else
      {:ok, _of_another_site} -> {:error, gettext("That is not on this site.")}
      {:error, sentence} -> {:error, sentence}
    end
  end

  defp changeable(kind) when kind in @kinds, do: :ok

  defp changeable("component"),
    do:
      {:error,
       gettext(
         "A component that is there is not changed from here, as it may stand on many pages. Say its name, and that a person changes it in its own editor."
       )}

  defp changeable(_kind),
    do: {:error, gettext("Only pages and layouts are changed from here.")}

  defp asked(subject, answer, person, work) do
    draft = draft(subject, answer, person)

    with {:ok, %{token: token}} <- session(subject, draft, answer),
         {:ok, draft} <- as_it_stands(token, subject, draft, person),
         :ok <- Assistant.seat(token, person),
         {:ok, ask} <- Door.open(token, Door.key(), person) do
      subject |> Map.merge(%{token: token, draft: draft}) |> work.(ask)
    end
  end

  defp session(%{kind: kind, id: id} = subject, draft, answer) do
    with :error <- writing(kind, id, draft),
         :error <- own(answer, subject, draft) do
      EditorSession.open(%{
        token: token(answer, kind, id),
        section: Section.to_underscored(kind),
        resource_id: id,
        site_id: subject.site_id,
        draft_id: draft && draft.id,
        draft_label: draft && draft.label,
        template: Section.template(kind, draft || subject.record, []),
        language: Map.get(subject.record, :language)
      })
    end
  end

  defp writing(_kind, _id, nil), do: :error

  defp writing(kind, id, %{id: draft_id}),
    do: EditorSessionState.on_draft(Section.to_underscored(kind), id, draft_id, nil)

  # One whose draft was published or thrown away since starts again from the record.
  defp own(answer, %{kind: kind, id: id}, draft) do
    writes = draft && draft.id

    case EditorSession.fetch(token(answer, kind, id)) do
      {:ok, %{draft_id: ^writes} = session} ->
        {:ok, session}

      _none_or_another ->
        :error
    end
  end

  # The same for each call of an answer, and nobody else's to guess: the answer's ask is a secret.
  defp token(%{ask: ask}, kind, id) do
    :sha256
    |> :crypto.hash([ask, kind, id])
    |> binary_part(0, 20)
    |> Base.encode32(case: :lower, padding: false)
  end

  # What a person typed there and the editor did not write yet is theirs, and stays at a "Take it back".
  defp as_it_stands(_token, _subject, nil, _person), do: {:ok, nil}

  defp as_it_stands(token, subject, draft, person) do
    case Keeper.keep(token, &write(&1, subject, person)) do
      {:clean, _session} -> {:ok, draft}
      {:ok, draft, _session} -> {:ok, draft}
      refused -> {:error, why(refused)}
    end
  end

  defp write(session, %{kind: kind, record: record}, person),
    do: Keeper.write_draft(session, kind, record, person, OpenDraft.label(), person.id)

  defp why({:error, sentence}) when is_binary(sentence), do: sentence
  defp why(_refused), do: OpenDraft.unwritten()

  defp draft(%{kind: kind, id: id}, answer, person) do
    with %{"draft_id" => draft_id} <- answer |> drafts() |> Enum.find(&(&1["id"] == id)),
         {:ok, %{applied_at: nil} = draft} <- Drafts.get(kind, draft_id, person) do
      draft
    else
      _none_or_gone -> nil
    end
  end

  # The drafts of other records the talk made, the newest first.
  defp drafts(%{document_kind: kind, document_id: id, site_id: site_id}) do
    AssistantMessage
    |> Ash.Query.for_read(:of_document, %{document_kind: kind, document_id: id},
      tenant: site_id,
      authorize?: false
    )
    |> Ash.Query.select([:drafts])
    |> Ash.Query.limit(@talk)
    |> Ash.read!(page: false)
    |> Enum.flat_map(& &1.drafts)
    |> Enum.filter(&(another?(&1) and &1["taken_back"] != true))
  end

  @doc "Whether `entry`, one of an answer's `drafts`, is of another record than the one it was asked on."
  @spec another?(map()) :: boolean()
  def another?(entry), do: is_binary(entry["name"])

  @doc """
  Writes what the session of `subject` holds into its draft as `person`, and keeps on `answer` the sentences
  `lines` with that draft and what stood in it before.
  """
  @spec keep(map(), AssistantMessage.t(), map(), [String.t()]) :: :ok | {:error, String.t()}
  def keep(%{draft: was} = subject, answer, person, lines) do
    case Keeper.keep(subject.token, &write(&1, subject, person)) do
      {:ok, draft, _session} ->
        kept(subject, answer, lines, was, draft)

      # The editor of a person who has it open was faster.
      {:clean, %{draft_id: "" <> draft_id}} ->
        with {:ok, draft} <- Drafts.get(subject.kind, draft_id, person),
             do: kept(subject, answer, lines, was, draft)

      refused ->
        {:error, why(refused)}
    end
  end

  defp kept(%{kind: kind, id: id, name: name}, answer, lines, was, draft) do
    _message =
      written(answer, :drafted, %{
        changed: Enum.map(lines, &there(&1, kind, name)),
        draft: %{
          "kind" => kind,
          "id" => id,
          "name" => name,
          "draft_id" => draft.id,
          "before" => if(was, do: content(was), else: %{}),
          "after" => %{"mark" => mark(draft)}
        }
      })

    :ok
  end

  defp there(line, "layout", name),
    do:
      plain("default", gettext_noop("In the layout \"{$name}\": {$change}"),
        name: name,
        change: line
      )

  defp there(line, _page, name),
    do:
      plain("default", gettext_noop("On the page \"{$name}\": {$change}"),
        name: name,
        change: line
      )

  defp content(draft), do: %{"template" => draft.template, "element_css" => draft.element_css}

  # Two drafts hold the same when their marks are equal.
  defp mark(draft) do
    css = draft.element_css |> Kernel.||(%{}) |> Enum.sort()

    :sha256
    |> :crypto.hash(:erlang.term_to_binary({draft.template, css}))
    |> Base.encode16(case: :lower)
  end

  defp written(message, action, params) do
    message
    |> Ash.Changeset.for_update(action, params, tenant: message.site_id, authorize?: false)
    |> Ash.update!()
  end

  @doc "Closes the sessions the answer `message` opened for the records it changed, once it has ended."
  @spec closed(AssistantMessage.t()) :: :ok
  def closed(%{ask: "" <> _ask, drafts: drafts} = message) do
    for %{"kind" => kind, "id" => id} = entry <- drafts,
        another?(entry),
        do: EditorSession.close(token(message, kind, id))

    :ok
  end

  def closed(_never_asked), do: :ok

  @doc """
  Takes back what the answer `message` made in the draft `draft_id`, as `person`: the draft is thrown away
  when the answer made it, else its old content comes back, in an editor that has it open too. One that was
  changed since stays, with a sentence.
  """
  @spec take_back(AssistantMessage.t(), String.t(), map()) :: :ok | {:error, String.t()}
  def take_back(%{drafts: drafts} = message, draft_id, person) do
    entry = Enum.find(drafts, &(&1["draft_id"] == draft_id and &1["taken_back"] != true))

    with %{"kind" => kind, "id" => id, "before" => before, "after" => %{"mark" => left}} <- entry,
         {:ok, %{applied_at: nil} = draft} <- Drafts.get(kind, draft_id, person),
         {:mark, ^left} <- {:mark, mark(draft)},
         {:ok, %{record: record}} <- Subject.open(kind, id, person),
         :ok <- back(before, kind, record, draft, person) do
      _message = written(message, :draft_back, %{draft_id: draft_id})
      :ok
    else
      {:mark, _another} -> {:error, OpenDraft.changed_since()}
      {:error, sentence} when is_binary(sentence) -> {:error, sentence}
      _gone -> {:error, OpenDraft.gone()}
    end
  end

  defp back(none, kind, _record, draft, person) when none == %{} do
    case Drafts.discard(kind, draft.id, person) do
      :ok -> :ok
      _refused -> {:error, OpenDraft.unwritten()}
    end
  end

  defp back(%{"template" => heex} = before, kind, record, draft, person) do
    css = before["element_css"] || %{}

    with {:ok, draft} <-
           Drafts.autosave(kind, record, heex, person, draft.id, draft.label, nil,
             element_css: css
           ),
         {:ok, _session} <- shown(writing(kind, record.id, draft), draft, heex) do
      :ok
    else
      _refused -> {:error, OpenDraft.unwritten()}
    end
  end

  defp shown({:ok, %{token: token}}, draft, heex),
    do: EditorSession.edit_draft(token, draft, heex)

  defp shown(:error, _draft, _heex), do: {:ok, nil}
end
