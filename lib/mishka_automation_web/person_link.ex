# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.PersonLink do
  @moduledoc """
  A person's name as a link to their People page, only for a reader who may open it: one who holds the
  page's permissions (`automation.people.person`), and only for a person they are told by name: "A master"
  and "someone" (`MishkaAutomation.People.shown/2`) are words, not links. Everyone else reads the name
  alone, so no name ends in "You don't have permission". No query.

      <PersonLink.name id={@task.made_by_id} name={@task.made_by_text} viewer={@context.actor}>

  A page that draws its own button, or a list of links, asks `path/4` and leaves the link out at nil.
  """

  use Phoenix.Component

  alias MishkaAutomation.People
  alias MishkaAutomationWeb.{Routes, SidebarMenu}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  attr(:id, :string, default: nil)
  attr(:name, :string, required: true, doc: "the person as `viewer` is shown them")
  attr(:viewer, :map, default: nil)
  attr(:tab, :string, default: nil, doc: "the tab of their page the link opens")
  attr(:class, :any, default: nil)
  attr(:link_class, :any, default: "no-underline", doc: "added where it is a link")
  attr(:rest, :global)
  slot(:inner_block, doc: "what is drawn in place of the name alone")

  @doc "The name, or what the slot draws of it: a link when `viewer` may open the page, else plain."
  @spec name(map()) :: Phoenix.LiveView.Rendered.t()
  def name(assigns) do
    assigns =
      assign(assigns, :to, path(assigns.id, assigns.name, assigns.viewer, assigns.tab))

    ~H"""
    <.link :if={@to} navigate={@to} class={[@class, @link_class]} {@rest}>
      {render_slot(@inner_block) || @name}
    </.link>
    <span :if={!@to} class={@class} {@rest}>{render_slot(@inner_block) || @name}</span>
    """
  end

  @doc "The address of the page of the person `id`, shown to `viewer` as `name`; nil when they may not open it."
  @spec path(String.t() | nil, String.t() | nil, map() | nil, String.t() | nil) ::
          String.t() | nil
  def path(id, name, viewer, tab \\ nil)

  def path(id, name, viewer, tab) when is_binary(id) do
    case People.named?(name) and AccessPermissions.match?(viewer, %{}, permissions: permissions()) do
      true -> Routes.person_path(id, tab)
      false -> nil
    end
  end

  def path(_nobody, _name, _viewer, _tab), do: nil

  defp permissions, do: SidebarMenu.permissions("automation.people.person")
end
