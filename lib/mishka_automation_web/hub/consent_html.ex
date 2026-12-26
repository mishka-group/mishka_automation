# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.ConsentHTML do
  @moduledoc """
  The consent page of the MCP hub's OAuth sign-in (`MishkaAutomationWeb.Hub.ConsentController`),
  in the admin's look: the agent, where it goes back to, the site, the group, what it may do with
  the tools it gets, and two answers. "Only read" and "Also change things" are one field of two
  cards (`MishkaAutomationWeb.UIAdapter.choice_cards/1`), and the tools that change something show
  while the second is picked, by the stylesheet alone. OAuth needs a plain `POST` that ends in a
  redirect to the agent, so it is not a LiveView form.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.{Components, UIAdapter}

  @card "rounded-2xl border border-[#ecebe6] bg-white p-6 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
  @button "inline-flex h-10 cursor-pointer items-center justify-center rounded-[11px] px-5 text-sm font-bold"

  @doc "The question: may this agent act as you on this site, for this group?"
  def show(assigns) do
    ~H"""
    <main class="flex min-h-screen items-center justify-center bg-[#f7f6f2] px-4 py-10">
      <section class={["group/consent w-full max-w-md", card()]} data-consent="ask">
        <div class="text-[11px] font-bold uppercase tracking-widest text-[#4f4bcc]">
          {gettext("MCP hub")} · {@site.name}
        </div>
        <h1 class="mt-2 text-2xl font-medium text-[#17161a]">
          {gettext("Allow {$name} to act as you?", name: @agent)}
        </h1>
        <p class="mt-2 text-sm text-[#6f6d68]">
          {gettext("It goes back to {$host} when you answer.", host: @back_to)}
        </p>

        <dl class="mt-5 grid gap-3 text-sm">
          <div class="flex justify-between gap-4">
            <dt class="text-[#6f6d68]">{gettext("You")}</dt>
            <dd class="font-bold text-[#17161a]" data-consent="user">{to_string(@user.email)}</dd>
          </div>
          <div class="flex justify-between gap-4">
            <dt class="text-[#6f6d68]">{gettext("Group")}</dt>
            <dd class="text-right" data-consent="group">
              <span class="font-bold text-[#17161a]">{Gettext.gettext(
                MishkaCmsCore.Gettext,
                @group.label
              )}</span>
              <span :if={@group.summary} class="block text-xs text-[#6f6d68]">
                {Gettext.gettext(MishkaCmsCore.Gettext, @group.summary)}
              </span>
            </dd>
          </div>
          <div :if={@changes == []} class="flex justify-between gap-4">
            <dt class="text-[#6f6d68]">{gettext("It may")}</dt>
            <dd class="font-bold text-[#17161a]" data-consent="given">{gettext("only read")}</dd>
          </div>
        </dl>

        <form method="post" action={@action}>
          <input type="hidden" name="_csrf_token" value={Phoenix.Controller.get_csrf_token()} />
          <input type="hidden" name="consent_request" value={@sealed} />

          <fieldset :if={@changes != []} class="m-0 mt-4 border-0 p-0" data-consent="may">
            <legend id="consent-may-label" class="mb-1.5 p-0 text-sm text-[#6f6d68]">
              {gettext("It may")}
            </legend>
            <UIAdapter.choice_cards
              id="consent-may"
              label_id="consent-may-label"
              name="may"
              value="read"
              options={may_options()}
              class="grid grid-cols-1 gap-[9px]"
            />
            <p class="m-0 mt-1.5 text-xs text-[#6f6d68]">
              {gettext("To change this later, sign in again from the agent and pick the other one.")}
            </p>
          </fieldset>

          <div class="mt-4" data-consent="tools" data-count={length(@reads)}>
            <.tools
              names={@reads}
              title={
                gettext(
                  ".input {$count :number}\n.match $count\none {{The tool it gets}}\n* {{The {$count} tools it gets}}",
                  count: length(@reads)
                )
              }
            />
            <p :if={@none} class="m-0 mt-1 text-xs text-[#6f6d68]" data-consent="none">
              {none_text(@none)}
            </p>
          </div>
          <div
            :if={@changes != []}
            class="mt-4 hidden group-has-[[value=change]:checked]/consent:block"
            data-consent="changes"
            data-count={length(@changes)}
          >
            <.tools
              names={@changes}
              title={
                gettext(
                  ".input {$count :number}\n.match $count\none {{And 1 tool that changes something}}\n* {{And {$count} tools that change something}}",
                  count: length(@changes)
                )
              }
            />
          </div>

          <p class="mt-5 rounded-xl bg-[#f7f6f2] p-3 text-xs text-[#6f6d68]" data-consent="promise">
            {gettext(
              "It never gets more than you hold. A tool this site set to Ask first waits for a person. This site's admins can end this sign-in at any time."
            )}
          </p>

          <div class="mt-6 flex justify-end gap-3">
            <button
              type="submit"
              name="action"
              value="deny"
              class={[button(), "border border-[#ecebe6] bg-white text-[#3a382f]"]}
            >
              {gettext("Deny")}
            </button>
            <button
              :if={is_nil(@none)}
              type="submit"
              name="action"
              value="approve"
              class={[button(), "border-0 bg-[#4f4bcc] text-white"]}
            >
              {gettext("Allow")}
            </button>
          </div>
        </form>
      </section>
    </main>
    """
  end

  attr(:names, :list, required: true)
  attr(:title, :string, required: true)

  defp tools(assigns) do
    ~H"""
    <div class="text-xs font-semibold text-[#6f6d68]">{@title}</div>
    <ul class={[
      "m-0 mt-1.5 flex max-h-40 list-none flex-wrap gap-1 overflow-y-auto p-0",
      Components.thin_scroll(:light)
    ]}>
      <li
        :for={name <- @names}
        class="rounded-md bg-[#f2f1ec] px-1.5 py-0.5 font-mono text-[11px] text-[#3a382f]"
        data-consent="tool"
      >
        {name}
      </li>
    </ul>
    """
  end

  defp none_text(:rights),
    do:
      gettext(
        "None: the agent gets what you yourself may use, and your account may use no tool here. An admin of this site can give you a permission. Then sign in again from the agent."
      )

  defp none_text(:rules),
    do:
      gettext(
        "None: the rules and settings of this site leave your agent no tool here. An admin of this site can change them. Then sign in again from the agent."
      )

  defp none_text(:empty), do: gettext("None: this MCP has no tool on this site now.")

  defp may_options,
    do: [
      %{
        value: "read",
        label: gettext("Only read"),
        description: gettext("It looks things up and changes nothing.")
      },
      %{
        value: "change",
        label: gettext("Also change things"),
        description: gettext("It may also make, edit and remove what you yourself may.")
      }
    ]

  defp card, do: @card
  defp button, do: @button

  @doc "A request that cannot be answered, and why."
  def refused(assigns) do
    ~H"""
    <main class="flex min-h-screen items-center justify-center bg-[#f7f6f2] px-4 py-10">
      <section class={["w-full max-w-md", card()]} data-consent="refused">
        <div class="text-[11px] font-bold uppercase tracking-widest text-[#4f4bcc]">
          {gettext("MCP hub")}
        </div>
        <h1 class="mt-2 text-2xl font-medium text-[#17161a]">
          {gettext("This sign-in cannot go on")}
        </h1>
        <p class="mt-2 text-sm text-[#6f6d68]">{@sentence}</p>
      </section>
    </main>
    """
  end
end
