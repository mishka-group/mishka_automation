# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.CodeMail do
  @moduledoc """
  The email with a link code (#48), to the address of the person's account on the site, through the site's own
  mail (`MishkaCmsCore.Mail`): what to do in the chat, the code, when it ends, and that nobody else may have it.
  Its job carries the code sealed, as a sign-in link's does, and it is kept nowhere else.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{ChannelAccount, ChannelLinkCode}
  alias MishkaAutomation.Channels.Accounts
  alias MishkaAutomation.Helpers.Email
  alias MishkaAutomation.SiteClock
  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.{Localized, Mail}

  @doc "Sends `code`, whose row is `row`, to `person`; `actor` made it."
  @spec send_code(ChannelLinkCode.t(), String.t(), ChannelAccount.t(), User.t(), map() | nil) ::
          {:ok, term()} | {:error, term()}
  def send_code(row, code, account, person, actor) do
    {:ok, platform} = Accounts.platform(account)
    hint = platform.link_hint(code, Accounts.value(account, platform, nil))

    about =
      gettext("This code links your account of {$site} to who you are on {$platform}.",
        site: Mail.from_name(row.site_id),
        platform: platform.info().label
      )

    warned =
      gettext(
        "It works once, until {$until}. Whoever sends it to the bot is taken for you, so give it to nobody. Did you not expect this email? Leave it, and tell an admin of the site.",
        until: Localized.datetime(row.until, :medium, time_zone: SiteClock.zone(row.site_id))
      )

    row.site_id
    |> Mail.email(
      to: to_string(person.email),
      subject: gettext("Your link code for {$platform}", platform: platform.info().label),
      html: in_paragraphs([about, hint.text, code], hint.url) <> Email.paragraphs(warned),
      text: Enum.join(Enum.reject([about, hint.text, code, hint.url, warned], &is_nil/1), "\n\n")
    )
    |> Mail.deliver(
      site_id: row.site_id,
      purpose: "automation_link_code",
      about: {User, person.id},
      actor: actor,
      idempotency_key: "automation_link_code:" <> row.id
    )
  end

  defp in_paragraphs(parts, nil), do: parts |> Enum.join("\n\n") |> Email.paragraphs()

  defp in_paragraphs(parts, url),
    do: in_paragraphs(parts, nil) <> Email.html("", url, gettext("Open the chat with the code"))
end
