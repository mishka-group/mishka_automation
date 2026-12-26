# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Discord.Commands do
  @moduledoc """
  The commands of an application on Discord (#50): `/ask`, `/link`, `/cards`, `/person` and `/forget`, which a
  person types, and "Give to the team", which stands in the menu of a message under Apps. They are the application's
  own, so every server it is in has them, and so has the direct chat with its bot.

  `/person` and `/forget` take no words. What they do is `MishkaAutomation.Hooks.BotWords`. `/cards` says or changes
  whether a person's decision cards arrive in their own chat (`MishkaAutomation.Hooks.ChatPeople`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @ask "ask"
  @link "link"
  @cards "cards"
  @person "person"
  @forget "forget"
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

  @doc "The name of the command that turns a person's cards in their chat on or off."
  @spec cards() :: String.t()
  def cards, do: @cards

  @doc "The name of the command that asks for a person in place of the bot."
  @spec person() :: String.t()
  def person, do: @person

  @doc "The name of the command that deletes what its writer wrote."
  @spec forget() :: String.t()
  def forget, do: @forget

  @doc "The names of the commands that take no words."
  @spec bare() :: [String.t()]
  def bare, do: [@person, @forget]

  @doc "The names of every command a person types."
  @spec names() :: [String.t()]
  def names, do: [@ask, @link | bare()]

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
      @cards
      |> typed(gettext("Your decision cards in this chat. Only you see the answer"))
      |> Map.put("options", [
        %{
          "type" => @text,
          "name" => "set",
          "description" => gettext("On or off. Nothing says how it is now"),
          "required" => false,
          "choices" => [
            %{"name" => gettext("On"), "value" => "on"},
            %{"name" => gettext("Off"), "value" => "off"}
          ]
        }
      ]),
      typed(@person, gettext("Talk to a person, not to the bot")),
      typed(@forget, gettext("Delete what you wrote to the bot. Only you see the answer")),
      Map.merge(@everywhere, %{"type" => @on_a_message, "name" => @give})
    ]
  end

  # Discord refuses a description of more than 100 letters.
  defp typed(name, description, option) do
    option =
      option
      |> Map.update!("description", &String.slice(&1, 0, 100))
      |> Map.merge(%{"type" => @text, "required" => true})

    name |> typed(description) |> Map.put("options", [option])
  end

  defp typed(name, description),
    do:
      Map.merge(@everywhere, %{
        "type" => @typed,
        "name" => name,
        "description" => String.slice(description, 0, 100)
      })
end
