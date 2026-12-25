# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Enricher.PrivateShapes do
  @moduledoc """
  The core enricher `private_shapes`: says which private shapes a text holds, so its item is held
  back from search until a person says it may be found (`MishkaAutomation.KnowledgeItem
  :try_again` with `index_private`):

    * `:key`: a secret's shape, the leads the hub refuses to keep
      (`MishkaCmsCore.Agent.SecretShapes`: `sk_`, `ghp_`, `xoxb-`, a plugin's own on
      `"agent:secret_shapes"`), a `Bearer` value, a JSON Web Token or a private key's block;
    * `:email`: an email address, unless its domain is kept for examples and can never be a real
      mailbox (RFC 2606, RFC 6761): `example.com`, `example.net`, `example.org` and their
      subdomains, a name ending in `.example`, `.test`, `.invalid` or `.localhost`, and
      `localhost`. A docs post that shows `ada@example.com` is not held back for it;
    * `:phone`: a phone number: nine to fifteen digits after a `+`, or three groups of digits
      split by spaces, dots or dashes (`(555) 010-2030`, `050 123 4567`). A date, a time or an
      order number of one run of digits is not one.

  It reads everything a search shows of the text: its title, its headings and its pieces. It
  answers the shapes, never the values.
  """
  use MishkaAutomation.Knowledge.Enricher,
    key: "private_shapes",
    label: "Private shapes",
    summary: "Holds back a text with a key, a phone number or an email address."

  alias MishkaCmsCore.Agent.SecretShapes

  @impl true
  def enrich(facts, pieces, _context) do
    text = Enum.join([facts.title | Enum.flat_map(pieces, &read/1)], "\n")
    %{facts | private: Enum.uniq(facts.private ++ shapes(text))}
  end

  defp read(piece), do: List.wrap(piece[:heading_path]) ++ [piece.text]

  @doc """
  The private shapes `text` holds, in the order `:key`, `:email`, `:phone`.

      iex> MishkaAutomation.Knowledge.Enricher.PrivateShapes.shapes("Write to desk@shop.co")
      [:email]
      iex> MishkaAutomation.Knowledge.Enricher.PrivateShapes.shapes("Write to desk@example.com")
      []
      iex> MishkaAutomation.Knowledge.Enricher.PrivateShapes.shapes("Refunds take 14 days.")
      []
  """
  @spec shapes(String.t()) :: [atom()]
  def shapes(text) do
    [key: key?(text), email: email?(text), phone: phone?(text)]
    |> Enum.filter(&elem(&1, 1))
    |> Enum.map(&elem(&1, 0))
  end

  @doc """
  `text` with each private shape in it written over, so what is kept of it names nobody: an email
  address becomes `person@example.com`, a phone number `+1 555 010 0100` and a key `[key]`. It reads
  as before, so a workflow tried on it goes the same way.

      iex> MishkaAutomation.Knowledge.Enricher.PrivateShapes.written_over("Write to desk@shop.co")
      "Write to person@example.com"
      iex> MishkaAutomation.Knowledge.Enricher.PrivateShapes.written_over("Call +1 555 010 9999")
      "Call +1 555 010 0100"
      iex> MishkaAutomation.Knowledge.Enricher.PrivateShapes.written_over("Refunds take 14 days.")
      "Refunds take 14 days."
  """
  @spec written_over(String.t()) :: String.t()
  def written_over(text) do
    text
    |> without_keys()
    |> without_emails("person@example.com")
    |> without_phones("+1 555 010 0100")
  end

  @doc "`text` with each secret's shape in it as `[key]`."
  @spec without_keys(String.t()) :: String.t()
  def without_keys(text) do
    text
    |> String.replace(private_key(), "[key]")
    |> String.replace(bearer(), "Bearer [key]")
    |> String.replace(web_token(), "[key]")
    |> String.replace(words(), &if(SecretShapes.secret_shaped?(&1), do: "[key]", else: &1))
  end

  @doc """
  The secrets `text` holds, each once, for telling one from another: never kept or shown.
  """
  @spec keys(String.t()) :: [String.t()]
  def keys(text) do
    {found, rest} =
      Enum.reduce([private_key(), bearer(), web_token()], {[], text}, fn shape, {found, text} ->
        {found ++ List.flatten(Regex.scan(shape, text)), String.replace(text, shape, " ")}
      end)

    words()
    |> Regex.scan(rest)
    |> List.flatten()
    |> Enum.filter(&SecretShapes.secret_shaped?/1)
    |> then(&(found ++ &1))
    |> Enum.map(&(&1 |> String.replace(~r/\ABearer\s+/, "") |> String.trim_trailing(".")))
    |> Enum.uniq()
  end

  @doc "`text` with `word` in place of each email address that may be a real mailbox."
  @spec without_emails(String.t(), String.t()) :: String.t()
  def without_emails(text, word),
    do: String.replace(text, email(), &if(mailbox?(&1), do: word, else: &1))

  @doc "`text` with `word` in place of each phone number."
  @spec without_phones(String.t(), String.t()) :: String.t()
  def without_phones(text, word),
    do: String.replace(text, phone(), &if(digits(&1) in 9..15, do: word, else: &1))

  defp mailbox?(address),
    do: not Regex.match?(reserved(), address |> String.split("@") |> List.last())

  # A key's own letters, without the quotes, brackets and signs it is written in: `k = "sk_…"`.
  defp words, do: ~r/[^\s"'`,;:=?&()\[\]{}<>|]{12,}/u
  defp bearer, do: ~r/\bBearer\s+[A-Za-z0-9._~+\/-]{16,}/
  defp web_token, do: ~r/\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}/

  # A PEM block, or what is left of one that was cut before its end.
  defp private_key,
    do:
      ~r/-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY(?: BLOCK)?-----(?:.*?-----END (?:[A-Z0-9]+ )*PRIVATE KEY(?: BLOCK)?-----|[A-Za-z0-9+\/=\s]*)/s

  defp email, do: ~r/[A-Za-z0-9._%+-]+@([A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,})/u

  # A number with its country's code, or without. One shape for both, so the number written over
  # another is never read as a number again.
  defp phone,
    do:
      ~r/(?<![\w+])\+\d[\d\s().-]{7,18}\d(?![\w-])|(?<![\w.-])\(?\d{2,4}\)?[\s.-]\d{3,4}[\s.-]\d{3,4}(?![\w-])/u

  defp key?(text) do
    Enum.any?([private_key(), bearer(), web_token()], &Regex.match?(&1, text)) or
      words()
      |> Regex.scan(text)
      |> Enum.any?(fn [word] -> SecretShapes.secret_shaped?(word) end)
  end

  defp email?(text) do
    email()
    |> Regex.scan(text, capture: :all_but_first)
    |> Enum.any?(fn [domain] -> not Regex.match?(reserved(), domain) end)
  end

  defp reserved, do: ~r/(?:^|\.)(?:example\.(?:com|net|org)|example|test|invalid|localhost)$/i

  defp phone?(text) do
    phone()
    |> Regex.scan(text)
    |> Enum.any?(fn [found] -> digits(found) in 9..15 end)
  end

  defp digits(found), do: found |> String.replace(~r/\D/, "") |> String.length()
end
