# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.NoteModel do
  @moduledoc """
  Whether a site lets a person pick another model for one note of what changed
  (`MishkaAutomation.ChangeNote`), set under "Which model does which job" on its Models page.

  Off as shipped: the one who publishes may pick another of the site's models for that note. On, the
  model of the job "What changed" writes every one of them: no other is offered, and one that a page
  names all the same is not asked. Kept as one of Automation's settings
  (`MishkaAutomation.Settings.Store`), read from memory.
  """

  alias MishkaAutomation.Settings.Store

  @key "automation.models.what_changed"

  @doc "The settings key it is kept under."
  @spec key() :: String.t()
  def key, do: @key

  @doc "Whether the job's own model writes every note of `site_id`: the site's choice, else All sites', else false."
  @spec always?(String.t() | nil) :: boolean()
  def always?(site_id), do: Store.map(@key, site_id)["always"] == true

  @doc "Keeps `always?` for `site_id` as `actor`, who must hold Automation's settings area; writes nothing for what is kept already."
  @spec put(map(), String.t() | nil, boolean() | nil) :: {:ok, term()} | {:error, term()}
  def put(_actor, _site_id, nil), do: {:ok, nil}

  def put(actor, site_id, always?) when is_boolean(always?) do
    case always?(site_id) do
      ^always? -> {:ok, always?}
      _other -> Store.put(actor, site_id, @key, %{"always" => always?})
    end
  end
end
