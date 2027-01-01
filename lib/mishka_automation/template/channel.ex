# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.Channel do
  @moduledoc """
  The need of a "Send a message to a channel" step (`c:MishkaAutomation.StepType.need/0`): the site has
  a channel to pick, one an admin made under Settings, Channels (`MishkaAutomation.Channel`), or a
  room of a chat it is connected to (`MishkaAutomation.ChannelRoom`).
  """

  @behaviour MishkaAutomation.Template.Need

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Channels.Rooms
  alias MishkaAutomationWeb.Routes

  @doc "The need, as an entry holds it."
  @spec need() :: map()
  def need,
    do: %{
      kind: :setup,
      check: __MODULE__,
      name: gettext("A channel"),
      in_sentence: gettext("a channel"),
      help: gettext("An admin makes one under Settings, Channels, or connects a chat on Bots.")
    }

  @impl true
  def connected?(site_id),
    do:
      Ash.exists?(MishkaAutomation.Channel, tenant: site_id, authorize?: false) or
        Rooms.options(site_id, :system) != []

  @impl true
  def path, do: Routes.settings_path("channels")
end
