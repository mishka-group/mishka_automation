# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.PageParts do
  @moduledoc """
  What an agent may put on a page of the site it works on (#412), two reads that the hub offers as tools
  (`MishkaAutomation.Hooks.HubTools`) and the assistant of the page editor has beside the editor's own
  (`MishkaAutomation.AI.Assistant`):

  | Action | Tool | Answers |
  |---|---|---|
  | `:read_pictures` | `media.find` | `MishkaAutomation.Builder.Pictures.search/2` |
  | `:read_components` | `components.find` | `MishkaAutomation.Builder.PageComponents.search/2` |

  Both read as the caller, on the caller's site: a site user's own, a master's the one the call names.
  """
  use Ash.Resource, domain: MishkaAutomation

  alias MishkaAutomation.Builder.{PageComponents, Pictures}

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
  end

  # A site user's own site, whatever tenant is named.
  defp of(%{actor: actor, tenant: tenant}),
    do: %{actor: actor, site_id: Map.get(actor || %{}, :site_id) || tenant}
end
