# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.Why do
  @moduledoc """
  The words a person gives when they switch something of a site off, as the settings keep them for
  the others: `%{"reason" => text, "by" => name, "by_id" => id, "at" => iso8601}`
  (`MishkaAutomation.Settings.Switch`, `MishkaAutomation.Settings.Installed`). The name kept is
  the one every reader of the site may read ("A master" for a master); `named/2` names the person
  by the id, for the one who reads.
  """

  alias MishkaAutomation.People

  @typedoc "Who switched something off, when and why; `\"reason\"` is nil when none was needed."
  @type t :: %{optional(String.t()) => String.t() | nil}

  @doc "The words kept for `actor`, who switched something off just now; blank words are none."
  @spec of(map(), String.t() | nil) :: t()
  def of(actor, reason) do
    %{
      "reason" => words(reason),
      "by" => People.kept(actor),
      "by_id" => Map.get(actor, :id),
      "at" => DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()
    }
  end

  @doc "`reason` without the space around it, or nil when nothing is left."
  @spec words(String.t() | nil) :: String.t() | nil
  def words(reason) do
    case String.trim(reason || "") do
      "" -> nil
      words -> words
    end
  end

  @doc "`why` with the name `reader` may read (`MishkaAutomation.People.by_id/2`, one query); `%{}` for none."
  @spec named(t() | nil, map() | nil) :: t()
  def named(%{"by_id" => id} = why, reader) when is_binary(id) do
    case People.by_id([id], reader) do
      %{^id => %{name: name}} -> Map.put(why, "by", name)
      _gone -> why
    end
  end

  def named(%{} = why, _reader), do: why
  def named(_none, _reader), do: %{}
end
