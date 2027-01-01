# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Page.PublishForm do
  @moduledoc """
  What a workflow's own page asks before it publishes (#56, "Before ... can be published"): what changed,
  for who wants to say it, and whether the owner and the people who answer its cards are told. Saving it
  writes nothing: the page hears the form's `{:form_saved, ...}` and publishes with both
  (`MishkaAutomation.Workflow`'s `:go_live`).

  The builder's window asks the same and needs the note (`MishkaAutomation.Builder.PublishNote`).
  """
  use Ash.Resource,
    domain: MishkaAutomation,
    fragments: [MishkaAutomation.Builder.PublishAsked],
    extensions: [MishkaGervaz.Resource]

  alias MishkaAutomation.Builder.PublishAsked

  mishka_gervaz do
    form do
      identity do
        name :publish_workflow
      end

      fields do
        field :note, :textarea do
          position :first
          max_length 160

          ui do
            label &PublishAsked.label/0
            placeholder &PublishAsked.placeholder/0
            description &PublishAsked.description/0
            extra &PublishAsked.extra/1
          end
        end
      end
    end
  end
end
