# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.PipeMenu do
  @moduledoc """
  The workflow builder's menu on a pipe, on the builder's `builder:context:actions` registry: a
  press on a line, a right press, Enter or Space on a focused line, or a long press on a phone
  opens it. Its first section, "Pipe kind", has one item per pipe kind ("Make it the success
  path", "Make it the failure path", "Make it a condition", "Make it always"), each in its kind's
  colour (`config.tone`, drawn by the builder in the workflow's edge colours) and icon, with the
  pipe's own kind checked; the builder's Edit settings, Add a step here and Remove follow.

  Only the kinds the pipe may be where it stands show
  (`MishkaAutomationWeb.Builder.Document.pipe_kinds/3`, the same rule the Pipe tab offers by): a
  pipe out of a group whose last step has no outcomes is offered no success or failure path. A
  loop is made with "Add a loop" and stays one, and a pipe that joins another line is made by
  drawing it across lines and stays one, so the menu has no item for either
  (`MishkaAutomation.PipeKind.back?/1`, `MishkaAutomation.PipeKind.meets?/1`), and a pipe back
  shows none of the kinds. Each item's words are its kind's
  (`MishkaAutomation.PipeKind.make_words/1`), and its `run` makes the pressed pipe that kind as
  one undo step (`MishkaAutomationWeb.Builder.Document.convert/5`), the same change the Pipe tab
  saves, or says the kind's sentence when the pipe cannot be it.

  The core's kinds and an extension's on `automation:pipe_kinds` are offered alike: every item's
  `run` is `run/1`, its `config.shown` is `shown?/1` and its `config.checked` is `checked?/1`,
  which read the pressed item's key (`pipe_kind:<key>`) from the `action` the builder hands them.
  The pipe's own, checked kind pressed changes nothing and adds no History row.
  """
  use MishkaInstaller.Event.Hook, event: "builder:context:actions", initial: %{priority: 50}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{PipeKind, Plugins}
  alias MishkaAutomationWeb.Builder.{Document, WorkflowKind}
  alias MishkaCmsCore.Builder.Descriptor

  @menu_icons %{"loop" => "refresh", "flow" => "arrow_right"}

  @impl true
  def call(%{actions: actions} = payload),
    do: {:reply, %{payload | actions: actions ++ entries()}}

  def call(payload), do: {:reply, payload}

  @doc """
  The menu's items, one per pipe kind but those for a pipe back (the loop) or across lines (the
  meet), in the kinds' order, under the "Pipe kind" heading and before the builder's own items.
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
        icon: Map.get(@menu_icons, info.icon, info.icon),
        group: gettext_noop("Pipe kind"),
        priority: index,
        run: {__MODULE__, :run},
        config: %{
          on: [:edge],
          pipe_kind: info.key,
          tone: info.tone,
          shown: {__MODULE__, :shown?},
          checked: {__MODULE__, :checked?}
        },
        editors: [WorkflowKind.key()]
      })

    entry
  end

  @doc """
  Whether a kind's item shows on the pressed pipe (`action`, `pipe_kind:<key>`): when the pipe
  may be that kind where it stands (`MishkaAutomationWeb.Builder.Document.pipe_kinds/3`), its own
  kind among them.
  """
  @spec shown?(map()) :: boolean()
  def shown?(%{action: "pipe_kind:" <> key} = target), do: key in kinds_here(target)

  def shown?(_target), do: true

  @doc "Whether the pressed pipe is the kind its item names (`action`, `pipe_kind:<key>`) already."
  @spec checked?(map()) :: boolean()
  def checked?(%{action: "pipe_kind:" <> key, type: :edge, id: id, document: %{} = document}),
    do: match?(%{"kind" => ^key}, Document.pipe_of(document, id))

  def checked?(_target), do: false

  defp kinds_here(%{type: :edge, id: id, document: %{} = document} = target) do
    ctx = Map.get(target, :ctx) || %{}

    document
    |> Document.pipe_kinds(id, %{actor: ctx[:actor], site_id: Document.site_of(ctx)})
    |> Enum.map(&Plugins.key/1)
  end

  defp kinds_here(_target), do: []

  @doc "Makes the pressed pipe the kind its item names (`action`, `pipe_kind:<key>`)."
  @spec run(map()) :: {:ops, [map()], String.t()} | :none | {:error, String.t()}
  def run(%{action: "pipe_kind:" <> key} = payload), do: make(payload, key)
  def run(_payload), do: :none

  defp make(%{target: {:edge, id}, document: document} = payload, key) do
    ctx = Map.get(payload, :ctx) || %{}

    case Document.pipe_of(document, id) do
      %{"kind" => ^key} ->
        :none

      _other ->
        Document.convert(document, id, key, %{}, %{
          actor: ctx[:actor],
          site_id: Document.site_of(ctx),
          workflow_id: ctx[:id]
        })
    end
  end

  defp make(_payload, _key), do: :none
end
