# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.PageDetails do
  @moduledoc """
  The title, the description and the share picture of the page a person has open, for the assistant of
  the page editor (#412, the hub's `page.details`): `run/2` reads or writes them, `take_back/3` puts
  back what stood there.

  They are not in the document the editor holds but in the page's draft
  (`MishkaAutomation.Builder.OpenDraft`), written there as the person who asks and under their own
  rights. A visitor sees none of it before a person publishes.

    * The **title** names the page. When the page has a title of its own for search engines and the
      browser's tab (its SEO tab), that one is changed with it, else nobody would see the new one.
    * The **share picture** is one of the media library, named `media:<id>` as in an edit
      (`MishkaAutomation.Builder.Pictures`): our code writes its address, as the SEO tab's own picker does.

  What it made is kept on the answer: a sentence for each in `changed`, and in `drafts` what stood there
  before, for the talk's "Take it back". That takes back only what still is as the assistant left it.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.{AssistantMessage, Scope}
  alias MishkaAutomation.Builder.{Door, OpenDraft, Pictures, Refused}
  alias MishkaAutomation.Hub.Error
  alias MishkaCmsCore.Runtime.Authoring.Drafts
  alias MishkaCmsCore.Runtime.Seo

  @tool "page.details"
  @share "og:image"
  @fields %{"title" => :title, "description" => :description, "seo_tags" => :seo_tags}
  @unseen "Nobody outside sees it before a person publishes the page."

  @doc "The hub's tool that reads and writes them."
  @spec tool() :: String.t()
  def tool, do: @tool

  @doc """
  Writes what `given` names of `title`, `description` and `picture` into the draft of the page the run of
  `ctx` answers on, and answers how they stand; with none of them it only reads. `ctx` holds the `:actor`,
  the `:site_id` and the run's `:origin`.
  """
  @spec run(map(), map()) :: {:ok, map()} | {:error, Exception.t()}
  def run(given, %{actor: person, site_id: site_id, origin: origin} = ctx) do
    given =
      for {key, "" <> text} <- given,
          text = String.trim(text),
          text != "",
          into: %{},
          do: {key, text}

    case AssistantMessage.on_a_page(origin[:run_id], site_id) do
      %{document_kind: "page"} = answer when given == %{} -> read(answer, person)
      %{document_kind: "page"} = answer -> answer |> written(given, ctx) |> told(answer)
      %{} -> {:error, refusal(no_page())}
      nil -> {:error, refusal(Door.over())}
    end
  end

  defp no_page,
    do: gettext("Only a page has a title, a description and a share picture of its own.")

  defp read(answer, person) do
    case draft(:read, answer, person) do
      {:ok, record} -> {:ok, stands(record)}
      {:error, sentence} -> {:error, refusal(sentence)}
    end
  end

  defp draft(why, %{ask: ask, document_kind: kind, document_id: id}, person),
    do: OpenDraft.of(why, ask, kind, id, person)

  defp stands(record) do
    %{
      title: record.title,
      description: record.description,
      share_picture: record |> tags() |> Seo.tag_value(@share),
      note: @unseen
    }
  end

  defp written(answer, given, %{actor: person} = ctx) do
    with {:ok, picture} <- picture(given[:picture], ctx),
         {:ok, draft} <- draft(:write, answer, person),
         wanted = wanted(given, picture, draft),
         {:ok, moved} <- moved(draft, wanted),
         {:ok, saved} <- Scope.update(draft, :update, moved, person) do
      noted(answer, lines(given, picture, moved), draft, moved)
      {:ok, stands(saved)}
    end
  end

  # An id of the library, never an address.
  defp picture(nil, _ctx), do: {:ok, nil}

  defp picture(named, ctx), do: Pictures.named(named, ctx)

  defp wanted(given, picture, draft) do
    tags = tags(draft)

    %{
      title: given[:title],
      description: given[:description],
      seo_tags: tags |> titled(given[:title]) |> shared(picture) |> plain_tags()
    }
    |> Map.reject(fn {_field, value} -> is_nil(value) end)
  end

  # One that is made of variables ("{{page.title}} · Shop") follows the new title by itself.
  defp titled(tags, title) do
    case title && Seo.tag_value(tags, "title") do
      nil -> tags
      own -> if own =~ "{{", do: tags, else: put(tags, "title", title)
    end
  end

  defp shared(tags, nil), do: tags
  defp shared(tags, media), do: put(tags, @share, media.relative_path)

  defp put(tags, id, value) do
    entry = Enum.find(Seo.catalog(), &(&1.id == id))
    Seo.put_tag(tags, Seo.stored_tag(entry.tag, entry.attrs, value))
  end

  defp tags(record), do: Seo.stored_tags(record.seo_tags)

  # As the page editor stores them, and as they come back from an answer's own JSON.
  defp plain_tags(tags),
    do: for(tag <- tags, do: %{"tag" => tag.tag, "attrs" => tag.attrs, "content" => tag.content})

  defp moved(draft, wanted) do
    case Map.reject(wanted, fn {field, value} -> stood(draft, field) == value end) do
      none when none == %{} -> {:error, gettext("It stands so already, so nothing was changed.")}
      moved -> {:ok, moved}
    end
  end

  defp stood(draft, :seo_tags), do: draft |> tags() |> plain_tags()
  defp stood(draft, field), do: Map.fetch!(draft, field)

  defp lines(given, picture, moved) do
    [
      moved[:title] &&
        line(gettext_noop("Set the title of the page to \"{$title}\"."), title: given[:title]),
      moved[:description] &&
        line(gettext_noop("Set the description of the page to \"{$text}\"."),
          text: given[:description]
        ),
      picture && moved[:seo_tags] &&
        line(gettext_noop("Set the share picture of the page to \"{$picture}\"."),
          picture: Pictures.alt(picture)
        )
    ]
    |> Enum.filter(&is_binary/1)
  end

  defp line(said, bindings), do: plain("default", said, bindings)

  defp noted(answer, lines, draft, moved) do
    write(answer, :drafted, %{
      changed: lines,
      draft: %{
        "kind" => "page",
        "id" => answer.document_id,
        "draft_id" => draft.id,
        "before" =>
          Map.new(moved, fn {field, _new} -> {to_string(field), stood(draft, field)} end),
        "after" => Map.new(moved, fn {field, value} -> {to_string(field), value} end)
      }
    })
  end

  defp write(answer, action, params) do
    answer
    |> Ash.Changeset.for_update(action, params, tenant: answer.site_id, authorize?: false)
    |> Ash.update!()
  end

  defp told({:ok, stands}, _answer), do: {:ok, stands}

  defp told({:error, error}, answer) do
    why = if is_binary(error), do: error, else: Error.own_words(error) || OpenDraft.unwritten()

    write(answer, :refused, %{
      tried: [plain("default", gettext_noop("The details of the page"), []), why]
    })

    {:error, refusal(why)}
  end

  # A sentence alone would reach the model as an unexpected error.
  defp refusal(sentence), do: Refused.exception(sentence: sentence)

  ## Taking back

  @doc """
  Puts back what stood in the draft `draft_id` before the answer `message` wrote there, as `person`: each
  field that still is as the answer left it. `{:error, sentence}` when the draft is gone or a person
  changed all of it since.
  """
  @spec take_back(AssistantMessage.t(), String.t(), map()) :: :ok | {:error, String.t()}
  def take_back(%{drafts: drafts} = message, draft_id, person) do
    entry = Enum.find(drafts, &(&1["draft_id"] == draft_id and &1["taken_back"] != true))

    with %{"kind" => kind, "before" => before, "after" => left} <- entry,
         {:ok, %{applied_at: nil} = draft} <- Drafts.get(kind, draft_id, person),
         {:ok, back} <- still(draft, before, left),
         {:ok, _draft} <- Scope.update(draft, :update, back, person) do
      write(message, :draft_back, %{draft_id: draft_id})
      :ok
    else
      {:error, sentence} when is_binary(sentence) ->
        {:error, sentence}

      _gone ->
        {:error, OpenDraft.gone()}
    end
  end

  defp still(draft, before, left) do
    back =
      for {name, value} <- left,
          field = @fields[name],
          stood(draft, field) == value,
          into: %{},
          do: {field, before[name]}

    case back do
      none when none == %{} ->
        {:error, OpenDraft.changed_since()}

      back ->
        {:ok, back}
    end
  end
end
