# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Door do
  @moduledoc """
  The builder's door for the site's assistant (`MishkaCmsBuilder.Assistant`): the page of the person
  who asked opens an ask (`open/3`), and a run changes the draft through it with `run/4`, on the node
  that holds the page. mishka_cms_builder is an optional dependency, so a site without it has no
  assistant (`there?/0`): every call is refused with a sentence that says so.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Builder.WorkflowKind
  alias MishkaCmsBuilder.{Assistant, DocumentSession, Hold}

  @key "automation"

  @doc "The key the site's assistant is installed under in the builder (`MishkaCmsBuilder.Assistant`)."
  @spec key() :: String.t()
  def key, do: @key

  @doc "Whether mishka_cms_builder is installed."
  @spec there?() :: boolean()
  def there?, do: Code.ensure_loaded?(Assistant)

  @doc "Why there is no assistant on a site without the builder."
  @spec gone() :: String.t()
  def gone,
    do:
      gettext(
        "The assistant works in the workflow builder, and mishka_cms_builder is not installed here."
      )

  @doc """
  Whether the page that calls holds the document of `token`: `{:error, sentence}` says why it only
  watches (`MishkaCmsBuilder.DocumentSession.locked/2`).
  """
  @spec holds(String.t()) :: :ok | {:error, String.t()}
  def holds(token) do
    case there?() && DocumentSession.locked(token) do
      "" <> sentence -> {:error, sentence}
      _none -> :ok
    end
  end

  @doc "Opens an ask of the assistant `key` for `person`, whose page is the calling process (`MishkaCmsBuilder.Assistant.ask/3`)."
  @spec open(String.t(), String.t(), map()) :: {:ok, String.t()} | {:error, String.t()}
  def open(token, key, person), do: through(fn -> Assistant.ask(token, key, person) end)

  @doc "Ends an ask, called by the page that opened it (`MishkaCmsBuilder.Assistant.done/1`)."
  @spec close(String.t()) :: :ok
  def close(ask) do
    _done = through(fn -> Assistant.done(ask) end)
    :ok
  end

  @doc "Runs an action of `MishkaCmsBuilder.AgentKindDocument` for `ask` (`MishkaCmsBuilder.Assistant.run/4`)."
  @spec run(String.t(), atom(), map(), keyword()) :: {:ok, term()} | {:error, term()}
  def run(ask, action, args, opts), do: through(fn -> Assistant.run(ask, action, args, opts) end)

  @doc "The builder's sentence for an ask that is over (`MishkaCmsBuilder.Assistant.over/0`)."
  @spec over() :: String.t()
  def over, do: if(there?(), do: Assistant.over(), else: gone())

  @doc """
  Who holds the draft of the workflow `id` in an editor of this node now, by the id of the person, or
  nil: the page an ask was made on lost it to them.
  """
  @spec held_by(String.t()) :: String.t() | nil
  def held_by(id) do
    case there?() and Hold.holder(WorkflowKind.key(), id) do
      {_page, %{actor_id: person_id}} -> person_id
      _nobody -> nil
    end
  end

  defp through(call) do
    case there?() do
      true -> call.()
      false -> {:error, gone()}
    end
  end
end
