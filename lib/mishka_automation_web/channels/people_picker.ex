# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Channels.PeoplePicker do
  @moduledoc """
  The choices of the form of a link code (`MishkaAutomation.Resources.Fragments.ChannelLinkCodeAdmin`): for whom
  it is, whether it is mailed, and the picker of the people it can be made for: those of the account's site, and the
  person who makes it, by address. Whether they may is asked when it is made.
  """

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomationWeb.FormState

  @doc "The two kinds of a code."
  @spec whom() :: [keyword()]
  def whom,
    do: [
      [
        label: dgettext("mishka_gervaz", "One person of this site"),
        value: "one",
        description: dgettext("mishka_gervaz", "The code links only their account.")
      ],
      [
        label: dgettext("mishka_gervaz", "Whoever has the code"),
        value: "any",
        description:
          dgettext(
            "mishka_gervaz",
            "For a group you invite by hand. Each use links one account after they sign in."
          )
      ]
    ]

  @doc "Whether they may make a code for whoever has it: who may change the site's chats."
  @spec shares?(map()) :: boolean()
  def shares?(state), do: defaults(state)[:share?] == true

  @doc "Whether the code is for one person."
  @spec one?(map()) :: boolean()
  def one?(state), do: FormState.value(state, :whom, "one") == "one"

  @doc "Whether the code is for whoever has it."
  @spec any?(map()) :: boolean()
  def any?(state), do: not one?(state)

  @doc "Whether the site can send no email now."
  @spec no_mail?(map()) :: boolean()
  def no_mail?(state), do: is_binary(defaults(state)[:no_mail])

  @doc "Where the email goes, or why there is none."
  @spec mail_text(map()) :: String.t()
  def mail_text(state) do
    case defaults(state)[:no_mail] do
      nil -> dgettext("mishka_gervaz", "To the address of their account on this site.")
      why -> dgettext("mishka_gervaz", "This site can send no email now. {$why}", why: why)
    end
  end

  defp defaults(state), do: Map.get(state, :defaults) || %{}

  @doc "The people of the site in the form's `defaults`, and who is signed in."
  @spec of_site(Ash.Query.t(), map()) :: Ash.Query.t()
  def of_site(query, %{current_user: %{id: id}} = state) do
    site_id = defaults(state)[:site_id]

    query
    |> Ash.Query.filter(site_id == ^site_id or id == ^id)
    |> Ash.Query.sort(email: :asc, id: :asc)
  end
end
