# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Drafter do
  @moduledoc """
  "Describe it" (#325) as the core knows it: whether somebody can draft a workflow from a person's
  own words on a site. The core has no assistant of
  its own, so the AI part names the module on the event `"automation:drafter"`
  (`MishkaAutomation.Events.drafter/0`), run in the site's pipeline.

  A new workflow started with `describe` keeps the sentence as the first message of the talk about it
  (`MishkaAutomation.Resources.Changes.KeepWish`), in the same transaction. The builder opens on its
  Assistant tab while that message waits, and the tab sends it once: from then on an answer follows
  it, however often the page is loaded.
  """

  alias MishkaAutomation.Engine.Hooks
  alias MishkaAutomation.Events
  alias MishkaAutomation.Settings.Switch

  @doc "Why nobody can draft on `site_id`, in a sentence; nil when somebody can."
  @callback missing(site_id :: String.t()) :: String.t() | nil

  @doc """
  The module that drafts on `site_id`, or nil when none does there; with no site, the one installed on
  this host.
  """
  @spec on(String.t() | nil) :: module() | nil
  def on(site_id) do
    with true <- site_id == nil or Switch.on?(site_id),
         %{drafter: module} when is_atom(module) <-
           Hooks.call(Events.drafter(), %{drafter: nil, site_id: site_id}, site_id) do
      module
    else
      _nobody -> nil
    end
  end

  @doc """
  Whether a sentence can be drafted on `site_id`: `:ok`, `:none` when nothing there drafts, so no page
  offers it, or `{:error, sentence}` with what is missing. For a master who has not picked the site yet
  (`nil`), `:ok` when somebody drafts on this host: the site is asked once it is picked, and again when
  the form is sent.
  """
  @spec ready(String.t() | nil) :: :ok | :none | {:error, String.t()}
  def ready(site_id) do
    case {on(site_id), site_id} do
      {nil, _site} -> :none
      {_module, nil} -> :ok
      {module, site_id} -> said(module.missing(site_id))
    end
  end

  defp said(nil), do: :ok
  defp said(sentence), do: {:error, sentence}
end
