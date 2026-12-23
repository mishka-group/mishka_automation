# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.PluginSettings do
  @moduledoc """
  What the plugins before a step set it to (`MishkaAutomation.Engine.Hooks.before_run/4`), kept for
  the parts that follow (#311). A step that works in parts (it answers `continue`) is told to the
  plugins once, before its first part; its later parts run in jobs of their own and read the
  settings here, from the step run (`plugin_settings`), written with the first part's checkpoint.

  They are kept sealed with the endpoint's `secret_key_base` (`MishkaCmsCore.Settings.seal/2`),
  since a plugin may put a value in them that nobody should read back, and no page, API or tool
  shows the field. A step no plugin changed keeps nothing. When what is kept cannot be opened any
  more (the secret changed between two parts), the plugins are asked again.

      iex> alias MishkaAutomation.Engine.PluginSettings
      iex> PluginSettings.open(%{plugin_settings: PluginSettings.seal(%{"max_tokens" => 200})})
      %{"max_tokens" => 200}
      iex> PluginSettings.open(%{plugin_settings: nil})
      nil
  """

  alias MishkaAutomation.Shapes
  alias MishkaCmsCore.Settings

  @salt "mishka_automation:plugin_settings"

  @doc "`settings` as the step run keeps them."
  @spec seal(map()) :: String.t()
  def seal(settings), do: settings |> Shapes.to_data() |> JSON.encode!() |> Settings.seal(@salt)

  @doc "The settings `step_run` keeps, or nil when it keeps none that can be read."
  @spec open(map()) :: map() | nil
  def open(%{plugin_settings: nil}), do: nil

  def open(%{plugin_settings: sealed}) do
    with "" <> kept <- Settings.open(sealed, @salt), do: JSON.decode!(kept)
  end
end
