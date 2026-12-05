# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Plugins.BuilderKind do
  @moduledoc """
  Adds the workflow builder (`MishkaAutomationWeb.Builder.WorkflowKind`) to mishka_cms_builder, on
  its `builder:kinds` registry. Supervised by `MishkaAutomation.Application` only when the builder
  is installed, so a host without it has no workflow builder and nothing else changes.
  """
  use MishkaInstaller.Event.Hook, event: "builder:kinds", initial: %{priority: 50}

  @impl true
  def call(%{kinds: kinds} = payload),
    do: {:reply, %{payload | kinds: kinds ++ [MishkaAutomationWeb.Builder.WorkflowKind]}}
end

defmodule MishkaAutomation.Plugins.BuilderGroupKeys do
  @moduledoc """
  Gives a group the builder adds to a workflow a key the draft accepts
  (`MishkaAutomation.Workflow.Draft`, lower case letters, digits and `_`, at most 24): a
  `builder:node:before_add_container` plugin, for the workflow builder's sessions only. The
  builder's own ids (`c_` and eight letters and digits) fit and are kept; an id that does not fit
  is given a key here.
  """
  use MishkaInstaller.Event.Hook,
    event: "builder:node:before_add_container",
    initial: %{priority: 50}

  @key ~r/^[a-z][a-z0-9_]{0,23}$/

  @impl true
  def call(%{op: %{item: item} = op, meta: %{section: "automation.workflow"}} = payload)
      when is_map(item) do
    case given(item) do
      id when is_binary(id) ->
        {:reply, payload}

      nil ->
        keyed = item |> Map.delete(:id) |> Map.put("id", key())
        {:reply, %{payload | op: %{op | item: keyed}}}
    end
  end

  def call(payload), do: {:reply, payload}

  defp given(item) do
    plain = Map.new(item, fn {key, value} -> {to_string(key), value} end)

    case plain["id"] do
      id when is_binary(id) -> if Regex.match?(@key, id), do: id
      _none -> nil
    end
  end

  # "g_" and eight letters and digits: 36^8 keys, and the builder refuses a key already taken.
  defp key do
    suffix =
      for _ <- 1..8, into: "", do: <<Enum.random(~c"abcdefghijklmnopqrstuvwxyz0123456789")>>

    "g_" <> suffix
  end
end

defmodule MishkaAutomation.Plugins.BuilderSheetTabs do
  @moduledoc """
  Adds the Drafts and Versions tabs to the workflow builder's History sheet, on the builder's
  `builder:sheet:tabs` registry, for the workflow kind only (`editors: ["automation.workflow"]`):

    * `drafts` (`MishkaAutomationWeb.Builder.DraftsTab`): the named drafts, `config: %{drafts:
      true}` with its `run`, so the builder saves a named draft through it;
    * `versions` (`MishkaAutomationWeb.Builder.VersionsTab`): the published versions.

  Another extension adds its own tab beside them the same way, naming the same editor.
  """
  use MishkaInstaller.Event.Hook, event: "builder:sheet:tabs", initial: %{priority: 50}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Builder.Descriptor

  @impl true
  def call(%{tabs: tabs} = payload), do: {:reply, %{payload | tabs: tabs ++ entries()}}
  def call(payload), do: {:reply, payload}

  @doc "The two tabs, as the builder collects them."
  @spec entries() :: [Descriptor.t()]
  def entries do
    [
      entry(%{
        key: "drafts",
        label: gettext_noop("Drafts"),
        icon: "layers",
        priority: 20,
        render: MishkaAutomationWeb.Builder.DraftsTab,
        run: {MishkaAutomationWeb.Builder.DraftsTab, :save},
        config: %{drafts: true}
      }),
      entry(%{
        key: "versions",
        label: gettext_noop("Versions"),
        icon: "history",
        priority: 30,
        render: MishkaAutomationWeb.Builder.VersionsTab
      })
    ]
  end

  defp entry(attrs) do
    {:ok, entry} =
      attrs
      |> Map.merge(%{kind: :sheet_tab, editors: [MishkaAutomationWeb.Builder.WorkflowKind.key()]})
      |> Descriptor.builder()

    entry
  end
end
