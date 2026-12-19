# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.ConsentHTML do
  @moduledoc """
  The consent page of the MCP hub's OAuth sign-in (`MishkaAutomationWeb.Hub.ConsentController`),
  in the admin's look: the agent, where it goes back to, the site, the group, what it may do, and
  two answers. The form is two buttons and no field: OAuth needs a plain `POST` that ends in a
  redirect to the agent, so it is not a LiveView form.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  @card "rounded-2xl border border-[#ecebe6] bg-white p-6 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
  @button "inline-flex h-10 cursor-pointer items-center justify-center rounded-[11px] px-5 text-sm font-bold"

  @doc "The question: may this agent act as you on this site, for this group?"
  def show(assigns) do
    ~H"""
    <main class="flex min-h-screen items-center justify-center bg-[#f7f6f2] px-4 py-10">
      <section class={["w-full max-w-md", card()]} data-consent="ask">
        <div class="text-[11px] font-bold uppercase tracking-widest text-[#4f4bcc]">
          {gettext("MCP hub")} · {@site.name}
        </div>
        <h1 class="mt-2 text-2xl font-medium text-[#17161a]">
          {gettext("Allow {$name} to act as you?", name: @client.client_name)}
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
          <div class="flex justify-between gap-4">
            <dt class="text-[#6f6d68]">{gettext("It may")}</dt>
            <dd
              class={[
                "font-bold",
                if(@given == :write, do: "text-[#8a5a00]", else: "text-[#17161a]")
              ]}
              data-consent="given"
              data-tone={if @given == :write, do: "warning", else: "plain"}
            >
              {if @given == :write,
                do: gettext("read and change things"),
                else: gettext("only read")}
            </dd>
          </div>
        </dl>

        <div class="mt-4" data-consent="tools" data-count={length(@tools)}>
          <div class="text-xs font-semibold text-[#6f6d68]">
            {gettext(
              ".input {$count :number}\n.match $count\none {{The tool it gets}}\n* {{The {$count} tools it gets}}",
              count: length(@tools)
            )}
          </div>
          <ul class={[
            "m-0 mt-1.5 flex max-h-40 list-none flex-wrap gap-1 overflow-y-auto p-0",
            MishkaAutomationWeb.Components.thin_scroll(:light)
          ]}>
            <li
              :for={name <- @tools}
              class="rounded-md bg-[#f2f1ec] px-1.5 py-0.5 font-mono text-[11px] text-[#3a382f]"
              data-consent="tool"
            >
              {name}
            </li>
          </ul>
          <p :if={@tools == []} class="m-0 mt-1 text-xs text-[#6f6d68]">
            {gettext("None on this site now: the site's rules leave this agent nothing to call.")}
          </p>
        </div>

        <p class="mt-5 rounded-xl bg-[#f7f6f2] p-3 text-xs text-[#6f6d68]" data-consent="promise">
          {gettext(
            "It never gets more than you hold. A tool this site set to Ask first waits for a person. This site's admins can end this sign-in at any time."
          )}
        </p>

        <form method="post" action={@action} class="mt-6 flex justify-end gap-3">
          <input type="hidden" name="_csrf_token" value={Phoenix.Controller.get_csrf_token()} />
          <input type="hidden" name="consent_request" value={@sealed} />
          <button
            type="submit"
            name="action"
            value="deny"
            class={[button(), "border border-[#ecebe6] bg-white text-[#3a382f]"]}
          >
            {gettext("Deny")}
          </button>
          <button
            type="submit"
            name="action"
            value="approve"
            class={[button(), "border-0 bg-[#4f4bcc] text-white"]}
          >
            {gettext("Allow")}
          </button>
        </form>
      </section>
    </main>
    """
  end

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
