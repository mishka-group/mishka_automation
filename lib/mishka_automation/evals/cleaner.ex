# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Cleaner do
  @moduledoc """
  Takes one kind of private detail out of a text before it becomes an eval example (#331): it reads
  plain text and writes a fixed word where the detail stood. By rules, never with a model. The core's
  are `MishkaAutomation.Evals.Clean.Keys`, `.Emails`, `.Profiles`, `.Phones`, `.Numbers` and `.Names`;
  an extension adds its own on `"automation:eval:clean"` (`MishkaAutomation.Plugins`, the
  `:eval_cleaners` kind):

      defmodule MyShop.Evals.OrderCodes do
        use MishkaAutomation.Evals.Cleaner,
          key: "my_shop.order_codes",
          label: "Order codes",
          summary: "Writes [order] where an order's code stood."

        @impl true
        def clean(text, _context), do: {:ok, String.replace(text, ~r/\\bORD-\\d+\\b/, "[order]")}
      end

  Every installed one runs, in the order they are listed, over every text of the run an example is
  made of (`MishkaAutomation.Evals.Clean`), before a person reads it and again as it is saved. One
  that raises or answers something else stops the save and is named, so nothing is kept half cleaned.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  @typedoc "Whose run it is: the `site_id` and the `people` of the run, by the names they are known by."
  @type context :: %{site_id: String.t() | nil, people: [String.t()]}

  guardedstruct do
    callback :clean, [text :: String.t(), context :: context()], {:ok, String.t()},
      doc: "`text` with its kind of detail written over."
  end
end
