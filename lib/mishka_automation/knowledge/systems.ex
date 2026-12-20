# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Systems do
  @moduledoc """
  The memory systems a site's memories keep their notes in (`MishkaAutomation.KnowledgeMemory`'s
  `system`): the built-in one, Postgres, which comes with Automation, then one for each linked
  source (`MishkaAutomation.Knowledge.Source`, `"knowledge:sources"`): a memory of a linked
  system holds no notes, it reads that extension's published records where they are, and is read
  only (`linked: true`). Another store is added by a plugin on `"automation:memory"`
  (`MishkaAutomation.Knowledge.System`, #243, `plugin: true`): its memories hold notes as the
  built-in one's do, and their pieces are kept and searched there. A linked source whose records do
  not say when they changed (no `updated`) is read in full by every sweep (`reads_all: true`), and
  the memory form says so. Knowledge's "Add a system
  through a plugin" shows how a plugin adds one.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.Source
  alias MishkaAutomation.Knowledge.System, as: MemorySystem
  alias MishkaAutomation.Plugins

  @built_in %{
    key: "built_in",
    linked: false,
    reads_all: false,
    plugin: false,
    label: gettext_noop("Built in"),
    store: gettext_noop("Postgres with pgvector"),
    about: gettext_noop("The memory system that comes with Automation")
  }

  @doc """
  Every memory system of the site: the built-in one first, then the stores plugins added, then
  the linked sources'.
  """
  @spec all() :: [map()]
  def all,
    do:
      [@built_in | Enum.map(MemorySystem.stores(), &plugged/1)] ++
        Enum.map(Source.linked(), &linked/1)

  defp plugged(module) do
    values = Plugins.values(module)

    %{
      key: values.key,
      linked: false,
      reads_all: false,
      plugin: true,
      label: values.label,
      store: values.store || values.label,
      about: values.summary
    }
  end

  defp linked(%{source: source}) do
    %{
      key: source.key,
      linked: true,
      reads_all: is_nil(source.updated),
      plugin: false,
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

  @doc "What a system is, in its own sentence, translated."
  @spec about(map()) :: String.t()
  def about(system), do: Gettext.dgettext(MishkaCmsCore.Gettext, "default", system.about)

  @doc "Where a system keeps the notes, translated: \"Postgres with pgvector\"."
  @spec store(map()) :: String.t()
  def store(system), do: Gettext.dgettext(MishkaCmsCore.Gettext, "default", system.store)

  @doc """
  A system in the few words a memory picker shows beside a memory's name: its label and where
  it keeps the notes, "Built in (Postgres with pgvector)"; a linked source's label alone, its
  store being a sentence.
  """
  @spec short(map()) :: String.t()
  def short(%{linked: true} = system), do: label(system)
  def short(system), do: "#{label(system)} (#{store(system)})"

  @doc """
  A memory's name with its system's `short/1` words, "Support docs · Built in (Postgres with
  pgvector)", for the pickers of the memories a workflow or a step reads and writes.
  """
  @spec named(String.t(), String.t() | nil) :: String.t()
  def named(name, key), do: "#{name} · #{short(get(key))}"
end
