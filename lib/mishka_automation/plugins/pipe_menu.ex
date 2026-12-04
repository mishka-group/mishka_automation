# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Plugins.PipeMenu do
  @moduledoc """
  The workflow builder's right-press menu on a pipe, on the builder's `builder:context:actions`
  registry: one item per pipe kind ("Make it a condition", "Make it the success path", "Make it
  the failure path", "Make it always"), for the workflow kind only and on an `:edge` only. Its
  `run` makes the pressed pipe that kind as one undo step
  (`MishkaAutomationWeb.Builder.Document.convert/5`), or says the kind's sentence when the pipe
  cannot be it where it stands. The item of the kind the pipe already is changes nothing and says
  so, with no History row. A loop is made with "Add a loop" and stays one, so the menu offers no
  loop.

  An extension's kind on `automation:pipe_kinds` gets its item too. Its `run` is `run/1`, which
  reads the pressed item's key (`pipe_kind:<key>`) from the payload's `action`.
  """
  use MishkaInstaller.Event.Hook, event: "builder:context:actions", initial: %{priority: 50}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Plugins
  alias MishkaAutomationWeb.Builder.{Document, WorkflowKind}
  alias MishkaCmsCore.Builder.Descriptor

  @core ~w(always condition success failure)

  @impl true
  def call(%{actions: actions} = payload),
    do: {:reply, %{payload | actions: actions ++ entries()}}

  def call(payload), do: {:reply, payload}

  @doc "The menu's items, one per pipe kind but the loop, in the kinds' order."
  @spec entries() :: [Descriptor.t()]
  def entries do
    :pipe_kinds
    |> Plugins.all()
    |> Enum.reject(&(&1.key() == "loop"))
    |> Enum.with_index(1)
    |> Enum.map(fn {kind, index} -> entry(kind, index) end)
  end

  defp entry(kind, index) do
    {:ok, entry} =
      Descriptor.builder(%{
        kind: :context_action,
        key: "pipe_kind:" <> kind.key(),
        label: Document.make_words(kind),
        icon: kind.icon(),
        priority: 80 + index,
        run: {__MODULE__, run_of(kind.key())},
        config: %{on: [:edge], pipe_kind: kind.key()},
        editors: [WorkflowKind.key()]
      })

    entry
  end

  defp run_of(key) when key in @core, do: String.to_existing_atom(key)
  defp run_of(_key), do: :run

  @doc "Makes the pressed pipe an `always` pipe."
  @spec always(map()) :: {:ops, [map()], String.t()} | {:error, String.t()}
  def always(payload), do: make(payload, "always")

  @doc "Makes the pressed pipe a `condition` pipe, keeping a condition it had."
  @spec condition(map()) :: {:ops, [map()], String.t()} | {:error, String.t()}
  def condition(payload), do: make(payload, "condition")

  @doc "Makes the pressed pipe the success path of the step before it."
  @spec success(map()) :: {:ops, [map()], String.t()} | {:error, String.t()}
  def success(payload), do: make(payload, "success")

  @doc "Makes the pressed pipe the failure path of the step before it."
  @spec failure(map()) :: {:ops, [map()], String.t()} | {:error, String.t()}
  def failure(payload), do: make(payload, "failure")

  @doc "Makes the pressed pipe the kind its item names (`action`, `pipe_kind:<key>`)."
  @spec run(map()) :: {:ops, [map()], String.t()} | :none | {:error, String.t()}
  def run(%{action: "pipe_kind:" <> key} = payload), do: make(payload, key)
  def run(_payload), do: :none

  defp make(%{target: {:edge, id}, document: document} = payload, key) do
    ctx = Map.get(payload, :ctx) || %{}

    case Document.pipe_of(document, id) do
      %{"kind" => ^key} ->
        {:error, already(key)}

      _other ->
        Document.convert(document, id, key, %{}, %{
          actor: ctx[:actor],
          site_id: ctx[:site_id],
          workflow_id: ctx[:id]
        })
    end
  end

  defp make(_payload, _key), do: :none

  defp already(key) do
    {:ok, kind} = Plugins.fetch(:pipe_kinds, key)
    gettext(~s(This pipe is "%{kind}" already.), kind: kind.label())
  end
end
