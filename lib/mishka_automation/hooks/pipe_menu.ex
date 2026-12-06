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
  cannot be it where it stands. A core kind's item is hidden on a pipe that is that kind already
  (`config.shown`, `always?/1` and the others); pressed anyway, it changes nothing and says so,
  with no History row. A loop is made with "Add a loop" and stays one, so the menu offers no kind
  for a pipe back (`MishkaAutomation.PipeKind.back?/1`); a pipe that joins another line is made by
  drawing it across lines and stays one, so it offers none for that either
  (`MishkaAutomation.PipeKind.meets?/1`). Each item's words are its kind's
  (`MishkaAutomation.PipeKind.make_words/1`).

  An extension's kind on `automation:pipe_kinds` gets its item too. Its `run` is `run/1` and its
  `config.shown` is `shown?/1`, which read the pressed item's key (`pipe_kind:<key>`) from the
  `action` the builder hands them, so that item too is hidden on a pipe that is its kind already.
  """
  use MishkaInstaller.Event.Hook, event: "builder:context:actions", initial: %{priority: 50}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{PipeKind, Plugins}
  alias MishkaAutomationWeb.Builder.{Document, WorkflowKind}
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsCore.Builder.Descriptor

  @core ~w(always condition success failure)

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
        run: {__MODULE__, run_of(info.key)},
        config: menu_config(info.key),
        editors: [WorkflowKind.key()]
      })

    entry
  end

  defp run_of(key) when key in @core, do: String.to_existing_atom(key)
  defp run_of(_key), do: :run

  defp menu_config(key) when key in @core,
    do: %{on: [:edge], pipe_kind: key, shown: {__MODULE__, String.to_existing_atom(key <> "?")}}

  defp menu_config(key), do: %{on: [:edge], pipe_kind: key, shown: {__MODULE__, :shown?}}

  @doc """
  Whether an extension's kind item shows on the pressed pipe: not when the pipe is the kind the
  item names (`action`, `pipe_kind:<key>`) already.
  """
  @spec shown?(map()) :: boolean()
  def shown?(%{action: "pipe_kind:" <> key} = target), do: not kind?(target, key)
  def shown?(_target), do: true

  @doc "Whether the pressed pipe (`%{type: :edge, id, document}`) is not an `always` pipe yet."
  @spec always?(map()) :: boolean()
  def always?(target), do: not kind?(target, "always")

  @doc "Whether the pressed pipe is not a `condition` pipe yet."
  @spec condition?(map()) :: boolean()
  def condition?(target), do: not kind?(target, "condition")

  @doc "Whether the pressed pipe is not the success path yet."
  @spec success?(map()) :: boolean()
  def success?(target), do: not kind?(target, "success")

  @doc "Whether the pressed pipe is not the failure path yet."
  @spec failure?(map()) :: boolean()
  def failure?(target), do: not kind?(target, "failure")

  defp kind?(%{type: :edge, id: id, document: %{} = document}, key),
    do: match?(%{"kind" => ^key}, Document.pipe_of(document, id))

  defp kind?(_target, _key), do: false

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
          site_id: site_id(ctx),
          workflow_id: ctx[:id]
        })
    end
  end

  defp make(_payload, _key), do: :none

  # The workflow's own site, which the editor keeps in its session's `meta` (a master's own site
  # is none), else the one the press was made in.
  defp site_id(%{token: token} = ctx) when is_binary(token) do
    case DocumentSession.fetch(token) do
      {:ok, session} -> (session.meta || %{})[:site_id] || ctx[:site_id]
      :error -> ctx[:site_id]
    end
  end

  defp site_id(ctx), do: ctx[:site_id]

  defp already(key) do
    {:ok, kind} = Plugins.fetch(:pipe_kinds, key)
    gettext(~s(This pipe is "%{kind}" already.), kind: kind.info().label)
  end
end
