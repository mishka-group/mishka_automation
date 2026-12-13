# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.PipeMenu do
  @moduledoc """
  The workflow builder's right-press menu on a pipe, on the builder's `builder:context:actions`
  registry: one item per pipe kind ("Make it a condition", "Make it the success path", "Make it
  the failure path", "Make it always"), for the workflow kind only and on an `:edge` only. Its
  `run` makes the pressed pipe that kind as one undo step
  (`MishkaAutomationWeb.Builder.Document.convert/5`), or says the kind's sentence when the pipe
  cannot be it where it stands. A loop is made with "Add a loop" and stays one, so the menu
  offers no kind for a pipe back (`MishkaAutomation.PipeKind.back?/1`); a pipe that joins another
  line is made by drawing it across lines and stays one, so it offers none for that either
  (`MishkaAutomation.PipeKind.meets?/1`). Each item's words are its kind's
  (`MishkaAutomation.PipeKind.make_words/1`).

  The core's kinds and an extension's on `automation:pipe_kinds` are offered alike: every item's
  `run` is `run/1` and its `config.shown` is `shown?/1`, which read the pressed item's key
  (`pipe_kind:<key>`) from the `action` the builder hands them, so an item is hidden on a pipe
  that is its kind already; pressed anyway, it changes nothing and says so, with no History row.
  """
  use MishkaInstaller.Event.Hook, event: "builder:context:actions", initial: %{priority: 50}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{PipeKind, Plugins}
  alias MishkaAutomationWeb.Builder.{Document, WorkflowKind}
  alias MishkaCmsCore.Builder.Descriptor

  @impl true
  def call(%{actions: actions} = payload),
    do: {:reply, %{payload | actions: actions ++ entries()}}

  def call(payload), do: {:reply, payload}

  @doc """
  The menu's items, one per pipe kind but those for a pipe back (the loop) or across lines (the
  meet), in the kinds' order.
  """
  @spec entries() :: [Descriptor.t()]
  def entries do
    :pipe_kinds
    |> Plugins.all()
    |> Enum.reject(&(PipeKind.back?(&1) or PipeKind.meets?(&1)))
    |> Enum.with_index(1)
    |> Enum.map(fn {kind, index} -> entry(kind, index) end)
  end

  defp entry(kind, index) do
    info = kind.info()

    {:ok, entry} =
      Descriptor.builder(%{
        kind: :context_action,
        key: "pipe_kind:" <> info.key,
        label: PipeKind.make_words(kind),
        icon: info.icon,
        priority: 80 + index,
        run: {__MODULE__, :run},
        config: %{on: [:edge], pipe_kind: info.key, shown: {__MODULE__, :shown?}},
        editors: [WorkflowKind.key()]
      })

    entry
  end

  @doc """
  Whether a kind's item shows on the pressed pipe: not when the pipe is the kind the item names
  (`action`, `pipe_kind:<key>`) already.
  """
  @spec shown?(map()) :: boolean()
  def shown?(%{action: "pipe_kind:" <> key} = target), do: not kind?(target, key)
  def shown?(_target), do: true

  defp kind?(%{type: :edge, id: id, document: %{} = document}, key),
    do: match?(%{"kind" => ^key}, Document.pipe_of(document, id))

  defp kind?(_target, _key), do: false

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
          site_id: Document.site_of(ctx),
          workflow_id: ctx[:id]
        })
    end
  end

  defp make(_payload, _key), do: :none

  defp already(key) do
    {:ok, kind} = Plugins.fetch(:pipe_kinds, key)
    gettext("This pipe is \"{$kind}\" already.", kind: kind.info().label)
  end
end
