# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Evals.Pill do
  @moduledoc """
  "Evals: 37 of 40 pass" in the head of another page (#329), a link to Evals: how many cases of the
  newest run of each suite pass, over the suites the person may read
  (`MishkaAutomation.Evals.Overview.sums/2`). Read off the first paint, once.

      <.live_component module={Pill} id="workflows-evals" user={@current_user} view={:workflows} />

  `view` is `:workflows` for the suites of the workflows alone, which it says ("Workflow evals: 5 of 6
  pass") since Evals counts more than these, `{:part, part}` for the suites of one part
  (`MishkaAutomation.EvalSuite.parts/0`), whose link opens that part's own suite (Evals, searched for the bots, for the suites
  people made of them), or `:parts` for
  every one. It draws
  nothing while Evals is switched off (`MishkaAutomation.Settings.Features`) and for a person who may
  not open it. Its test id is its `id`; green is said only of cases that ran and all pass.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Overview
  alias MishkaAutomation.Settings.Features
  alias MishkaAutomationWeb.{Components, Routes, SidebarMenu}
  alias MishkaAutomationWeb.Evals.Words
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias Phoenix.LiveView.AsyncResult

  @impl true
  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(Map.take(assigns, [:id, :user, :view]))
      |> read()

    {:ok, new_socket}
  end

  defp read(%{assigns: %{sums: _read}} = socket), do: socket

  defp read(%{assigns: %{user: user, view: view}} = socket) do
    shown? = Features.on?(:evals) and may_open?(user)
    socket = assign(socket, shown?: shown?, sums: AsyncResult.loading())

    case shown? do
      true ->
        MishkaGervaz.Messages.start_async(socket, :sums, fn -> Overview.sums(user, view) end)

      false ->
        socket
    end
  end

  defp may_open?(user) do
    user
    |> AccessPermissions.with_permissions()
    |> AccessPermissions.match?(%{}, permissions: SidebarMenu.permissions("automation.evals"))
  end

  @impl true
  def handle_async(:sums, {:ok, sums}, socket),
    do: {:noreply, assign(socket, :sums, AsyncResult.ok(sums))}

  def handle_async(:sums, {:exit, reason}, socket),
    do: {:noreply, update(socket, :sums, &AsyncResult.failed(&1, reason))}

  @impl true
  def render(assigns) do
    ~H"""
    <span class="contents">
      <.link
        :if={@shown?}
        navigate={path(@view, @user)}
        class={[
          "mk-b2 inline-flex h-10 items-center gap-[7px] rounded-[11px] border px-[14px] text-[12.5px] font-bold no-underline max-[640px]:h-11",
          look(@sums.result)
        ]}
        data-testid={@id}
      >
        <Components.glyph name="beaker" size={14} />
        <span :if={@sums.loading} class="mk-skel h-3 w-20 rounded"></span>
        <span :if={!@sums.loading}>{text(@view, @sums.result)}</span>
      </.link>
    </span>
    """
  end

  defp path(:workflows, _user), do: Routes.evals_path(filter: "workflows")

  defp path({:part, :bots}, _user), do: Routes.evals_path(q: Words.part(:bots))

  defp path({:part, part}, %{site_id: site_id}) when is_binary(site_id),
    do: Routes.eval_suite_path(to_string(part))

  defp path(_every, _user), do: Routes.evals_path()

  defp text(:workflows, %{counted: counted, passing: passing}) when counted > 0,
    do: gettext("Workflow evals: {$passing} of {$cases} pass", passing: passing, cases: counted)

  defp text(:workflows, %{counted: 0}), do: gettext("Workflow evals: not run yet")

  defp text(_every, %{counted: counted, passing: passing}) when counted > 0,
    do: gettext("Evals: {$passing} of {$cases} pass", passing: passing, cases: counted)

  defp text(_every, %{counted: 0}), do: gettext("Evals: not run yet")
  defp text(_view, _failed), do: gettext("Evals")

  defp look(%{counted: counted, passing: counted}) when counted > 0,
    do: "border-[#cfe9db] bg-[#edf7f1] text-[#177a53]"

  defp look(%{counted: counted}) when counted > 0,
    do: "border-[#f0e1b8] bg-[#fdf8ea] text-[#7a5200]"

  defp look(_unknown), do: "border-[#ecebe6] bg-white text-[#5c5a54]"
end
