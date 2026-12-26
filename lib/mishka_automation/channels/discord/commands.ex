# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Discord.Commands do
  @moduledoc """
  The three commands of an application on Discord (#50): `/ask` and `/link`, which a person types, and
  "Give to the team", which stands in the menu of a message under Apps. They are the application's own,
  so every server it is in has them, and so has the direct chat with its bot.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @ask "ask"
  @link "link"
  @give "Give to the team"
  @typed 1
  @on_a_message 3
  @text 3
  @everywhere %{"integration_types" => [0], "contexts" => [0, 1]}

  @doc "The name of the command a person asks with."
  @spec ask() :: String.t()
  def ask, do: @ask

  @doc "The name of the command that links an account."
  @spec link() :: String.t()
  def link, do: @link

  @doc "The name of the command that stands in the menu of a message."
  @spec give() :: String.t()
  def give, do: @give

  @doc "The kind of command that stands in the menu of a message, as Discord numbers it."
  @spec on_a_message() :: pos_integer()
  def on_a_message, do: @on_a_message

  @doc "The commands as Discord takes them, all of the application's at once."
  @spec all() :: [map()]
  def all do
    [
      typed(@ask, gettext("Ask the team of this site"), %{
        "name" => "text",
        "description" => gettext("What you want to know, or want done"),
        "max_length" => 4_000
      }),
      typed(@link, gettext("Link your account of this site. Only you see the answer"), %{
        "name" => "code",
        "description" => gettext("The code an admin of the site gave you"),
        "max_length" => 100
      }),
      Map.merge(@everywhere, %{"type" => @on_a_message, "name" => @give})
    ]
  end

  # Discord refuses a description of more than 100 letters.
  defp typed(name, description, option) do
    option =
      option
      |> Map.update!("description", &String.slice(&1, 0, 100))
      |> Map.merge(%{"type" => @text, "required" => true})

    Map.merge(@everywhere, %{
      "type" => @typed,
      "name" => name,
      "description" => String.slice(description, 0, 100),
      "options" => [option]
    })
  end
end
