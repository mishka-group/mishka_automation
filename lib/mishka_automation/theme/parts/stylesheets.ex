# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Theme.Parts.Stylesheets do
  @moduledoc "The site's CSS, its design tokens and colours among it (`MishkaCmsCore.Runtime.Stylesheet`)."
  use MishkaAutomation.Theme.Part,
    key: "stylesheets",
    label: "Stylesheets",
    summary: "The site's CSS: its colours, fonts and spacing.",
    order: 10,
    resource: MishkaCmsCore.Runtime.Stylesheet,
    identity: [:name],
    fields: [
      :name,
      :description,
      :content,
      :format,
      :kind,
      :priority,
      :active,
      :permissions,
      :extra
    ]

  alias MishkaCmsCore.Runtime.Compilers.TailwindCompiler

  # The core builds the CSS as it writes the row, after a person has approved it.
  @impl true
  def refusal(changeset, site_id) do
    with true <- Ash.Changeset.changing_attribute?(changeset, :content),
         css when is_binary(css) <- Ash.Changeset.get_attribute(changeset, :content),
         {:error, why} <- TailwindCompiler.verify_css(css, site_id) do
      why
    else
      _builds -> nil
    end
  end
end
