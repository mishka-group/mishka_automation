# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.ChecksSection do
  @moduledoc """
  A test extension that adds a section to Checks and learning (`"automation.checks"`, kind
  `:panel`), which names no tab and so brings its own, and a head button that opens it: a live component that shows what the page gives and
  tells it, and presses everything a section may ask of the page
  (`MishkaAutomationWeb.Checks.Section`).
  """

  use Phoenix.LiveComponent

  alias MishkaAutomationWeb.Checks.Section
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  @drawer "test-checks-drawer"

  def call(%{page: "automation.checks", kind: :panel, parts: parts} = data) do
    part = %{
      key: "test.checks",
      label: "Audits",
      order: 25,
      component: __MODULE__
    }

    {:reply, %{data | parts: parts ++ [part]}}
  end

  def call(%{page: "automation.checks", kind: :header_action, parts: parts} = data),
    do:
      {:reply,
       %{
         data
         | parts:
             parts ++ [%{key: "test.audit", label: "New audit", order: 10, area: "test.checks"}]
       }}

  def call(data), do: {:reply, data}

  def topics(site_id), do: ["test:audits:#{site_id}"]

  @impl true
  def mount(socket), do: {:ok, assign(socket, heard: [])}

  @impl true
  def update(%{heard: {:moved, topics}}, socket),
    do: {:ok, heard(socket, "moved " <> moved(socket, topics))}

  def update(%{heard: message}, socket), do: {:ok, heard(socket, inspect(message))}
  def update(assigns, socket), do: {:ok, assign(socket, assigns)}

  defp moved(_socket, :all), do: "everything"

  defp moved(%{assigns: %{context: %{site_id: site_id}}}, topics),
    do: if(Section.moved?(topics, &topics/1, site_id), do: "mine", else: "other")

  defp heard(socket, text), do: update(socket, :heard, &(&1 ++ [text]))

  @impl true
  def handle_event("open", _params, socket) do
    Section.drawer(@drawer)
    {:noreply, socket}
  end

  def handle_event("go", _params, socket),
    do: {:noreply, Section.go(socket, %{"audit" => "seven"})}

  def handle_event("ask", _params, socket) do
    confirm = [title: "Drop the audit?", tone: :danger, reason: [label: "Why", required: true]]
    {:noreply, Section.ask(socket, confirm, "drop", %{"id" => "7"})}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <section
      data-testid="test-checks"
      data-site={@context.site_id}
      data-params={inspect(@context.params)}
    >
      <p :for={text <- @heard} data-testid="test-checks-heard">{text}</p>
      <button
        :for={press <- ~w(open go ask)}
        phx-click={press}
        phx-target={@myself}
        data-testid={"test-checks-" <> press}
      >
        {press}
      </button>
      <Windows.drawer id="test-checks-drawer" title="Audit 7">What it found</Windows.drawer>
    </section>
    """
  end
end

defmodule MishkaAutomation.Test.Hooks.ChecksSectionsHidden do
  @moduledoc """
  A test plugin on `"checks:sections"` that hides the page's loop and its tab Prompts, and puts the
  tab Findings first under a name of its own.
  """

  def call(%{sections: sections, tabs: tabs} = data) do
    {[findings], others} = Enum.split_with(tabs, &(&1.key == "findings"))

    {:reply,
     %{
       data
       | sections: Enum.reject(sections, &(&1.key == "automation.checks.loop")),
         tabs: [%{findings | label: "Problems"} | Enum.reject(others, &(&1.key == "prompts"))]
     }}
  end
end

defmodule MishkaAutomation.Test.Hooks.ChecksFindingsSection do
  @moduledoc "A test extension whose section joins the tab Findings of Checks and learning."

  alias MishkaAutomation.Test.Hooks.ChecksSection

  def call(%{page: "automation.checks", kind: :panel, parts: parts} = data) do
    part = %{
      key: "test.joined",
      label: "Audits",
      order: 5,
      area: "findings",
      component: ChecksSection
    }

    {:reply, %{data | parts: parts ++ [part]}}
  end

  def call(data), do: {:reply, data}
end
