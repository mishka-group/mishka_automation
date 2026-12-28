# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.ChannelWindow do
  @moduledoc """
  What the window of a saved channel (`MishkaAutomationWeb.Settings.Channels`, #191) holds under its
  form:

    * `trial/1`, "Test it": the gervaz form of `MishkaAutomation.Settings.ChannelTestForm` sends one
      message through the channel as it is saved, and says how it went, with a way to the
      connection that keeps the call;
    * `hears/1`, "What it hears": the workflows that hear for the channel
      (`MishkaAutomation.Channel.Listening`), each with the address its service calls and Copy, or
      why there is none yet, and "New workflow from this channel", pale with its reason for a person
      who may not make one.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Settings.ChannelTestForm
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaAutomationWeb.Triggers.Words
  alias MishkaCmsCoreWeb.Live.Admin.LivePage

  @tones %{answered: :ok, refused: :bad, failed: :warn}

  attr(:channel, :map, required: true)
  attr(:id, :string, required: true, doc: "the form's own id, new for each opening")
  attr(:actor, :map, required: true)
  attr(:test, :map, default: nil, doc: "`MishkaAutomation.Channel.Trial.send_one/3`'s result")

  def trial(assigns) do
    ~H"""
    <section class="mt-5 border-t border-[#ecebe6] pt-4" data-testid="channel-trial">
      <h3 class={["m-0 mb-1 text-[13px] font-bold text-[#17161a]", Components.space_font()]}>
        {gettext("Test it")}
      </h3>
      <p class="m-0 mb-2.5 text-[11.5px] font-medium text-[#6f6d68]">
        {gettext(
          "One message is really sent through the channel as it is saved, and kept with the connection's calls."
        )}
      </p>
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@id}
        resource={ChannelTestForm}
        current_user={@actor}
        submit={:external}
        notify_dirty
        defaults={
          %{
            channel_id: @channel.id,
            text: gettext("A test of the channel \"{$name}\".", name: to_string(@channel.name))
          }
        }
      />
      <div class="mt-2.5 flex flex-wrap items-center gap-2.5">
        <Components.action_button type="submit" form={@id <> "-form"} data-testid="channel-test">
          {gettext("Send a test message")}
        </Components.action_button>
        <span
          :if={@test}
          class="flex min-w-0 flex-[1_1_240px] flex-wrap items-center gap-2 text-[12px] font-medium text-[#5c5a54]"
          role="status"
          data-testid="channel-test-result"
          data-outcome={@test.outcome}
        >
          <Frame.pill tone={tone(@test)} label={word(@test)} />
          <span class="min-w-0 [overflow-wrap:anywhere]">{said(@test)}</span>
          <.link
            navigate={Routes.connection_path(@test.connection)}
            class="font-bold text-[#4f4bcc]"
            data-testid="channel-test-calls"
          >
            {gettext("See its calls")}
          </.link>
        </span>
      </div>
    </section>
    """
  end

  defp tone(test), do: @tones[test.outcome]

  defp word(%{outcome: :answered}), do: gettext("Sent")
  defp word(%{outcome: :refused}), do: gettext("Refused")
  defp word(_failed), do: gettext("Not sent")

  defp said(%{outcome: :answered, status: status, ms: ms}),
    do: gettext("The service answered {$status} in {$ms} ms.", status: status, ms: ms)

  defp said(%{outcome: :refused, status: status}),
    do:
      gettext("The service answered {$status}: it does not take the connection's secret.",
        status: status
      )

  defp said(%{message: message}), do: message

  attr(:heard, :list, required: true, doc: "`MishkaAutomation.Channel.Listening.of/2`")
  attr(:host, :string, default: nil)
  attr(:may?, :boolean, required: true, doc: "whether the person may make a workflow here")
  attr(:target, :any, required: true)

  def hears(assigns) do
    ~H"""
    <section class="mt-5 border-t border-[#ecebe6] pt-4" data-testid="channel-hears">
      <div class="flex flex-wrap items-start justify-between gap-2.5">
        <div class="min-w-0 flex-[1_1_280px]">
          <h3 class={["m-0 mb-1 text-[13px] font-bold text-[#17161a]", Components.space_font()]}>
            {gettext("What it hears")}
          </h3>
          <p class="m-0 text-[11.5px] font-medium text-[#6f6d68]">
            {gettext(
              "The service calls the signed webhook address of a workflow. The workflow holds the secret and checks each call; what the service sends is the run's input."
            )}
          </p>
        </div>
        <Components.action_button
          phx-click="listen"
          phx-target={@target}
          disabled={!@may?}
          title={!@may? && gettext("This site has no project you may make a workflow in.")}
          data-testid="channel-new-workflow"
        >
          {gettext("New workflow from this channel")}
        </Components.action_button>
      </div>

      <p
        :if={@heard == []}
        class="m-0 mt-2.5 text-[12px] font-medium text-[#6f6d68]"
        data-testid="channel-hears-none"
      >
        {gettext("No workflow hears for this channel yet.")}
      </p>

      <div
        :for={%{workflow: workflow, trigger: trigger} <- @heard}
        class="mt-2.5 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-2.5"
        data-testid="channel-heard"
        data-workflow={workflow.id}
      >
        <.link
          navigate={Routes.workflow_path(workflow.id, "triggers")}
          class="text-[13px] font-bold text-[#17161a] [overflow-wrap:anywhere]"
        >
          {workflow.name}
        </.link>
        <div
          :if={trigger && Words.copyable?(trigger)}
          class="mt-2 flex flex-wrap items-center gap-2"
        >
          <span
            class={[
              "min-w-0 flex-[1_1_260px] break-all rounded-[10px] border border-[#ecebe6] bg-white px-[11px] py-2 text-[11.5px] text-[#4f4bcc]",
              Components.mono_font()
            ]}
            data-testid="channel-heard-address"
          >
            {Words.code(trigger, @host)}
          </span>
          <Components.action_button
            icon="copy"
            phx-click={LivePage.copy(Words.code(trigger, @host))}
            data-testid="channel-heard-copy"
          >
            {gettext("Copy")}
          </Components.action_button>
        </div>
        <p
          :if={why = quiet(workflow, trigger)}
          class="m-0 mt-1.5 text-[11.5px] font-medium text-[#8a6414]"
          data-testid="channel-heard-quiet"
        >
          {why}
        </p>
      </div>
    </section>
    """
  end

  # Why a call would start nothing now, or why no address shows.
  defp quiet(_workflow, nil),
    do: gettext("It has no address yet: publish it, and its address shows here.")

  defp quiet(%{state: :paused}, _trigger),
    do: gettext("The workflow is paused, so a call starts nothing.")

  defp quiet(_workflow, %{on: false}),
    do: gettext("Its trigger is off, so a call starts nothing.")

  defp quiet(_workflow, trigger) do
    if not Words.copyable?(trigger) do
      gettext(
        "The address holds the secret, so it was shown once, when the trigger was added. Make a new secret on the workflow's Triggers tab to see a new address."
      )
    end
  end
end
