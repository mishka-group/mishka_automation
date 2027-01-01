# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.PageParts do
  @moduledoc """
  What an agent may put on a page of the site it works on (#412), which the hub offers as tools
  (`MishkaAutomation.Hooks.HubTools`) and the assistant of the page editor has beside the editor's own
  (`MishkaAutomation.AI.Assistant`):

  | Action | Tool | Answers |
  |---|---|---|
  | `:read_pictures` | `media.find` | `MishkaAutomation.Builder.Pictures.search/2` |
  | `:read_components` | `components.find` | `MishkaAutomation.Builder.PageComponents.search/2` |
  | `:write_details` | `page.details` | `MishkaAutomation.Builder.PageDetails.run/2` |
  | `:read_pages` | `pages.find` | `MishkaAutomation.Builder.PageList.search/2` |
  | `:add_component` | `components.add` | `MishkaAutomation.Builder.NewComponent.add/3` |

  Each works as the caller, on the caller's site: a site user's own, a master's the one the call names.
  The last three are the assistant's alone: one writes the page its person has open, one names what it may
  change beside it, and one makes a new component after a person said yes.
  """
  use Ash.Resource, domain: MishkaAutomation

  alias MishkaAutomation.Builder.{NewComponent, PageComponents, PageDetails, PageList, Pictures}

  @types ~r/\A(string|integer|float|boolean|list)\z/

  actions do
    action :read_pictures, :map do
      description "Finds pictures of the site's media library by words, such as \"red mug\": up to eight, each with its name, alt text, folder, size and shape. The newest with no words."

      argument :words, :string do
        description "What the picture shows, a few words; the newest pictures without them."
        constraints max_length: 200
      end

      run fn %{arguments: arguments}, context ->
        Pictures.search(arguments[:words], of(context))
      end
    end

    action :read_components, :map do
      description "Finds components of the site by words or by name, such as \"card\": the best three with the call that places each, its attributes and slots, and the names of the others."

      argument :words, :string do
        description "What the component is, or its name; the names alone without them."
        constraints max_length: 200
      end

      run fn %{arguments: arguments}, context ->
        PageComponents.search(arguments[:words], of(context))
      end
    end

    action :read_pages, :map do
      description "Finds other pages and the layouts of the site by words of their title, name or address: up to eight of each, with the source and the id that the document tools take."

      argument :words, :string do
        description "Words of the title, the name or the address; the first ones without them."
        constraints max_length: 200
      end

      run fn %{arguments: arguments}, context ->
        PageList.search(arguments[:words], of(context))
      end
    end

    action :write_details, :map do
      description "Sets the title, the description or the share picture of the page the person has open, in its draft: send only what changes. With none of them it answers how they stand."

      argument :title, :string do
        description "What the page is called, up to 200 letters."
        constraints max_length: 200
      end

      argument :description, :string do
        description "What a search result says under the title: one or two sentences, up to 500 letters."
        constraints max_length: 500
      end

      argument :picture, :string do
        description "The picture shown when the page is shared: media:<id> as media.find answered it."
        constraints max_length: 200
      end

      run fn %{arguments: arguments} = input, context ->
        PageDetails.run(arguments, Map.put(of(context), :origin, origin(input)))
      end
    end

    action :add_component, :map do
      description "Makes a new component for the site, after a person said yes to its markup. One that is there is never changed."

      argument :name, :string do
        description "Small letters, with a - between words, such as opening-hours. No component of the site has it yet."
        allow_nil? false
        constraints max_length: 60
      end

      argument :description, :string do
        description "What it is for, in one sentence a person reads."
        allow_nil? false
        constraints max_length: 300
      end

      argument :template, :string do
        description "Its HEEx: one element with Tailwind classes, attributes read as {@title}. No slot, script, style, Elixir or address of a picture."
        allow_nil? false
        constraints max_length: 8_000
      end

      argument :attributes, {:array, :map} do
        description "What the markup reads with @: each a name, and a type other than a text. One with no default and not needed is empty when it is not given."
        default []

        constraints max_length: 20,
                    items: [
                      fields: [
                        name: [type: :string, allow_nil?: false, constraints: [max_length: 40]],
                        type: [type: :string, constraints: [match: @types]],
                        default: [type: :term],
                        choices: [type: {:array, :string}],
                        needed: [type: :boolean],
                        help: [type: :string, constraints: [max_length: 200]]
                      ]
                    ]
      end

      run fn %{arguments: arguments} = input, context ->
        NewComponent.add(
          NewComponent.given(arguments),
          Map.put(of(context), :origin, origin(input)),
          input.context[:shared] || %{}
        )
      end
    end
  end

  defp origin(%{context: %{shared: %{automation_origin: %{} = origin}}}), do: origin
  defp origin(_no_run), do: %{}

  # A site user's own site, whatever tenant is named.
  defp of(%{actor: actor, tenant: tenant}),
    do: %{actor: actor, site_id: Map.get(actor || %{}, :site_id) || tenant}
end
