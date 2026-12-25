# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Order do
  @moduledoc """
  What the site tells this machine to do with work it has. An order with an `id` comes again until
  the site hears that id in `done`, so it is carried out once and named there while it still comes.

  | Order | For |
  |---|---|
  | `stop` | the agent of a `task` and `attempt`, or with a `round` the checks of it; `why` is told |
  | `restart` | the program of that agent, or of every one when no task is named |
  | `push` | has an `id` and sealed `work`, opened as every work is (`MishkaRunner.Envelope.open/4`): what goes to the code host (`MishkaRunner.Push`) |

  `test/fixtures/coding/orders.json` holds one of each kind the site made.
  """

  alias MishkaRunner.Shape

  @fields [
    id: {:maybe, :word},
    order: ["stop", "restart", "push"],
    task: {:maybe, :id},
    attempt: {:maybe, :count},
    round: {:maybe, :count},
    why: {:maybe, :text},
    work: {:maybe, {:map, [body: :text, signature: :text]}}
  ]

  @enforce_keys Keyword.keys(@fields)
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          id: String.t() | nil,
          order: String.t(),
          task: String.t() | nil,
          attempt: pos_integer() | nil,
          round: pos_integer() | nil,
          why: String.t() | nil,
          work: %{body: String.t(), signature: String.t()} | nil
        }

  @doc "The order `given` is, or `:error` when it is none this program knows."
  @spec read(term()) :: {:ok, t()} | :error
  def read(given) do
    with {:ok, fields} <- Shape.read(given, @fields),
         true <- whole?(fields) do
      {:ok, struct!(__MODULE__, fields)}
    else
      _wrong -> :error
    end
  end

  defp whole?(%{order: "restart", task: nil}), do: true
  defp whole?(%{order: "push", id: id, work: work}), do: id != nil and work != nil
  defp whole?(%{task: task, attempt: attempt}), do: is_binary(task) and is_integer(attempt)
end
