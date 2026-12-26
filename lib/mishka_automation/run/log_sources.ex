# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Run.LogSources do
  @moduledoc """
  The sources an extension adds to the Control room's log, asked on `"automation:event:write"`
  (`MishkaAutomation.Events.event_write/0`), after the runs' own (`MishkaAutomation.Run.Log`).

  A plugin is handed `%{sources: []}` and answers it with its own added, each a map:

  | Field | What |
  |---|---|
  | `key` | an atom of small letters, digits and `_`, at most 40 characters: `:shop` |
  | `label` | the chip's word, `"Shop"` |
  | `word` | one line's word on a phone, `label` when it is left out |
  | `icon` | the name of an icon of `MishkaAutomationWeb.Components.glyph/1`, `"cog"` when left out |

  The lines of a source are the journal's lines whose kind starts with its key and a dot
  (`"shop.refund"`), which the extension writes with `MishkaAutomation.Engine.Journal.write/3`.
  With no source of its own a line of that kind is one of "System". The saved receipts are a
  source added the same way (`MishkaAutomation.Hooks.ReceiptSource`), whose rows are the receipts
  and no line of a run.

  A source whose key is one of the runs', or is there already, or that has no label, is left out
  with a warning. No query, and no process: the event's compiled hooks are called in place.
  """

  alias MishkaAutomation.Events
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaInstaller.Event.Hook

  require Logger

  @runs [:run, :step, :model, :tool, :check, :decision, :channel, :agent, :system]

  @type source :: %{key: atom(), label: String.t(), word: String.t(), icon: String.t()}

  @doc "Every added source, in the order the plugins added them."
  @spec all() :: [source()]
  def all do
    case Hook.call(Events.event_write(), %{sources: []}) do
      %{sources: sources} when is_list(sources) ->
        sources
        |> Enum.flat_map(&kept/1)
        |> Enum.uniq_by(& &1.key)

      _other ->
        []
    end
  end

  @doc "The keys of `all/0`."
  @spec keys() :: [atom()]
  def keys, do: Enum.map(all(), & &1.key)

  @doc "The added source of `key`, or nil."
  @spec find(term()) :: source() | nil
  def find(key), do: Enum.find(all(), &(&1.key == key))

  @doc ~S"""
  What a line's kind starts with when it is of the source `key`.

      iex> MishkaAutomation.Run.LogSources.prefix(:shop)
      "shop."
  """
  @spec prefix(atom()) :: String.t()
  def prefix(key), do: "#{key}."

  defp kept(%{key: key, label: label} = source)
       when is_atom(key) and key not in @runs and is_binary(label) and label != "" do
    case to_string(key) =~ ~r/\A[a-z][a-z0-9_]{0,39}\z/ do
      true ->
        [
          %{
            key: key,
            label: label,
            word: text(source[:word], label),
            icon: text(source[:icon], "cog")
          }
        ]

      false ->
        dropped(source)
    end
  end

  defp kept(source), do: dropped(source)

  defp text(text, _default) when is_binary(text) and text != "", do: text
  defp text(_none, default), do: default

  defp dropped(source) do
    Logger.warning("dropped a source of the Control room's log: #{Raised.entry(source)}")
    []
  end
end
