# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.MachineChoices do
  @moduledoc """
  What the forms of a machine offer and when a field of them is drawn
  (`MishkaAutomation.Coding.Machines.PairForm`, `MishkaAutomation.Coding.Machines.EditForm`): the
  words of its kinds, agents, hours and what a step does after the wait. Nothing here reads a row.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding.Machines.Fits
  alias MishkaAutomation.Plugins
  alias MishkaAutomationWeb.FormState
  alias MishkaAutomationWeb.Settings.CatalogCells

  @doc "How work reaches a machine, as the cards of the form."
  @spec kinds() :: [keyword()]
  def kinds,
    do: [
      [
        value: "mcp",
        label: gettext("Its agent pulls the work"),
        description:
          gettext(
            "MCP mode. A person starts the agent with their own login, and the agent claims a task."
          )
      ],
      [
        value: "runner",
        label: gettext("A runner takes signed tasks"),
        description:
          gettext(
            "Nobody has to be there. The runner calls out, takes a signed task and starts the agent with a key on that machine."
          )
      ]
    ]

  @doc "The agents the picked kind can be paired with: a runner only those it can start."
  @spec agents(map()) :: [{String.t(), String.t()}]
  def agents(state) do
    for module <- Plugins.all(:coding_agents),
        info = module.info(),
        pulls?(state) or :push in info.ways,
        do: {info.label, info.key}
  end

  @doc "When a machine may work."
  @spec hours() :: [{String.t(), String.t()}]
  def hours, do: Enum.map([:any, :day, :night], &{hours_text(&1), Atom.to_string(&1)})

  @doc "One choice of `hours/0` in words."
  @spec hours_text(atom()) :: String.t()
  def hours_text(:any), do: gettext("Any time")
  def hours_text(:day), do: gettext("Working hours, 08:00 to 18:00")
  def hours_text(:night), do: gettext("Nights only, 20:00 to 06:00")

  @doc "What a step does after the wait."
  @spec after_wait() :: [{String.t(), String.t()}]
  def after_wait,
    do: [
      {gettext("Use the API model"), "api"},
      {gettext("Stop the step and tell its owner"), "stop"}
    ]

  @doc "Whether the picked kind is an agent a person starts."
  @spec pulls?(map()) :: boolean()
  def pulls?(state), do: kind(state) == "mcp"

  @doc "Whether the picked kind is a runner."
  @spec runs?(map()) :: boolean()
  def runs?(state), do: not pulls?(state)

  @doc "Whether the pair form asks how work reaches the machine: not for the server runner."
  @spec kind_asked?(map()) :: boolean()
  def kind_asked?(state), do: kind(state) != "server"

  @doc "Whether the edit form draws the name."
  @spec named?(map()) :: boolean()
  def named?(state), do: part(state) in ["name", "all"]

  @doc "Whether the unpair form asks what becomes of the key."
  @spec keyed?(map()) :: boolean()
  def keyed?(state), do: value(state, :keyed, "") == "true"

  @doc "Whether the unpair form leaves the key as it is."
  @spec kept?(map()) :: boolean()
  def kept?(state), do: keyed?(state) and value(state, :keep_key, "false") == "true"

  @doc "Whether the edit form draws the limits."
  @spec limited?(map()) :: boolean()
  def limited?(state), do: part(state) in ["limits", "all"]

  @doc "Whether the edit form asks what the model of the machine costs: once its runner named one."
  @spec priced?(map()) :: boolean()
  def priced?(state), do: whole?(state) and value(state, :price_model, "") != ""

  @doc "Whether the edit form asks for the numbers of a price."
  @spec price_typed?(map()) :: boolean()
  def price_typed?(state), do: priced?(state) and value(state, :price_from, "list") == "typed"

  @doc "The line under what the model costs: which model, and what the price is for."
  @spec price_note(map()) :: String.t()
  def price_note(state),
    do:
      gettext(
        "Its runner names the model {$model}. The limit in dollars of each task is kept with this price.",
        model: value(state, :price_model, "")
      )

  @doc "Who says what the model costs, as the cards of the form. The first says what the list has."
  @spec prices(map()) :: [keyword()]
  def prices(state),
    do: [
      [
        value: "list",
        label: gettext("The price list"),
        description: state.defaults[:price_listed]
      ],
      [
        value: "typed",
        label: gettext("I type its price"),
        description: gettext("For a model that is in no list, or has another price for you.")
      ],
      [
        value: "free",
        label: gettext("It costs nothing"),
        description:
          gettext(
            "As a model on your own computer. Its time limit ends a task then, not its dollars."
          )
      ]
    ]

  @doc "What the price list says of a model, `MishkaAutomation.Coding.Dispatch.Prices.of/2`, or that it is not in it."
  @spec listed_text(map() | nil) :: String.t()
  def listed_text(nil),
    do: gettext("It is not in the list, so the machine gets no work by it.")

  def listed_text(model), do: gettext("{$price} at most.", price: price_text(model.price))

  @doc "A price in words, for 1M tokens."
  @spec price_text(%{
          required(:in) => number(),
          required(:out) => number(),
          optional(atom()) => term()
        }) ::
          String.t()
  def price_text(%{in: read, out: written}),
    do:
      gettext("{$in} in and {$out} out for 1M tokens",
        in: CatalogCells.dollars(read),
        out: CatalogCells.dollars(written)
      )

  @doc "Whether the edit form draws every field."
  @spec whole?(map()) :: boolean()
  def whole?(state), do: part(state) == "all"

  @doc "The line under Tasks at once: the most this machine takes, or one of the picked kind."
  @spec most_text(map()) :: String.t()
  def most_text(state),
    do: state |> value(:most, most(%{kind: picked(state)})) |> Fits.at_once_text()

  defp picked(state), do: if(kind_asked?(state), do: :mcp, else: :server)

  @doc "The most tasks `machine` takes at once, as the form keeps it."
  @spec most(map()) :: String.t()
  def most(%{kind: kind}), do: kind |> Fits.most() |> to_string()

  defp kind(state), do: value(state, :kind, "mcp")
  defp part(state), do: value(state, :part, "all")
  defp value(state, key, default), do: state |> FormState.value(key, default) |> to_string()
end
