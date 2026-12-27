# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.AloneWhen do
  @moduledoc """
  Which calls of a tool that asks first by its own default run alone all the same: a tool of
  `"hub:tools"` names the module that says so in its `alone_when`, as `knowledge.save` does for a
  note in the person's own notebook (`MishkaAutomation.Knowledge.OwnCall`).

      %{
        name: "shop.basket.keep",
        resource: MyShop.Basket,
        action: :keep,
        default: :ask,
        alone_when: MyShop.OwnBasket
      }

  Only the tool's own default gives way (`MishkaAutomation.Hub.Call`). A choice of the Library, a
  rule of the site, of an MCP or of a key and a check of the hub still ask, "Never" and a key that
  only reads still refuse, and a workflow's run asks as before. The Library, the tool's page and the
  hub's pages say `said/0` beside "Asks first" as long as the default holds (`beside/2`), so they
  say what the door does.
  """

  alias MishkaAutomation.Tools.AsksWhen

  @doc """
  Whether a call with `input` runs alone as `user` on the site `site_id`. Answer false when in
  doubt: the person is asked then.
  """
  @callback alone?(input :: map(), user :: map(), site_id :: String.t()) :: boolean()

  @doc "What runs alone, one sentence with no full stop, in the language of the person looking."
  @callback said() :: String.t()

  @doc """
  What stands beside what `tool` does under `verdict` (its `cap`, and its `source`): when a tool that
  runs alone asks (`MishkaAutomation.Tools.AsksWhen.text/1`), what one that asks by its own default
  does alone, or nil. No query.
  """
  @spec beside(map(), map()) :: String.t() | nil
  def beside(tool, %{cap: :alone}), do: AsksWhen.text(tool)

  def beside(%{alone_when: module}, %{cap: :ask, source: :default})
      when is_atom(module) and not is_nil(module),
      do: module.said()

  def beside(_tool, _verdict), do: nil
end
