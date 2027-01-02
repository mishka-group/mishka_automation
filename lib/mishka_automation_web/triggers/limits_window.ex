# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Triggers.LimitsWindow do
  @moduledoc """
  The two windows of a trigger that lets words from outside in (#392), on a workflow's Triggers tab
  (`MishkaAutomationWeb.Triggers.Tab`), for who may publish the workflow:

    * `limits/1`: how much somebody outside the site may start through it in a day
      (`MishkaAutomation.Triggers.DayLimitsForm`);
    * `writers/1`: the writers a person knows there (`MishkaAutomation.GuardWriter`), with a form that adds one and a live list
      to find and take one away. A webhook that checks no signature can know nobody and says why.

  Both work on the trigger's own site, for its admins and for a master whatever site they picked.

  ## Test ids

  `trigger-limits-cancel`, `trigger-limits-save`, `trigger-writers`, `trigger-writers-none`, `trigger-writers-add`,
  `trigger-writers-close`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Guard.Limits
  alias MishkaAutomation.GuardWriter
  alias MishkaAutomation.Triggers.DayLimitsForm
  alias MishkaAutomationWeb.{Components, UIAdapter}
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  @limits "trigger-limits-window"
  @writers "trigger-writers-window"

  @doc "The id of the window of the limits."
  @spec limits_id() :: String.t()
  def limits_id, do: @limits

  @doc "The id of the window of the known writers."
  @spec writers_id() :: String.t()
  def writers_id, do: @writers

  @doc "Whether `trigger` lets words from outside in, so a limit may hold it."
  @spec limited?(map()) :: boolean()
  def limited?(%{type: type}), do: type not in ["manual", "schedule", "chat"]

  @doc "Whether `trigger` is told who wrote what it hears, so it may know somebody."
  @spec tells_writer?(map()) :: boolean()
  def tells_writer?(%{type: type}), do: type in ["webhook", "event"]

  attr(:trigger, :map, default: nil, doc: "the trigger whose limits are changed, nil for none")
  attr(:context, :map, required: true)
  attr(:round, :integer, required: true)

  @doc "The window of the trigger's limits."
  def limits(assigns) do
    assigns = assign(assigns, window: @limits, form_id: "trigger-limits-#{assigns.round}")

    ~H"""
    <UIAdapter.window
      id={@window}
      icon="shield"
      title={gettext("Limits")}
      sub={gettext("How much somebody outside the site may start through this trigger in a day.")}
      request_close={Windows.ask_close(@window)}
      class="sm:w-[min(720px,calc(100vw-48px))]"
    >
      <.live_component
        :if={@trigger}
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={DayLimitsForm}
        current_user={@context.actor}
        submit={:external}
        defaults={DayLimitsForm.defaults(@trigger)}
        notify_dirty
      />
      <:footer>
        <span class="flex-auto"></span>
        <Components.action_button
          phx-click={Windows.ask_close(@window)}
          data-testid="trigger-limits-cancel"
        >
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="trigger-limits-save"
        >
          {gettext("Save the limits")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  attr(:trigger, :map, default: nil, doc: "the trigger whose writers are shown, nil for none")
  attr(:context, :map, required: true)
  attr(:round, :integer, required: true)

  @doc "The window of the writers a person knows at the trigger."
  def writers(assigns) do
    assigns =
      assign(assigns,
        window: @writers,
        form_id: "guard-writer-#{assigns.round}",
        resource: GuardWriter,
        why_none: assigns.trigger && why_none(assigns.trigger)
      )

    ~H"""
    <UIAdapter.window
      id={@window}
      icon="users"
      title={gettext("Known writers")}
      sub={
        gettext(
          "Their day has room for more messages. What they write is still read as words from outside."
        )
      }
      request_close={Windows.ask_close(@window)}
      class="sm:w-[min(620px,calc(100vw-48px))]"
    >
      <div :if={@trigger} data-testid="trigger-writers" class="flex flex-col gap-4">
        <p
          :if={@why_none}
          class="m-0 text-[13px] font-medium text-[#3a382f]"
          data-testid="trigger-writers-none"
        >
          {@why_none}
        </p>
        <div :if={is_nil(@why_none)} class="flex flex-col gap-2.5">
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={@form_id}
            resource={@resource}
            current_user={@context.actor}
            submit={:external}
            defaults={%{trigger_id: @trigger.id, site_id: @trigger.site_id, door: @trigger.type}}
            notify_dirty
          />
          <div class="flex justify-end">
            <Components.action_button
              variant={:primary}
              type="submit"
              form={@form_id <> "-form"}
              data-testid="trigger-writers-add"
            >
              {gettext("Add them")}
            </Components.action_button>
          </div>
        </div>
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id={"guard-writers-" <> @trigger.id}
          resource={@resource}
          current_user={@context.actor}
          fixed_filters={%{trigger: @trigger.id}}
        />
      </div>
      <:footer>
        <span class="flex-auto"></span>
        <Components.action_button
          phx-click={Windows.ask_close(@window)}
          data-testid="trigger-writers-close"
        >
          {gettext("Close")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  defp why_none(%{type: "webhook"} = trigger) do
    cond do
      not Limits.checked?(trigger) ->
        gettext(
          "This webhook checks no signature, so anybody can write any name into a call. Let it check one first."
        )

      trigger.limits["writer_in"] in [nil, ""] ->
        gettext("Say first in Limits which field of a call names its writer.")

      true ->
        nil
    end
  end

  defp why_none(_event), do: nil
end
