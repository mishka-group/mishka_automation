# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Systems do
  @moduledoc """
  The memory systems a site's memories keep their notes in (`MishkaAutomation.KnowledgeMemory`'s
  `system`): the built-in one, Postgres, which comes with Automation, then one for each linked
  source (`MishkaAutomation.Knowledge.Source`, `"knowledge:sources"`): a memory of a linked
  system holds no notes, it reads that extension's published records where they are, and is read
  only (`linked: true`). Another store is added by a plugin on `"automation:memory"` (stage 14 of
  #228); Knowledge's "Add a system through a plugin" shows how a plugin adds one.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.Source

  @built_in %{
    key: "built_in",
    linked: false,
    label: gettext_noop("Built in"),
    store: gettext_noop("Postgres"),
    about: gettext_noop("The memory system that comes with Automation")
  }

  @doc "Every memory system of the site: the built-in one first, then the linked sources'."
  @spec all() :: [map()]
  def all, do: [@built_in | Enum.map(Source.linked(), &linked/1)]

  defp linked(%{source: source}) do
    %{
      key: source.key,
      linked: true,
      label: source.label,
      store: source.summary,
      about: source.summary
    }
  end

  @doc "Whether the system of `key` is a linked source's: its memory is read only."
  @spec linked?(String.t() | nil) :: boolean()
  def linked?("built_in"), do: false
  def linked?(key), do: get(key).linked

  @doc "The keys a memory's `system` may take."
  @spec keys() :: [String.t()]
  def keys, do: Enum.map(all(), & &1.key)

  @doc "The system of `key`, or the built-in one for a key no installed plugin answers."
  @spec get(String.t() | nil) :: map()
  def get("built_in"), do: @built_in
  def get(key), do: Enum.find(all(), @built_in, &(&1.key == key))

  @doc "A system's words, translated."
  @spec label(map()) :: String.t()
  def label(system), do: Gettext.dgettext(MishkaCmsCore.Gettext, "default", system.label)

  @doc "Where a system keeps the notes, translated: \"Postgres\"."
  @spec store(map()) :: String.t()
  def store(system), do: Gettext.dgettext(MishkaCmsCore.Gettext, "default", system.store)
end
