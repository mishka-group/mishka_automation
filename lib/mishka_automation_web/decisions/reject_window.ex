# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Decisions.RejectWindow do
  @moduledoc """
  The one window a decision card is refused in, on every page that does (Decisions, One run, a request to go
  up): what was wrong, in the person's words, and whether it is kept as a lesson
  (`MishkaAutomation.Decisions.RejectForm`). So a refusal says its kind wherever it was given, which
  "Read your runs" of an eval suite and the lessons go by.

  A page draws `window/1` once with the card it is open for (nil: closed), opens it with
  `MishkaCmsCoreWeb.Live.Admin.Windows.open/2`, and hears `{:form_saved, :create, %RejectForm{}}`, whose
  `kept` is the answered card, or `{:form_cancelled, RejectForm}`.

  Test ids: `reject-submit`; its form's id starts with `reject-form`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Decisions.{Card, RejectForm}
  alias MishkaAutomationWeb.{Components, UIAdapter}
  alias MishkaAutomationWeb.Decisions.Press
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  attr(:id, :string, required: true)
  attr(:card, :map, default: nil, doc: "the card as the person read it; nil draws no form")

  attr(:round, :integer,
    required: true,
    doc: "a new number for each opening starts the form anew"
  )

  attr(:user, :map, required: true)
  attr(:title, :string, default: nil)
  attr(:sub, :string, default: nil, doc: "what a refusal does; the card's own words unless given")
  attr(:label, :string, default: nil, doc: "the button; the card's own words unless given")

  def window(assigns) do
    decision = assigns.card && assigns.card.decision

    assigns =
      assign(assigns,
        form_id: "reject-form-#{assigns.round}",
        title: assigns.title || gettext("Reject this card"),
        sub: assigns.sub || Card.reject_text(decision),
        label: assigns.label || Card.reject_label(decision)
      )

    ~H"""
    <UIAdapter.window
      id={@id}
      icon="x"
      tone={:danger}
      title={@title}
      sub={@sub}
      request_close={Windows.ask_close(@id)}
      class="sm:w-[min(640px,calc(100vw-48px))]"
    >
      <.live_component
        :if={@card}
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={RejectForm}
        current_user={@user}
        submit={:external}
        notify_dirty
        defaults={
          %{
            card_id: @card.id,
            version: to_string(Press.version(@card)),
            reason_kind: "wrong",
            lesson?: Card.lesson?(@card)
          }
        }
      />
      <:footer>
        <span class="flex-auto"></span>
        <Components.action_button
          phx-click={Windows.ask_close(@id)}
          class="h-10! rounded-[11px]! px-3.5! text-[12.5px]!"
        >
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:danger}
          type="submit"
          form={@form_id <> "-form"}
          class="px-[18px]!"
          data-testid="reject-submit"
        >
          {@label}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end
end
