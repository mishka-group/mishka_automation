# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.Words do
  @moduledoc """
  The words that go between GitHub and a person: why a call failed (`failure/2`), and how text of
  a run goes into a pull request (`quiet/2`, `title/1`).

  The text of a run may come from an agent, an issue or a file, so on GitHub it is only read:

    * it tells nobody: an `@name` in it notifies no one;
    * it closes and links nothing: neither `fixes #12`, `owner/name#12`, `GH-12` nor the address
      of an issue after such a word;
    * it holds no HTML, no picture and no character that turns the direction of a line;
    * it is cut.

  A zero width space after the sign does it. The text reads as written, in a code block too, where
  an HTML entity would be shown as its letters.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Coding.Hosts.GitHub.Api
  alias MishkaAutomation.SiteClock

  @gap "\u200B"
  @body 20_000
  @title 200
  @wait 60

  @doc """
  `text` as a pull request shows it, at most `most` letters of it.

      iex> alias MishkaAutomation.Coding.Hosts.GitHub.Words
      iex> Words.quiet("Thanks @octocat, fixes #12")
      "Thanks @\u200Boctocat, f\u200Bixes #\u200B12"
  """
  @spec quiet(String.t() | nil, pos_integer()) :: String.t()
  def quiet(text, most \\ @body) do
    text
    |> to_string()
    |> String.replace("\r\n", "\n")
    |> seen()
    |> String.trim()
    |> cut(most)
    |> String.replace(signs(), &(&1 <> @gap))
    |> String.replace(closing(), fn <<first::binary-size(1), rest::binary>> ->
      first <> @gap <> rest
    end)
  end

  @doc "The title of a pull request: `quiet/2` in one line."
  @spec title(String.t() | nil) :: String.t()
  def title(text), do: text |> to_string() |> String.replace(~r/\s+/u, " ") |> quiet(@title)

  # What GitHub reads as a mention, a reference, HTML or a picture.
  defp signs, do: ~r/[@&<](?=\S)|#(?=[^\s#])|!(?=\[)|(?<![a-z0-9])gh(?=-\d)/iu

  defp closing,
    do: ~r/(?<![a-z0-9])(?:close[sd]?|fix(?:e[sd])?|resolve[sd]?)(?![a-z0-9])/iu

  # The text without the letters nobody sees: those that turn a line's direction, and controls.
  defp seen(text),
    do:
      String.replace(
        text,
        ~r/[\x{202A}-\x{202E}\x{2066}-\x{2069}\x{200E}\x{200F}]|[^\P{Cc}\n\t]/u,
        ""
      )

  defp cut(text, most) do
    case String.length(text) > most do
      true -> String.slice(text, 0, most) <> "…"
      false -> text
    end
  end

  @doc """
  What a person reads when GitHub answered `response` to a question about `what` (a repository, a
  branch, an issue), and whether another try may pass. Nothing of the request is in it; a
  time in it is on the clock of `site_id`.
  """
  @spec failure(Req.Response.t(), String.t(), SiteClock.site_id()) :: Api.failure()
  def failure(%{status: 401}, _what, _site_id) do
    said(
      gettext(
        "GitHub does not take this token: it has ended or was taken back. Put a new one in the connection."
      ),
      401
    )
  end

  def failure(%{status: status} = response, what, site_id) when status in [403, 429] do
    case waits(response) do
      %DateTime{} = until ->
        "default"
        |> plain(gettext_noop("GitHub takes no more calls of this token until {$time}."),
          time: SiteClock.text(until, "%-d %b %Y, %H:%M", site_id)
        )
        |> said(429)

      nil ->
        response |> not_allowed(what) |> said(403)
    end
  end

  def failure(%{status: status}, what, _site_id) when status in [404, 410] do
    "default"
    |> plain(
      gettext_noop(
        "GitHub shows this token no {$what}: it is not there, or the token is not for it."
      ),
      what: what
    )
    |> said(status)
  end

  def failure(%{status: 422, body: body}, _what, _site_id) do
    "default"
    |> plain(gettext_noop("GitHub does not take it: {$why}"), why: reason(body))
    |> said(422)
  end

  def failure(%{status: status}, _what, _site_id) when status in 200..299 do
    said(gettext("What answered does not speak as GitHub does. Look at the address."), status)
  end

  def failure(%{status: status}, _what, _site_id) do
    "default"
    |> plain(gettext_noop("GitHub could not answer now ({$status})."), status: status)
    |> said(status)
  end

  # Another try passes only once GitHub takes calls again, or is up again.
  defp said(message, status),
    do: %{message: message, status: status, retryable: status == 429 or status >= 500}

  # When GitHub takes a call again: the time it names, else a minute when it is about calls.
  defp waits(response) do
    after_s = number(response, "retry-after")
    resets = number(response, "x-ratelimit-reset")

    cond do
      after_s -> DateTime.add(DateTime.utc_now(), after_s, :second)
      number(response, "x-ratelimit-remaining") == 0 and resets -> at(resets)
      response.status == 429 or limited?(response.body) -> in_a_minute()
      true -> nil
    end
  end

  defp at(seconds) do
    case DateTime.from_unix(seconds) do
      {:ok, at} -> at
      {:error, _no_time} -> in_a_minute()
    end
  end

  defp in_a_minute, do: DateTime.add(DateTime.utc_now(), @wait, :second)

  defp limited?(%{"message" => message}) when is_binary(message),
    do: message |> String.downcase() |> String.contains?("rate limit")

  defp limited?(_body), do: false

  defp number(response, name) do
    with [value | _more] <- Req.Response.get_header(response, name),
         {number, ""} when number >= 0 <- Integer.parse(value) do
      number
    else
      _none -> nil
    end
  end

  # GitHub names the permission a fine-grained token misses, as `pull_requests=write`.
  defp not_allowed(response, what) do
    needed =
      response
      |> Req.Response.get_header("x-accepted-github-permissions")
      |> Enum.join(", ")
      |> String.replace(~r/[^a-z_=;, ]/, "")
      |> String.slice(0, 120)

    case needed do
      "" ->
        plain("default", gettext_noop("This token may not do that with {$what}."), what: what)

      _named ->
        plain(
          "default",
          gettext_noop("This token may not do that with {$what}. It needs: {$permissions}."),
          what: what,
          permissions: needed
        )
    end
  end

  defp reason(%{"errors" => [%{"message" => message} | _more]}) when is_binary(message),
    do: short(message)

  defp reason(%{"message" => message}) when is_binary(message), do: short(message)
  defp reason(_body), do: gettext("it does not say why.")

  defp short(message), do: message |> seen() |> String.slice(0, 200)
end
