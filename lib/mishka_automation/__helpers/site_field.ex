# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.SiteField do
  @moduledoc """
  What every gervaz form's site picker (`field :site_id, :relation`) shares: its label, and when
  it stays as the page handed it.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @doc "The site picker's label."
  @spec label() :: String.t()
  def label, do: dgettext("mishka_gervaz", "Site")

  @doc """
  Whether the page handed the form its site (a site admin's own, or the site a master opened the
  form from), so the picker shows it and cannot change it. A master on All sites hands no site
  (`site_id: nil`), and picks one in the form.
  """
  @spec handed?(map()) :: boolean()
  def handed?(%{defaults: %{site_id: site_id}}) when is_binary(site_id), do: true
  def handed?(_state), do: false
end
