# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Worth do
  @moduledoc """
  Whether a captured page is worth keeping, by plain rules and no model (`docs/knowledge.md`, "Cleaning"): an error page that
  answered 200, a sign-in page, a page that is only a list of links, and one with next to no words. A source leaves such a
  page out and counts it with its reason (`MishkaAutomation.Knowledge.Sources`); of one a person captures themselves the
  capture says so and asks (`MishkaAutomation.Knowledge.Capture`). Each rule looks at a short page only: a long text that is
  about errors or signing in is a text.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.{Cleaner, Parser}

  @reasons [:error_page, :sign_in, :links, :short]
  @short 15
  @few 1_200
  @links 0.9
  @error ~r/\A(?:error\s*)?(?:40[0-9]|410|429|50[0-9])\b|\b(?:page|document|site) (?:not|cannot be|could not be|can't be) found\b|\bnot found\z|\baccess denied\b|\b(?:internal server error|bad gateway|service unavailable|gateway time-?out)\b|\bthis page (?:does not|doesn't|no longer) exists?\b|\b(?:checking your browser|verify you are human|just a moment)\b|p[aá]gina no encontrada|page (?:introuvable|non trouv[eé]e)|seite nicht gefunden|الصفحة غير موجودة/iu
  @sign_in ~r/\A(?:please )?(?:sign in|log ?in|sign-in|login)(?: to| or| with| required|\z|\W)|\b(?:forgot(?:ten)? (?:your )?password|you (?:must|need to) (?:be (?:logged|signed) in|log in|sign in))\b|\Ainiciar sesi[oó]n|\Ase connecter|\Aanmelden\z|\Aتسجيل الدخول/iu

  @typedoc "Why a page says too little to keep."
  @type reason :: :error_page | :sign_in | :links | :short

  @doc "Every reason, the strongest first."
  @spec reasons() :: [reason()]
  def reasons, do: @reasons

  @doc """
  Why a page of `title` and `blocks` is not worth keeping, or nil. `linked` is the share of its words that stand in a link, as
  its parser says it.

      iex> alias MishkaAutomation.Knowledge.Worth
      iex> Worth.doubt("404", [%{type: :paragraph, text: "The page you look for is not here."}])
      :error_page
      iex> Worth.doubt("Refunds", [%{type: :paragraph, text: "Refunds take 14 days, and the desk signs each one of them."}])
      nil
  """
  @spec doubt(String.t() | nil, [Parser.block()], float()) :: reason() | nil
  def doubt(title, blocks, linked \\ 0.0) do
    words = blocks |> Enum.reject(&(&1.type == :heading)) |> Enum.map_join(" ", &Cleaner.words/1)

    page = %{
      words: words,
      heads: [title || "" | for(%{type: :heading, text: text} <- blocks, do: text)],
      told: "#{title} #{words}" |> String.trim() |> String.length(),
      linked: linked,
      few?: String.length(words) <= @few,
      shows?: Enum.any?(blocks, &(&1.type in [:code, :table]))
    }

    Enum.find(@reasons, &doubt?(&1, page))
  end

  defp doubt?(:error_page, %{few?: true} = page), do: says?([page.words | page.heads], @error)
  defp doubt?(:sign_in, %{few?: true} = page), do: says?(page.heads, @sign_in)
  defp doubt?(:links, %{shows?: false, linked: linked}), do: linked >= @links
  defp doubt?(:short, %{shows?: false} = page), do: page.words == "" or page.told < @short
  defp doubt?(_reason, _page), do: false

  defp says?(texts, pattern), do: Enum.any?(texts, &Regex.match?(pattern, String.trim(&1)))

  @doc ~s(A reason as a person reads it, after "It was left out:".)
  @spec text(reason() | String.t()) :: String.t()
  def text(reason) when is_binary(reason),
    do: @reasons |> Enum.find(:short, &(Atom.to_string(&1) == reason)) |> text()

  def text(:error_page), do: gettext("an error page")
  def text(:sign_in), do: gettext("a sign-in page")
  def text(:links), do: gettext("a list of links only")
  def text(:short), do: gettext("next to no words")
end
