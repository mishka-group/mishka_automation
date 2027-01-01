# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.Find do
  @moduledoc """
  The search box of a tab of Checks and learning and the buttons that keep its list to one thing, for
  a section of it.

  The words stand in the address as `q`. A section takes them with `follow/2` in its `update/2` and
  hands what was typed on with `typed/2`, when it hears `{:checks_find, text}`. The box keeps what a
  person types; it is drawn anew only when the address says other words (Back, a link).

  A box that finds a site (`:sites` in a pack's drawer, `:judges` among the rules for a judge) is no part of the
  address: its section hears `{:checks_find_site, text}` or `{:checks_find_judge, text}`.

  `box/1` draws the box, `picks/1` the buttons ("+ Check") and, for the one that is pressed, its
  searchable picker: a press sends the section `pick` with the `key` of the address.

  ## Test ids

  `checks-find-<packs|findings|lessons|prompts|sites|judges>`, `checks-pick-<key>`, `checks-picker`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Page.{ChecksPick, ChecksSearch}
  alias MishkaAutomationWeb.Checks.Section
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias Phoenix.LiveView.{JS, Socket}

  @doc "The words `q` of the address as the section keeps them: `q`, and `find_round`, a new box when they came from elsewhere."
  @spec follow(Socket.t(), term()) :: Socket.t()
  def follow(%{assigns: assigns} = socket, given) do
    q = Helpers.search_text(given)

    case assigns do
      %{typed: ^q} -> assign(socket, :q, q)
      %{find_round: round} -> assign(socket, q: q, typed: q, find_round: round + 1)
      _first -> assign(socket, q: q, typed: q, find_round: System.unique_integer([:positive]))
    end
  end

  @doc "What was typed goes into the address, with the changes of `also`."
  @spec typed(Socket.t(), String.t(), map()) :: Socket.t()
  def typed(%{assigns: %{q: before}} = socket, text, also \\ %{}) do
    case Helpers.search_text(text) do
      ^before ->
        socket

      words ->
        Section.go_page(Map.merge(also, %{"q" => words}))
        assign(socket, :typed, words)
    end
  end

  @doc "Whether each word of `q` stands in one of `texts`, whatever its case."
  @spec match?(String.t() | nil, [String.t() | nil]) :: boolean()
  def match?(nil, _texts), do: true

  def match?(q, texts) do
    text = texts |> Enum.reject(&is_nil/1) |> Enum.join(" ") |> String.downcase()
    q |> String.downcase() |> String.split() |> Enum.all?(&String.contains?(text, &1))
  end

  attr(:of, :atom,
    required: true,
    values: [:packs, :findings, :lessons, :prompts, :sites, :judges]
  )

  attr(:q, :any, required: true)
  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)

  @doc "The search box of `of`, with the words it searches."
  def box(assigns) do
    ~H"""
    <div
      class={[
        "relative w-[240px] max-[640px]:w-full [&_label]:sr-only [&_[data-role=gervaz-field-error]]:hidden",
        "[&_input]:h-[34px] max-[640px]:[&_input]:h-11 [&_input]:w-full [&_input]:rounded-[11px] [&_input]:border-[#ecebe6] [&_input]:pl-8 [&_input]:text-xs [&_input]:font-medium [&_input]:text-[#3a382f]",
        "[&_form]:m-0 [&_.grid]:block [&_.grid]:gap-0"
      ]}
      data-testid={"checks-find-#{@of}"}
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={"checks-find-#{@of}-#{@round}"}
        resource={ChecksSearch}
        current_user={@user}
        submit={:external}
        defaults={%{:of => @of, @of => @q}}
      />
      <span class="pointer-events-none absolute top-2.5 left-2.5 flex text-[#6f6d68] max-[640px]:top-3.5">
        <Components.glyph name="search" size={14} />
      </span>
    </div>
    """
  end

  attr(:offers, :list, required: true, doc: "`{key, words}` of what the list isn't kept to yet")
  attr(:pick, :string, default: nil, doc: "the key whose picker is open")

  attr(:choices, :list,
    default: nil,
    doc: "its choices, `{words, value}`, nil while they are read"
  )

  attr(:user, :map, required: true)
  attr(:target, :any, required: true)

  @doc "The buttons that keep the list to one thing, and the open picker under them."
  def picks(assigns) do
    ~H"""
    <Components.action_button
      :for={{key, words} <- @offers}
      phx-click="pick"
      phx-value-key={key}
      phx-target={@target}
      aria-expanded={to_string(@pick == key)}
      data-testid={"checks-pick-" <> key}
    >
      + {words}
    </Components.action_button>
    <div
      :if={@pick && List.keymember?(@offers, @pick, 0)}
      class="w-full max-w-[420px] [&_form]:m-0"
      data-testid="checks-picker"
      aria-busy={is_nil(@choices) && "true"}
    >
      <span :if={is_nil(@choices)} class="mk-late mk-skel block h-10 rounded-xl"></span>
      <p :if={@choices == []} class="m-0 text-[12.5px] font-medium text-[#6f6d68]">
        {gettext("Nothing here to pick from yet.")}
      </p>
      <div
        :if={@choices not in [nil, []]}
        id={"checks-picker-" <> @pick}
        phx-mounted={JS.focus_first()}
      >
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={"checks-pick-form-" <> @pick}
          resource={ChecksPick}
          current_user={@user}
          submit={:external}
          defaults={%{key: @pick, choices: @choices}}
        />
      </div>
    </div>
    """
  end
end
