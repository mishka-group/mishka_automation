# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Channels.PeopleParts do
  @moduledoc """
  Who somebody in a chat is, and what they may do there, on the page of a chat platform (#60, design
  board Channel): the card "Who can do what here" (`MishkaAutomation.Channels.Rules`), and the window
  that makes a link code and shows it once, and the window that picks the roles of the chat's server a rule goes by
  (`MishkaAutomation.Channels.Page.RolesForm`).

  ## Test ids

  `channel-rules`, one `channel-rule-<name>` for each of `MishkaAutomation.Channels.Rules.names/0` (with
  `data-account`), `channel-rule-fixed`, `channel-rule-roles` and `channel-rule-keep_days`, `channel-roles-pick`, `channel-roles-window`,
  `channel-roles-reading`, `channel-roles-failed`, `channel-roles-again`, `channel-roles-save`,
  `channel-code-window`, `channel-code-save`, `channel-code`, `channel-code-copy`, `channel-code-open`,
  `channel-code-mailed`, `channel-code-done`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.ChannelLinkCode
  alias MishkaAutomation.Channels.{Accounts, Rules}
  alias MishkaAutomation.Channels.Page.RolesForm
  alias MishkaAutomation.Channels.Platform.Guide
  alias MishkaAutomationWeb.Channels.Parts
  alias MishkaAutomationWeb.{Components, UIAdapter}
  alias MishkaCmsCore.{Localized, Mail}
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  @window "channel-code-window"
  @roles_window "channel-roles-window"

  @doc "The id of the window that makes a code."
  @spec window_id() :: String.t()
  def window_id, do: @window

  @doc "The id of the window that picks roles."
  @spec roles_window_id() :: String.t()
  def roles_window_id, do: @roles_window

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
        <.picked_roles :if={Accounts.roles?(account)} account={account} may_write?={@may_write?} />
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
              "mk-field h-[34px] max-w-full rounded-[10px] border px-2.5 text-xs font-bold outline-none",
              tone(rule.value),
              (@may_write? && "cursor-pointer") || "cursor-default opacity-60"
            ]}
          >
            <option :for={who <- rule.options} value={who} selected={who == rule.value}>
              {Rules.label(who)}
            </option>
          </select>
        </form>
        <div
          :for={{title, value} <- fixed(account)}
          class="flex flex-wrap items-center justify-between gap-2.5 border-b border-[#f0efea] py-2.5 last:border-0"
          data-testid="channel-rule-fixed"
        >
          <span class="min-w-0 flex-[1_1_180px] text-[13px] font-bold text-[#17161a]">{title}</span>
          <span
            class="flex-none rounded-full bg-[#f2f1ec] px-[9px] py-0.5 text-[11px] font-bold text-[#5c5a54]"
            title={gettext("Fixed by how the account is connected, or for every site.")}
          >
            {value}
          </span>
        </div>
      </div>
      <p class="mt-2 mb-0 text-[11.5px] font-medium text-[#6f6d68]">
        {gettext(
          "An answer to the message that asked goes out by itself, inside these limits. Everything else a chat starts still waits for a person, and a risky action is answered in the admin only."
        )}
      </p>
    </Components.card>
    """
  end

  # What a rule lets happen, as the design colours it.
  defp tone(open) when open in ["everyone", "alone"],
    do: "border-[#cfe9dc] bg-[#edf7f1] text-[#177a53]"

  defp tone("ask"), do: "border-[#f0e1b8] bg-[#fdf3dc] text-[#8a5a00]"

  defp tone(shut) when shut in ["admin", "never"],
    do: "border-[#f0d5dc] bg-[#fbeef1] text-[#a23a52]"

  defp tone(_some), do: "border-[#dcdaf7] bg-[#f2f1fc] text-[#4f4bcc]"

  # What nobody picks here: how the account listens, by the guide of its platform, and what holds for every site.
  defp fixed(account) do
    [
      {gettext("Bots: write there by themselves"), Rules.label("ask")},
      {gettext("Bots: write to one person alone"), Rules.label("ask")}
      | unheard(account)
    ]
  end

  defp unheard(account) do
    case Accounts.platform(account) do
      {:ok, platform} ->
        guide = Accounts.guide(account, platform, nil)
        way = Guide.way(guide, account.way)

        for %{text: text, answer: answer} when answer != :yes <- way.hears,
            do: {gettext("Bots hear: {$what}", what: text), heard(answer, guide.ways)}

      :error ->
        []
    end
  end

  defp heard(:dropped, _ways), do: gettext("Read, then dropped")
  defp heard(_not, [_one]), do: gettext("Never")
  defp heard(_not, _more), do: gettext("Off, a setting")

  @doc "What a page says once the rule `name` of `account` was changed."
  @spec saved(map(), String.t()) :: String.t()
  def saved(account, name) do
    rule = account |> listed() |> Enum.find(&(&1.name == name))

    gettext(~s(Saved: "{$rule}" is "{$value}" now.),
      rule: rule.title,
      value: if(rule[:options], do: Rules.label(rule.value), else: rule.value)
    )
  end

  attr(:account, :map, required: true)
  attr(:may_write?, :boolean, required: true)

  defp picked_roles(assigns) do
    assigns = assign(assigns, :rules, Rules.of(assigns.account))

    ~H"""
    <div
      class="flex flex-wrap items-center gap-2.5 border-b border-[#f0efea] py-2.5"
      data-testid="channel-rule-roles"
      data-account={@account.id}
    >
      <span class="min-w-0 flex-[1_1_180px]">
        <span class="block text-[13px] font-bold text-[#17161a]">{gettext(
          "The roles of the server that count"
        )}</span>
        <span class={[
          "mt-0.5 block text-[11.5px] font-medium",
          (nobody?(@rules) && "text-[#8a5a00]") || "text-[#6f6d68]"
        ]}>
          {roles_text(@rules)}
        </span>
        <span :if={@rules.roles != []} class="mt-1.5 flex flex-wrap gap-1.5">
          <Components.chip :for={role <- @rules.roles}>{role.name}</Components.chip>
        </span>
      </span>
      <Components.action_button
        :if={@may_write?}
        phx-click="roles"
        phx-value-id={@account.id}
        data-testid="channel-roles-pick"
      >
        {gettext("Pick the roles")}
      </Components.action_button>
    </div>
    """
  end

  defp nobody?(%{roles: []} = rules), do: "role" in [rules.ask, rules.work]
  defp nobody?(_some), do: false

  defp roles_text(rules) do
    if nobody?(rules),
      do:
        gettext(
          "A rule below says \"A role there\" and none is picked, so nobody is let in by it."
        ),
      else:
        gettext(
          "For a rule that says \"A role there\". In a private chat with the bot nobody has a role."
        )
  end

  defp listed(account) do
    rules = Rules.of(account)
    people = Rules.people(Accounts.roles?(account))

    [
      %{
        name: "ask",
        title: gettext("Write to a bot or a team"),
        text: gettext("Where one lives in the room. Who may not is told so once an hour."),
        options: people,
        value: rules.ask
      },
      %{
        name: "work",
        title: gettext("Start a workflow with a message"),
        text: gettext("Where a workflow waits for one."),
        options: people,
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
      },
      %{
        name: "keep_days",
        title: gettext("Days the messages are kept"),
        text:
          gettext(
            "Older ones are deleted at night for good: what people wrote, who wrote it, and what was answered. A lower number deletes more tonight. A run of a workflow keeps what it read for its own days."
          ),
        within: 1..365,
        value: account.keep_days
      }
    ]
  end

  attr(:account, :map, required: true)
  attr(:user, :map, required: true)
  attr(:round, :integer, required: true)

  attr(:there, :any,
    required: true,
    doc: "nil while the platform is asked, `{:ok, roles}` or `{:error, sentence}`"
  )

  @doc ~s(The window "Pick the roles": it asks the platform for them, then shows the form.)
  def roles_window(assigns) do
    assigns =
      assigns
      |> assign(:form_id, "channel-roles-form-#{assigns.round}")
      |> assign(:resource, RolesForm)

    ~H"""
    <UIAdapter.window
      id={roles_window_id()}
      icon="shield"
      title={gettext("Pick the roles")}
      sub={gettext("Roles of the server where {$name} is.", name: Parts.account_name(@account))}
      request_close={Windows.ask_close(roles_window_id())}
      class="sm:w-[min(620px,calc(100vw-48px))]"
    >
      <p
        :if={is_nil(@there)}
        role="status"
        class="m-0 text-[13px] font-medium text-[#6f6d68]"
        data-testid="channel-roles-reading"
      >
        {gettext("Asking for the roles…")}
      </p>
      <div :if={match?({:error, _why}, @there)} data-testid="channel-roles-failed">
        <Components.drawer_note tone={:warn}>{elem(@there, 1)}</Components.drawer_note>
      </div>
      <.live_component
        :if={match?({:ok, _roles}, @there)}
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        defaults={roles_defaults(@account, elem(@there, 1))}
        submit={:external}
        notify_dirty
      />
      <:footer>
        <span class="flex-auto"></span>
        <Components.action_button phx-click={Windows.ask_close(roles_window_id())}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          :if={match?({:error, _why}, @there)}
          variant={:primary}
          phx-click="roles"
          phx-value-id={@account.id}
          data-testid="channel-roles-again"
        >
          {gettext("Ask again")}
        </Components.action_button>
        <Components.action_button
          :if={match?({:ok, _roles}, @there)}
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="channel-roles-save"
        >
          {gettext("Save the roles")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  # One that is gone from the server is offered as long as it is picked, so it can be taken off.
  defp roles_defaults(account, there) do
    picked = Rules.of(account).roles
    ids = MapSet.new(there, & &1.id)

    gone =
      for role <- picked, role.id not in ids do
        %{id: role.id, name: gettext("{$name} (gone from the server)", name: role.name)}
      end

    %{account_id: account.id, roles: Enum.map(picked, & &1.id), offered: gone ++ there}
  end

  attr(:accounts, :list, required: true)
  attr(:user, :map, required: true)
  attr(:round, :integer, required: true)

  attr(:share?, :boolean, required: true, doc: "whether they may make one for whoever has it")

  attr(:made, :any,
    required: true,
    doc:
      "nil, or the code that was made: its text, its link and its end, the `address` and the `uses` of one for whoever has it, and where it was `mailed` (false when it could not go)"
  )

  @doc ~s(The window "Make a link code": its form, then the code, once.)
  def code_window(assigns) do
    assigns =
      assigns
      |> assign(:form_id, "channel-code-form-#{assigns.round}")
      |> assign(:resource, ChannelLinkCode)
      |> assign(:defaults, defaults(assigns.accounts, assigns.user, assigns.share?))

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
          title={(@made.uses && gettext("The address to hand out")) || gettext("The code")}
          code={@made.address || @made.code}
        />
        <Components.drawer_code
          :if={@made.address}
          id="channel-code-plain"
          title={gettext("The code in it, for who types it")}
          code={@made.code}
        />
        <p
          :if={@made.mailed}
          class="m-0 text-[12.5px] font-medium text-[#177a53]"
          data-testid="channel-code-mailed"
        >
          {gettext("It is on its way to {$email} too.", email: @made.mailed)}
        </p>
        <p
          :if={@made.mailed == false}
          class="m-0 text-[12.5px] font-medium text-[#a23a52]"
          data-testid="channel-code-mailed"
        >
          {gettext("The email could not be sent. Hand the code over yourself.")}
        </p>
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
        <Components.drawer_note :if={@made.uses} tone={:warn}>
          {gettext(
            ".input {$uses :number}\n.match $uses\none {{Shown once. It serves one person, until {$until}. They sign in on this site and link only themselves.}}\n* {{Shown once. It serves {$uses} people, until {$until}. Each signs in on this site and links only themselves.}}",
            uses: @made.uses,
            until: Localized.datetime(@made.until)
          )}
        </Components.drawer_note>
        <Components.drawer_note :if={is_nil(@made.uses)} tone={:warn}>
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

  defp defaults([first | _more] = accounts, user, share?) do
    %{
      account_id: first.id,
      accounts: Enum.map(accounts, &{Parts.account_name(&1), &1.id}),
      site_id: first.site_id,
      user_id: user.id,
      share?: share?,
      no_mail: no_mail(first.site_id)
    }
  end

  defp no_mail(site_id) do
    case Mail.provider(site_id) do
      {:ok, _provider} -> nil
      {:error, reason} -> Mail.describe(reason)
    end
  end
end
