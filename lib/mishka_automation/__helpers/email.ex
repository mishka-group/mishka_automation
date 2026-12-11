# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.Email do
  @moduledoc """
  Small pure functions that shape the email of a notice Automation sends through the core's mail
  (`MishkaCmsCore.Mail`): a run's owner told about a run
  (`MishkaAutomation.Resources.Notifiers.TellOwner`) and the people of a card
  (`MishkaAutomation.Decisions.Notices`). Every such email is a sentence and one link to the
  page it is about, on the site's own address.

  The escaping is Phoenix's (`Phoenix.HTML.html_escape/1`) and the address the core's
  (`MishkaCmsCore.Helpers.site_url/2`); these only put them together the one way both emails do.
  """

  @doc """
  The address of `path` on a site, from what `MishkaCmsCore.Runtime.States.SiteState.get/1` gave
  for it: the absolute address on the site's host, or `path` alone when the site is not known or
  has no host, so a link still opens where the bell's does.

      iex> MishkaAutomation.Helpers.Email.address({:error, :not_found}, "/admin/dashboard")
      "/admin/dashboard"
  """
  @spec address({:ok, map()} | term(), String.t()) :: String.t()
  def address({:ok, %{host: host}}, path) when is_binary(host) and host != "",
    do: MishkaCmsCore.Helpers.site_url(host, path)

  def address(_no_site, path), do: path

  @doc """
  The HTML body of a notice's email: `text` in one paragraph, then a link to `url` with `label`
  as its words. Every part is escaped, so a name a person typed never becomes markup.

      iex> MishkaAutomation.Helpers.Email.html("Tom & Ann", "/r?a=1&b=2", "Open")
      ~s(<p>Tom &amp; Ann</p><p><a href="/r?a=1&amp;b=2">Open</a></p>)
  """
  @spec html(String.Chars.t(), String.Chars.t(), String.Chars.t()) :: String.t()
  def html(text, url, label),
    do: ~s(<p>#{escape(text)}</p><p><a href="#{escape(url)}">#{escape(label)}</a></p>)

  @doc """
  The HTML body of an email whose words a person wrote (a "Send an email" step): each part
  between blank lines one paragraph, every part escaped, a single line break kept.

      iex> MishkaAutomation.Helpers.Email.paragraphs("Hi <b>Ann</b>\\n\\nSee you\\nsoon")
      ~s(<p>Hi &lt;b&gt;Ann&lt;/b&gt;</p><p>See you<br>soon</p>)
  """
  @spec paragraphs(String.t()) :: String.t()
  def paragraphs(text) do
    text
    |> String.split(~r/\n\s*\n/, trim: true)
    |> Enum.map_join(fn part ->
      lines = part |> String.split("\n") |> Enum.map_join("<br>", &escape/1)
      "<p>" <> lines <> "</p>"
    end)
  end

  @doc """
  The plain-text body of a notice's email, the twin of `html/3`.

      iex> MishkaAutomation.Helpers.Email.text("A card waits", "/c", "Open the card")
      "A card waits\\n\\nOpen the card: /c\\n"
  """
  @spec text(String.Chars.t(), String.Chars.t(), String.Chars.t()) :: String.t()
  def text(text, url, label), do: "#{text}\n\n#{label}: #{url}\n"

  defp escape(value),
    do: value |> to_string() |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()
end
