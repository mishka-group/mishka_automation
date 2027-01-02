# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AnsweredBy do
  @moduledoc """
  The small line under an AI's answer, one for every place that shows one:

      Claude Haiku 5.5 · 14:32 · $0.002 · 6s

  The model, the time, the cost and how long it worked. It is a button of one line: a press, a tap or the
  Enter key opens what else is known under it: the provider, the model's id, its job, the tokens and the
  calls. A model whose name is long is cut and stands whole there, as the whole date does.

  It draws what was kept with the answer (`MishkaAutomation.Spend.AnsweredBy`) and reads nothing but the
  site's time zone, from the settings' cache. What is not known is left out: an answer that ended before a
  model was asked has its time only.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Plugins, SiteClock}
  alias MishkaAutomation.Spend.Words
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Run.Words, as: RunWords
  alias MishkaCmsCore.Localized
  alias Phoenix.LiveView.JS

  attr(:id, :string, required: true)
  attr(:by, :map, required: true, doc: "the facts, `MishkaAutomation.Spend.AnsweredBy`")
  attr(:at, :any, default: nil, doc: "when it ended")
  attr(:cost, :any, default: nil, doc: "in US dollars, nil when it is not known")
  attr(:places, :integer, default: 3, doc: "the places of the cost")
  attr(:site_id, :string, required: true, doc: "the site whose clock the time is told on")
  attr(:testid, :string, default: "answered-by")
  attr(:look, :atom, default: :admin, values: [:admin, :builder])
  attr(:class, :any, default: nil)

  def line(assigns) do
    parts = parts(assigns)
    assigns = assign(assigns, parts: parts, rows: rows(assigns), colours: colours(assigns.look))

    ~H"""
    <details
      :if={@parts != []}
      id={@id}
      phx-mounted={JS.ignore_attributes(["open"])}
      data-testid={@testid}
      class={["group/by min-w-0 text-[10.5px] font-medium", @colours.text, @class]}
    >
      <summary class={[
        "flex min-h-6 min-w-0 cursor-pointer list-none items-center rounded-[6px] outline-offset-2 max-md:min-h-11 [&::-webkit-details-marker]:hidden",
        @colours.hover
      ]}>
        <span class="sr-only">{gettext("About this answer:")}</span>
        <span
          :for={{part, index} <- Enum.with_index(@parts)}
          class={["flex items-center", (part.key == :model && "min-w-0") || "flex-none"]}
        >
          <span :if={index > 0} aria-hidden="true" class="px-1">·</span>
          <bdi
            title={part[:title]}
            data-testid={"#{@testid}-#{part.key}"}
            class={(part.key == :model && "min-w-0 truncate") || "whitespace-nowrap"}
          >{part.text}</bdi>
          <span
            :if={part[:more]}
            title={part.title}
            data-testid={"#{@testid}-more"}
            class="flex-none ps-1"
          >
            {part.more}
          </span>
        </span>
        <Components.glyph
          name="chevr"
          size={10}
          class="ms-1 rotate-90 transition-transform group-open/by:-rotate-90"
        />
      </summary>
      <dl
        data-testid={"#{@testid}-details"}
        class={[
          "m-0 mt-1 grid grid-cols-[auto_minmax(0,1fr)] gap-x-3 gap-y-1 border-t pt-1.5",
          @colours.line
        ]}
      >
        <%= for {name, values} <- @rows do %>
          <dt class="font-bold">{name}</dt>
          <dd class="m-0 [overflow-wrap:anywhere]">
            <bdi :for={value <- values} class="block">{value}</bdi>
          </dd>
        <% end %>
      </dl>
    </details>
    """
  end

  @doc ~s(The model of the facts `by` in a word, "Claude Haiku 5.5" or "Claude Haiku 5.5 +1"; nil when none is known.)
  @spec model_name(map()) :: String.t() | nil
  def model_name(by) do
    with %{text: text, more: more} <- model(by["models"]),
         do: Enum.join([text | List.wrap(more)], " ")
  end

  defp colours(:builder),
    do: %{
      text: "text-(--pb-text-muted)",
      hover: "hover:text-(--pb-focus)",
      line: "border-(--pb-border)"
    }

  defp colours(:admin),
    do: %{text: "text-[#6f6d68]", hover: "hover:text-[#4f4bcc]", line: "border-[#ecebe6]"}

  defp parts(%{by: by, at: at, site_id: site_id} = assigns) do
    [
      model(by["models"]),
      at &&
        %{key: :time, text: RunWords.clock_of(at, site_id), title: SiteClock.full(at, site_id)},
      with("" <> cost <- cost(assigns), do: %{key: :cost, text: cost}),
      took(by["ms"])
    ]
    |> Enum.filter(& &1)
  end

  # The one that answered last is named, and how many more there were.
  defp model([_one | _more] = models) do
    more = length(models) - 1

    %{
      key: :model,
      text: models |> List.last() |> called(),
      title: Enum.map_join(models, ", ", &called/1),
      more: if(more > 0, do: "+#{Localized.number(more)}")
    }
  end

  defp model(_none), do: nil

  defp called(%{"name" => "" <> name}), do: name
  defp called(%{"id" => id}), do: id

  defp took(ms) when is_integer(ms) and ms > 0, do: %{key: :took, text: RunWords.took(ms)}
  defp took(_unknown), do: nil

  defp cost(%{cost: nil}), do: nil

  # Nothing was paid and no call is without a price: there was no call to speak of.
  defp cost(%{cost: cost, by: by, places: places}) do
    unpriced = by["unpriced"] || 0
    if Decimal.positive?(cost) or unpriced > 0, do: Words.cost(cost, unpriced, places)
  end

  defp rows(%{by: by, at: at, site_id: site_id}) do
    [
      {gettext("Model"), Enum.map(by["models"] || [], &whole/1)},
      {gettext("Picked for"), List.wrap(by["job"] && job(by["job"]))},
      {gettext("Ended"), List.wrap(at && SiteClock.full(at, site_id))},
      {gettext("Tokens"), tokens(by)},
      {gettext("Calls"), calls(by)},
      {gettext("Worked for"), for(%{text: text} <- [took(by["ms"])], do: text)}
    ]
    |> Enum.reject(fn {_name, values} -> values == [] end)
  end

  defp whole(%{"id" => id} = model) do
    case {called(model), model["provider"]} do
      {^id, nil} ->
        id

      {^id, provider} ->
        gettext("{$model}, {$provider}", model: id, provider: provider)

      {name, nil} ->
        gettext("{$name} ({$model})", name: name, model: id)

      {name, provider} ->
        gettext("{$name} ({$model}), {$provider}", name: name, model: id, provider: provider)
    end
  end

  defp job(job) do
    case Plugins.fetch(:model_jobs, job) do
      {:ok, module} -> Gettext.gettext(MishkaCmsCore.Gettext, Plugins.values(module).label)
      :error -> job
    end
  end

  defp tokens(%{"tokens_in" => read, "tokens_out" => written}),
    do: [
      gettext("{$in} in · {$out} out",
        in: Localized.number(read),
        out: Localized.number(written)
      )
    ]

  defp tokens(_unknown), do: []

  defp calls(by) do
    [
      by["calls"] &&
        gettext(
          ".input {$count :number}\n.match $count\none {{{$count} call to a model}}\n* {{{$count} calls to a model}}",
          count: by["calls"]
        ),
      by["tools"] &&
        gettext(
          ".input {$count :number}\n.match $count\none {{{$count} use of a tool}}\n* {{{$count} uses of tools}}",
          count: by["tools"]
        )
    ]
    |> Enum.filter(& &1)
  end
end
