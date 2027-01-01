# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.PageLook do
  @moduledoc """
  The colours a site's theme names, as a model is told them (#412), so that what it makes has the look of
  the site: each is a Tailwind colour there, `accent` as in `bg-accent` or `text-accent`.

  They are read from the `@theme` blocks the editor's preview is drawn with
  (`MishkaCmsCore.Runtime.RuntimePreview.theme_source/1`), the site's own and the shared ones, a query each.
  A kit names hundreds, a shade for each state of a button: the forty with the shortest names are the
  ones a page is made of, and the rest are left out. Of a list alone a small model takes the greys, so the
  main one is named too (`main/1`).
  """

  alias MishkaCmsCore.Runtime.RuntimePreview

  @most 40
  @colour ~r/--color-([a-z][a-z0-9-]*)\s*:/i

  @doc "The names of the colours of `site_id`, the plainest first; none for a theme that names none."
  @spec colours(String.t()) :: [String.t()]
  def colours(site_id), do: site_id |> RuntimePreview.theme_source() |> named()

  @doc """
  The colours the theme `css` names.

      iex> MishkaAutomation.Builder.PageLook.named("@theme { --color-accent-hover-dark: #111; --color-accent: #222; }")
      ["accent", "accent-hover-dark"]
  """
  @spec named(String.t()) :: [String.t()]
  def named(css) do
    @colour
    |> Regex.scan(css, capture: :all_but_first)
    |> List.flatten()
    |> Enum.uniq()
    |> Enum.sort_by(&length(String.split(&1, "-")))
    |> Enum.take(@most)
  end

  @doc """
  The main colour among `names`, by the names themes give it; nil when none is called so.

      iex> MishkaAutomation.Builder.PageLook.main(["ground", "accent", "brand"])
      "brand"
      iex> MishkaAutomation.Builder.PageLook.main(["ground", "primary-dark", "primary-light"])
      "primary-light"
      iex> MishkaAutomation.Builder.PageLook.main(["ground"])
      nil
  """
  @spec main([String.t()]) :: String.t() | nil
  def main(names) do
    called =
      for suffix <- ["", "-light", "-500"], name <- ~w(primary brand accent), do: name <> suffix

    Enum.find(called, &(&1 in names))
  end
end
