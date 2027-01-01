# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.Uses do
  @moduledoc """
  What a workflow uses, read from its lane (`MishkaAutomationWeb.Workflow.Page.lane/1`): its tools,
  skills, models and the knowledge it reads, and what an AI step asks. A workflow with no AI step
  (`:ai` or `:agent`, as a coding agent's step is) uses no skill and no model.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Plugins, Tools}
  alias MishkaAutomationWeb.Routes

  @ai [:ai, :agent]

  @typedoc """
  One group of "What it uses": its chips, each with the page it opens, and what it says when it
  has none.
  """
  @type group :: %{
          key: atom(),
          label: String.t(),
          none: String.t(),
          mono?: boolean(),
          items: [%{label: String.t(), href: String.t() | nil}]
        }

  @doc "Whether the lane has an AI step (`:ai` or `:agent`)."
  @spec ai?([map()]) :: boolean()
  def ai?(lane), do: Enum.any?(lane, &(&1.kind in @ai))

  @doc "What an AI step asks (its goal, for an agent step), for its drawer; nil for any other step."
  @spec prompt(map()) :: String.t() | nil
  def prompt(%{ai: %{"prompt" => prompt}}) when is_binary(prompt) and prompt != "",
    do: prompt

  def prompt(_step), do: nil

  ## What it uses

  @doc """
  "What it uses": its tools, skills, models and the knowledge it reads, as four groups; the
  skills' links name `site_id`, the workflow's site, and the knowledge and the models are the ones the page read
  (`MishkaAutomationWeb.Workflow.Page.knowledge_reads/2`, `MishkaAutomationWeb.Workflow.Page.ai_models/2`).
  """
  @spec uses([map()], [item], [item], String.t()) :: [group()]
        when item: %{label: String.t(), href: String.t()}
  def uses(lane, knowledge, models, site_id) do
    no_ai = gettext("None. It has no AI step.")
    no_skill = if ai?(lane), do: gettext("None. Its steps load no skill."), else: no_ai

    [
      group(:tools, gettext("Tools"), gettext("None. It has no tool step."), false, tools(lane)),
      group(:skills, gettext("Skills"), no_skill, true, skills(lane, site_id)),
      group(:models, gettext("Models"), no_ai, false, models(lane, models)),
      group(
        :knowledge,
        gettext("Knowledge it reads"),
        gettext("None. It has no Search Knowledge step."),
        false,
        knowledge
      )
    ]
  end

  defp group(key, label, none, mono?, items),
    do: %{key: key, label: label, none: none, mono?: mono?, items: items}

  # A "Use a CMS tool" step names the tool it calls and an agent every tool its model may use, each by
  # its name in the Library and linked to its page; any other tool step (an HTTP call, an email) is its
  # step type, by the type's name.
  defp tools(lane), do: lane |> Enum.flat_map(&tools_of/1) |> Enum.uniq()

  defp tools_of(%{kind: :tool, tool: tool}) when is_binary(tool), do: [library_tool(tool)]

  defp tools_of(%{kind: :tool, type: type}) when is_binary(type),
    do: [%{label: type_name(type), href: Routes.step_type_path(type)}]

  defp tools_of(%{ai: %{"tools" => tools}}) when is_list(tools),
    do: Enum.map(tools, &library_tool/1)

  defp tools_of(_step), do: []

  defp library_tool(name), do: %{label: Tools.name_of(name), href: Routes.tool_path(name)}

  defp type_name(type) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> module.info().label
      :error -> type
    end
  end

  # The skills of its AI steps and of its coding agents, by name, each opening its page.
  defp skills(lane, site_id) do
    for %{skills: skills} <- lane,
        slug <- skills,
        uniq: true,
        do: %{label: slug, href: Routes.skill_path(slug, nil, site_id)}
  end

  # The models its AI steps ask, read by the tab, and the coding agents its steps give work to.
  defp models(lane, models) do
    agents =
      for %{agent: name} when is_binary(name) <- lane,
          uniq: true,
          do: %{label: name, href: Routes.agents_path()}

    models ++ agents
  end
end
