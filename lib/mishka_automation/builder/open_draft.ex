# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.OpenDraft do
  @moduledoc """
  The draft row of the page an assistant answers on (#412): what a publish takes the title, the
  description and the share picture from, beside the tree the editor holds.

  The page editor makes the row with the first change of a sitting, so a page nobody changed yet has
  none: `of/5` with `:write` makes it, named as the editor names one, and the editor's session takes it
  for its own. It runs where the page is open, by the builder's own rules for an ask
  (`MishkaCmsBuilder.Assistant.standing_on/4`), and in the session's turn, so it never meets a write of
  the editor half-way.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Builder.Door
  alias MishkaCmsBuilder.{Assistant, EditorSession}
  alias MishkaCmsBuilder.EditorSession.Keeper
  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.Authoring.{Drafts, Section}

  @typedoc "`:read` answers the draft, or the page itself while it has none; `:write` always a draft."
  @type why :: :read | :write

  @doc """
  The draft of the document `id` of the editor `kind` that the page of `ask` writes, as `person`, or
  why not.
  """
  @spec of(why(), String.t(), String.t(), String.t(), map()) ::
          {:ok, struct()} | {:error, String.t()}
  def of(why, ask, kind, id, person) do
    over = {:error, Door.over()}

    # The page that asked is open on one node, this one first.
    Enum.reduce_while([node() | Node.list()], over, fn node, _over ->
      case on(node, [why, ask, kind, id, person]) do
        ^over -> {:cont, over}
        {:badrpc, _reason} -> {:cont, over}
        answer -> {:halt, answer}
      end
    end)
  end

  defp on(node, args) when node == node(), do: apply(__MODULE__, :here, args)
  defp on(node, args), do: :rpc.call(node, __MODULE__, :here, args)

  @doc false
  @spec here(why(), String.t(), String.t(), String.t(), map()) ::
          {:ok, struct()} | {:error, String.t()}
  def here(why, ask, kind, id, person) do
    with true <- Door.there?() || {:error, Door.gone()},
         {:ok, _asked, %{token: token}} <- Assistant.standing_on(ask, kind, id, person) do
      Keeper.turn(token, fn -> kept(why, EditorSession.fetch(token), kind, id, person) end)
    end
  end

  defp kept(_why, :error, _kind, _id, _person), do: {:error, Door.over()}

  defp kept(why, {:ok, %{draft_id: draft_id} = session}, kind, id, person) do
    with "" <> draft_id <- draft_id,
         {:ok, draft} <- Drafts.get(kind, draft_id, person) do
      {:ok, draft}
    else
      _none -> none(why, session, kind, id, person)
    end
  end

  defp none(:read, _session, kind, id, person), do: record(kind, id, person)

  defp none(:write, session, kind, id, person) do
    label = plain("default", gettext_noop("Draft · {$time}"), time: now())

    with {:ok, record} <- record(kind, id, person),
         {:ok, draft} <- Keeper.write_draft(session, kind, record, person, label, person.id),
         {:ok, _session} <-
           EditorSession.mark_saved(session.token,
             stage: :draft,
             draft_id: draft.id,
             draft_label: draft.label,
             as_of: session.revision
           ) do
      {:ok, draft}
    else
      {:error, sentence} when is_binary(sentence) -> {:error, sentence}
      _not_written -> {:error, unwritten()}
    end
  end

  defp now, do: Localized.datetime(DateTime.utc_now(), :yMMMdHm)

  defp record(kind, id, person) do
    resource = Section.resource(kind)

    with {:ok, opts} <- Section.read_opts(resource, person),
         {:ok, record} <- Ash.get(resource, id, opts) do
      {:ok, record}
    else
      _gone_or_refused -> {:error, gettext("This is not something you may change here.")}
    end
  end

  @doc "Why a draft was not written."
  @spec unwritten() :: String.t()
  def unwritten,
    do: gettext("The draft could not be written, so nothing was changed.")
end
