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
      `"agent:secret_shapes"`), a `Bearer` value or a JSON Web Token;
    * `:email`: an email address;
    * `:phone`: a phone number: nine to fifteen digits after a `+`, or three groups of digits
      split by spaces, dots or dashes (`(555) 010-2030`, `050 123 4567`). A date, a time or an
      order number of one run of digits is not one.

  It answers the shapes, never the values.
  """
  use MishkaAutomation.Knowledge.Enricher,
    key: "private_shapes",
    label: "Private shapes",
    summary: "Holds back a text with a key, a phone number or an email address."

  alias MishkaCmsCore.Agent.SecretShapes

  @impl true
  def enrich(facts, pieces, _context) do
    text = Enum.map_join(pieces, "\n", & &1.text)
    %{facts | private: Enum.uniq(facts.private ++ shapes(text))}
  end

  @doc """
  The private shapes `text` holds, in the order `:key`, `:email`, `:phone`.

      iex> MishkaAutomation.Knowledge.Enricher.PrivateShapes.shapes("Write to desk@example.com")
      [:email]
      iex> MishkaAutomation.Knowledge.Enricher.PrivateShapes.shapes("Refunds take 14 days.")
      []
  """
  @spec shapes(String.t()) :: [atom()]
  def shapes(text) do
    [key: key?(text), email: Regex.match?(email(), text), phone: phone?(text)]
    |> Enum.filter(&elem(&1, 1))
    |> Enum.map(&elem(&1, 0))
  end

  defp key?(text) do
    Regex.match?(~r/\bBearer\s+[A-Za-z0-9._~+\/-]{16,}/, text) or
      Regex.match?(~r/\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}/, text) or
      text
      |> String.split()
      |> Enum.any?(&(String.length(&1) >= 12 and SecretShapes.secret_shaped?(&1)))
  end

  defp email, do: ~r/[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}/u

  defp phone?(text) do
    Enum.any?(
      [
        ~r/(?<![\w+])\+\d[\d\s().-]{7,18}\d(?![\w-])/u,
        ~r/(?<![\w.-])\(?\d{2,4}\)?[\s.-]\d{3,4}[\s.-]\d{3,4}(?![\w-])/u
      ],
      fn pattern ->
        pattern
        |> Regex.scan(text)
        |> Enum.any?(fn [found | _groups] -> digits(found) in 9..15 end)
      end
    )
  end

  defp digits(found), do: found |> String.replace(~r/\D/, "") |> String.length()
end
