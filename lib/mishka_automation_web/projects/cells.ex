# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Projects.Cells do
  @moduledoc """
  The cells of the Projects page's table (`MishkaAutomation.Resources.Fragments.ProjectAdmin`): a
  project's name with what it is for and, for a master on All sites, its site; its workflows; its
  people.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.{Components, Pickers}
  alias MishkaCmsCoreWeb.Templates.SiteCell

  @doc "The name cell: the folder mark, the name, what it is for and, across sites, its site."
  @spec name(map(), map()) :: Phoenix.LiveView.Rendered.t()
  def name(record, state) do
    assigns = %{
      id: record.id,
      name: Pickers.project_name(record),
      description: record.description,
      site: site(SiteCell.shown?(state), record)
    }

    ~H"""
    <span class="flex min-w-0 items-center gap-2.5" data-testid="project-name">
      <span class="flex size-8 flex-none items-center justify-center rounded-[10px] bg-[#f2f1fc] text-[#4f4bcc]">
        <Components.glyph name="folder" size={15} />
      </span>
      <span class="flex min-w-0 flex-col">
        <span class="flex min-w-0 items-center gap-1.5">
          <span class="truncate text-[13px] font-bold text-[#17161a]">{@name}</span>
          <Components.site_label :if={@site} name={@site} testid="project-site" />
        </span>
        <span :if={@description} class="truncate text-[11.5px] font-medium text-[#6f6d68]">
          {@description}
        </span>
      </span>
    </span>
    """
  end

  defp site(true, record) do
    case SiteCell.name(record) do
      "" -> nil
      name -> name
    end
  end

  defp site(false, _record), do: nil

  @doc "How many workflows the project holds."
  @spec workflows(map()) :: Phoenix.LiveView.Rendered.t()
  def workflows(record) do
    assigns = %{count: record.workflow_count || 0}

    ~H"""
    <span class="text-[12.5px] font-semibold text-[#3a382f]" data-testid="project-workflows">
      {gettext(".input {$count :number}\n.match $count\none {{1 workflow}}\n* {{{$count} workflows}}",
        count: @count
      )}
    </span>
    """
  end

  @doc "How many people hold a role in the project."
  @spec people(map()) :: Phoenix.LiveView.Rendered.t()
  def people(record) do
    assigns = %{count: record.member_count || 0}

    ~H"""
    <span class="text-[12.5px] font-semibold text-[#3a382f]" data-testid="project-people">
      {gettext(".input {$count :number}\n.match $count\none {{1 person}}\n* {{{$count} people}}",
        count: @count
      )}
    </span>
    """
  end
end
