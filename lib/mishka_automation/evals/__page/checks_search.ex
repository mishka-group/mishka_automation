# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Page.ChecksSearch do
  @moduledoc """
  The search box of a tab of Checks and learning, as mishka_gervaz declares it: one text box, whose
  words say what it searches. `of` in the form's `defaults` picks it: `packs`, `findings`, `lessons`,
  `prompts`, `sites` or `judges`.

  It is never saved. What is typed is handed to the page as `{:checks_find, text}` (`typed/2`, the
  form's `on_validate` hook, run in the page's process), and the section puts it in the address
  (`MishkaAutomationWeb.Checks.Find`); words for a site (`sites`, `judges`) as
  `{:checks_find_site, text}` and `{:checks_find_judge, text}`. A Lua script never reaches it.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource, AshLua.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Page.ChecksSearch

  @most 80

  mishka_gervaz do
    form do
      identity do
        name :checks_search
      end

      source do
        actions do
          create :search
          read :read
        end

        access :update, false
      end

      fields do
        field :packs, :text do
          max_length 80
          visible &ChecksSearch.packs?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Find a pack or a check") end
            placeholder fn -> dgettext("mishka_gervaz", "Find a pack or a check…") end
          end
        end

        field :findings, :text do
          max_length 80
          visible &ChecksSearch.findings?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Find in what was found") end
            placeholder fn -> dgettext("mishka_gervaz", "Find in what was found…") end
          end
        end

        field :lessons, :text do
          max_length 80
          visible &ChecksSearch.lessons?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Find in the lessons") end
            placeholder fn -> dgettext("mishka_gervaz", "Find in the lessons…") end
          end
        end

        field :prompts, :text do
          max_length 80
          visible &ChecksSearch.prompts?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Find a workflow with a prompt") end
            placeholder fn -> dgettext("mishka_gervaz", "Find a workflow with a prompt…") end
          end
        end

        field :sites, :text do
          max_length 80
          visible &ChecksSearch.sites?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Find a site") end
            placeholder fn -> dgettext("mishka_gervaz", "Find a site…") end
          end
        end

        field :judges, :text do
          max_length 80
          visible &ChecksSearch.judges?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Find a site") end
            placeholder fn -> dgettext("mishka_gervaz", "Find a site…") end
          end
        end
      end

      hooks do
        on_validate &ChecksSearch.typed/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  lua do
    expose? false
  end

  actions do
    defaults [:read]

    create :search do
      description "The words typed; nothing is saved."
      accept [:packs, :findings, :lessons, :prompts, :sites, :judges]
      manual MishkaAutomation.Resources.Actions.Answer
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :packs, :string, public?: true, constraints: [max_length: @most]
    attribute :findings, :string, public?: true, constraints: [max_length: @most]
    attribute :lessons, :string, public?: true, constraints: [max_length: @most]
    attribute :prompts, :string, public?: true, constraints: [max_length: @most]
    attribute :sites, :string, public?: true, constraints: [max_length: @most]
    attribute :judges, :string, public?: true, constraints: [max_length: @most]
  end

  @doc "Whether the box searches the packs and their checks."
  @spec packs?(map()) :: boolean()
  def packs?(state), do: of(state) == :packs

  @doc "Whether the box searches the findings."
  @spec findings?(map()) :: boolean()
  def findings?(state), do: of(state) == :findings

  @doc "Whether the box searches the lessons."
  @spec lessons?(map()) :: boolean()
  def lessons?(state), do: of(state) == :lessons

  @doc "Whether the box searches the workflows by their name."
  @spec prompts?(map()) :: boolean()
  def prompts?(state), do: of(state) == :prompts

  @doc "Whether the box searches the sites."
  @spec sites?(map()) :: boolean()
  def sites?(state), do: of(state) == :sites

  @doc "Whether the box searches the sites and their judges."
  @spec judges?(map()) :: boolean()
  def judges?(state), do: of(state) == :judges

  defp of(state), do: (Map.get(state, :defaults) || %{})[:of]

  @doc "The form's `on_validate` hook: sends the words typed to the page as `{:checks_find, text}`, those for a site as `{:checks_find_site, text}`."
  @spec typed(map(), map()) :: map()
  def typed(%{"form" => %{"sites" => text}} = params, _state) when is_binary(text) do
    send(self(), {:checks_find_site, String.slice(text, 0, @most)})
    params
  end

  def typed(%{"form" => %{"judges" => text}} = params, _state) when is_binary(text) do
    send(self(), {:checks_find_judge, String.slice(text, 0, @most)})
    params
  end

  def typed(%{"form" => form} = params, _state) do
    case Map.take(form, ["packs", "findings", "lessons", "prompts"]) |> Map.values() do
      [text] when is_binary(text) -> send(self(), {:checks_find, String.slice(text, 0, @most)})
      _none -> :nothing
    end

    params
  end

  def typed(params, _state), do: params
end
