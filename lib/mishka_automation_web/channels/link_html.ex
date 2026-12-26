# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Channels.LinkHTML do
  @moduledoc """
  The page where a person gets a link code of their own (`MishkaAutomationWeb.Channels.LinkController`), in the
  admin's look: the form for the code they were given, and then their own code with what to do in the chat.

  `data-link` names the part: `form`, `wrong`, `own`, `code`, `open`, `none`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCore.Localized

  @card "w-full max-w-md rounded-2xl border border-[#ecebe6] bg-white p-6 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
  @primary "inline-flex h-10 cursor-pointer items-center justify-center rounded-[11px] border-0 bg-[#4f4bcc] px-5 text-sm font-bold text-white no-underline"

  attr(:part, :string, required: true)
  attr(:over, :string, required: true)
  attr(:title, :string, required: true)
  slot(:inner_block, required: true)

  defp frame(assigns) do
    assigns = assign(assigns, :card, @card)

    ~H"""
    <main class="flex min-h-screen items-center justify-center bg-[#f7f6f2] px-4 py-10">
      <section class={@card} data-link={@part}>
        <div class="text-[11px] font-bold tracking-widest text-[#4f4bcc] uppercase">{@over}</div>
        <h1 class="mt-2 text-2xl font-medium text-[#17161a]">{@title}</h1>
        {render_slot(@inner_block)}
      </section>
    </main>
    """
  end

  @doc "The form for the code they were given."
  def form(assigns) do
    assigns = assign(assigns, :primary, @primary)

    ~H"""
    <.frame part="form" over={@site.name} title={gettext("Link your chat account")}>
      <p class="mt-2 text-sm text-[#6f6d68]">
        {gettext(
          "You are signed in as {$email}. The bot then answers you in the chat as this person.",
          email: to_string(@user.email)
        )}
      </p>
      <form method="post" action={@action} class="mt-5">
        <input type="hidden" name="_csrf_token" value={Phoenix.Controller.get_csrf_token()} />
        <label for="link-code" class="mb-1.5 block text-sm font-bold text-[#17161a]">
          {gettext("The code you were given")}
        </label>
        <input
          id="link-code"
          name="code"
          value={@code}
          required
          maxlength="64"
          autocomplete="off"
          spellcheck="false"
          aria-invalid={@wrong && "true"}
          aria-describedby={@wrong && "link-wrong"}
          class="h-10 w-full rounded-[10px] border border-[#ecebe6] bg-white px-3 font-mono text-sm text-[#17161a]"
        />
        <p
          :if={@wrong}
          id="link-wrong"
          role="alert"
          class="mt-2 mb-0 text-sm font-medium text-[#a23a52]"
          data-link="wrong"
        >
          {@wrong}
        </p>
        <div class="mt-6 flex justify-end">
          <button type="submit" class={@primary}>{gettext("Get my own code")}</button>
        </div>
      </form>
    </.frame>
    """
  end

  @doc "Their own code, shown once."
  def own(assigns) do
    assigns = assign(assigns, :primary, @primary)

    ~H"""
    <.frame
      part="own"
      over={@site.name}
      title={gettext("One more step on {$platform}", platform: @platform)}
    >
      <p class="mt-2 text-sm text-[#3a382f]">{@hint.text}</p>
      <p
        class="mt-4 mb-0 rounded-xl bg-[#f7f6f2] p-3 font-mono text-sm break-all text-[#17161a] select-all"
        data-link="code"
      >
        {@code}
      </p>
      <div :if={@hint.url} class="mt-4">
        <a href={@hint.url} rel="noopener noreferrer" class={@primary} data-link="open">
          {gettext("Open the chat with the code")}
        </a>
      </div>
      <p class="mt-5 mb-0 rounded-xl bg-[#fdf3dc] p-3 text-xs font-medium text-[#8a5a00]">
        {gettext(
          "This one is yours alone: whoever sends it is taken for {$email}. It works once, until {$until}, and is shown only now.",
          email: to_string(@user.email),
          until: Localized.datetime(@until)
        )}
      </p>
    </.frame>
    """
  end

  @doc "No such page for this person."
  def none(assigns) do
    ~H"""
    <.frame part="none" over={gettext("Not found")} title={gettext("There is nothing here for you")}>
      <p class="mt-2 text-sm text-[#6f6d68]">
        {gettext("Sign in on the site the code is from, and open its address again.")}
      </p>
    </.frame>
    """
  end
end
