# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.BuilderEditCheck do
  @moduledoc """
  The hub's check of the edits an agent sends the page builder (`builder:document:apply`), on
  `"hub:checks"`: each one built as the editor builds it (`MishkaCmsCore.Runtime.Authoring.Op.build/1`),
  before the call runs or a person is asked. The builder makes all of a list or none and says only
  that one of them is not valid; this names each that is not, by its place in the list from 1, the
  part that is wrong and what that part takes:

      Edit 2 of 3 (set_style): bucket is required for set_style. bucket is one of base, hover, …

  At most five are named. An edit that is well formed and still does not fit the document (an
  element that is gone, a place that takes no such element) is the builder's to refuse. No query, but
  for the site's assistant, whose answer keeps what was refused
  (`MishkaAutomation.Builder.AskedDocument.refused/3`).
  """
  use MishkaInstaller.Event.Hook, event: "hub:checks", initial: %{priority: 40}
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Builder.AskedDocument
  alias MishkaCmsCore.Runtime.Authoring.Op

  @tool "builder:document:apply"
  @most 5

  @impl true
  def call(
        %{
          tool: %{name: @tool},
          args: %{"input" => %{"ops" => [_one | _more] = ops}},
          refused: nil
        } = data
      ) do
    why = refused(ops)
    if why, do: AskedDocument.refused(data.caller, data.args, why)
    {:reply, %{data | refused: why}}
  end

  def call(data), do: {:reply, data}

  @doc "What is wrong with `ops`, one sentence an edit (see the moduledoc), or nil when each is well formed."
  @spec refused([term()]) :: String.t() | nil
  def refused(ops) do
    ops
    |> Enum.with_index(1)
    |> Enum.flat_map(&wrong(&1, length(ops)))
    |> Enum.take(@most)
    |> case do
      [] -> nil
      wrong -> Enum.join(wrong, " ") <> " " <> said(gettext_noop("None was made."), [])
    end
  end

  defp wrong({%{} = op, at}, all) do
    case Op.build(op) do
      {:ok, _op} ->
        []

      {:error, errors} ->
        [
          said(gettext_noop("Edit {$at} of {$all} ({$kind}): {$why}."),
            at: Integer.to_string(at),
            all: Integer.to_string(all),
            kind: kind(op),
            why: errors |> List.wrap() |> List.first() |> why()
          )
        ]
    end
  end

  defp wrong({_no_op, at}, all),
    do: [
      said(gettext_noop("Edit {$at} of {$all}: an edit is an object with its kind."),
        at: Integer.to_string(at),
        all: Integer.to_string(all)
      )
    ]

  defp kind(op) do
    case op["kind"] do
      kind when is_binary(kind) -> kind
      _none -> said(gettext_noop("no kind"), [])
    end
  end

  defp why(%{field: field, message: message}) do
    message = message |> to_string() |> String.trim() |> String.trim_trailing(".")

    case takes(field) do
      nil -> message
      takes -> message <> "; " <> takes
    end
  end

  defp why(_unnamed), do: said(gettext_noop("it is not one the editor takes"), [])

  defp takes(:kind), do: one_of("kind", Op.kinds())
  defp takes(:bucket), do: one_of("bucket", Op.buckets())
  defp takes(:value_kind), do: one_of("value_kind", [:string, :expr, :boolean])

  defp takes(field) when field in [:node_id, :node_ids],
    do:
      said(
        gettext_noop(
          "{$field} is the data-node-id of an element of your last read, such as n1a2b3c4d"
        ),
        field: Atom.to_string(field)
      )

  defp takes(_field), do: nil

  defp one_of(field, values),
    do:
      said(gettext_noop("{$field} is one of {$values}"),
        field: field,
        values: Enum.map_join(values, ", ", &Atom.to_string/1)
      )

  defp said(sentence, bindings), do: plain("default", sentence, bindings)
end
