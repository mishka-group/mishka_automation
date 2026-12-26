# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Channels.PeopleParts do
  @moduledoc """
  Who somebody in a chat is, and what they may do there, on the page of a chat platform (#60, design
  board Channel): the card "Who can do what here" (`MishkaAutomation.Channels.Rules`), and the window
  that makes a link code and shows it once.

  ## Test ids

  `channel-rules`, one `channel-rule-<name>` for each of `MishkaAutomation.Channels.Rules.names/0` (with
  `data-account`),
  `channel-code-window`, `channel-code-save`, `channel-code`, `channel-code-copy`, `channel-code-open`,
  `channel-code-done`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.ChannelLinkCode
  alias MishkaAutomation.Channels.Rules
  alias MishkaAutomationWeb.Channels.Parts
  alias MishkaAutomationWeb.{Components, UIAdapter}
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  @window "channel-code-window"

  @doc "The id of the window that makes a code."
  @spec window_id() :: String.t()
  def window_id, do: @window

  attr(:accounts, :list, required: true, doc: "the accounts that are not disconnected")
  attr(:may_write?, :boolean, required: true)

  @doc "The rules of each account, each saved as it is picked."
  def rules(assigns) do
    ~H"""
    <Components.card
      icon="shield"
      title={gettext("Who can do what here")}
      body_class="px-5 pt-2 pb-4"
      testid="channel-rules"
    >
      <p class="mt-0 mb-2 text-xs font-medium text-[#6f6d68]">
        {gettext(
          "A rule says who may ask from the chat. What they may do is still their own rights on this site."
        )}
      </p>
      <div :for={account <- @accounts} class="flex flex-col">
        <h3
          :if={match?([_one, _another | _more], @accounts)}
          class="mt-3 mb-0 text-[12.5px] font-bold text-[#17161a]"
        >
          {Parts.account_name(account)}
        </h3>
        <form
          :for={rule <- listed(account)}
          id={"channel-rule-#{rule.name}-#{account.id}"}
          phx-change="rule"
          class="flex flex-wrap items-center gap-2.5 border-b border-[#f0efea] py-2.5 last:border-0"
          data-testid={"channel-rule-#{rule.name}"}
          data-account={account.id}
        >
          <input type="hidden" name="account" value={account.id} />
          <span class="min-w-0 flex-[1_1_180px]">
            <span class="block text-[13px] font-bold text-[#17161a]">{rule.title}</span>
            <span class="mt-0.5 block text-[11.5px] font-medium text-[#6f6d68]">{rule.text}</span>
          </span>
          <input
            :if={rule[:within]}
            type="number"
            name={rule.name}
            value={rule.value}
            min={rule.within.first}
            max={rule.within.last}
            phx-debounce="blur"
            aria-label={rule.title}
            disabled={not @may_write?}
            class="mk-field h-[34px] w-[92px] rounded-[10px] border border-[#ecebe6] bg-white px-2.5 text-end text-xs font-bold text-[#3a382f] outline-none disabled:opacity-60"
          />
          <select
            :if={rule[:options]}
            name={rule.name}
            aria-label={rule.title}
            disabled={not @may_write?}
            class={[
              "mk-field h-[34px] max-w-full rounded-[10px] border border-[#ecebe6] bg-white px-2.5 text-xs font-bold text-[#3a382f] outline-none",
              (@may_write? && "cursor-pointer") || "cursor-default opacity-60"
            ]}
          >
            <option :for={who <- rule.options} value={who} selected={who == rule.value}>
              {Rules.label(who)}
            </option>
          </select>
        </form>
      </div>
      <p class="mt-2 mb-0 text-[11.5px] font-medium text-[#6f6d68]">
        {gettext(
          "An answer to the message that asked goes out by itself, inside these limits. Everything else a chat starts still waits for a person, and a risky action is answered in the admin only."
        )}
      </p>
    </Components.card>
    """
  end

  defp listed(account) do
    rules = Rules.of(account)

    [
      %{
        name: "work",
        title: gettext("Start a workflow with a message"),
        text: gettext("Where a workflow waits for one."),
        options: Rules.people(),
        value: rules.work
      },
      %{
        name: "answer",
        title: gettext("Answer a decision card"),
        text: gettext("In a room that shows the cards. A guest never can."),
        options: Rules.answerers(),
        value: rules.answer
      },
      %{
        name: "reply",
        title: gettext("Bots: reply in the chat that asked"),
        text:
          gettext("A bot's answer and a workflow's, in the same room. A room may be stricter."),
        options: Rules.replies(),
        value: rules.reply
      },
      %{
        name: "a_writer",
        title: gettext("Answers a day for one person"),
        text: gettext("Then nothing starts for them until tomorrow, and they are told so once."),
        within: 1..1_000,
        value: rules.a_writer
      },
      %{
        name: "a_room",
        title: gettext("Answers a day in one room"),
        text: gettext("Whoever writes there."),
        within: 1..10_000,
        value: rules.a_room
      },
      %{
        name: "a_run",
        title: gettext("Answers by itself in one run"),
        text: gettext("The next one of the same run waits for a person."),
        within: 1..20,
        value: rules.a_run
      },
      %{
        name: "letters",
        title: gettext("The longest answer by itself, in letters"),
        text: gettext("A longer one waits for a person."),
        within: 100..4_000,
        value: rules.letters
      },
      %{
        name: "links",
        title: gettext("Links in such an answer"),
        text: gettext("An answer with another link waits for a person."),
        options: Rules.links(),
        value: rules.links
      }
    ]
  end

  attr(:accounts, :list, required: true)
  attr(:user, :map, required: true)
  attr(:round, :integer, required: true)

  attr(:made, :any,
    required: true,
    doc: "nil, or the code that was made: its text, its link and its end"
  )

  @doc ~s(The window "Make a link code": its form, then the code, once.)
  def code_window(assigns) do
    assigns =
      assigns
      |> assign(:form_id, "channel-code-form-#{assigns.round}")
      |> assign(:resource, ChannelLinkCode)
      |> assign(:defaults, defaults(assigns.accounts, assigns.user))

    ~H"""
    <UIAdapter.window
      id={window_id()}
      icon="link"
      title={gettext("Make a link code")}
      sub={gettext("It links one person of this site to who they are in the chat.")}
      request_close={Windows.ask_close(window_id())}
      class="sm:w-[min(620px,calc(100vw-48px))]"
    >
      <.live_component
        :if={is_nil(@made)}
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        defaults={@defaults}
        submit={:external}
        notify_dirty
      />
      <div :if={@made} class="flex flex-col gap-3.5" data-testid="channel-code">
        <p class="m-0 text-[13px] font-medium text-[#3a382f]">{@made.text}</p>
        <Components.drawer_code
          id="channel-code-copy"
          title={gettext("The code")}
          code={@made.code}
        />
        <a
          :if={@made.url}
          href={@made.url}
          target="_blank"
          rel="noopener noreferrer"
          class="mk-b2 inline-flex h-9 w-fit items-center rounded-[10px] border border-[#ecebe6] bg-white px-3.5 text-xs font-bold text-[#3a382f] no-underline"
          data-testid="channel-code-open"
        >
          {gettext("Open the chat with the code")}
        </a>
        <Components.drawer_note tone={:warn}>
          {gettext(
            "Shown once. It works for one person, until {$until}. Whoever sends it is taken for them, so hand it to nobody else. Typed in a group, it stops working.",
            until: Localized.datetime(@made.until)
          )}
        </Components.drawer_note>
      </div>
      <:footer>
        <span class="flex-auto"></span>
        <Components.action_button
          :if={is_nil(@made)}
          phx-click={Windows.ask_close(window_id())}
        >
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          :if={is_nil(@made)}
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="channel-code-save"
        >
          {gettext("Make the code")}
        </Components.action_button>
        <Components.action_button
          :if={@made}
          variant={:primary}
          phx-click={Windows.ask_close(window_id())}
          data-testid="channel-code-done"
        >
          {gettext("Done")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  defp defaults([first | _more] = accounts, user) do
    %{
      account_id: first.id,
      accounts: Enum.map(accounts, &{Parts.account_name(&1), &1.id}),
      site_id: first.site_id,
      user_id: user.id
    }
  end
end
