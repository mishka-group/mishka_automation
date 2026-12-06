# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.Listeners do
  @moduledoc """
  One mishka_installer plugin for each installer event of the core's CMS events
  (`MishkaAutomation.Triggers.Events.core/0`): each hands the record to
  `MishkaAutomation.Triggers.Events.heard/3` under its choice's key and lets it go on unchanged. They are
  started by `MishkaAutomation.Application` (`all/0`).
  """

  @listeners (for %{key: key, heard: heard} <- MishkaAutomation.Triggers.Events.core(),
                  event <- heard do
                name =
                  event
                  |> String.replace(":", "_")
                  |> Macro.camelize()

                {Module.concat(__MODULE__, name), event, key}
              end)

  @doc "Every listener module."
  @spec all() :: [module()]
  def all, do: Enum.map(@listeners, &elem(&1, 0))

  for {module, event, key} <- @listeners do
    Module.create(
      module,
      quote do
        @moduledoc false
        use MishkaInstaller.Event.Hook, event: unquote(event), initial: %{priority: 90}

        @impl true
        def call(record, meta) do
          MishkaAutomation.Triggers.Events.heard(unquote(key), record, meta)
          {:reply, record}
        end
      end,
      Macro.Env.location(__ENV__)
    )
  end
end
